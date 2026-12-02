"""Cook alert delivery from cst/live and cst/alert (dedupe + HA notify)."""

from __future__ import annotations

import logging
import time
from typing import Any

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers import entity_registry as er

from .alerts_store import ChainSmokerAlertsStore
from .coordinator import ChainSmokerCoordinator
from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

TEMP_REARM_DELTA_F = 2.0
DEDUPE_TTL_S = 86_400
EVENT_ALERT = "chain_smoker_alert"


class AlertDedupe:
    """One-shot ids (matches phone ingestControllerEvent)."""

    def __init__(self, *, ttl_s: int = DEDUPE_TTL_S) -> None:
        self._ttl_s = ttl_s
        self._seen: dict[str, float] = {}
        self._last_delivery_key: str | None = None

    def _prune(self, now: float) -> None:
        dead = [k for k, exp in self._seen.items() if exp <= now]
        for key in dead:
            del self._seen[key]

    def claim(self, event_id: str, *, now: float | None = None) -> bool:
        event_id = event_id.strip()
        if not event_id:
            return False
        t = time.time() if now is None else now
        self._prune(t)
        if event_id in self._seen and self._seen[event_id] > t:
            return False
        self._seen[event_id] = t + self._ttl_s
        return True

    def mark_seen(self, event_id: str, *, now: float | None = None) -> None:
        event_id = event_id.strip()
        if not event_id:
            return
        t = time.time() if now is None else now
        self._seen[event_id] = t + self._ttl_s

    def claim_delivery_key(self, delivery_key: str) -> bool:
        key = delivery_key.strip()
        if not key:
            return False
        if self._last_delivery_key == key:
            return False
        self._last_delivery_key = key
        return True


class TempAlertLatch:
    """Same 2 F re-arm rule as the phone Temps tab."""

    def __init__(self, *, rearm_delta_f: float = TEMP_REARM_DELTA_F) -> None:
        self._rearm_delta_f = rearm_delta_f
        self._seen_below: set[str] = set()
        self._latched: set[str] = set()

    def evaluate(self, key: str, live_f: float, target_f: float) -> bool:
        if live_f + 0.05 < target_f:
            self._seen_below.add(key)
            if live_f < target_f - self._rearm_delta_f:
                self._latched.discard(key)
            return False
        if key not in self._seen_below:
            self._latched.add(key)
            return False
        if key in self._latched:
            return False
        self._latched.add(key)
        return True


def _kind_allowed(kind: str, prefs: dict[str, Any]) -> bool:
    if not prefs.get("enabled", True):
        return False
    low = kind.strip().lower()
    if low in ("recipe", "step", "notify", "cook"):
        return bool(prefs.get("recipe", True))
    if low in ("fire", "relight", "fire_out", "lighting"):
        return bool(prefs.get("fire_out", True))
    if low == "temp":
        return bool(prefs.get("temperature", True))
    return True


def _parse_alert(raw: dict[str, Any]) -> dict[str, str] | None:
    event_id = str(raw.get("id") or "").strip()
    message = str(raw.get("message") or "").strip()
    if not event_id or not message:
        return None
    kind = str(raw.get("kind") or "").strip()
    return {"id": event_id, "kind": kind, "message": message}


def _notify_parts(entity_id: str) -> tuple[str, str] | None:
    entity_id = entity_id.strip()
    if not entity_id or "." not in entity_id:
        return None
    domain, name = entity_id.split(".", 1)
    if domain != "notify" or not name:
        return None
    return "notify", name


