"""chain_smoker/remove_grill: admin-only Chain Smoker config-entry removal."""

from __future__ import annotations

import ast
import unittest
from pathlib import Path
from unittest.mock import AsyncMock

ROOT = Path(__file__).resolve().parents[1]
WS_API = ROOT / "custom_components" / "chain_smoker" / "ws_api.py"

try:
    import paho.mqtt.client  # noqa: F401
    from homeassistant.components import websocket_api
    from homeassistant.config_entries import ConfigEntries
    from homeassistant.core import HomeAssistant
    from homeassistant.exceptions import Unauthorized
except ImportError:  # pragma: no cover - CI source guards run without HA
    websocket_api = None


def _decorator_names(node: ast.FunctionDef | ast.AsyncFunctionDef) -> list[str]:
    names: list[str] = []
    for decorator in node.decorator_list:
        target = decorator.func if isinstance(decorator, ast.Call) else decorator
        if isinstance(target, ast.Attribute):
            names.append(target.attr)
    return names


class _User:
    def __init__(self, is_admin: bool) -> None:
        self.is_admin = is_admin


class _Conn:
    def __init__(self, *, is_admin: bool = True) -> None:
        self.results: list[tuple[int, object]] = []
        self.errors: list[tuple[int, str, str]] = []
        self.user = _User(is_admin)

    def send_result(self, msg_id, result=None) -> None:
        self.results.append((msg_id, result))

    def send_error(self, msg_id, code, message) -> None:
        self.errors.append((msg_id, code, message))

    def async_handle_exception(self, msg, err) -> None:
        self.errors.append((msg["id"], "unknown_error", str(err)))


class RemoveGrillSourceTests(unittest.TestCase):
    def test_remove_grill_is_admin_only_and_domain_checked(self) -> None:
        source = WS_API.read_text(encoding="utf-8")
        tree = ast.parse(source)
        found = None
        for child in ast.walk(tree):
            if isinstance(child, ast.AsyncFunctionDef) and child.name == "ws_remove_grill":
                found = child
                break
        self.assertIsNotNone(found)
        assert found is not None
        names = _decorator_names(found)
        self.assertIn("require_admin", names)
        self.assertIn("websocket_command", names)
        self.assertIn("async_response", names)
        body = ast.get_source_segment(source, found)
        self.assertIsNotNone(body)
        assert body is not None
        self.assertIn("async_remove", body)
        self.assertIn("entry.domain != DOMAIN", body)
        self.assertIn("Unknown grill entry", body)
        self.assertIn("chain_smoker/remove_grill", source)
        self.assertIn('"can_remove"', source)
        self.assertIn("async_register_command(hass, ws_remove_grill)", source)


@unittest.skipUnless(websocket_api is not None, "homeassistant is not installed")
class RemoveGrillHandlerTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        from custom_components.chain_smoker.const import DOMAIN
        from custom_components.chain_smoker.ws_api import async_setup

        self.domain = DOMAIN
        self.hass = HomeAssistant("/tmp/ha-chain-smoker-remove-grill")
        await self.hass.async_start()
        self.hass.config_entries = ConfigEntries(self.hass, {})
        async_setup(self.hass)

    async def asyncTearDown(self) -> None:
        await self.hass.async_stop()

    def _handler(self, command: str):
        handler, _schema = self.hass.data[websocket_api.DOMAIN][command]
        return handler

    def _entry(self, *, domain: str, entry_id: str, unique_id: str, title: str = "Bench"):
        from homeassistant.config_entries import ConfigEntry

        entry = ConfigEntry(
            version=1,
            minor_version=1,
            domain=domain,
            title=title,
            data={},
            source="user",
            unique_id=unique_id,
            entry_id=entry_id,
            discovery_keys={},
            options={},
        )
        self.hass.config_entries._entries[entry.entry_id] = entry
        return entry

    async def test_unknown_entry_is_not_found(self) -> None:
        conn = _Conn()
        self._handler("chain_smoker/remove_grill")(
            self.hass, conn, {"id": 1, "entry_id": "missing"}
        )
        await self.hass.async_block_till_done()
        self.assertEqual(conn.errors, [(1, "not_found", "Unknown grill entry")])
        self.assertEqual(conn.results, [])

    async def test_wrong_domain_is_not_found(self) -> None:
        self._entry(domain="other_domain", entry_id="other-1", unique_id="other")
        conn = _Conn()
        remove = AsyncMock()
        self.hass.config_entries.async_remove = remove
        self._handler("chain_smoker/remove_grill")(
            self.hass, conn, {"id": 2, "entry_id": "other-1"}
        )
        await self.hass.async_block_till_done()
        self.assertEqual(conn.errors, [(2, "not_found", "Unknown grill entry")])
        remove.assert_not_called()

    async def test_admin_remove_calls_async_remove(self) -> None:
        self._entry(
            domain=self.domain, entry_id="grill-1", unique_id="cst1pot-aaaa01"
        )
        conn = _Conn(is_admin=True)
        remove = AsyncMock(return_value={"require_restart": False})
        self.hass.config_entries.async_remove = remove
        self._handler("chain_smoker/remove_grill")(
            self.hass, conn, {"id": 3, "entry_id": "grill-1"}
        )
        await self.hass.async_block_till_done()
        remove.assert_awaited_once_with("grill-1")
        self.assertEqual(conn.results, [(3, {"removed": "grill-1"})])
        self.assertEqual(conn.errors, [])

    async def test_non_admin_is_rejected(self) -> None:
        self._entry(
            domain=self.domain, entry_id="grill-2", unique_id="cst1pot-bbbb02"
        )
        conn = _Conn(is_admin=False)
        remove = AsyncMock()
        self.hass.config_entries.async_remove = remove
        with self.assertRaises(Unauthorized):
            self._handler("chain_smoker/remove_grill")(
                self.hass, conn, {"id": 4, "entry_id": "grill-2"}
            )
        await self.hass.async_block_till_done()
        remove.assert_not_called()
        self.assertEqual(conn.results, [])

    async def test_list_grills_reports_can_remove_for_admin(self) -> None:
        self._entry(
            domain=self.domain,
            entry_id="grill-3",
            unique_id="cst1pot-cccc03",
            title="Bench",
        )
        admin = _Conn(is_admin=True)
        self._handler("chain_smoker/list_grills")(self.hass, admin, {"id": 5})
        await self.hass.async_block_till_done()
        self.assertEqual(len(admin.results), 1)
        payload = admin.results[0][1]
        self.assertIsInstance(payload, dict)
        assert isinstance(payload, dict)
        self.assertTrue(payload["can_remove"])
        self.assertEqual(payload["grills"][0]["entry_id"], "grill-3")

        user = _Conn(is_admin=False)
        self._handler("chain_smoker/list_grills")(self.hass, user, {"id": 6})
        await self.hass.async_block_till_done()
        payload = user.results[0][1]
        self.assertIsInstance(payload, dict)
        assert isinstance(payload, dict)
        self.assertFalse(payload["can_remove"])


if __name__ == "__main__":
    unittest.main()
