"""In-memory rolling temperature history for the HA panel graphs."""

from __future__ import annotations

import time
from typing import Any

# Grill cst/live is about every 5 s. Six hours covers a panel reload during a cook.
HISTORY_MAX_AGE_S = 6 * 60 * 60
HISTORY_MAX_SAMPLES = 6 * 60 * 60 // 5 + 60
SETPOINT_SPIKE_AGREE_F = 0.6


def _point(at_ms: int, temp_f: float) -> list[float | int]:
    return [at_ms, round(float(temp_f), 2)]


def _temp(value: Any) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    temp = float(value)
    if temp != temp or temp < 0 or temp >= 1200:
        return None
    return temp


def _setpoint(value: Any) -> float | None:
    """Cook set temperature. Zero, missing, and out-of-range values are dropped."""
    temp = _temp(value)
    if temp is None or temp < 1:
        return None
    return temp


def despike_setpoint(
    samples: list[tuple[int, float]],
) -> list[tuple[int, float]]:
    """Drop a single sample that jumps away from agreeing neighbors."""
    if len(samples) < 3:
        return list(samples)
    out = [samples[0]]
    for i in range(1, len(samples) - 1):
        _prev_t, prev_f = samples[i - 1]
        _cur_t, cur_f = samples[i]
        _next_t, next_f = samples[i + 1]
        jumped = abs(cur_f - prev_f) >= SETPOINT_SPIKE_AGREE_F
        returned = abs(next_f - prev_f) < SETPOINT_SPIKE_AGREE_F
        if jumped and returned:
            continue
        out.append(samples[i])
    out.append(samples[-1])
    return out


class TempHistoryBuffer:
    """Samples kept by the coordinator while Home Assistant stays up."""

    def __init__(
        self,
        *,
        max_age_s: int = HISTORY_MAX_AGE_S,
        max_samples: int = HISTORY_MAX_SAMPLES,
    ) -> None:
        self._max_age_s = max_age_s
        self._max_samples = max_samples
        self._chamber: list[tuple[int, float]] = []
        self._setpoint: list[tuple[int, float]] = []
        self._firepot: list[tuple[int, float]] = []
        self._probes: dict[str, list[tuple[int, float]]] = {}

    def record(self, data: dict[str, Any], *, at_ms: int | None = None) -> None:
        """Append one live snapshot. Missing temperatures are skipped."""
        stamp = int(time.time() * 1000) if at_ms is None else int(at_ms)
        self._append(self._chamber, stamp, _temp(data.get("chamber_f")))
        self._append(self._setpoint, stamp, _setpoint(data.get("setpoint_f")))
        self._append(self._firepot, stamp, _temp(data.get("firepot_f")))
        rows = data.get("meat_probes")
        if isinstance(rows, list):
            for row in rows:
                if not isinstance(row, dict):
                    continue
                probe_id = str(row.get("probe_id") or "").strip().lower()
                if not probe_id:
                    continue
                key = probe_id if probe_id.startswith("local:") else f"local:{probe_id}"
                bucket = self._probes.setdefault(key, [])
                self._append(bucket, stamp, _temp(row.get("temp_f")))
        self._trim(stamp)

    def payload(self, device_id: str) -> dict[str, Any]:
        """Points in the same shape the phone All Temps backfill already merges."""
        now_ms = int(time.time() * 1000)
        self._trim(now_ms)
        setpoint = despike_setpoint(self._setpoint)
        return {
            "device_id": device_id,
            "chamber_points": [_point(at, temp) for at, temp in self._chamber],
            "setpoint_points": [_point(at, temp) for at, temp in setpoint],
            "firepot_points": [_point(at, temp) for at, temp in self._firepot],
            "local_probe_points": {
                key: [_point(at, temp) for at, temp in samples]
                for key, samples in self._probes.items()
                if samples
            },
            "source": "coordinator",
        }

    def _append(
        self, bucket: list[tuple[int, float]], at_ms: int, temp_f: float | None
    ) -> None:
        if temp_f is None:
            return
        if bucket and bucket[-1][0] == at_ms and bucket[-1][1] == temp_f:
            return
        bucket.append((at_ms, temp_f))
        if len(bucket) > self._max_samples:
            del bucket[: len(bucket) - self._max_samples]

    def _trim(self, now_ms: int) -> None:
        cutoff = now_ms - self._max_age_s * 1000
        self._chamber = [row for row in self._chamber if row[0] >= cutoff]
        self._setpoint = [row for row in self._setpoint if row[0] >= cutoff]
        self._firepot = [row for row in self._firepot if row[0] >= cutoff]
        for key, samples in list(self._probes.items()):
            kept = [row for row in samples if row[0] >= cutoff]
            if kept:
                self._probes[key] = kept
            else:
                del self._probes[key]
