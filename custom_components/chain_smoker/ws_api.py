"""Home Assistant WebSocket API: grill list, live stream, cook commands."""

from __future__ import annotations

import json
import logging
from typing import Any

import voluptuous as vol

from homeassistant.components import websocket_api
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback

from .const import CMD_PAYLOAD_MAX_BYTES, DOMAIN
from .coordinator import ChainSmokerCoordinator
from .recipes_store import async_get_recipes_store, catalog_payload

_LOGGER = logging.getLogger(__name__)


def _grill_row(hass: HomeAssistant, entry: ConfigEntry) -> dict[str, Any]:
    coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
        entry.entry_id
    )
    display = None
    connected = False
    if coordinator is not None:
        display = coordinator.data.get("smoker_display_name")
        connected = coordinator.link_ok
    return {
        "entry_id": entry.entry_id,
        "title": entry.title,
        "device_id": entry.unique_id,
        "display_name": display or entry.title,
        "connected": connected,
    }


def _validate_cmd_payload(payload: Any) -> tuple[dict[str, Any] | None, str | None]:
    if not isinstance(payload, dict):
        return None, "payload must be a JSON object"
    body = json.dumps(payload, separators=(",", ":"))
    if len(body.encode("utf-8")) > CMD_PAYLOAD_MAX_BYTES:
        return None, f"payload exceeds {CMD_PAYLOAD_MAX_BYTES} bytes"
    return payload, None


def async_setup(hass: HomeAssistant) -> None:
    """Register chain_smoker websocket commands."""

    @websocket_api.websocket_command({vol.Required("type"): "chain_smoker/list_grills"})
    @websocket_api.async_response
    async def ws_list_grills(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entries = hass.config_entries.async_entries(DOMAIN)
        connection.send_result(
            msg["id"], {"grills": [_grill_row(hass, e) for e in entries]}
        )

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/subscribe_live",
            vol.Required("entry_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_subscribe_live(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entry_id = msg["entry_id"]
        coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
            entry_id
        )
        if coordinator is None:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return

        @callback
        def _push() -> None:
            connection.send_message(
                {
                    "id": msg["id"],
                    "type": "event",
                    "event": {
                        "type": "chain_smoker/live",
                        "entry_id": entry_id,
                        "connected": coordinator.link_ok,
                        "payload": coordinator.data,
                    },
                }
            )

        unsub = coordinator.async_add_listener(_push)
        connection.subscriptions[msg["id"]] = unsub
        _push()

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/unsubscribe_live",
        }
    )
    @websocket_api.async_response
    async def ws_unsubscribe_live(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        cancel = connection.subscriptions.pop(msg["id"], None)
        if cancel is not None:
            cancel()
        connection.send_result(msg["id"], {"success": True})

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/send_cmd",
            vol.Required("entry_id"): str,
            vol.Required("payload"): dict,
        }
    )
    @websocket_api.async_response
    async def ws_send_cmd(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entry_id = msg["entry_id"]
        coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
            entry_id
        )
        if coordinator is None or coordinator.mqtt is None:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return
        payload, err = _validate_cmd_payload(msg["payload"])
        if err:
            connection.send_error(msg["id"], "invalid_format", err)
            return
        try:
            await coordinator.mqtt.publish_command(payload)
        except Exception as err:  # noqa: BLE001
            _LOGGER.warning("send_cmd failed for %s: %s", entry_id, err)
            connection.send_error(
                msg["id"], "publish_failed", f"Could not publish command: {err}"
            )
            return
        connection.send_result(msg["id"], {"success": True})

    @websocket_api.websocket_command(
        {vol.Required("type"): "chain_smoker/recipes_list"}
    )
    @websocket_api.async_response
    async def ws_recipes_list(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        store = await async_get_recipes_store(hass)
        connection.send_result(msg["id"], {"recipes": store.list_recipes()})

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/recipes_save",
            vol.Required("name"): str,
            vol.Required("document"): dict,
            vol.Optional("recipe_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_recipes_save(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        store = await async_get_recipes_store(hass)
        row = await store.async_save(
            recipe_id=msg.get("recipe_id"),
            name=msg["name"],
            document=msg["document"],
        )
        connection.send_result(msg["id"], {"recipe": row})

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/recipes_delete",
            vol.Required("recipe_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_recipes_delete(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        store = await async_get_recipes_store(hass)
        ok = await store.async_delete(msg["recipe_id"])
        if not ok:
            connection.send_error(msg["id"], "not_found", "Recipe not found")
            return
        connection.send_result(msg["id"], {"ok": True})

    async def _publish_recipe_catalog(hass: HomeAssistant, entry_id: str) -> None:
        coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
            entry_id
        )
        if coordinator is None or coordinator.mqtt is None:
            return
        store = await async_get_recipes_store(hass)
        cat = catalog_payload(store.list_recipes())
        await coordinator.mqtt.publish_command({"recipe_catalog": cat})

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/recipes_sync_catalog",
            vol.Required("entry_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_recipes_sync_catalog(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entry_id = msg["entry_id"]
        coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
            entry_id
        )
        if coordinator is None or coordinator.mqtt is None:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return
        try:
            await _publish_recipe_catalog(hass, entry_id)
        except Exception as err:  # noqa: BLE001
            connection.send_error(msg["id"], "publish_failed", str(err))
            return
        connection.send_result(msg["id"], {"success": True})

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/recipes_deploy",
            vol.Required("entry_id"): str,
            vol.Required("recipe_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_recipes_deploy(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entry_id = msg["entry_id"]
        coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
            entry_id
        )
        if coordinator is None or coordinator.mqtt is None:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return
        store = await async_get_recipes_store(hass)
        doc = store.get_document(msg["recipe_id"])
        if doc is None:
            connection.send_error(msg["id"], "not_found", "Recipe not found")
            return
        payload, err = _validate_cmd_payload({"recipe_document": doc})
        if err:
            connection.send_error(msg["id"], "invalid_format", err)
            return
        try:
            await coordinator.mqtt.publish_command(payload)
        except Exception as err:  # noqa: BLE001
            connection.send_error(msg["id"], "publish_failed", str(err))
            return
        connection.send_result(msg["id"], {"success": True})

    websocket_api.async_register_command(hass, ws_list_grills)
    websocket_api.async_register_command(hass, ws_subscribe_live)
    websocket_api.async_register_command(hass, ws_unsubscribe_live)
    websocket_api.async_register_command(hass, ws_send_cmd)
    websocket_api.async_register_command(hass, ws_recipes_list)
    websocket_api.async_register_command(hass, ws_recipes_save)
    websocket_api.async_register_command(hass, ws_recipes_delete)
    websocket_api.async_register_command(hass, ws_recipes_sync_catalog)
    websocket_api.async_register_command(hass, ws_recipes_deploy)