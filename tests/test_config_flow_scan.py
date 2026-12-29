"""Set up LAN scan: picker, already-configured filter, and manual fallback."""

from __future__ import annotations

import unittest
from unittest.mock import AsyncMock, patch

from tests import test_config_flow_zeroconf as _ZC

FLOW_MOD = _ZC.FLOW_MOD
MQTT_MOD = _ZC.MQTT_MOD
HOST = _ZC.HOST
HOSTNAME = _ZC.HOSTNAME
UNIQUE_ID = _ZC.UNIQUE_ID
CARD_NAME = _ZC.CARD_NAME
AbortFlow = _ZC.AbortFlow
_ConfigEntry = _ZC._ConfigEntry
_make_flow = _ZC._make_flow
_run = _ZC._run

HOST_B = "192.168.1.151"
HOSTNAME_B = "cst1pot-aabbcc.local."
UNIQUE_ID_B = "cst1pot-aabbcc"
PICKER_A = f"{CARD_NAME} — {HOST}"
PICKER_B = f"Chain Smoker ({UNIQUE_ID_B}) — {HOST_B}"


def _controller(
    *,
    host: str = HOST,
    hostname: str = HOSTNAME,
    port: int = 1883,
    txt_id: str | None = None,
    txt_name: str | None = "Chain Smoker",
):
    return FLOW_MOD.LanController(
        host=host,
        hostname=hostname,
        port=port,
        txt_id=txt_id,
        txt_name=txt_name,
    )


def _picker_options(result: dict) -> list[dict]:
    schema = result["data_schema"]
    for key, validator in schema.schema.items():
        name = getattr(key, "schema", key)
        if name == FLOW_MOD.CONF_DEVICE:
            return list(validator.config.options)
    raise AssertionError("pick_device schema is missing the device selector")


