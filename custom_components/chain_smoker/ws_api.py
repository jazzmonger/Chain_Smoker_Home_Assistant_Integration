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
from .alerts import async_list_notify_targets
from .alerts_store import async_get_alerts_store
from .integration_about import async_integration_about
from .portal_account_store import async_get_portal_account_store
from .portal_client import (
    async_portal_fetch_all_temps,
    async_portal_fetch_firmware_latest,
    async_portal_write_recipe,
    valid_portal_recipe_id,
)
from .portal_status import get_portal_status
from .portal_recipes import async_get_portal_recipes_manager
from .recipes_store import async_get_recipes_store, catalog_payload

_LOGGER = logging.getLogger(__name__)


def _grill_row(hass: HomeAssistant, entry: ConfigEntry) -> dict[str, Any]:
    """One config entry row for list_grills (loaded, offline, or not yet ready)."""
    coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
        entry.entry_id
    )
    display: str | None = None
    connected = False
    loaded = coordinator is not None
    if coordinator is not None:
        data = coordinator.data or {}
        raw_name = data.get("smoker_display_name")
        if isinstance(raw_name, str) and raw_name.strip():
            display = raw_name.strip()
        connected = bool(coordinator.link_ok)
    return {
        "entry_id": entry.entry_id,
        "title": entry.title or entry.entry_id,
        "device_id": entry.unique_id or "",
        "display_name": display or entry.title or entry.entry_id,
        "connected": connected,
        "loaded": loaded,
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
            msg["id"],
            {
                "grills": [_grill_row(hass, e) for e in entries],
                "can_remove": bool(connection.user and connection.user.is_admin),
            },
        )

    @websocket_api.require_admin
    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/remove_grill",
            vol.Required("entry_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_remove_grill(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entry_id = msg["entry_id"]
        entry = hass.config_entries.async_get_entry(entry_id)
        if entry is None or entry.domain != DOMAIN:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return
        await hass.config_entries.async_remove(entry_id)
        connection.send_result(msg["id"], {"removed": entry_id})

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
        entry = hass.config_entries.async_get_entry(entry_id)
        if entry is None or entry.domain != DOMAIN:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return
        coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
            entry_id
        )
        if coordinator is None:

            @callback
            def _push_unloaded() -> None:
                connection.send_message(
                    {
                        "id": msg["id"],
                        "type": "event",
                        "event": {
                            "type": "chain_smoker/live",
                            "entry_id": entry_id,
                            "connected": False,
                            "loaded": False,
                            "payload": {},
                        },
                    }
                )

            def _noop_unsub() -> None:
                return

            connection.subscriptions[msg["id"]] = _noop_unsub
            connection.send_result(msg["id"])
            _push_unloaded()
            return

        @callback
        def _push() -> None:
            payload = coordinator.data if isinstance(coordinator.data, dict) else {}
            connection.send_message(
                {
                    "id": msg["id"],
                    "type": "event",
                    "event": {
                        "type": "chain_smoker/live",
                        "entry_id": entry_id,
                        "connected": bool(coordinator.link_ok),
                        "loaded": True,
                        "payload": payload,
                    },
                }
            )

        unsub = coordinator.async_add_listener(_push)
        connection.subscriptions[msg["id"]] = unsub
        connection.send_result(msg["id"])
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

    @websocket_api.require_admin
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
        _LOGGER.debug("send_cmd %s keys=%s", entry_id, sorted(payload))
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
        mgr = await async_get_portal_recipes_manager(hass)
        await mgr.async_refresh_for_panel()
        snap = mgr.snapshot()
        if snap.has_session:
            payload: dict[str, Any] = {
                "recipes": snap.recipes,
                "source": "portal",
                "signed_in": True,
            }
            if snap.error:
                payload["portal_error"] = snap.error
            if snap.portal_unreachable:
                payload["portal_unreachable"] = True
            connection.send_result(msg["id"], payload)
            return
        store = await async_get_recipes_store(hass)
        connection.send_result(
            msg["id"],
            {
                "recipes": store.list_recipes(),
                "source": "local",
                "signed_in": False,
                "portal_sign_in_required": True,
            },
        )

    @websocket_api.require_admin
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

    @websocket_api.require_admin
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

    @websocket_api.require_admin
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
        _LOGGER.debug(
            "recipes_sync_catalog ignored for %s (read-only panel)", entry_id
        )
        connection.send_result(msg["id"], {"success": True, "skipped": True})

    @websocket_api.require_admin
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
        mgr = await async_get_portal_recipes_manager(hass)
        doc = mgr.get_deploy_document(msg["recipe_id"])
        if doc is None:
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
    websocket_api.async_register_command(hass, ws_remove_grill)
    websocket_api.async_register_command(hass, ws_subscribe_live)
    websocket_api.async_register_command(hass, ws_unsubscribe_live)
    websocket_api.async_register_command(hass, ws_send_cmd)
    websocket_api.async_register_command(hass, ws_recipes_list)
    websocket_api.async_register_command(hass, ws_recipes_save)
    websocket_api.async_register_command(hass, ws_recipes_delete)
    websocket_api.async_register_command(hass, ws_recipes_sync_catalog)
    websocket_api.async_register_command(hass, ws_recipes_deploy)

    @websocket_api.websocket_command({vol.Required("type"): "chain_smoker/alert_targets"})
    @websocket_api.async_response
    async def ws_alert_targets(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        connection.send_result(
            msg["id"], {"targets": async_list_notify_targets(hass)}
        )

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/notify_settings/get",
            vol.Required("entry_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_notify_settings_get(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entry_id = msg["entry_id"]
        if hass.config_entries.async_get_entry(entry_id) is None:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return
        store = await async_get_alerts_store(hass)
        connection.send_result(msg["id"], {"settings": store.get_entry(entry_id)})

    _SETTINGS_SCHEMA = vol.Schema(
        {
            vol.Optional("enabled"): bool,
            vol.Optional("recipe"): bool,
            vol.Optional("fire_out"): bool,
            vol.Optional("temperature"): bool,
            vol.Optional("pellet"): bool,
            vol.Optional("notify_target"): str,
        }
    )

    @websocket_api.require_admin
    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/notify_settings/set",
            vol.Required("entry_id"): str,
            vol.Required("settings"): dict,
        }
    )
    @websocket_api.async_response
    async def ws_notify_settings_set(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entry_id = msg["entry_id"]
        if hass.config_entries.async_get_entry(entry_id) is None:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return
        try:
            values = _SETTINGS_SCHEMA(msg["settings"])
        except vol.Invalid as err:
            connection.send_error(msg["id"], "invalid_format", str(err))
            return
        store = await async_get_alerts_store(hass)
        saved = await store.async_set_entry(entry_id, values)
        connection.send_result(msg["id"], {"settings": saved})

    @websocket_api.require_admin
    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/alert/ack",
            vol.Required("entry_id"): str,
            vol.Required("alert_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_alert_ack(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        entry_id = msg["entry_id"]
        coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
            entry_id
        )
        if coordinator is None or coordinator.mqtt is None:
            connection.send_error(msg["id"], "not_found", "Unknown grill entry")
            return
        alert_id = str(msg["alert_id"]).strip()
        if not alert_id:
            connection.send_error(msg["id"], "invalid_format", "alert_id required")
            return
        payload, err = _validate_cmd_payload({"alert_ack": alert_id})
        if err:
            connection.send_error(msg["id"], "invalid_format", err)
            return
        assert payload is not None
        try:
            await coordinator.mqtt.publish_command(payload)
        except Exception as err:  # noqa: BLE001
            connection.send_error(msg["id"], "publish_failed", str(err))
            return
        connection.send_result(msg["id"], {"success": True})


    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/firmware_latest",
            vol.Required("hw_revision"): str,
            vol.Optional("cache_bust", default=False): bool,
            vol.Optional("entry_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_firmware_latest(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        """Read-only portal catalog for the firmware page. Never flashes."""
        hw = str(msg.get("hw_revision") or "")
        bust = bool(msg.get("cache_bust"))
        device_id = ""
        entry_id = str(msg.get("entry_id") or "").strip()
        if entry_id:
            entry = hass.config_entries.async_get_entry(entry_id)
            if entry is not None and entry.domain == DOMAIN:
                device_id = str(entry.unique_id or "")
        result = await async_portal_fetch_firmware_latest(
            hass, hw_revision=hw, cache_bust=bust, device_id=device_id
        )
        if not result.ok or result.catalog is None:
            connection.send_error(
                msg["id"],
                "not_found" if result.status == 404 else "portal_error",
                result.error or "Could not load the firmware catalog",
            )
            return
        connection.send_result(msg["id"], {"catalog": result.catalog})


    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/all_temps",
            vol.Optional("entry_id"): str,
            vol.Optional("refresh", default=False): bool,
        }
    )
    @websocket_api.async_response
    async def ws_all_temps(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        """Read-only portal All Temps (integration probes) for the Temps picker."""
        device_id = ""
        entry_id = msg.get("entry_id")
        if entry_id:
            entry = hass.config_entries.async_get_entry(str(entry_id))
            if entry is None or entry.domain != DOMAIN:
                connection.send_error(msg["id"], "not_found", "Unknown grill")
                return
            device_id = str(entry.unique_id or "")
        account = await async_get_portal_account_store(hass)
        portal_url, _email, session = account.get_session()
        result = await async_portal_fetch_all_temps(
            hass,
            portal_url=portal_url,
            portal_session=session,
            device_id=device_id,
            refresh=bool(msg.get("refresh")),
        )
        status = get_portal_status(hass)
        if result.ok:
            status.mark_ok()
        elif result.signed_out and session:
            status.mark_signed_out()
        if not result.ok or result.payload is None:
            connection.send_error(
                msg["id"],
                "signed_out" if result.signed_out else "portal_error",
                result.error or "Could not load probes",
            )
            return
        payload = dict(result.payload)
        if device_id and not payload.get("device_id"):
            payload["device_id"] = device_id
        connection.send_result(msg["id"], {"payload": payload})

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/temp_history",
            vol.Required("entry_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_temp_history(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        """Recent cook temperatures kept in memory since this entry loaded."""
        entry_id = msg["entry_id"]
        entry = hass.config_entries.async_get_entry(entry_id)
        if entry is None or entry.domain != DOMAIN:
            connection.send_error(msg["id"], "not_found", "Unknown grill")
            return
        coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
            entry_id
        )
        device_id = str(entry.unique_id or "")
        if coordinator is None:
            connection.send_result(
                msg["id"],
                {
                    "payload": {
                        "device_id": device_id,
                        "chamber_points": [],
                        "setpoint_points": [],
                        "firepot_points": [],
                        "local_probe_points": {},
                        "source": "coordinator",
                    }
                },
            )
            return
        if coordinator.device_id:
            device_id = str(coordinator.device_id)
        connection.send_result(
            msg["id"], {"payload": coordinator.temp_history.payload(device_id)}
        )

    @websocket_api.websocket_command({vol.Required("type"): "chain_smoker/portal_status"})
    @websocket_api.async_response
    async def ws_portal_status(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        """Is the HA integration signed in to the Online portal? No secrets."""
        await async_get_portal_account_store(hass)
        connection.send_result(msg["id"], get_portal_status(hass).snapshot())

    async def _portal_recipe_write(
        hass: HomeAssistant,
        connection: websocket_api.ActiveConnection,
        msg: dict,
        *,
        method: str,
        path: str,
        body: dict | None,
        fallback: str,
    ) -> None:
        account = await async_get_portal_account_store(hass)
        portal_url, _email, session = account.get_session()
        result = await async_portal_write_recipe(
            hass,
            portal_url=portal_url,
            portal_session=session,
            method=method,
            path=path,
            body=body,
            fallback=fallback,
        )
        status = get_portal_status(hass)
        if result.ok:
            status.mark_ok()
            mgr = await async_get_portal_recipes_manager(hass)
            await mgr.async_refresh(force=True)
        elif result.signed_out and session:
            status.mark_signed_out()
        elif result.unreachable:
            status.mark_unreachable(result.message)
        connection.send_result(
            msg["id"],
            {
                "ok": result.ok,
                "recipe": result.recipe,
                "signed_out": result.signed_out,
                "message": result.message,
                "step": result.step,
                "field": result.field,
            },
        )

    @websocket_api.require_admin
    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/portal_recipe_save",
            vol.Required("name"): vol.All(str, vol.Length(min=1, max=128)),
            vol.Required("steps"): vol.All([dict], vol.Length(min=1, max=48)),
            vol.Optional("recipe_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_portal_recipe_save(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        """Create or replace one recipe on the Online portal (requested write)."""
        recipe_id = msg.get("recipe_id")
        body = {"name": msg["name"], "steps": msg["steps"]}
        if len(json.dumps(body).encode("utf-8")) > 65536:
            connection.send_error(msg["id"], "invalid_format", "Recipe is too large")
            return
        if recipe_id:
            if not valid_portal_recipe_id(recipe_id):
                connection.send_error(msg["id"], "invalid_format", "Bad recipe id")
                return
            await _portal_recipe_write(
                hass, connection, msg, method="PATCH",
                path=f"/api/recipes/{recipe_id}", body=body,
                fallback="Could not save the recipe.",
            )
            return
        await _portal_recipe_write(
            hass, connection, msg, method="POST", path="/api/recipes", body=body,
            fallback="Could not save the recipe.",
        )

    @websocket_api.require_admin
    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/portal_recipe_duplicate",
            vol.Required("recipe_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_portal_recipe_duplicate(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        if not valid_portal_recipe_id(msg["recipe_id"]):
            connection.send_error(msg["id"], "invalid_format", "Bad recipe id")
            return
        await _portal_recipe_write(
            hass, connection, msg, method="POST",
            path=f"/api/recipes/{msg['recipe_id']}/duplicate", body={},
            fallback="Could not duplicate the recipe.",
        )

    @websocket_api.require_admin
    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/portal_recipe_delete",
            vol.Required("recipe_id"): str,
        }
    )
    @websocket_api.async_response
    async def ws_portal_recipe_delete(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        if not valid_portal_recipe_id(msg["recipe_id"]):
            connection.send_error(msg["id"], "invalid_format", "Bad recipe id")
            return
        await _portal_recipe_write(
            hass, connection, msg, method="DELETE",
            path=f"/api/recipes/{msg['recipe_id']}", body=None,
            fallback="Could not delete the recipe.",
        )

    @websocket_api.websocket_command(
        {
            vol.Required("type"): "chain_smoker/integration_about",
            vol.Optional("refresh", default=False): bool,
        }
    )
    @websocket_api.async_response
    async def ws_integration_about(
        hass: HomeAssistant, connection: websocket_api.ActiveConnection, msg: dict
    ) -> None:
        """Installed integration version and a cached GitHub latest check."""
        refresh = bool(msg.get("refresh"))
        payload = await async_integration_about(hass, refresh=refresh)
        connection.send_result(msg["id"], payload)


    websocket_api.async_register_command(hass, ws_alert_targets)
    websocket_api.async_register_command(hass, ws_notify_settings_get)
    websocket_api.async_register_command(hass, ws_notify_settings_set)
    websocket_api.async_register_command(hass, ws_alert_ack)
    websocket_api.async_register_command(hass, ws_firmware_latest)
    websocket_api.async_register_command(hass, ws_integration_about)
    websocket_api.async_register_command(hass, ws_all_temps)
    websocket_api.async_register_command(hass, ws_temp_history)
    websocket_api.async_register_command(hass, ws_portal_status)
    websocket_api.async_register_command(hass, ws_portal_recipe_save)
    websocket_api.async_register_command(hass, ws_portal_recipe_duplicate)
    websocket_api.async_register_command(hass, ws_portal_recipe_delete)
