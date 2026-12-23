"""Firmware catalog URLs include the controller device_id for channel lookups."""

from __future__ import annotations

import asyncio
import importlib.util
import json
import sys
import types
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parents[1]
COMPONENT = ROOT / "custom_components" / "chain_smoker"
PKG = "custom_components.chain_smoker"
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))


def _ensure_module(name: str) -> types.ModuleType:
    module = sys.modules.get(name)
    if module is None:
        module = types.ModuleType(name)
        sys.modules[name] = module
    return module


def _install_homeassistant_stubs() -> None:
    if "homeassistant.core" in sys.modules and hasattr(
        sys.modules["homeassistant.core"], "HomeAssistant"
    ):
        return

    ha = _ensure_module("homeassistant")
    core = _ensure_module("homeassistant.core")
    helpers = _ensure_module("homeassistant.helpers")
    aiohttp_client = _ensure_module("homeassistant.helpers.aiohttp_client")
    components = _ensure_module("homeassistant.components")
    websocket_api = _ensure_module("homeassistant.components.websocket_api")
    config_entries = _ensure_module("homeassistant.config_entries")

    class HomeAssistant:  # noqa: D401 - stub
        pass

    def callback(func):
        return func

    def async_get_clientsession(hass):
        raise AssertionError("async_get_clientsession must be patched in tests")

    def websocket_command(_schema):
        def decorator(func):
            return func

        return decorator

    def async_response(func):
        return func

    def require_admin(func):
        return func

    def async_register_command(hass, command):
        registered = getattr(hass, "registered_ws", None)
        if registered is None:
            hass.registered_ws = []
            registered = hass.registered_ws
        registered.append(command)

    class ActiveConnection:
        pass

    class ConfigEntry:
        pass

    core.HomeAssistant = HomeAssistant
    core.callback = callback
    aiohttp_client.async_get_clientsession = async_get_clientsession
    websocket_api.websocket_command = websocket_command
    websocket_api.async_response = async_response
    websocket_api.require_admin = require_admin
    websocket_api.async_register_command = async_register_command
    websocket_api.ActiveConnection = ActiveConnection
    config_entries.ConfigEntry = ConfigEntry
    ha.core = core
    ha.helpers = helpers
    ha.components = components
    ha.config_entries = config_entries
    helpers.aiohttp_client = aiohttp_client
    components.websocket_api = websocket_api


def _install_ws_api_stubs() -> None:
    pkg = "custom_components.chain_smoker"
    _ensure_module("custom_components")
    _ensure_module(pkg)

    coordinator = _ensure_module(f"{pkg}.coordinator")

    class ChainSmokerCoordinator:
        pass

    coordinator.ChainSmokerCoordinator = ChainSmokerCoordinator

    alerts = _ensure_module(f"{pkg}.alerts")

    async def async_list_notify_targets(hass):
        return []

    alerts.async_list_notify_targets = async_list_notify_targets

    alerts_store = _ensure_module(f"{pkg}.alerts_store")

    async def async_get_alerts_store(hass):
        return None

    alerts_store.async_get_alerts_store = async_get_alerts_store

    about = _ensure_module(f"{pkg}.integration_about")

    async def async_integration_about(hass, refresh=False):
        return {}

    about.async_integration_about = async_integration_about

    account = _ensure_module(f"{pkg}.portal_account_store")

    async def async_get_portal_account_store(hass):
        return None

    account.async_get_portal_account_store = async_get_portal_account_store

    status = _ensure_module(f"{pkg}.portal_status")

    def get_portal_status(hass):
        return None

    status.get_portal_status = get_portal_status

    recipes = _ensure_module(f"{pkg}.portal_recipes")

    async def async_get_portal_recipes_manager(hass):
        return None

    recipes.async_get_portal_recipes_manager = async_get_portal_recipes_manager

    store = _ensure_module(f"{pkg}.recipes_store")

    async def async_get_recipes_store(hass):
        return None

    def catalog_payload(*_args, **_kwargs):
        return {}

    store.async_get_recipes_store = async_get_recipes_store
    store.catalog_payload = catalog_payload


