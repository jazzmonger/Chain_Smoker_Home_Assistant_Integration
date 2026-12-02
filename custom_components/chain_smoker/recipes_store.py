"""Home Assistant local recipe documents (.storage) for the HA cook panel."""

from __future__ import annotations

import copy
import uuid
from typing import Any

from homeassistant.core import HomeAssistant
from homeassistant.helpers.storage import Store

STORAGE_VERSION = 2
STORAGE_KEY = "chain_smoker.recipes"

_DEMO_RECIPE_IDS = frozenset(
    {"ha-demo-brisket", "ha-demo-pork", "ha-demo-chicken"}
)


def _step_line(step: dict[str, Any]) -> str:
    action = str(step.get("action") or "").lower()
    if action == "off":
        return "Turn off"
    sp = step.get("setpoint_f")
    sp_txt = f" at {sp:.0f} F" if isinstance(sp, (int, float)) else ""
    until = step.get("until") or {}
    if action == "smoke":
        p = step.get("p_index")
        pl = f" (P{p})" if isinstance(p, int) and 0 <= p <= 4 else ""
        if until.get("duration_min"):
            return f"Smoke{sp_txt}{pl} for {until['duration_min']} min"
        if until.get("probe"):
            pr = until["probe"]
            return f"Smoke{sp_txt}{pl} until probe {pr.get('index')} reaches {pr.get('temp_f')} F"
    if action == "heat":
        if until.get("duration_min"):
            return f"Heat{sp_txt} for {until['duration_min']} min"
        if until.get("probe"):
            pr = until["probe"]
            return f"Heat{sp_txt} until probe {pr.get('index')} reaches {pr.get('temp_f')} F"
    return f"{action.title()}{sp_txt}"


def _timeline_lines(document: dict[str, Any]) -> list[str]:
    steps = document.get("steps") or []
    lines = []
    for st in steps:
        if isinstance(st, dict):
            line = _step_line(st).strip()
            if line:
                lines.append(line[:36])
        if len(lines) >= 4:
            break
    return lines


def recipe_row_public(recipe: dict[str, Any]) -> dict[str, Any]:
    doc = recipe.get("document") or {}
    lines = recipe.get("timeline")
    if not isinstance(lines, list):
        lines = _timeline_lines(doc)
    return {
        "id": recipe.get("id"),
        "name": recipe.get("name") or doc.get("name") or "Recipe",
        "version": recipe.get("version", doc.get("version", 1)),
        "updated_at": recipe.get("updated_at"),
        "timeline": lines,
        "steps": doc.get("steps") or [],
    }


def catalog_payload(recipes: list[dict[str, Any]]) -> dict[str, Any]:
    items = []
    for row in recipes[:5]:
        name = str(row.get("name") or "Recipe").strip()[:24]
        lines = row.get("timeline") or []
        if not isinstance(lines, list):
            lines = []
        clipped = [str(x).strip()[:36] for x in lines if str(x).strip()][:4]
        items.append({"n": name or "Recipe", "t": clipped})
    return {"signed_in": True, "recipes": items}


class _RecipesStore(Store):
    """v1 -> v2: same shape; demo rows are dropped in async_load."""

    async def _async_migrate_func(
        self, old_major_version: int, old_minor_version: int, old_data: Any
    ) -> Any:
        return old_data


class ChainSmokerRecipesStore:
    def __init__(self, hass: HomeAssistant) -> None:
        self._store = _RecipesStore(hass, STORAGE_VERSION, STORAGE_KEY)
        self._data: dict[str, Any] | None = None

    async def async_load(self) -> None:
        loaded = await self._store.async_load()
        if not isinstance(loaded, dict):
            loaded = {"recipes": [], "imported": True}
        loaded.setdefault("recipes", [])
        loaded.setdefault("imported", True)
        if loaded.get("imported") is False:
            loaded["imported"] = True
            await self._store.async_save(loaded)
        recipes = loaded.get("recipes") or []
        cleaned = [
            r
            for r in recipes
            if isinstance(r, dict) and r.get("id") not in _DEMO_RECIPE_IDS
        ]
        if len(cleaned) != len(recipes):
            loaded["recipes"] = cleaned
            await self._store.async_save(loaded)
        self._data = loaded

    def list_recipes(self) -> list[dict[str, Any]]:
        assert self._data is not None
        rows = self._data.get("recipes") or []
        return [recipe_row_public(r) for r in rows if isinstance(r, dict)]

    def get_document(self, recipe_id: str) -> dict[str, Any] | None:
        assert self._data is not None
        for row in self._data.get("recipes") or []:
            if isinstance(row, dict) and row.get("id") == recipe_id:
                doc = row.get("document")
                if isinstance(doc, dict):
                    out = copy.deepcopy(doc)
                    out.setdefault("id", recipe_id)
                    out.setdefault("name", row.get("name"))
                    return out
        return None

    async def async_save(
        self, *, recipe_id: str | None, name: str, document: dict[str, Any]
    ) -> dict[str, Any]:
        assert self._data is not None
        rid = recipe_id or str(uuid.uuid4())
        doc = copy.deepcopy(document)
        doc["schema"] = doc.get("schema", 1)
        doc["id"] = rid
        doc["name"] = name.strip() or doc.get("name") or "Recipe"
        doc["version"] = int(doc.get("version") or 1)
        row = {
            "id": rid,
            "name": doc["name"],
            "version": doc["version"],
            "document": doc,
            "timeline": _timeline_lines(doc),
        }
        recipes: list[dict[str, Any]] = list(self._data.get("recipes") or [])
        replaced = False
        for i, existing in enumerate(recipes):
            if isinstance(existing, dict) and existing.get("id") == rid:
                doc["version"] = int(existing.get("version") or 1) + 1
                row["version"] = doc["version"]
                recipes[i] = row
                replaced = True
                break
        if not replaced:
            recipes.append(row)
        self._data["recipes"] = recipes
        await self._store.async_save(self._data)
        return recipe_row_public(row)

    async def async_delete(self, recipe_id: str) -> bool:
        assert self._data is not None
        recipes = self._data.get("recipes") or []
        kept = [r for r in recipes if isinstance(r, dict) and r.get("id") != recipe_id]
        if len(kept) == len(recipes):
            return False
        self._data["recipes"] = kept
        await self._store.async_save(self._data)
        return True


def _new_row_from_document(doc: dict[str, Any]) -> dict[str, Any]:
    rid = str(doc.get("id") or uuid.uuid4())
    name = str(doc.get("name") or "Recipe")
    return {
        "id": rid,
        "name": name,
        "version": int(doc.get("version") or 1),
        "document": doc,
        "timeline": _timeline_lines(doc),
    }


async def async_strip_demo_recipes(hass: HomeAssistant) -> None:
    """Remove legacy HA demo recipes after portal recipes are available."""
    store = await async_get_recipes_store(hass)
    assert store._data is not None
    recipes = store._data.get("recipes") or []
    kept = [
        r
        for r in recipes
        if isinstance(r, dict) and r.get("id") not in _DEMO_RECIPE_IDS
    ]
    if len(kept) != len(recipes):
        store._data["recipes"] = kept
        await store._store.async_save(store._data)


async def async_get_recipes_store(hass: HomeAssistant) -> ChainSmokerRecipesStore:
    from .const import DOMAIN

    store = hass.data.setdefault(DOMAIN, {}).get("recipes_store")
    if store is None:
        store = ChainSmokerRecipesStore(hass)
        await store.async_load()
        hass.data[DOMAIN]["recipes_store"] = store
    return store