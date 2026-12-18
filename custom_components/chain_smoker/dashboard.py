"""Opt-in Lovelace dashboard install through Home Assistant's public websocket API."""

from __future__ import annotations

import asyncio
import json
import logging
import time
from dataclasses import dataclass
from typing import Any

import voluptuous as vol

from homeassistant.components import frontend, websocket_api
from homeassistant.config_entries import ConfigEntry, ConfigEntryState
from homeassistant.core import HomeAssistant
from homeassistant.helpers import entity_registry as er

from .const import DOMAIN
from .entity_ids import (
    LEGACY_DASHBOARD_URL_PATHS,
    dashboard_sidebar_title,
    dashboard_url_path,
    entity_key_from_unique_id,
)

_LOGGER = logging.getLogger(__name__)

_WAIT_GRILL_TIMEOUT_S = 15.0
_WS_ID = 1

STATUS_CREATED = "created"
STATUS_EXISTS = "exists"
STATUS_MISSING_ENTITIES = "missing_entities"
STATUS_UNAVAILABLE = "unavailable"
STATUS_SAVE_FAILED = "save_failed"

SERVICE_INSTALL_DASHBOARD = "install_dashboard"
SERVICE_ADJUST_SETPOINT = "adjust_setpoint"

KEY_CHAMBER = "chamber_temperature"
KEY_FIREPOT = "firepot_temperature"
KEY_SETPOINT = "smoker_set_temperature"
KEY_COOK_MODE = "cook_mode"
KEY_P_SELECT = "p_select"
KEY_STATUS = "status_message"
KEY_WIFI = "wifi_connected"
KEY_FAN = "fan"
KEY_AUGER = "auger"
KEY_HOTROD = "hotrod"


@dataclass(frozen=True)
class GrillEntities:
    """Resolved entity_ids for one config entry / grill."""

    title: str
    chamber: str
    setpoint: str
    cook_mode: str
    p_select: str
    fan: str
    auger: str
    hotrod: str
    firepot: str | None = None
    status: str | None = None
    wifi: str | None = None
    probes: tuple[tuple[str, str], ...] = ()  # (label, entity_id)


@dataclass
class _WsResult:
    """Result of one in-process call to a registered websocket command."""

    ok: bool
    result: Any = None
    error_code: str | None = None
    error_message: str | None = None


class _AdminUser:
    """Stand-in for the admin check on public Lovelace websocket commands."""

    is_admin = True
    is_owner = True
    is_active = True
    system_generated = False
    id = "chain_smoker_install_dashboard"
    name = "Chain Smoker"


class _CommandConnection:
    """Captures send_result / send_error from a public websocket command."""

    def __init__(self) -> None:
        self.user = _AdminUser()
        self.subscriptions: dict[Any, Any] = {}
        self.done = False
        self.result: Any = None
        self.error_code: str | None = None
        self.error_message: str | None = None

    def send_result(self, _msg_id: int, result: Any = None) -> None:
        self.done = True
        self.result = result

    def send_error(
        self,
        _msg_id: int,
        code: str,
        message: str,
        **_kwargs: Any,
    ) -> None:
        self.done = True
        self.error_code = code
        self.error_message = message

    def send_message(self, message: Any) -> None:
        if isinstance(message, bytes):
            message = message.decode()
        if isinstance(message, str):
            try:
                message = json.loads(message)
            except json.JSONDecodeError:
                return
        if not isinstance(message, dict) or message.get("type") != "result":
            return
        self.done = True
        if message.get("success", True):
            self.result = message.get("result")
            return
        error = message.get("error") or {}
        self.error_code = str(error.get("code") or "error")
        self.error_message = str(error.get("message") or "failed")

    def async_handle_exception(self, _msg: dict[str, Any], err: Exception) -> None:
        self.done = True
        self.error_code = "exception"
        self.error_message = str(err)


def _device_id(entry: ConfigEntry) -> str | None:
    return entry.unique_id