def _load_component_module(module_name: str):
    """Load a chain_smoker module without executing the package __init__."""
    full_name = f"{PKG}.{module_name}"
    existing = sys.modules.get(full_name)
    if existing is not None and getattr(existing, "__file__", None):
        return existing
    path = COMPONENT / f"{module_name}.py"
    spec = importlib.util.spec_from_file_location(full_name, path)
    if spec is None or spec.loader is None:
        raise ImportError(f"Could not load {path}")
    module = importlib.util.module_from_spec(spec)
    module.__package__ = PKG
    sys.modules[full_name] = module
    spec.loader.exec_module(module)
    return module


def _install_component_package() -> None:
    _ensure_module("custom_components")
    pkg = sys.modules.get(PKG)
    if pkg is None or not getattr(pkg, "__path__", None):
        pkg = types.ModuleType(PKG)
        pkg.__path__ = [str(COMPONENT)]
        pkg.__package__ = PKG
        sys.modules[PKG] = pkg


_install_homeassistant_stubs()
_install_component_package()
_load_component_module("const")
portal_client = _load_component_module("portal_client")
protocol = _load_component_module("protocol")
firmware_latest_url = portal_client.firmware_latest_url
async_portal_fetch_firmware_latest = portal_client.async_portal_fetch_firmware_latest
PortalFirmwareResult = portal_client.PortalFirmwareResult
parse_status = protocol.parse_status

_install_ws_api_stubs()
ws_api = _load_component_module("ws_api")


PORTAL = "https://1pot.chainsmoker.net/1pot"
HW = "0.0.1b"
DEVICE = "cst1pot-ce9d64"


def _query(url: str) -> dict[str, list[str]]:
    return parse_qs(urlparse(url).query, keep_blank_values=True)


class _FakeResponse:
    def __init__(self, payload: dict, status: int = 200) -> None:
        self.status = status
        self._payload = payload

    async def text(self) -> str:
        return json.dumps(self._payload)

    async def __aenter__(self) -> "_FakeResponse":
        return self

    async def __aexit__(self, *_args) -> bool:
        return False


class _FakeSession:
    def __init__(self, payload: dict | None = None) -> None:
        self.urls: list[str] = []
        self.payload = payload or {
            "channel": "development",
            "core": {"version": "0.0.154"},
            "comms": {"version": "0.0.98"},
        }

    def get(self, url, headers=None, timeout=None):
        self.urls.append(url)
        return _FakeResponse(self.payload)


class FirmwareLatestUrlTests(unittest.TestCase):
    def test_plain_url_has_no_query(self) -> None:
        url = firmware_latest_url(HW, portal_url=PORTAL)
        self.assertEqual(url, f"{PORTAL}/api/firmware/{HW}/latest.json")

    def test_cache_bust_uses_t_flag(self) -> None:
        url = firmware_latest_url(HW, portal_url=PORTAL, cache_bust=True)
        self.assertEqual(_query(url), {"_t": ["1"]})

    def test_device_id_is_encoded(self) -> None:
        url = firmware_latest_url(
            HW, portal_url=PORTAL, device_id="cst1pot-ce9d64"
        )
        self.assertEqual(_query(url), {"device_id": [DEVICE]})
        encoded = firmware_latest_url(
            HW, portal_url=PORTAL, device_id="cst1pot ce9d64"
        )
        self.assertIn("device_id=cst1pot+ce9d64", encoded)

    def test_blank_device_id_is_omitted(self) -> None:
        url = firmware_latest_url(HW, portal_url=PORTAL, device_id="  ")
        self.assertEqual(url, f"{PORTAL}/api/firmware/{HW}/latest.json")

    def test_device_id_and_cache_bust_together(self) -> None:
        url = firmware_latest_url(
            HW, portal_url=PORTAL, cache_bust=True, device_id=DEVICE
        )
        self.assertEqual(_query(url), {"device_id": [DEVICE], "_t": ["1"]})

    def test_device_id_and_millisecond_cache_bust(self) -> None:
        url = firmware_latest_url(
            HW,
            portal_url=PORTAL,
            device_id=DEVICE,
            cache_bust_ms=1700000000123,
        )
        self.assertEqual(
            _query(url), {"device_id": [DEVICE], "_": ["1700000000123"]}
        )


