"""Sidebar iframe panel + static Flutter web bundle."""

from __future__ import annotations

import logging
from pathlib import Path

from homeassistant.components import frontend
from homeassistant.components.http import StaticPathConfig
from homeassistant.core import HomeAssistant
from .const import (
    DOMAIN,
    PANEL_FRONTEND_PATH,
    PANEL_STATIC_URL,
    PANEL_TUNING_FRONTEND_PATH,
)

_LOGGER = logging.getLogger(__name__)


def _remove_tuning_sidebar_panel(hass: HomeAssistant) -> None:
    """Drop the retired Chain Smoker Tuning sidebar entry if it is still registered."""
    store = hass.data.setdefault(DOMAIN, {})
    had = store.get("tuning_panel_registered")
    try:
        frontend.async_remove_panel(hass, PANEL_TUNING_FRONTEND_PATH)
        if had:
            _LOGGER.info("Removed retired Chain Smoker Tuning sidebar panel")
    except Exception:
        _LOGGER.debug(
            "Chain Smoker Tuning sidebar panel not registered",
            exc_info=True,
        )
    store["tuning_panel_registered"] = False


async def _panel_available(hass: HomeAssistant) -> bool:
    panel_dir = Path(__file__).resolve().parent / "www" / "panel"
    return (panel_dir / "index.html").is_file()


async def async_register_panel(hass: HomeAssistant) -> None:
    """Expose /chain_smoker_panel static files and a sidebar iframe panel."""
    store = hass.data.setdefault(DOMAIN, {})
    _remove_tuning_sidebar_panel(hass)
    if store.get("panel_registered"):
        return
    if not hass.config_entries.async_entries(DOMAIN):
        return
    if not await _panel_available(hass):
        _LOGGER.warning(
            "Chain Smoker panel www/panel/index.html missing; run "
            "apps/cst_1pot/scripts/build-ha-panel-web.sh"
        )
        return

    panel_dir = Path(__file__).resolve().parent / "www" / "panel"
    try:
        if not store.get("panel_static_registered"):
            await hass.http.async_register_static_paths(
                [
                    StaticPathConfig(
                        PANEL_STATIC_URL, str(panel_dir), cache_headers=False
                    )
                ]
            )
            store["panel_static_registered"] = True
        frontend.async_register_built_in_panel(
            hass,
            component_name="iframe",
            sidebar_title="Chain Smoker",
            sidebar_icon="mdi:grill",
            frontend_url_path=PANEL_FRONTEND_PATH,
            config={"url": f"{PANEL_STATIC_URL}/index.html"},
            require_admin=False,
        )
        store["panel_registered"] = True
        _LOGGER.info(
            "Registered Chain Smoker panel at /%s -> %s",
            PANEL_FRONTEND_PATH,
            PANEL_STATIC_URL,
        )
    except Exception:
        _LOGGER.exception(
            "Chain Smoker sidebar panel failed to register; "
            "grill entities will still load"
        )


async def async_unregister_panel(hass: HomeAssistant) -> None:
    store = hass.data.get(DOMAIN, {})
    _remove_tuning_sidebar_panel(hass)
    if not store.get("panel_registered"):
        return
    try:
        frontend.async_remove_panel(hass, PANEL_FRONTEND_PATH)
    except Exception:
        _LOGGER.exception(
            "Chain Smoker sidebar panel failed to unregister; "
            "grill entities will still load"
        )
    store["panel_registered"] = False
    _LOGGER.info("Removed Chain Smoker sidebar panel")