def _display_name(hass: HomeAssistant, entry: ConfigEntry) -> str:
    coordinator = hass.data.get(DOMAIN, {}).get(entry.entry_id)
    data = coordinator.data if coordinator is not None else {}
    return (
        (data.get("smoker_display_name") if isinstance(data, dict) else None)
        or entry.title
        or (_device_id(entry) or "Controller")
    )


def _unique_id(device_id: str, key: str) -> str:
    return f"{device_id}_{key}"


def resolve_entity_id(
    registry: er.EntityRegistry, config_entry_id: str, device_id: str, key: str
) -> str | None:
    """Map integration entity key to registry entity_id for this entry."""
    uid = _unique_id(device_id, key)
    for entity in er.async_entries_for_config_entry(registry, config_entry_id):
        if entity.platform == DOMAIN and entity.unique_id == uid:
            return entity.entity_id
    return None


def _discover_probe_entities(
    registry: er.EntityRegistry, config_entry_id: str, device_id: str
) -> tuple[tuple[str, str], ...]:
    """Optional meat-probe sensors on this entry."""
    import re

    prefix = f"{device_id}_"
    found: list[tuple[str, str]] = []
    for entity in registry.entities.values():
        if entity.config_entry_id != config_entry_id:
            continue
        if entity.domain != "sensor" or entity.platform != DOMAIN:
            continue
        uid = entity.unique_id or ""
        if not uid.startswith(prefix):
            continue
        suffix = uid[len(prefix) :]
        if "probe" not in suffix.lower():
            continue
        label = suffix.replace("_", " ").title()
        if suffix.lower().endswith(tuple(str(i) for i in range(1, 10))):
            tail = re.search(r"(\d+)$", suffix)
            if tail:
                label = f"P{tail.group(1)}"
        found.append((label, entity.entity_id))
    return tuple(sorted(found, key=lambda t: t[0]))


def resolve_grill_entities(hass: HomeAssistant, entry: ConfigEntry) -> GrillEntities | None:
    device_id = _device_id(entry)
    if not device_id:
        return None
    registry = er.async_get(hass)
    required = {
        KEY_CHAMBER,
        KEY_SETPOINT,
        KEY_COOK_MODE,
        KEY_P_SELECT,
        KEY_FAN,
        KEY_AUGER,
        KEY_HOTROD,
    }
    resolved: dict[str, str] = {}
    for key in required:
        eid = resolve_entity_id(registry, entry.entry_id, device_id, key)
        if eid is None:
            _LOGGER.debug(
                "Dashboard: missing %s for %s (%s)", key, entry.title, device_id
            )
            return None
        resolved[key] = eid

    title = _display_name(hass, entry)
    optional = {
        KEY_FIREPOT: None,
        KEY_STATUS: None,
        KEY_WIFI: None,
    }
    for key in optional:
        optional[key] = resolve_entity_id(registry, entry.entry_id, device_id, key)

    return GrillEntities(
        title=title,
        chamber=resolved[KEY_CHAMBER],
        setpoint=resolved[KEY_SETPOINT],
        cook_mode=resolved[KEY_COOK_MODE],
        p_select=resolved[KEY_P_SELECT],
        fan=resolved[KEY_FAN],
        auger=resolved[KEY_AUGER],
        hotrod=resolved[KEY_HOTROD],
        firepot=optional[KEY_FIREPOT],
        status=optional[KEY_STATUS],
        wifi=optional[KEY_WIFI],
        probes=_discover_probe_entities(registry, entry.entry_id, device_id),
    )


def build_dashboard_config(grill: GrillEntities, **kwargs: Any) -> dict[str, Any]:
    """Build four-view Lovelace config (lazy import avoids dashboard ↔ template cycle)."""
    from .dashboard_template import build_dashboard_config as _build

    return _build(grill, **kwargs)


async def async_build_dashboard_config(
    hass: HomeAssistant, grill: GrillEntities, **kwargs: Any
) -> dict[str, Any]:
    """Build config loading the reference template off the event loop."""
    from .dashboard_template import async_build_dashboard_config as _build

    return await _build(hass, grill, **kwargs)