class FirmwareFetchTests(unittest.TestCase):
    def _fetch(self, session: _FakeSession, **kwargs):
        hass = SimpleNamespace()

        async def _run():
            with patch.object(
                portal_client,
                "async_get_clientsession",
                return_value=session,
            ):
                return await async_portal_fetch_firmware_latest(hass, **kwargs)

        return asyncio.run(_run())

    def test_fetch_without_device_id_or_cache_bust(self) -> None:
        session = _FakeSession()
        result = self._fetch(session, hw_revision=HW, portal_url=PORTAL)
        self.assertTrue(result.ok)
        self.assertEqual(len(session.urls), 1)
        self.assertEqual(
            session.urls[0], f"{PORTAL}/api/firmware/{HW}/latest.json"
        )

    def test_fetch_with_device_id(self) -> None:
        session = _FakeSession()
        result = self._fetch(
            session, hw_revision=HW, portal_url=PORTAL, device_id=DEVICE
        )
        self.assertTrue(result.ok)
        self.assertEqual(result.catalog["channel"], "development")
        self.assertEqual(_query(session.urls[0]), {"device_id": [DEVICE]})

    def test_fetch_with_cache_bust(self) -> None:
        session = _FakeSession()
        self._fetch(
            session, hw_revision=HW, portal_url=PORTAL, cache_bust=True
        )
        query = _query(session.urls[0])
        self.assertIn("_", query)
        self.assertTrue(query["_"][0].isdigit())
        self.assertNotIn("device_id", query)

    def test_fetch_with_device_id_and_cache_bust(self) -> None:
        session = _FakeSession()
        self._fetch(
            session,
            hw_revision=HW,
            portal_url=PORTAL,
            cache_bust=True,
            device_id=f"  {DEVICE}  ",
        )
        query = _query(session.urls[0])
        self.assertEqual(query["device_id"], [DEVICE])
        self.assertIn("_", query)
        self.assertTrue(query["_"][0].isdigit())


class _FakeEntries:
    def __init__(self, entries):
        self._entries = {entry.entry_id: entry for entry in entries}

    def async_entries(self, domain):
        return [entry for entry in self._entries.values() if entry.domain == domain]

    def async_get_entry(self, entry_id):
        return self._entries.get(entry_id)


class _FakeConnection:
    def __init__(self) -> None:
        self.result = None
        self.error = None

    def send_result(self, msg_id, payload) -> None:
        self.result = (msg_id, payload)

    def send_error(self, msg_id, code, message) -> None:
        self.error = (msg_id, code, message)


def _entry(entry_id: str, unique_id: str | None, domain: str = "chain_smoker"):
    return SimpleNamespace(
        entry_id=entry_id, unique_id=unique_id, domain=domain, title=entry_id
    )


def _hass(entries, coordinators=None):
    hass = SimpleNamespace()
    hass.config_entries = _FakeEntries(entries)
    hass.data = {"chain_smoker": coordinators or {}}
    hass.registered_ws = []
    return hass


class FirmwareDeviceIdResolutionTests(unittest.TestCase):
    def test_explicit_device_id_wins(self) -> None:
        hass = _hass([_entry("entry-a", "cst1pot-aaaaaa")])
        did = ws_api.resolve_firmware_catalog_device_id(
            hass, {"device_id": f"  {DEVICE}  ", "entry_id": "entry-a"}
        )
        self.assertEqual(did, DEVICE)

    def test_entry_id_uses_live_snapshot_then_unique_id(self) -> None:
        coordinator = SimpleNamespace(
            device_id=None, data={"device_id": DEVICE}
        )
        hass = _hass(
            [_entry("entry-a", "cst1pot-aaaaaa")],
            coordinators={"entry-a": coordinator},
        )
        did = ws_api.resolve_firmware_catalog_device_id(
            hass, {"entry_id": "entry-a"}
        )
        self.assertEqual(did, DEVICE)

        hass_unique = _hass([_entry("entry-a", DEVICE)])
        did_unique = ws_api.resolve_firmware_catalog_device_id(
            hass_unique, {"entry_id": "entry-a"}
        )
        self.assertEqual(did_unique, DEVICE)

    def test_single_configured_grill_is_used_when_panel_omits_ids(self) -> None:
        hass = _hass([_entry("entry-a", DEVICE)])
        did = ws_api.resolve_firmware_catalog_device_id(hass, {})
        self.assertEqual(did, DEVICE)

    def test_multiple_grills_without_ids_do_not_guess(self) -> None:
        hass = _hass(
            [
                _entry("entry-a", "cst1pot-aaaaaa"),
                _entry("entry-b", "cst1pot-bbbbbb"),
            ]
        )
        did = ws_api.resolve_firmware_catalog_device_id(hass, {})
        self.assertIsNone(did)


