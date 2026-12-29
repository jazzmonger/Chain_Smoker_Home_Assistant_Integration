"""Sidebar panel unregister on last entry unload/remove, and re-register."""

from __future__ import annotations

import asyncio
import importlib.util
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock

ROOT = Path(__file__).resolve().parents[1]
COMPONENT = ROOT / "custom_components" / "chain_smoker"
PANEL_PATH = "chain-smoker"


class _ConfigEntry:
    def __init__(self, entry_id: str) -> None:
        self.entry_id = entry_id
        self.domain = "chain_smoker"
        self.data = {"host": "192.168.1.150"}


class _ConfigEntries:
    def __init__(self) -> None:
        self.entries: list[_ConfigEntry] = []

    def async_entries(self, domain: str):
        return [entry for entry in self.entries if entry.domain == domain]

    async def async_unload_platforms(self, entry, platforms):
        return True


def _ensure_ha_stubs() -> None:
    ha = sys.modules.get("homeassistant")
    if ha is None:
        ha = types.ModuleType("homeassistant")
        sys.modules["homeassistant"] = ha

    components = sys.modules.get("homeassistant.components")
    if components is None:
        components = types.ModuleType("homeassistant.components")
        sys.modules["homeassistant.components"] = components
        ha.components = components

    frontend = sys.modules.get("homeassistant.components.frontend")
    if frontend is None:
        frontend = types.ModuleType("homeassistant.components.frontend")
        sys.modules["homeassistant.components.frontend"] = frontend
    frontend.DATA_PANELS = "frontend_panels"

    def async_panel_exists(hass, url_path):
        panels = hass.data.get(frontend.DATA_PANELS, {})
        return isinstance(panels, dict) and url_path in panels

    def async_register_built_in_panel(hass, **kwargs):
        hass.data.setdefault(frontend.DATA_PANELS, {})[kwargs["frontend_url_path"]] = (
            kwargs
        )

    def async_remove_panel(hass, url_path, warn_if_unknown=True):
        panels = hass.data.setdefault(frontend.DATA_PANELS, {})
        panels.pop(url_path, None)

    frontend.async_panel_exists = async_panel_exists
    frontend.async_register_built_in_panel = async_register_built_in_panel
    frontend.async_remove_panel = async_remove_panel
    if not hasattr(frontend, "add_extra_js_url"):
        frontend.add_extra_js_url = MagicMock()
    components.frontend = frontend

    http = sys.modules.get("homeassistant.components.http")
    if http is None:
        http = types.ModuleType("homeassistant.components.http")
        sys.modules["homeassistant.components.http"] = http

    if not hasattr(http, "StaticPathConfig"):

        class StaticPathConfig:
            def __init__(self, url_path, path, cache_headers=True):
                self.url_path = url_path
                self.path = path
                self.cache_headers = cache_headers

        http.StaticPathConfig = StaticPathConfig
    components.http = http

    core = sys.modules.get("homeassistant.core")
    if core is None:
        core = types.ModuleType("homeassistant.core")
        sys.modules["homeassistant.core"] = core
    core.HomeAssistant = object

    config_entries = sys.modules.get("homeassistant.config_entries")
    if config_entries is None:
        config_entries = types.ModuleType("homeassistant.config_entries")
        sys.modules["homeassistant.config_entries"] = config_entries
    config_entries.ConfigEntry = _ConfigEntry
    ha.config_entries = config_entries

    const = sys.modules.get("homeassistant.const")
    if const is None:
        const = types.ModuleType("homeassistant.const")
        sys.modules["homeassistant.const"] = const
    const.CONF_HOST = "host"

    class Platform:
        SENSOR = "sensor"
        BINARY_SENSOR = "binary_sensor"
        NUMBER = "number"
        SELECT = "select"
        SWITCH = "switch"

    const.Platform = Platform

    helpers = sys.modules.get("homeassistant.helpers")
    if helpers is None:
        helpers = types.ModuleType("homeassistant.helpers")
        sys.modules["homeassistant.helpers"] = helpers
        ha.helpers = helpers
    cv = sys.modules.get("homeassistant.helpers.config_validation")
    if cv is None:
        cv = types.ModuleType("homeassistant.helpers.config_validation")
        sys.modules["homeassistant.helpers.config_validation"] = cv
    cv.config_entry_only_config_schema = lambda domain: domain
    helpers.config_validation = cv


