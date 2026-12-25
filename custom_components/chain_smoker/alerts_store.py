"""Per-grill notification preferences for the HA cook panel (`.storage`)."""

from __future__ import annotations

from typing import Any

from homeassistant.core import HomeAssistant
from homeassistant.helpers.storage import Store

STORAGE_VERSION = 1
STORAGE_KEY = "chain_smoker.alerts"

DEFAULT_ENTRY: dict[str, Any] = {
    "enabled": True,
    "recipe": True,
    "fire_out": True,
    "temperature": True,
    "pellet": True,
    "notify_target": "",
}


def _normalize_entry(raw: Any) -> dict[str, Any]:
    out = dict(DEFAULT_ENTRY)
    if not isinstance(raw, dict):
        return out
    for key in DEFAULT_ENTRY:
        if key not in raw:
            continue
        if key == "notify_target":
            out[key] = str(raw.get(key) or "").strip()
            continue
        out[key] = bool(raw.get(key))
    return out


class ChainSmokerAlertsStore:
    def __init__(self, store: Store[dict[str, Any]]) -> None:
        self._store = store
        self._data: dict[str, Any] = {"by_entry": {}}

    async def async_load(self) -> None:
        data = await self._store.async_load()
        if isinstance(data, dict) and isinstance(data.get("by_entry"), dict):
            self._data = data
        else:
            self._data = {"by_entry": {}}

    async def async_save(self) -> None:
        await self._store.async_save(self._data)

    def get_entry(self, entry_id: str) -> dict[str, Any]:
        bucket = self._data.setdefault("by_entry", {})
        if not isinstance(bucket, dict):
            bucket = {}
            self._data["by_entry"] = bucket
        return _normalize_entry(bucket.get(entry_id))

    async def async_set_entry(self, entry_id: str, values: dict[str, Any]) -> dict[str, Any]:
        merged = _normalize_entry({**self.get_entry(entry_id), **values})
        bucket = self._data.setdefault("by_entry", {})
        if not isinstance(bucket, dict):
            bucket = {}
            self._data["by_entry"] = bucket
        bucket[entry_id] = merged
        await self.async_save()
        return merged


_store: ChainSmokerAlertsStore | None = None


async def async_get_alerts_store(hass: HomeAssistant) -> ChainSmokerAlertsStore:
    global _store
    if _store is None:
        store = Store(hass, STORAGE_VERSION, STORAGE_KEY)
        _store = ChainSmokerAlertsStore(store)
        await _store.async_load()
    return _store