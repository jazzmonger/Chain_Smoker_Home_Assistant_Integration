"""Whether this controller hardware has a pellet-level (hopper ToF) sensor.

Prefer an explicit capability flag from the controller when one is present.
Otherwise a live hopper range means the sensor is answering. A hardware
revision alone does not show the pellet entities.
"""

from __future__ import annotations

import re
from typing import Any

from homeassistant.core import HomeAssistant
from homeassistant.helpers import entity_registry as er

from .const import DOMAIN

# Current 1-Pot boards (Jeff's Treager / Shop Back) ship this revision and do
# not have the hopper ToF sensor. Anything older is hidden too.
PELLET_LEVEL_HW_CUTOFF = "0.0.1beta_1"

# First one present in live JSON wins. These are hardware-present flags, not
# the user toggle `pellet_tof_enabled`.
PELLET_SENSOR_FLAG_KEYS = (
    "pellet_sensor_installed",
    "pellet_sensor_present",
    "pellet_tof_installed",
    "has_pellet_sensor",
)

PELLET_ENTITY_KEYS = ("pellet_level", "pellet_distance")

_HW_RE = re.compile(
    r"^(\d+)\.(\d+)\.(\d+)(?:(beta)_(\d+)|([a-z]))?$",
    re.IGNORECASE,
)

# Comparison tuple: (major, minor, patch, stage, pre_num)
# stage 0 = letter suffix (0.0.1b), 1 = beta_N, 2 = final (0.0.1).
_STAGE_LETTER = 0
_STAGE_BETA = 1
_STAGE_FINAL = 2


def _boolish(value: Any) -> bool | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        low = value.strip().lower()
        if low in ("true", "1", "yes", "on"):
            return True
        if low in ("false", "0", "no", "off"):
            return False
        return None
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if value == 1:
            return True
        if value == 0:
            return False
    return None


def pellet_sensor_flag(data: dict[str, Any] | None) -> bool | None:
    """Explicit hardware-present flag, or None when the grill did not send one."""
    if not data:
        return None
    for key in PELLET_SENSOR_FLAG_KEYS:
        if key not in data:
            continue
        parsed = _boolish(data.get(key))
        if parsed is not None:
            return parsed
    return None


def hw_revision_sort_key(value: str | None) -> tuple[int, int, int, int, int] | None:
    """Sort key for a board revision, or None when the string is not a revision."""
    raw = (value or "").strip().lower()
    if not raw:
        return None
    match = _HW_RE.fullmatch(raw)
    if not match:
        return None
    major, minor, patch = (int(match.group(1)), int(match.group(2)), int(match.group(3)))
    if match.group(4):  # beta_N
        return (major, minor, patch, _STAGE_BETA, int(match.group(5)))
    if match.group(6):  # letter, e.g. 0.0.1b
        return (major, minor, patch, _STAGE_LETTER, ord(match.group(6)) - 96)
    return (major, minor, patch, _STAGE_FINAL, 0)


def hw_revision_newer_than(value: str | None, cutoff: str = PELLET_LEVEL_HW_CUTOFF) -> bool:
    """True when *value* is a parseable revision strictly newer than *cutoff*."""
    have = hw_revision_sort_key(value)
    limit = hw_revision_sort_key(cutoff)
    if have is None or limit is None:
        return False
    return have > limit


def pellet_live_range_mm(data: dict[str, Any] | None) -> bool:
    """True when the controller reported a hopper range it accepts."""
    if not data:
        return False
    raw = data.get("pellet_distance_mm")
    if isinstance(raw, bool) or not isinstance(raw, (int, float)):
        return False
    return 0 <= float(raw) < 8190


def pellet_level_hardware_available(data: dict[str, Any] | None) -> bool:
    """Whether pellet-level UI and entities should exist for this grill."""
    flag = pellet_sensor_flag(data)
    if flag is not None:
        return flag
    # A compile flag or a newer revision is not a sensor. The hopper has to answer.
    return pellet_live_range_mm(data)


def drop_pellet_level_entities(
    hass: HomeAssistant, *, device_id: str
) -> None:
    """Remove leftover pellet sensors for a grill that does not have the hardware."""
    registry = er.async_get(hass)
    for key in PELLET_ENTITY_KEYS:
        entity_id = registry.async_get_entity_id("sensor", DOMAIN, f"{device_id}_{key}")
        if entity_id:
            registry.async_remove(entity_id)