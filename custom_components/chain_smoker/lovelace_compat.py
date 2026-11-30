"""Resolve Lovelace storage APIs across HA versions (incl. 2026.11 LovelaceData)."""

from __future__ import annotations

import logging
from typing import Any

from homeassistant.core import HomeAssistant

from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

_STORE_KEY = "_lovelace_dashboards_collection"


def lovelace_root(hass: HomeAssistant) -> Any | None:
    """Return hass.data lovelace object (dict or LovelaceData)."""
    try:
        from homeassistant.components.lovelace.const import LOVELACE_DATA

        return hass.data.get(LOVELACE_DATA) or hass.data.get("lovelace")
    except ImportError:
        return hass.data.get("lovelace")


def lovelace_dashboards(hass: HomeAssistant) -> dict[str, Any]:
    """url_path -> LovelaceConfig (storage or yaml)."""
    raw = lovelace_root(hass)
    if raw is None:
        return {}
    if isinstance(raw, dict):
        return raw.get("dashboards", {}) or {}
    return getattr(raw, "dashboards", None) or {}


def lovelace_board(hass: HomeAssistant, url_path: str) -> Any | None:
    return lovelace_dashboards(hass).get(url_path)


async def async_get_dashboards_collection(hass: HomeAssistant) -> Any | None:
    """DashboardsCollection (websocket lovelace/dashboards/* uses this store)."""
    raw = lovelace_root(hass)
    if raw is None:
        return None

    if isinstance(raw, dict):
        collection = raw.get("dashboards_collection")
        if collection is not None:
            return collection

    store = hass.data.setdefault(DOMAIN, {})
    cached = store.get(_STORE_KEY)
    if cached is not None:
        return cached

    from homeassistant.components.lovelace import dashboard as lovelace_dashboard

    collection = lovelace_dashboard.DashboardsCollection(hass)
    await collection.async_load()
    store[_STORE_KEY] = collection
    return collection


def _ensure_storage_board_registered(hass: HomeAssistant, item: dict[str, Any]) -> None:
    """Mirror HA storage_dashboard_changed(CHANGE_ADDED) when collection is external."""
    from homeassistant.components import frontend
    from homeassistant.components.lovelace import dashboard as lovelace_dashboard
    from homeassistant.components.lovelace.const import (
        CONF_REQUIRE_ADMIN,
        CONF_SHOW_IN_SIDEBAR,
        CONF_TITLE,
        CONF_URL_PATH,
        DEFAULT_ICON,
        DOMAIN as LOVELACE_DOMAIN,
        MODE_STORAGE,
    )

    raw = lovelace_root(hass)
    if raw is None:
        return

    url_path = item[CONF_URL_PATH]
    if isinstance(raw, dict):
        dashboards = raw.setdefault("dashboards", {})
    else:
        dashboards = raw.dashboards

    if url_path in dashboards:
        return

    dashboards[url_path] = lovelace_dashboard.LovelaceStorage(hass, item)
    frontend.async_register_built_in_panel(
        hass,
        LOVELACE_DOMAIN,
        frontend_url_path=url_path,
        require_admin=item[CONF_REQUIRE_ADMIN],
        show_in_sidebar=item[CONF_SHOW_IN_SIDEBAR],
        sidebar_title=item[CONF_TITLE],
        sidebar_icon=item.get("icon", DEFAULT_ICON),
        config={"mode": MODE_STORAGE},
        update=False,
    )


async def async_unregister_storage_dashboard(hass: HomeAssistant, url_path: str) -> None:
    """Remove panel + storage board; complements collection.async_delete_item."""
    from homeassistant.components import frontend
    from homeassistant.components.lovelace.const import LOVELACE_DATA

    raw = lovelace_root(hass)
    if raw is None:
        return

    dashboards = (
        raw.dashboards
        if hasattr(raw, "dashboards")
        else raw.get("dashboards", {})
    )
    board = dashboards.pop(url_path, None)
    if board is not None:
        await board.async_delete()
    frontend.async_remove_panel(hass, url_path)

    # Keep default lovelace panel on overview delete (HA 2026.11 behavior).
    try:
        from homeassistant.components.lovelace.const import LOVELACE_DATA

        lovelace_key_ok = LOVELACE_DATA in hass.data
    except ImportError:
        lovelace_key_ok = "lovelace" in hass.data
    if url_path == "lovelace" and lovelace_key_ok:
        if not frontend.async_panel_exists(hass, "lovelace"):
            frontend.async_register_built_in_panel(hass, "lovelace")
