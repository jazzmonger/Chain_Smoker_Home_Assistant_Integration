"""Parse CST1Pot on-grill MQTT JSON (`cst/live` snapshot, same keys as phone app)."""

from __future__ import annotations

import math
from typing import Any

# WebSocket STATUS used kind "status"; firmware live snapshot uses kind "live".
STATUS_KIND = "status"


def _as_float(value: Any) -> float | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return None
    try:
        out = float(value)
    except (TypeError, ValueError):
        return None
    if math.isnan(out) or math.isinf(out):
        return None
    return out


def temperature_f(value: Any) -> float | None:
    """Return Fahrenheit or None when the firmware sent NaN / missing."""
    num = _as_float(value)
    if num is None or num < 0:
        return None
    return num


def _boolish(value: Any) -> bool | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        low = value.lower()
        if low in ("true", "1", "yes", "on"):
            return True
        if low in ("false", "0", "no", "off"):
            return False
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if value == 1:
            return True
        if value == 0:
            return False
    return None


def parse_status(message: dict[str, Any]) -> dict[str, Any]:
    """Normalize live snapshot JSON into coordinator-friendly state (HA entities)."""
    kind = message.get("kind")
    if kind is not None and kind not in (STATUS_KIND, "live"):
        return {"raw": message, "kind": kind}

    out: dict[str, Any] = dict(message)
    out["kind"] = STATUS_KIND

    # Monolithic build uses firmware_version; older docs referred to fw.
    if "fw" not in out and message.get("firmware_version"):
        out["fw"] = message.get("firmware_version")

    for key in ("chamber_f", "firepot_f", "setpoint_f"):
        if key in message:
            out[key] = temperature_f(message.get(key))

    pellet_pct = _as_float(message.get("pellet_level_pct"))
    if pellet_pct is not None and pellet_pct < 0:
        pellet_pct = None
    out["pellet_level_pct"] = pellet_pct

    pellet_mm = _as_float(message.get("pellet_distance_mm"))
    if pellet_mm is not None and pellet_mm < 0:
        pellet_mm = None
    out["pellet_distance_mm"] = pellet_mm

    if "pellet_sensor_installed" in message:
        installed = _boolish(message.get("pellet_sensor_installed"))
        if installed is not None:
            out["pellet_sensor_installed"] = installed

    # Cook phase is not always present on `cst/live`; infer from mode / cook when missing.
    if out.get("phase") is None:
        go_v = _boolish(message.get("go"))
        mode = message.get("mode")
        cook = message.get("cook_mode")
        if go_v is False or mode == "off":
            out["phase"] = "off"
        elif mode == "hold" or cook == "Heat":
            out["phase"] = "heat_pid"
        elif mode == "smoke_all" or cook == "Smoke":
            out["phase"] = "smoke"
        else:
            status_txt = message.get("status")
            if isinstance(status_txt, str):
                low = status_txt.lower()
                if "light" in low and "relight" not in low:
                    out["phase"] = "lighting"
                elif "relight" in low:
                    out["phase"] = "relight"
                elif "pid" in low or "smith" in low or "hold" in low:
                    out["phase"] = "heat_pid"
                elif "smoke" in low:
                    out["phase"] = "smoke"

    return out


def build_command(**fields: Any) -> dict[str, Any]:
    """Build a JSON object for `cst/cmd` (subset of fields the firmware applies)."""
    return {k: v for k, v in fields.items() if v is not None}


def p_level_from_index(index: int | None) -> str | None:
    if index is None:
        return None
    if index == 5:
        return "Adaptive"
    if 0 <= index <= 4:
        return f"P{index}"
    return None
