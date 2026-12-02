"""Per-controller Lovelace storage dashboards (CS-<name> at /cs-<hex>)."""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass
from typing import Any

from homeassistant.config_entries import ConfigEntry, ConfigEntryState
from homeassistant.core import HomeAssistant, callback
from homeassistant.exceptions import HomeAssistantError
from homeassistant.helpers import entity_registry as er

from .const import CONF_CREATE_DASHBOARD, DEFAULT_CREATE_DASHBOARD, DOMAIN
from .entity_ids import (
    LEGACY_DASHBOARD_URL_PATHS,
    dashboard_sidebar_title,
    dashboard_url_path,
    entity_key_from_unique_id,
)
from .dashboard_assets import async_ensure_dashboard_assets
from .lovelace_compat import (
    _ensure_storage_board_registered,
    async_get_dashboards_collection,
    async_unregister_storage_dashboard,
    lovelace_board,
    lovelace_dashboards,
    lovelace_root,
)

_LOGGER = logging.getLogger(__name__)

_WAIT_GRILL_TIMEOUT_S = 15.0
RECIPES_VIEW_PATH = "recipes"

RECIPES_MARKDOWN = (
    "## Brisket\n\n"
    "3 steps. Smoke at 225 F (P4) for 2.0 hours.\n\n"
    "## Chicken thighs\n\n"
    "2 steps. Smoke at 225 F (P2) for 2.0 hours.\n\n"
    "Start a recipe from the phone. This page is the same list. "
    "It does not send cook commands."
)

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


def _recipes_view(display_name: str) -> dict[str, Any]:
    """Legacy recipes-only view (appended when upgrading old dashboards)."""
    return {
        "title": f"{display_name} — Recipes",
        "path": RECIPES_VIEW_PATH,
        "icon": "mdi:book-open-variant",
        "cards": [{"type": "markdown", "content": RECIPES_MARKDOWN}],
    }


def has_recipes_view(config: dict[str, Any] | None) -> bool:
    if not config:
        return False
    return any(v.get("path") == RECIPES_VIEW_PATH for v in config.get("views", ()))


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


@dataclass(frozen=True)
class LovelaceRuntime:
    """Normalized Lovelace dashboards map (HA 2026.11 LovelaceData or legacy dict)."""

    dashboards: dict[str, Any]


def _lovelace_item_url_path(item: Any, url_path_key: str) -> str | None:
    if isinstance(item, dict):
        return item.get(url_path_key)
    return getattr(item, url_path_key, None)


def _lovelace_runtime(hass: HomeAssistant) -> LovelaceRuntime | None:
    if lovelace_root(hass) is None:
        return None
    return LovelaceRuntime(dashboards=lovelace_dashboards(hass))


def _collection_has_url(collection: Any, url_path: str, url_path_key: str) -> bool:
    if url_path in getattr(collection, "data", {}):
        return True
    for item in collection.async_items():
        if _lovelace_item_url_path(item, url_path_key) == url_path:
            return True
    return False


def _dashboard_present(hass: HomeAssistant, url_path: str, url_path_key: str) -> bool:
    if url_path in lovelace_dashboards(hass):
        return True
    raw = lovelace_root(hass)
    if isinstance(raw, dict):
        collection = raw.get("dashboards_collection")
        if collection is not None and _collection_has_url(collection, url_path, url_path_key):
            return True
    store = hass.data.get(DOMAIN, {})
    collection = store.get("_lovelace_dashboards_collection")
    if collection is not None and _collection_has_url(collection, url_path, url_path_key):
        return True
    return False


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


async def _create_dashboard_storage(
    hass: HomeAssistant,
    url_path: str,
    title: str,
    config: dict[str, Any],
) -> None:
    from homeassistant.components.lovelace.const import (
        CONF_SHOW_IN_SIDEBAR,
        CONF_TITLE,
        CONF_URL_PATH,
    )

    if url_path in LEGACY_DASHBOARD_URL_PATHS:
        return

    if lovelace_root(hass) is None:
        _LOGGER.debug("Lovelace is not initialized")
        return

    collection = await async_get_dashboards_collection(hass)
    if collection is None:
        _LOGGER.warning("Lovelace dashboard collection is not available")
        return

    if _dashboard_present(hass, url_path, CONF_URL_PATH):
        _LOGGER.debug("Dashboard /%s already exists; not overwriting", url_path)
        return

    create_payload = {
        CONF_URL_PATH: url_path,
        CONF_TITLE: title,
        "icon": "mdi:grill",
        CONF_SHOW_IN_SIDEBAR: True,
        "require_admin": False,
    }
    try:
        item = await collection.async_create_item(create_payload)
    except (HomeAssistantError, ValueError) as err:
        _LOGGER.warning("Dashboard /%s was not created: %s", url_path, err)
        return

    _ensure_storage_board_registered(hass, item)

    await hass.async_block_till_done(wait_background_tasks=True)
    board = lovelace_board(hass, url_path)
    if board is None:
        return
    try:
        existing = await board.async_load(False)
    except HomeAssistantError:
        existing = None
    if not existing or not existing.get("views"):
        await board.async_save(config)
        _LOGGER.info("Installed Lovelace dashboard /%s (%s)", url_path, title)


