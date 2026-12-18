"""Behavior of the opt-in dashboard install against Home Assistant's websocket API."""

from __future__ import annotations

import asyncio
import unittest
from types import SimpleNamespace

try:
    from homeassistant.components import websocket_api
    from homeassistant.config_entries import ConfigEntryState
    from homeassistant.core import HomeAssistant
except ImportError:  # pragma: no cover - CI runs the source guards without HA
    websocket_api = None


@unittest.skipUnless(websocket_api is not None, "homeassistant is not installed")
class DashboardInstallTests(unittest.TestCase):
    def test_create_once_and_never_overwrite(self) -> None:
        asyncio.run(self._scenario())

    async def _scenario(self) -> None:
        import custom_components.chain_smoker.dashboard as dash

        hass = HomeAssistant("/tmp/ha-chain-smoker-dashboard")
        await hass.async_start()
        boards: dict[str, dict | None] = {}
        calls: list[object] = []
        try:
            def list_handler(hass, connection, msg):
                calls.append("list")
                connection.send_result(
                    msg["id"],
                    [{"url_path": url, "title": "t"} for url in boards],
                )

            def create_handler(hass, connection, msg):
                url = msg["url_path"]
                calls.append(("create", url))
                if url in boards:
                    connection.send_error(msg["id"], "invalid_format", "already exists")
                    return
                boards[url] = None
                connection.send_result(
                    msg["id"], {"id": url, "url_path": url, "title": msg["title"]}
                )

            def save_handler(hass, connection, msg):
                url = msg["url_path"]
                calls.append(("save", url))
                boards[url] = msg["config"]
                connection.send_result(msg["id"])

            def delete_handler(hass, connection, msg):
                calls.append(("delete", msg.get("dashboard_id")))
                boards.pop(msg.get("dashboard_id"), None)
                connection.send_result(msg["id"])

            hass.data[websocket_api.DOMAIN] = {
                "lovelace/dashboards/list": (list_handler, False),
                "lovelace/dashboards/create": (create_handler, False),
                "lovelace/dashboards/delete": (delete_handler, False),
                "lovelace/config/save": (save_handler, False),
            }
            grill = dash.GrillEntities(
                title="Yard",
                chamber="sensor.chain_smoker_bbbbbb_chamber_temperature",
                setpoint="number.chain_smoker_bbbbbb_smoker_set_temperature",
                cook_mode="select.chain_smoker_bbbbbb_cook_mode",
                p_select="select.chain_smoker_bbbbbb_p_select",
                fan="switch.chain_smoker_bbbbbb_fan",
                auger="switch.chain_smoker_bbbbbb_auger",
                hotrod="switch.chain_smoker_bbbbbb_hotrod",
            )
            original_resolve = dash.resolve_grill_entities
            original_build = dash.async_build_dashboard_config
            original_extras = dash.build_extras_from_registry
            dash.resolve_grill_entities = lambda hass, entry: grill

            async def build(hass, grill, **kwargs):
                return {"views": [{"title": grill.title, "path": "control"}]}

            dash.async_build_dashboard_config = build
            dash.build_extras_from_registry = lambda *args, **kwargs: {}
            entry = SimpleNamespace(
                unique_id="cst1pot-bbbbbb",
                entry_id="e2",
                title="Yard",
                state=ConfigEntryState.LOADED,
                options={},
            )
            try:
                first = await dash.async_install_dashboard(hass, entry)
                self.assertEqual(first["status"], dash.STATUS_CREATED)
                self.assertEqual(boards["cs-bbbbbb"]["views"][0]["title"], "Yard")

                boards["cs-bbbbbb"]["views"].append({"path": "mine"})
                calls.clear()
                second = await dash.async_install_dashboard(hass, entry)
                self.assertEqual(second["status"], dash.STATUS_EXISTS)
                self.assertEqual(boards["cs-bbbbbb"]["views"][-1]["path"], "mine")
                self.assertFalse(
                    any(isinstance(call, tuple) and call[0] != "list" for call in calls)
                )

                def fail_save(hass, connection, msg):
                    connection.send_error(msg["id"], "error", "disk full")

                boards.clear()
                hass.data[websocket_api.DOMAIN]["lovelace/config/save"] = (fail_save, False)
                failed = await dash.async_install_dashboard(hass, entry)
                self.assertEqual(failed["status"], dash.STATUS_SAVE_FAILED)
                self.assertEqual(boards, {})
            finally:
                dash.resolve_grill_entities = original_resolve
                dash.async_build_dashboard_config = original_build
                dash.build_extras_from_registry = original_extras
        finally:
            await hass.async_stop()


if __name__ == "__main__":
    unittest.main()
