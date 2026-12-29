"""Serve the Chain Smoker Lovelace dashboard strategy."""

from __future__ import annotations

import json
import logging
from pathlib import Path

from homeassistant.components.frontend import add_extra_js_url
from homeassistant.components.http import StaticPathConfig
from homeassistant.core import HomeAssistant

from .const import DOMAIN, STRATEGY_STATIC_URL

_LOGGER = logging.getLogger(__name__)

STRATEGY_JS_NAME = "chain-smoker-strategy.js"
_REGISTERED_KEY = "frontend_strategy_registered"


def _path_is_file(path: str) -> bool:
    """True when path is a file. Run via async_add_executor_job."""
    return Path(path).is_file()


def _read_manifest_version(manifest_path: str) -> str:
    """Integration version from manifest.json, used as a cache-busting query."""
    try:
        data = json.loads(Path(manifest_path).read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError, TypeError):
        return ""
    version = data.get("version")
    return str(version).strip() if version else ""


def strategy_js_path() -> Path:
    """Filesystem path of the dashboard strategy module."""
    return Path(__file__).resolve().parent / "frontend" / STRATEGY_JS_NAME


def strategy_script_url(version: str) -> str:
    """Frontend URL for the strategy module, with a version query when known."""
    url = f"{STRATEGY_STATIC_URL}/{STRATEGY_JS_NAME}"
    if version:
        return f"{url}?v={version}"
    return url


async def async_register_frontend(hass: HomeAssistant) -> None:
    """Serve the strategy JS and load it on every frontend page, once."""
    store = hass.data.setdefault(DOMAIN, {})
    if store.get(_REGISTERED_KEY):
        return

    js_path = strategy_js_path()
    if not await hass.async_add_executor_job(_path_is_file, str(js_path)):
        _LOGGER.warning("Chain Smoker dashboard strategy JS missing: %s", js_path)
        return

    frontend_dir = js_path.parent
    version = await hass.async_add_executor_job(
        _read_manifest_version, str(Path(__file__).resolve().parent / "manifest.json")
    )
    script_url = strategy_script_url(version)

    try:
        if not store.get("frontend_strategy_static_registered"):
            await hass.http.async_register_static_paths(
                [
                    StaticPathConfig(
                        STRATEGY_STATIC_URL,
                        str(frontend_dir),
                        cache_headers=True,
                    )
                ]
            )
            store["frontend_strategy_static_registered"] = True
        add_extra_js_url(hass, script_url)
        store[_REGISTERED_KEY] = True
        store["frontend_strategy_url"] = script_url
        _LOGGER.info("Registered Chain Smoker dashboard strategy at %s", script_url)
    except Exception:
        _LOGGER.exception(
            "Chain Smoker dashboard strategy failed to register; "
            "grill entities will still load"
        )
