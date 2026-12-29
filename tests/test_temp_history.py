"""Coordinator rolling temperature history for HA panel graph backfill."""

from __future__ import annotations

import importlib.util
import time
import unittest
from pathlib import Path

_HISTORY = (
    Path(__file__).resolve().parents[1]
    / "custom_components"
    / "chain_smoker"
    / "temp_history.py"
)
_SPEC = importlib.util.spec_from_file_location("chain_smoker_temp_history", _HISTORY)
assert _SPEC is not None and _SPEC.loader is not None
_MOD = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(_MOD)
TempHistoryBuffer = _MOD.TempHistoryBuffer


class TempHistoryBufferTests(unittest.TestCase):
    def test_records_chamber_set_firepot_and_meat_probes(self) -> None:
        buf = TempHistoryBuffer()
        now = int(time.time() * 1000)
        buf.record(
            {
                "chamber_f": 225.4,
                "setpoint_f": 225,
                "firepot_f": 410.0,
                "meat_probes": [
                    {"probe_id": "meat1", "temp_f": 148.2},
                    {"probe_id": "meat2", "temp_f": None},
                ],
            },
            at_ms=now - 10_000,
        )
        buf.record(
            {
                "chamber_f": 226.0,
                "setpoint_f": 225,
                "firepot_f": 405.0,
                "meat_probes": [{"probe_id": "meat1", "temp_f": 149.0}],
            },
            at_ms=now,
        )
        payload = buf.payload("grill-1")
        self.assertEqual(payload["device_id"], "grill-1")
        self.assertEqual(payload["source"], "coordinator")
        self.assertEqual(len(payload["chamber_points"]), 2)
        self.assertEqual(payload["chamber_points"][0][1], 225.4)
        self.assertEqual(payload["setpoint_points"][-1][1], 225)
        self.assertEqual(payload["firepot_points"][-1][1], 405.0)
        self.assertEqual(len(payload["local_probe_points"]["local:meat1"]), 2)
        self.assertNotIn("local:meat2", payload["local_probe_points"])

    def test_drops_samples_older_than_the_window(self) -> None:
        buf = TempHistoryBuffer(max_age_s=60, max_samples=100)
        now = int(time.time() * 1000)
        buf.record({"chamber_f": 180.0}, at_ms=now - 120_000)
        buf.record({"chamber_f": 190.0}, at_ms=now)
        payload = buf.payload("grill-1")
        self.assertEqual(len(payload["chamber_points"]), 1)
        self.assertEqual(payload["chamber_points"][0][1], 190.0)

    def test_skips_invalid_and_transient_setpoint_samples(self) -> None:
        buf = TempHistoryBuffer()
        now = int(time.time() * 1000)
        buf.record({"chamber_f": 250.0, "setpoint_f": 265}, at_ms=now - 20_000)
        buf.record({"chamber_f": 251.0, "setpoint_f": 0}, at_ms=now - 15_000)
        buf.record({"chamber_f": 252.0, "setpoint_f": None}, at_ms=now - 10_000)
        buf.record({"chamber_f": 253.0}, at_ms=now - 8_000)
        buf.record({"chamber_f": 254.0, "setpoint_f": 225}, at_ms=now - 5_000)
        buf.record({"chamber_f": 255.0, "setpoint_f": 265}, at_ms=now)
        payload = buf.payload("grill-1")
        values = [pt[1] for pt in payload["setpoint_points"]]
        self.assertEqual(values, [265, 265])
        self.assertNotIn(0, values)
        self.assertNotIn(225, values)

    def test_keeps_a_real_setpoint_step(self) -> None:
        buf = TempHistoryBuffer()
        now = int(time.time() * 1000)
        buf.record({"setpoint_f": 225}, at_ms=now - 15_000)
        buf.record({"setpoint_f": 225}, at_ms=now - 10_000)
        buf.record({"setpoint_f": 265}, at_ms=now - 5_000)
        buf.record({"setpoint_f": 265}, at_ms=now)
        payload = buf.payload("grill-1")
        self.assertEqual(
            [pt[1] for pt in payload["setpoint_points"]],
            [225, 225, 265, 265],
        )

    def test_websocket_command_is_registered(self) -> None:
        from pathlib import Path

        source = (
            Path(__file__).resolve().parents[1]
            / "custom_components"
            / "chain_smoker"
            / "ws_api.py"
        ).read_text(encoding="utf-8")
        self.assertIn("chain_smoker/temp_history", source)
        self.assertIn("async_register_command(hass, ws_temp_history)", source)
        self.assertIn("coordinator.temp_history.payload", source)


if __name__ == "__main__":
    unittest.main()