class WsFirmwareLatestTests(unittest.TestCase):
    def _handler(self, hass):
        ws_api.async_setup(hass)
        for command in hass.registered_ws:
            if getattr(command, "__name__", "") == "ws_firmware_latest":
                return command
        self.fail("ws_firmware_latest was not registered")

    def _call(self, hass, msg):
        handler = self._handler(hass)
        connection = _FakeConnection()
        captured: dict = {}

        async def fake_fetch(hass_arg, **kwargs):
            captured.update(kwargs)
            return PortalFirmwareResult(
                ok=True,
                catalog={"channel": "development", "core": {"version": "0.0.154"}},
                status=200,
            )

        async def _run():
            with patch.object(
                ws_api, "async_portal_fetch_firmware_latest", side_effect=fake_fetch
            ):
                await handler(hass, connection, msg)

        asyncio.run(_run())
        return connection, captured

    def test_ws_passes_explicit_device_id_and_cache_bust(self) -> None:
        hass = _hass([_entry("entry-a", "cst1pot-aaaaaa")])
        connection, captured = self._call(
            hass,
            {
                "id": 7,
                "hw_revision": HW,
                "cache_bust": True,
                "device_id": DEVICE,
            },
        )
        self.assertIsNone(connection.error)
        self.assertEqual(connection.result[0], 7)
        self.assertEqual(captured["hw_revision"], HW)
        self.assertTrue(captured["cache_bust"])
        self.assertEqual(captured["device_id"], DEVICE)

    def test_ws_without_device_id_uses_single_grill(self) -> None:
        hass = _hass([_entry("entry-a", DEVICE)])
        _connection, captured = self._call(
            hass, {"id": 8, "hw_revision": HW, "cache_bust": False}
        )
        self.assertFalse(captured["cache_bust"])
        self.assertEqual(captured["device_id"], DEVICE)

    def test_ws_without_device_id_or_unique_grill_omits_device_id(self) -> None:
        hass = _hass(
            [
                _entry("entry-a", "cst1pot-aaaaaa"),
                _entry("entry-b", "cst1pot-bbbbbb"),
            ]
        )
        _connection, captured = self._call(
            hass, {"id": 9, "hw_revision": HW}
        )
        self.assertIsNone(captured["device_id"])
        self.assertFalse(captured["cache_bust"])


class LiveFirmwareFieldsTests(unittest.TestCase):
    def test_parse_status_keeps_installed_and_catalog_versions(self) -> None:
        parsed = parse_status(
            {
                "kind": "live",
                "fw": "0.0.154-s3",
                "comms_fw": "0.0.98-c5",
                "fw_cat_core": "0.0.154-s3",
                "fw_cat_comms": "0.0.98-c5",
                "fw_cat_ok": True,
                "device_id": DEVICE,
            }
        )
        self.assertEqual(parsed["fw"], "0.0.154-s3")
        self.assertEqual(parsed["comms_fw"], "0.0.98-c5")
        self.assertEqual(parsed["fw_cat_core"], "0.0.154-s3")
        self.assertEqual(parsed["fw_cat_comms"], "0.0.98-c5")
        self.assertTrue(parsed["fw_cat_ok"])
        self.assertEqual(parsed["device_id"], DEVICE)

    def test_subscribe_live_forwards_coordinator_payload(self) -> None:
        source = (ROOT / "custom_components" / "chain_smoker" / "ws_api.py").read_text(
            encoding="utf-8"
        )
        self.assertIn(
            "payload = coordinator.data if isinstance(coordinator.data, dict) else {}",
            source,
        )
        self.assertNotIn("fw_cat_", source)


if __name__ == "__main__":
    unittest.main()
