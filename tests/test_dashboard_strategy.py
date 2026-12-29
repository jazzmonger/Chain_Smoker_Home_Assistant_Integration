"""Dashboard strategy static path, extra JS URL, and generate() coverage."""

from __future__ import annotations

import asyncio
import importlib.util
import json
import subprocess
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock

ROOT = Path(__file__).resolve().parents[1]
COMPONENT = ROOT / "custom_components" / "chain_smoker"
STRATEGY_JS = COMPONENT / "frontend" / "chain-smoker-strategy.js"
JS_TEST = Path(__file__).resolve().parent / "test_chain_smoker_strategy.js"


def _install_ha_stubs() -> None:
    """Load frontend.py without a Home Assistant install."""
    if "homeassistant.components.frontend" in sys.modules:
        return

    ha = types.ModuleType("homeassistant")
    components = types.ModuleType("homeassistant.components")
    frontend = types.ModuleType("homeassistant.components.frontend")
    http = types.ModuleType("homeassistant.components.http")
    core = types.ModuleType("homeassistant.core")

    class StaticPathConfig:
        def __init__(self, url_path, path, cache_headers=True):
            self.url_path = url_path
            self.path = path
            self.cache_headers = cache_headers

    frontend.add_extra_js_url = MagicMock()
    http.StaticPathConfig = StaticPathConfig
    core.HomeAssistant = object

    sys.modules["homeassistant"] = ha
    sys.modules["homeassistant.components"] = components
    sys.modules["homeassistant.components.frontend"] = frontend
    sys.modules["homeassistant.components.http"] = http
    sys.modules["homeassistant.core"] = core


def _load_frontend():
    _install_ha_stubs()
    const_spec = importlib.util.spec_from_file_location(
        "chain_smoker.const", COMPONENT / "const.py"
    )
    assert const_spec is not None and const_spec.loader is not None
    const_mod = importlib.util.module_from_spec(const_spec)
    sys.modules["chain_smoker.const"] = const_mod
    const_spec.loader.exec_module(const_mod)

    package = types.ModuleType("chain_smoker")
    package.__path__ = [str(COMPONENT)]
    sys.modules["chain_smoker"] = package

    spec = importlib.util.spec_from_file_location(
        "chain_smoker.frontend", COMPONENT / "frontend.py"
    )
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules["chain_smoker.frontend"] = module
    spec.loader.exec_module(module)
    return module


class DashboardStrategyPythonTests(unittest.TestCase):
    def test_strategy_js_exists_and_registers(self) -> None:
        self.assertTrue(STRATEGY_JS.is_file())
        source = STRATEGY_JS.read_text(encoding="utf-8")
        self.assertIn("ll-strategy-dashboard-chain-smoker", source)
        self.assertIn("window.customStrategies", source)
        self.assertIn('strategyType: "dashboard"', source)
        self.assertIn('name: "Chain Smoker"', source)
        self.assertIn("Opens the Chain Smoker app full screen", source)
        self.assertIn("documentationURL", source)
        self.assertIn("customElements.define", source)
        self.assertIn("chain-smoker-app", source)
        self.assertIn("/chain_smoker_panel", source)
        self.assertIn("ha_panel_frame.html", source)
        self.assertNotIn("gauge-card-pro", source)
        self.assertNotIn("button-card", source)
        self.assertNotIn("cdn.", source.lower())
        self.assertNotIn("https://unpkg.com", source)
        self.assertNotIn("https://cdn.jsdelivr.net", source)

    def test_setup_registers_frontend_once(self) -> None:
        init_py = (COMPONENT / "__init__.py").read_text(encoding="utf-8")
        self.assertIn("async_register_frontend", init_py)
        self.assertIn("await async_register_frontend(hass)", init_py)
        frontend_py = (COMPONENT / "frontend.py").read_text(encoding="utf-8")
        self.assertIn("async_register_static_paths", frontend_py)
        self.assertIn("StaticPathConfig", frontend_py)
        self.assertIn("add_extra_js_url", frontend_py)
        self.assertIn("cache_headers=True", frontend_py)
        self.assertIn("frontend_strategy_registered", frontend_py)
        manifest = json.loads((COMPONENT / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["version"], "2.5.39")
        self.assertIn("frontend", manifest["after_dependencies"])
        self.assertIn("http", manifest["after_dependencies"])

    def test_static_path_and_extra_js_registered_once(self) -> None:
        frontend = _load_frontend()
        hass = MagicMock()
        hass.data = {}
        hass.http.async_register_static_paths = AsyncMock()

        async def _executor(func, *args):
            return func(*args)

        hass.async_add_executor_job = _executor

        asyncio.run(frontend.async_register_frontend(hass))
        asyncio.run(frontend.async_register_frontend(hass))

        self.assertEqual(hass.http.async_register_static_paths.await_count, 1)
        call = hass.http.async_register_static_paths.await_args
        configs = call.args[0]
        self.assertEqual(len(configs), 1)
        self.assertEqual(configs[0].url_path, "/chain_smoker_frontend")
        self.assertTrue(str(configs[0].path).endswith("frontend"))
        self.assertTrue(configs[0].cache_headers)

        add_js = sys.modules["homeassistant.components.frontend"].add_extra_js_url
        self.assertEqual(add_js.call_count, 1)
        url = add_js.call_args.args[1]
        self.assertTrue(url.startswith("/chain_smoker_frontend/chain-smoker-strategy.js?v="))
        self.assertIn("2.5.39", url)
        self.assertTrue(hass.data["chain_smoker"]["frontend_strategy_registered"])

    def test_js_generate_with_mock_hass(self) -> None:
        self.assertTrue(JS_TEST.is_file())
        result = subprocess.run(
            ["node", str(JS_TEST)],
            check=False,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ok", result.stdout)


if __name__ == "__main__":
    unittest.main()