class ChainSmokerAlertEngine:
    """Per config entry: MQTT/live alerts -> HA notify + bus event."""

    def __init__(
        self,
        hass: HomeAssistant,
        entry: ConfigEntry,
        coordinator: ChainSmokerCoordinator,
        store: ChainSmokerAlertsStore,
    ) -> None:
        self.hass = hass
        self.entry = entry
        self.coordinator = coordinator
        self._store = store
        self._dedupe = AlertDedupe()
        self._temp = TempAlertLatch()

    @property
    def entry_id(self) -> str:
        return self.entry.entry_id

    def prefs(self) -> dict[str, Any]:
        return self._store.get_entry(self.entry_id)

    @callback
    def handle_live(self, live: dict[str, Any]) -> None:
        alert = live.get("alert")
        if isinstance(alert, dict):
            self._present(alert, source="live")
        if self.prefs().get("temperature"):
            self._evaluate_temps(live)

    @callback
    def handle_alert_topic(self, raw: dict[str, Any]) -> None:
        alert = raw if isinstance(raw, dict) else {}
        self._present(alert, source="cst/alert")

    def _present(self, raw: dict[str, Any], *, source: str) -> None:
        parsed = _parse_alert(raw)
        if parsed is None:
            return
        if not _kind_allowed(parsed["kind"], self.prefs()):
            self._dedupe.mark_seen(parsed["id"])
            return
        display = (self.coordinator.data or {}).get("smoker_display_name")
        title = str(display).strip() if display else self.entry.title
        delivery_key = f"{title}::{parsed['id']}"
        if not self._dedupe.claim(parsed["id"]):
            return
        if not self._dedupe.claim_delivery_key(delivery_key):
            return
        self.hass.bus.async_fire(
            EVENT_ALERT,
            {
                "entry_id": self.entry_id,
                "source": source,
                **parsed,
                "title": title,
            },
        )
        target = self.prefs().get("notify_target", "")
        if isinstance(target, str) and target.strip():
            self.hass.async_create_task(
                self._async_notify(str(target).strip(), title, parsed["message"])
            )

    async def _async_notify(self, entity_id: str, title: str, message: str) -> None:
        parts = _notify_parts(entity_id)
        if parts is None:
            _LOGGER.warning("Invalid notify target %s", entity_id)
            return
        domain, service = parts
        try:
            await self.hass.services.async_call(
                domain,
                service,
                {"title": title, "message": message},
                blocking=False,
            )
        except Exception:  # noqa: BLE001
            _LOGGER.exception("Notify failed for %s", entity_id)

    def _evaluate_temps(self, live: dict[str, Any]) -> None:
        targets = live.get("temps_alert_f")
        alerts_on = live.get("temps_alerts")
        if not isinstance(targets, dict) or not isinstance(alerts_on, list):
            return
        temps = live.get("temps_f")
        if not isinstance(temps, list):
            return
        for idx, raw_target in targets.items():
            key = str(idx)
            try:
                slot = int(key)
            except ValueError:
                continue
            if slot < 0 or slot >= len(alerts_on) or not alerts_on[slot]:
                continue
            target = float(raw_target)
            if slot >= len(temps):
                continue
            try:
                live_f = float(temps[slot])
            except (TypeError, ValueError):
                continue
            if not self._temp.evaluate(key, live_f, target):
                continue
            event_id = f"temp-{key}-{int(round(target))}-{int(time.time() * 1000)}"
            self._present(
                {
                    "id": event_id,
                    "kind": "temp",
                    "message": f"Probe {slot + 1} reached {target:.0f} F",
                },
                source="live",
            )


def async_list_notify_targets(hass: HomeAssistant) -> list[dict[str, str]]:
    """Notify entities for the panel picker."""
    reg = er.async_get(hass)
    rows: list[dict[str, str]] = []
    for ent in reg.entities.values():
        if ent.domain != "notify":
            continue
        rows.append({"entity_id": ent.entity_id, "name": ent.name or ent.entity_id})
    rows.sort(key=lambda r: r["entity_id"])
    return rows


async def async_get_alerts_engine(
    hass: HomeAssistant, entry_id: str
) -> ChainSmokerAlertEngine | None:
    bucket = hass.data.get(DOMAIN, {}).get("alerts")
    if not isinstance(bucket, dict):
        return None
    eng = bucket.get(entry_id)
    return eng if isinstance(eng, ChainSmokerAlertEngine) else None