class LanScanFlowTests(unittest.TestCase):
    def setUp(self) -> None:
        MQTT_MOD.probe_device_id.reset_mock()
        MQTT_MOD.probe_device_id.return_value = None
        MQTT_MOD.probe_device_id.side_effect = None

    def test_picker_label_uses_card_name_and_ip(self) -> None:
        self.assertEqual(
            FLOW_MOD.lan_picker_label(
                hostname=HOSTNAME, unique_id=UNIQUE_ID, host=HOST
            ),
            PICKER_A,
        )

    def test_scan_finds_zero_controllers_shows_manual_form(self) -> None:
        flow = _make_flow()
        with patch.object(
            FLOW_MOD, "async_scan_lan_controllers", AsyncMock(return_value=[])
        ):
            result = _run(flow.async_step_user())
        self.assertEqual(result["type"], "form")
        self.assertEqual(result["step_id"], "user")

    def test_scan_finds_one_controller_still_shows_picker(self) -> None:
        flow = _make_flow()
        with patch.object(
            FLOW_MOD,
            "async_scan_lan_controllers",
            AsyncMock(return_value=[_controller()]),
        ):
            result = _run(flow.async_step_user())
        self.assertEqual(result["type"], "form")
        self.assertEqual(result["step_id"], "pick_device")
        options = _picker_options(result)
        self.assertEqual(
            options,
            [
                {"value": UNIQUE_ID, "label": PICKER_A},
                {
                    "value": FLOW_MOD.MANUAL_PICK_VALUE,
                    "label": FLOW_MOD.MANUAL_PICK_LABEL,
                },
            ],
        )
        MQTT_MOD.probe_device_id.assert_not_called()

    def test_scan_finds_two_controllers(self) -> None:
        flow = _make_flow()
        found = [
            _controller(),
            _controller(host=HOST_B, hostname=HOSTNAME_B),
        ]
        with patch.object(
            FLOW_MOD, "async_scan_lan_controllers", AsyncMock(return_value=found)
        ):
            result = _run(flow.async_step_user())
        self.assertEqual(result["step_id"], "pick_device")
        labels = [option["label"] for option in _picker_options(result)]
        self.assertEqual(
            labels,
            [PICKER_B, PICKER_A, FLOW_MOD.MANUAL_PICK_LABEL],
        )
        values = [option["value"] for option in _picker_options(result)]
        self.assertEqual(
            values,
            [UNIQUE_ID_B, UNIQUE_ID, FLOW_MOD.MANUAL_PICK_VALUE],
        )

    def test_already_configured_controller_is_filtered_out(self) -> None:
        entry = _ConfigEntry(
            unique_id=UNIQUE_ID,
            data={"host": HOST, "mqtt_port": 1883},
        )
        flow = _make_flow([entry])
        found = [
            _controller(),
            _controller(host=HOST_B, hostname=HOSTNAME_B),
        ]
        with patch.object(
            FLOW_MOD, "async_scan_lan_controllers", AsyncMock(return_value=found)
        ):
            result = _run(flow.async_step_user())
        self.assertEqual(result["step_id"], "pick_device")
        values = [option["value"] for option in _picker_options(result)]
        self.assertEqual(values, [UNIQUE_ID_B, FLOW_MOD.MANUAL_PICK_VALUE])

    def test_already_configured_alias_is_filtered_out(self) -> None:
        entry = _ConfigEntry(
            unique_id="ce9d64",
            data={"host": HOST, "mqtt_port": 1883},
        )
        flow = _make_flow([entry])
        with patch.object(
            FLOW_MOD,
            "async_scan_lan_controllers",
            AsyncMock(return_value=[_controller()]),
        ):
            result = _run(flow.async_step_user())
        self.assertEqual(result["step_id"], "user")

    def test_pick_controller_creates_entry(self) -> None:
        flow = _make_flow()
        with patch.object(
            FLOW_MOD,
            "async_scan_lan_controllers",
            AsyncMock(return_value=[_controller(port=1883)]),
        ):
            shown = _run(flow.async_step_user())
        self.assertEqual(shown["step_id"], "pick_device")
        result = _run(flow.async_step_pick_device({FLOW_MOD.CONF_DEVICE: UNIQUE_ID}))
        self.assertEqual(result["type"], "create_entry")
        self.assertEqual(result["unique_id"], UNIQUE_ID)
        self.assertEqual(result["title"], CARD_NAME)
        self.assertEqual(result["data"]["host"], HOST)
        self.assertEqual(result["data"]["mqtt_port"], 1883)
        self.assertEqual(result["data"]["mqtt_username"], "chainsmoker")
        self.assertEqual(result["data"]["mqtt_password"], "smokestuff")
        self.assertFalse(result["data"]["use_tls"])
        self.assertTrue(result["data"]["verify_tls"])

    def test_pick_configured_controller_aborts(self) -> None:
        flow = _make_flow()
        with patch.object(
            FLOW_MOD,
            "async_scan_lan_controllers",
            AsyncMock(return_value=[_controller()]),
        ):
            _run(flow.async_step_user())
        flow.hass.config_entries.entries.append(
            _ConfigEntry(
                unique_id=UNIQUE_ID,
                data={"host": HOST, "mqtt_port": 1883},
            )
        )
        with self.assertRaises(AbortFlow) as raised:
            _run(flow.async_step_pick_device({FLOW_MOD.CONF_DEVICE: UNIQUE_ID}))
        self.assertEqual(raised.exception.reason, "already_configured")

    def test_manual_option_shows_host_form(self) -> None:
        flow = _make_flow()
        with patch.object(
            FLOW_MOD,
            "async_scan_lan_controllers",
            AsyncMock(return_value=[_controller()]),
        ):
            _run(flow.async_step_user())
        result = _run(
            flow.async_step_pick_device(
                {FLOW_MOD.CONF_DEVICE: FLOW_MOD.MANUAL_PICK_VALUE}
            )
        )
        self.assertEqual(result["type"], "form")
        self.assertEqual(result["step_id"], "user")

    def test_manual_path_creates_entry_from_probe(self) -> None:
        flow = _make_flow()
        MQTT_MOD.probe_device_id.return_value = "CST1POT-CE9D64"
        with patch.object(
            FLOW_MOD, "async_scan_lan_controllers", AsyncMock(return_value=[])
        ):
            shown = _run(flow.async_step_user())
        self.assertEqual(shown["step_id"], "user")
        result = _run(
            flow.async_step_user(
                {
                    "host": HOST,
                    "mqtt_port": 1883,
                    "mqtt_username": "chainsmoker",
                    "mqtt_password": "smokestuff",
                }
            )
        )
        self.assertEqual(result["type"], "create_entry")
        self.assertEqual(result["unique_id"], UNIQUE_ID)
        self.assertEqual(result["data"]["host"], HOST)

    def test_scan_exception_falls_back_to_manual(self) -> None:
        flow = _make_flow()
        with patch.object(
            FLOW_MOD,
            "async_scan_lan_controllers",
            AsyncMock(side_effect=RuntimeError("zeroconf unavailable")),
        ):
            result = _run(flow.async_step_user())
        self.assertEqual(result["type"], "form")
        self.assertEqual(result["step_id"], "user")

    def test_txt_id_and_mqtt_port_are_used(self) -> None:
        flow = _make_flow()
        found = [
            _controller(
                hostname="kitchen.local.",
                txt_id="cst1pot-ce9d64",
                port=1884,
            )
        ]
        with patch.object(
            FLOW_MOD, "async_scan_lan_controllers", AsyncMock(return_value=found)
        ):
            shown = _run(flow.async_step_user())
        self.assertEqual(shown["step_id"], "pick_device")
        result = _run(flow.async_step_pick_device({FLOW_MOD.CONF_DEVICE: UNIQUE_ID}))
        self.assertEqual(result["unique_id"], UNIQUE_ID)
        self.assertEqual(result["data"]["mqtt_port"], 1884)


if __name__ == "__main__":
    unittest.main()
