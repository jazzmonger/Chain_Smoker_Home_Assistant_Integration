"""Sidebar iframe panel + static Flutter web bundle."""

from __future__ import annotations

import logging
import mimetypes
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


def _path_is_file(path: str) -> bool:
    """True when path is a file. Run via async_add_executor_job."""
    return Path(path).is_file()


def _read_panel_build_id(panel_dir: Path) -> str:
    """Build id written by build-ha-panel-web.sh (cache-busts the iframe URL)."""
    try:
        return (panel_dir / "build_id.txt").read_text(encoding="utf-8").strip()
    except OSError:
        return ""


def _sidebar_panel_registered(hass: HomeAssistant, url_path: str) -> bool:
    """True when the frontend currently has a panel at url_path."""
    exists = getattr(frontend, "async_panel_exists", None)
    if callable(exists):
        return bool(exists(hass, url_path))
    panels = hass.data.get(getattr(frontend, "DATA_PANELS", "frontend_panels"))
    return isinstance(panels, dict) and url_path in panels


def _remove_sidebar_panel(hass: HomeAssistant, url_path: str) -> None:
    """Remove a sidebar panel if it is present. Missing panels are ignored."""
    frontend.async_remove_panel(hass, url_path, warn_if_unknown=False)


def _remove_tuning_sidebar_panel(hass: HomeAssistant) -> None:
    """Drop the retired Chain Smoker Tuning sidebar entry if it is still registered."""
    store = hass.data.setdefault(DOMAIN, {})
    had = store.get("tuning_panel_registered")
    if not _sidebar_panel_registered(hass, PANEL_TUNING_FRONTEND_PATH):
        store["tuning_panel_registered"] = False
        return
    try:
        _remove_sidebar_panel(hass, PANEL_TUNING_FRONTEND_PATH)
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
    return await hass.async_add_executor_job(_path_is_file, str(panel_dir / "index.html"))


async def async_register_panel(hass: HomeAssistant) -> None:
    """Expose /chain_smoker_panel static files and a sidebar iframe panel."""
    store = hass.data.setdefault(DOMAIN, {})
    _remove_tuning_sidebar_panel(hass)
    # Guard on the live frontend panel, not a stale hass.data flag. After the
    # last entry is removed the flag can be wrong, and re-adding must register.
    if _sidebar_panel_registered(hass, PANEL_FRONTEND_PATH):
        store["panel_registered"] = True
        return
    store["panel_registered"] = False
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
            # Local CanvasKit needs application/wasm. Some hosts omit the mapping.
            mimetypes.add_type("application/wasm", ".wasm")
            await hass.http.async_register_static_paths(
                [
                    StaticPathConfig(
                        PANEL_STATIC_URL, str(panel_dir), cache_headers=False
                    )
                ]
            )
            store["panel_static_registered"] = True
        build_id = await hass.async_add_executor_job(_read_panel_build_id, panel_dir)
        frame_name = "ha_panel_frame.html"
        frame_ready = await hass.async_add_executor_job(
            _path_is_file, str(panel_dir / frame_name)
        )
        if not frame_ready:
            frame_name = "index.html"
        panel_url = f"{PANEL_STATIC_URL}/{frame_name}"
        if build_id:
            panel_url = f"{panel_url}?v={build_id}"
        frontend.async_register_built_in_panel(
            hass,
            component_name="iframe",
            sidebar_title="Chain Smoker",
            sidebar_icon="mdi:grill",
            frontend_url_path=PANEL_FRONTEND_PATH,
            config={"url": panel_url},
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
    """Remove the Chain Smoker sidebar panel and clear the registered flag."""
    store = hass.data.setdefault(DOMAIN, {})
    _remove_tuning_sidebar_panel(hass)
    try:
        _remove_sidebar_panel(hass, PANEL_FRONTEND_PATH)
    except Exception:
        _LOGGER.exception(
            "Chain Smoker sidebar panel failed to unregister; "
            "grill entities will still load"
        )
    store["panel_registered"] = False
    _LOGGER.info("Removed Chain Smoker sidebar panel")