async def async_ensure_recipes_view(
    hass: HomeAssistant, url_path: str, display_name: str
) -> None:
    """Append Recipes view when dashboard exists but is missing it (never replace other views)."""
    if url_path in LEGACY_DASHBOARD_URL_PATHS:
        return
    board = lovelace_board(hass, url_path)
    if board is None:
        return
    try:
        existing = await board.async_load(False)
    except HomeAssistantError:
        _LOGGER.debug("Could not load Lovelace config for /%s", url_path)
        return
    if has_recipes_view(existing):
        return
    views = list((existing or {}).get("views", []))
    views.append(_recipes_view(display_name))
    payload = {**(existing or {}), "views": views}
    await board.async_save(payload)
    _LOGGER.info("Added Recipes view to Lovelace dashboard /%s", url_path)


async def async_ensure_dashboard_for_entry(hass: HomeAssistant, entry: ConfigEntry) -> None:
    """Create per-controller sidebar dashboard when missing."""
    if not entry.options.get(CONF_CREATE_DASHBOARD, DEFAULT_CREATE_DASHBOARD):
        return
    device_id = _device_id(entry)
    if not device_id:
        return

    url_path = dashboard_url_path(device_id)
    if url_path in LEGACY_DASHBOARD_URL_PATHS:
        return

    if lovelace_root(hass) is None:
        return

    from homeassistant.components.lovelace.const import CONF_URL_PATH

    if _dashboard_present(hass, url_path, CONF_URL_PATH):
        display = _display_name(hass, entry)
        title = dashboard_sidebar_title(display)
        await async_update_dashboard_title(hass, entry, title)
        await async_ensure_dashboard_assets(hass, entry, display)
        await async_ensure_recipes_view(hass, url_path, display)
        return

    grill = await _wait_for_grill_layout(hass, entry)
    if grill is None:
        _LOGGER.warning(
            "Skipping dashboard for %s: required entities not registered",
            device_id,
        )
        return

    await async_ensure_dashboard_assets(hass, entry, grill.title)
    extras = build_extras_from_registry(hass, entry, grill)
    title = dashboard_sidebar_title(grill.title)
    config = await async_build_dashboard_config(hass, grill, extras=extras)
    await _create_dashboard_storage(hass, url_path, title, config)


async def async_remove_dashboard_for_entry(hass: HomeAssistant, entry: ConfigEntry) -> None:
    """Remove this controller's dashboard when the config entry is deleted."""
    device_id = _device_id(entry)
    if not device_id:
        return
    url_path = dashboard_url_path(device_id)
    if url_path in LEGACY_DASHBOARD_URL_PATHS:
        return

    collection = await async_get_dashboards_collection(hass)
    if collection is None or url_path not in collection.data:
        return

    try:
        await collection.async_delete_item(url_path)
        await async_unregister_storage_dashboard(hass, url_path)
        _LOGGER.info("Removed Lovelace dashboard /%s", url_path)
    except (HomeAssistantError, ValueError) as err:
        _LOGGER.warning("Could not remove dashboard /%s: %s", url_path, err)


async def async_update_dashboard_title(
    hass: HomeAssistant, entry: ConfigEntry, title: str
) -> None:
    """Update sidebar title only (never card layout)."""
    device_id = _device_id(entry)
    if not device_id:
        return
    url_path = dashboard_url_path(device_id)
    if url_path in LEGACY_DASHBOARD_URL_PATHS:
        return

    collection = await async_get_dashboards_collection(hass)
    if collection is None or url_path not in collection.data:
        return

    from homeassistant.components.lovelace.const import CONF_TITLE

    item = collection.data[url_path]
    current = item.get(CONF_TITLE) if isinstance(item, dict) else getattr(item, CONF_TITLE, None)
    if current == title:
        return

    try:
        await collection.async_update_item(url_path, {CONF_TITLE: title})
    except (HomeAssistantError, ValueError) as err:
        _LOGGER.debug("Dashboard title update for /%s skipped: %s", url_path, err)


def async_schedule_dashboard(hass: HomeAssistant, entry: ConfigEntry) -> None:
    """Ensure Lovelace is loaded before creating this entry's dashboard."""

    async def _run() -> None:
        await async_ensure_dashboard_for_entry(hass, entry)

    @callback
    def _when_lovelace_loaded(event) -> None:
        if event.data.get("component") != "lovelace":
            return
        hass.async_create_task(_run())

    if "lovelace" in hass.config.components:
        hass.async_create_task(_run())
        return

    hass.bus.async_listen_once("homeassistant_component_loaded", _when_lovelace_loaded)


# Re-export for tests / registry migration helpers
def entity_registry_key(device_id: str, unique_id: str | None) -> str | None:
    return entity_key_from_unique_id(device_id, unique_id)