def _load(name: str, path: Path, *, package_path: str | None = None):
    search = [package_path] if package_path else None
    spec = importlib.util.spec_from_file_location(
        name, path, submodule_search_locations=search
    )
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def _load_panel_and_init():
    _ensure_ha_stubs()
    package = sys.modules.get("chain_smoker")
    if package is None:
        package = types.ModuleType("chain_smoker")
        sys.modules["chain_smoker"] = package
    package.__path__ = [str(COMPONENT)]

    if "chain_smoker.const" not in sys.modules:
        _load("chain_smoker.const", COMPONENT / "const.py")

    panel = _load("chain_smoker.panel", COMPONENT / "panel.py")

    for stub_name, attrs in (
        (
            "chain_smoker.coordinator",
            {"ChainSmokerCoordinator": object},
        ),
        (
            "chain_smoker.mqtt_client",
            {"ChainSmokerMqttClient": object},
        ),
        (
            "chain_smoker.frontend",
            {"async_register_frontend": AsyncMock()},
        ),
        (
            "chain_smoker.ws_api",
            {"async_setup": MagicMock()},
        ),
        (
            "chain_smoker.registry",
            {
                "async_cleanup_leftover_devices": MagicMock(),
                "async_migrate_entity_ids": MagicMock(),
                "async_remove_config_entry_device": MagicMock(),
            },
        ),
    ):
        stub = types.ModuleType(stub_name)
        for key, value in attrs.items():
            setattr(stub, key, value)
        sys.modules[stub_name] = stub

    init = _load(
        "chain_smoker", COMPONENT / "__init__.py", package_path=str(COMPONENT)
    )
    return panel, init


PANEL_MOD, INIT_MOD = _load_panel_and_init()


def _make_hass(entries: list[_ConfigEntry] | None = None):
    hass = MagicMock()
    hass.data = {}
    hass.config_entries = _ConfigEntries()
    if entries:
        hass.config_entries.entries.extend(entries)
    hass.http.async_register_static_paths = AsyncMock()

    async def _executor(func, *args):
        return func(*args)

    hass.async_add_executor_job = _executor
    return hass


def _run(coro):
    return asyncio.run(coro)


class PanelLifecycleTests(unittest.TestCase):
    def setUp(self) -> None:
        self._available = PANEL_MOD._panel_available
        PANEL_MOD._panel_available = AsyncMock(return_value=True)

    def tearDown(self) -> None:
        PANEL_MOD._panel_available = self._available

    def test_unload_last_entry_removes_panel(self) -> None:
        entry = _ConfigEntry("entry-1")
        hass = _make_hass([entry])
        _run(PANEL_MOD.async_register_panel(hass))
        self.assertTrue(PANEL_MOD._sidebar_panel_registered(hass, PANEL_PATH))
        self.assertTrue(hass.data["chain_smoker"]["panel_registered"])

        _run(INIT_MOD.async_unload_entry(hass, entry))

        self.assertFalse(PANEL_MOD._sidebar_panel_registered(hass, PANEL_PATH))
        self.assertFalse(hass.data["chain_smoker"]["panel_registered"])

    def test_unload_with_another_entry_keeps_panel(self) -> None:
        first = _ConfigEntry("entry-1")
        second = _ConfigEntry("entry-2")
        hass = _make_hass([first, second])
        _run(PANEL_MOD.async_register_panel(hass))

        _run(INIT_MOD.async_unload_entry(hass, first))

        self.assertTrue(PANEL_MOD._sidebar_panel_registered(hass, PANEL_PATH))
        self.assertTrue(hass.data["chain_smoker"]["panel_registered"])

    def test_remove_last_entry_removes_panel(self) -> None:
        entry = _ConfigEntry("entry-1")
        hass = _make_hass([entry])
        _run(PANEL_MOD.async_register_panel(hass))
        hass.config_entries.entries.clear()

        _run(INIT_MOD.async_remove_entry(hass, entry))

        self.assertFalse(PANEL_MOD._sidebar_panel_registered(hass, PANEL_PATH))
        self.assertFalse(hass.data["chain_smoker"]["panel_registered"])

    def test_re_setup_registers_panel_again(self) -> None:
        entry = _ConfigEntry("entry-1")
        hass = _make_hass([entry])
        _run(PANEL_MOD.async_register_panel(hass))
        _run(INIT_MOD.async_unload_entry(hass, entry))
        self.assertFalse(PANEL_MOD._sidebar_panel_registered(hass, PANEL_PATH))

        hass.config_entries.entries[:] = [entry]
        # A stale flag must not block registration after the panel is gone.
        hass.data["chain_smoker"]["panel_registered"] = True
        _run(PANEL_MOD.async_register_panel(hass))

        self.assertTrue(PANEL_MOD._sidebar_panel_registered(hass, PANEL_PATH))
        self.assertTrue(hass.data["chain_smoker"]["panel_registered"])
        self.assertEqual(hass.http.async_register_static_paths.await_count, 1)

    def test_stale_flag_without_panel_does_not_skip_unregister(self) -> None:
        hass = _make_hass()
        hass.data["chain_smoker"] = {"panel_registered": True}
        hass.data["frontend_panels"] = {PANEL_PATH: {"title": "Chain Smoker"}}

        _run(PANEL_MOD.async_unregister_panel(hass))

        self.assertFalse(PANEL_MOD._sidebar_panel_registered(hass, PANEL_PATH))
        self.assertFalse(hass.data["chain_smoker"]["panel_registered"])


if __name__ == "__main__":
    unittest.main()