def build_extras_from_registry(
    hass: HomeAssistant, entry: ConfigEntry, grill: GrillEntities
) -> dict[str, str]:
    from .dashboard_template import build_extras_from_registry as _extras

    return _extras(hass, entry, grill)


def _result(status: str, url_path: str, message: str) -> dict[str, Any]:
    return {"status": status, "url_path": url_path, "message": message}


def _lovelace_commands_ready(hass: HomeAssistant) -> bool:
    handlers = hass.data.get(websocket_api.DOMAIN)
    if not isinstance(handlers, dict):
        return False
    needed = (
        "lovelace/dashboards/list",
        "lovelace/dashboards/create",
        "lovelace/dashboards/delete",
        "lovelace/config/save",
    )
    return all(command in handlers for command in needed)


async def async_call_websocket_command(
    hass: HomeAssistant, command_type: str, payload: dict[str, Any]
) -> _WsResult:
    """Run a registered Home Assistant websocket command and return its result.

    Lovelace dashboard create/save/list/delete are public websocket commands.
    Calling the registered handler uses that API and does not open Lovelace
    storage or construct a dashboard collection.
    """
    handlers = hass.data.get(websocket_api.DOMAIN)
    if not isinstance(handlers, dict) or command_type not in handlers:
        return _WsResult(
            ok=False,
            error_code="unavailable",
            error_message="Lovelace is not available",
        )
    handler, schema = handlers[command_type]
    message: dict[str, Any] = {"id": _WS_ID, "type": command_type, **payload}
    if schema not in (None, False):
        try:
            message = schema(message)
        except vol.Invalid as err:
            return _WsResult(ok=False, error_code="invalid_format", error_message=str(err))
    connection = _CommandConnection()
    try:
        handler(hass, connection, message)
    except Exception as err:  # noqa: BLE001
        return _WsResult(ok=False, error_code="exception", error_message=str(err))
    for _ in range(3):
        if connection.done:
            break
        await hass.async_block_till_done(wait_background_tasks=True)
    if not connection.done:
        return _WsResult(
            ok=False,
            error_code="timeout",
            error_message=f"{command_type} did not answer",
        )
    if connection.error_code:
        return _WsResult(
            ok=False,
            error_code=connection.error_code,
            error_message=connection.error_message,
        )
    return _WsResult(ok=True, result=connection.result)


def _panel_exists(hass: HomeAssistant, url_path: str) -> bool | None:
    """True, False, or None when the panel registry cannot be read."""
    try:
        return bool(frontend.async_panel_exists(hass, url_path))
    except Exception:  # noqa: BLE001
        _LOGGER.debug("Could not read frontend panels", exc_info=True)
        return None


async def _dashboard_listed(hass: HomeAssistant, url_path: str) -> bool | None:
    """True when Lovelace already lists this url. None if the list command failed."""
    listed = await async_call_websocket_command(hass, "lovelace/dashboards/list", {})
    if not listed.ok or not isinstance(listed.result, list):
        return None
    return any(
        isinstance(item, dict) and item.get("url_path") == url_path
        for item in listed.result
    )


async def _dashboard_exists(hass: HomeAssistant, url_path: str) -> bool | None:
    """True if a dashboard is already present. None if that cannot be known.

    A positive answer from either the sidebar panel registry or
    ``lovelace/dashboards/list`` is enough to leave the dashboard alone.
    Creation is allowed only when the list command succeeds and does not
    include this url.
    """
    panel = _panel_exists(hass, url_path)
    listed = await _dashboard_listed(hass, url_path)
    if panel is True or listed is True:
        return True
    if listed is False:
        return False
    return None


async def _wait_for_grill_layout(
    hass: HomeAssistant, entry: ConfigEntry
) -> GrillEntities | None:
    deadline = time.monotonic() + _WAIT_GRILL_TIMEOUT_S
    while time.monotonic() < deadline:
        if entry.state == ConfigEntryState.LOADED:
            layout = resolve_grill_entities(hass, entry)
            if layout is not None:
                return layout
        await asyncio.sleep(0.2)
    return resolve_grill_entities(hass, entry)


async def async_install_dashboard(
    hass: HomeAssistant, entry: ConfigEntry
) -> dict[str, Any]:
    """Create this controller's sidebar dashboard when it does not already exist.

    An existing dashboard, including one the user edited or cleared a view from,
    is left unchanged. The initial layout is saved only for a dashboard this
    call just created. Setup and renames do not call this.
    """
    device_id = _device_id(entry)
    if not device_id:
        return _result(
            STATUS_MISSING_ENTITIES,
            "",
            "This controller has no device id yet.",
        )
    url_path = dashboard_url_path(device_id)
    unchanged = (
        f"A dashboard already exists at /{url_path} and was left unchanged."
    )
    if url_path in LEGACY_DASHBOARD_URL_PATHS:
        return _result(STATUS_EXISTS, url_path, unchanged)
    if not _lovelace_commands_ready(hass):
        return _result(
            STATUS_UNAVAILABLE,
            url_path,
            "Lovelace is not available, so the dashboard was not created.",
        )
    exists = await _dashboard_exists(hass, url_path)
    if exists is None:
        return _result(
            STATUS_UNAVAILABLE,
            url_path,
            "Lovelace is not available, so the dashboard was not created.",
        )
    if exists:
        return _result(STATUS_EXISTS, url_path, unchanged)

    grill = await _wait_for_grill_layout(hass, entry)
    if grill is None:
        return _result(
            STATUS_MISSING_ENTITIES,
            url_path,
            "Grill entities are not ready yet. Try again in a moment.",
        )
    exists = await _dashboard_exists(hass, url_path)
    if exists is None:
        return _result(
            STATUS_UNAVAILABLE,
            url_path,
            "Lovelace is not available, so the dashboard was not created.",
        )
    if exists:
        return _result(STATUS_EXISTS, url_path, unchanged)

    extras = build_extras_from_registry(hass, entry, grill)
    config = await async_build_dashboard_config(hass, grill, extras=extras)
    title = dashboard_sidebar_title(grill.title)
    created = await async_call_websocket_command(
        hass,
        "lovelace/dashboards/create",
        {
            "url_path": url_path,
            "title": title,
            "icon": "mdi:grill",
            "show_in_sidebar": True,
            "require_admin": False,
        },
    )
    if not created.ok:
        if await _dashboard_exists(hass, url_path):
            return _result(STATUS_EXISTS, url_path, unchanged)
        return _result(
            STATUS_UNAVAILABLE,
            url_path,
            created.error_message or "Could not create the dashboard.",
        )

    saved = await async_call_websocket_command(
        hass,
        "lovelace/config/save",
        {"url_path": url_path, "config": config},
    )
    if saved.ok:
        _LOGGER.info("Installed Lovelace dashboard /%s (%s)", url_path, title)
        return _result(
            STATUS_CREATED,
            url_path,
            f"Installed the sidebar dashboard at /{url_path}.",
        )

    dashboard_id = url_path
    if isinstance(created.result, dict) and created.result.get("id"):
        dashboard_id = str(created.result["id"])
    removed = await async_call_websocket_command(
        hass,
        "lovelace/dashboards/delete",
        {"dashboard_id": dashboard_id},
    )
    if removed.ok:
        _LOGGER.warning(
            "Dashboard /%s layout was not saved; removed the empty dashboard",
            url_path,
        )
        return _result(
            STATUS_SAVE_FAILED,
            url_path,
            "The dashboard layout could not be saved. The new empty dashboard was removed. Try again.",
        )
    _LOGGER.warning(
        "Dashboard /%s was created but the layout was not saved: %s",
        url_path,
        saved.error_message,
    )
    return _result(
        STATUS_SAVE_FAILED,
        url_path,
        f"The dashboard at /{url_path} was created but the layout was not saved. "
        "Delete that empty dashboard in Home Assistant and try again.",
    )


def entity_registry_key(device_id: str, unique_id: str | None) -> str | None:
    return entity_key_from_unique_id(device_id, unique_id)
