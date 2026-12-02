"""Live CS-Traeger Lovelace template, generalized per controller."""

from __future__ import annotations

import copy
import json
import re
from pathlib import Path
from typing import Any

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
from homeassistant.helpers import entity_registry as er

from .dashboard import GrillEntities, resolve_entity_id
from .dashboard_assets import SCRIPT_ENTITY_ID, theme_helper_entity_id

_REF_DEVICE_HEX = "ce9d64"
_REF_DISPLAY = "Jeff's Traeger"
_REF_HEX_TAG = "CS-CE9D64"
REF_ENTITY_PREFIX = f"chain_smoker_{_REF_DEVICE_HEX}"

_HEX_IN_ENTITY_RE = re.compile(
    r"chain_smoker_([0-9a-f]{6})_", re.IGNORECASE
)


def _load_reference_views_sync() -> list[dict[str, Any]]:
    pkg = Path(__file__).resolve().parent / "lovelace_reference_views.json"
    with pkg.open(encoding="utf-8") as handle:
        return json.load(handle)


def _reference_views() -> list[dict[str, Any]]:
    return _load_reference_views_sync()


async def aload_reference_views(hass: HomeAssistant) -> list[dict[str, Any]]:
    return await hass.async_add_executor_job(_load_reference_views_sync)


def hex_suffix_from_grill(grill: GrillEntities) -> str:
    match = _HEX_IN_ENTITY_RE.search(grill.chamber)
    if match:
        return match.group(1).lower()
    return "000000"


def _collect_present_entity_ids(
    grill: GrillEntities,
    theme_entity: str,
    extras: dict[str, str],
) -> set[str]:
    ids: set[str] = {
        grill.chamber,
        grill.setpoint,
        grill.cook_mode,
        grill.p_select,
        grill.fan,
        grill.auger,
        grill.hotrod,
        theme_entity,
        SCRIPT_ENTITY_ID,
    }
    if grill.firepot:
        ids.add(grill.firepot)
    if grill.status:
        ids.add(grill.status)
    if grill.wifi:
        ids.add(grill.wifi)
    for _key, eid in extras.items():
        ids.add(eid)
    for _label, eid in grill.probes:
        ids.add(eid)
    return ids


def _replace_in_obj(
    obj: Any,
    *,
    grill: GrillEntities,
    hex_suffix: str,
    theme_entity: str,
) -> Any:
    """Deep copy with string substitution for names and entity ids."""
    if isinstance(obj, str):
        text = obj
        text = text.replace(REF_ENTITY_PREFIX, f"chain_smoker_{hex_suffix}")
        text = text.replace(
            f"input_select.chain_smoker_{_REF_DEVICE_HEX}_dashboard_theme",
            theme_entity,
        )
        text = text.replace(_REF_DISPLAY, grill.title)
        text = text.replace("JEFF'S TRAEGER", grill.title.upper())
        text = text.replace(_REF_HEX_TAG, f"CS-{hex_suffix.upper()}")
        text = text.replace(f"CS-{_REF_DEVICE_HEX.upper()}", f"CS-{hex_suffix.upper()}")
        return text
    if isinstance(obj, list):
        return [
            _replace_in_obj(item, grill=grill, hex_suffix=hex_suffix, theme_entity=theme_entity)
            for item in obj
        ]
    if isinstance(obj, dict):
        return {
            key: _replace_in_obj(
                value, grill=grill, hex_suffix=hex_suffix, theme_entity=theme_entity
            )
            for key, value in obj.items()
        }
    return obj


def _prune_missing_entities(obj: Any, present: set[str]) -> Any:
    """Drop cards/rows that reference entities this controller does not have."""
    if isinstance(obj, dict):
        ent = obj.get("entity")
        if isinstance(ent, str) and ent not in present:
            return None
        if obj.get("type") == "horizontal-stack" and "cards" in obj:
            cards = [
                c
                for c in (_prune_missing_entities(c, present) for c in obj["cards"])
                if c is not None
            ]
            if not cards:
                return None
            out = dict(obj)
            out["cards"] = cards
            return out
        if obj.get("type") == "entities" and "entities" in obj:
            ents = []
            for row in obj["entities"]:
                if isinstance(row, str):
                    if row in present:
                        ents.append(row)
                elif isinstance(row, dict):
                    eid = row.get("entity")
                    if isinstance(eid, str) and eid in present:
                        ents.append(row)
            if not ents and obj.get("title"):
                return None
            out = dict(obj)
            out["entities"] = ents
            return out
        if obj.get("type") == "logbook" and "target" in obj:
            target = obj.get("target")
            if isinstance(target, dict) and isinstance(target.get("entity_id"), list):
                eids = [e for e in target["entity_id"] if e in present]
                if not eids:
                    return None
                out = dict(obj)
                out["target"] = {**target, "entity_id": eids}
                return out
        return {k: _prune_missing_entities(v, present) for k, v in obj.items()}
    if isinstance(obj, list):
        out_list = []
        for item in obj:
            pruned = _prune_missing_entities(item, present)
            if pruned is not None:
                out_list.append(pruned)
        return out_list
    return obj


def build_extras_from_registry(
    hass: HomeAssistant,
    entry: ConfigEntry,
    grill: GrillEntities,  # noqa: ARG001
) -> dict[str, str]:
    device_id = entry.unique_id
    if not device_id:
        return {}
    registry = er.async_get(hass)
    optional_keys = (
        "pellet_level",
        "pellet_distance",
        "phase",
        "auger_on_seconds",
        "auger_off_seconds",
        "system_on_off",
        "lighting",
        "relighting",
        "light_failed",
        "prime_active",
        "ble_paired",
    )
    resolved: dict[str, str] = {}
    for key in optional_keys:
        eid = resolve_entity_id(registry, entry.entry_id, device_id, key)
        if eid:
            resolved[key] = eid
    return resolved


def _assemble_dashboard_config(
    grill: GrillEntities,
    views: list[dict[str, Any]],
    *,
    hex_suffix: str | None = None,
    theme_entity: str | None = None,
    extras: dict[str, str] | None = None,
) -> dict[str, Any]:
    hex_suffix = hex_suffix or hex_suffix_from_grill(grill)
    theme_entity = theme_entity or theme_helper_entity_id(hex_suffix)
    extra_map = extras or {}

    views = copy.deepcopy(views)
    views = _replace_in_obj(
        views, grill=grill, hex_suffix=hex_suffix, theme_entity=theme_entity
    )
    present = _collect_present_entity_ids(grill, theme_entity, extra_map)
    views = _prune_missing_entities(views, present)

    if grill.probes:
        for view in views:
            if view.get("path") != "temps":
                continue
            markdown_idx = None
            for idx, card in enumerate(view.get("cards", [])):
                if card.get("type") == "markdown" and "Meat probes" in (
                    card.get("content") or ""
                ):
                    markdown_idx = idx
                    break
            if markdown_idx is None:
                continue
            glance = {
                "type": "glance",
                "title": "Meat probes",
                "show_name": True,
                "show_state": True,
                "entities": [
                    {"entity": eid, "name": label} for label, eid in grill.probes
                ],
            }
            view["cards"][markdown_idx] = glance

    return {"views": views}


def build_dashboard_config(
    grill: GrillEntities,
    *,
    hex_suffix: str | None = None,
    theme_entity: str | None = None,
    extras: dict[str, str] | None = None,
) -> dict[str, Any]:
    """Four-tab Lovelace config (control, temps, recipes, config) from the live template."""
    return _assemble_dashboard_config(
        grill,
        _reference_views(),
        hex_suffix=hex_suffix,
        theme_entity=theme_entity,
        extras=extras,
    )


async def async_build_dashboard_config(
    hass: HomeAssistant,
    grill: GrillEntities,
    *,
    hex_suffix: str | None = None,
    theme_entity: str | None = None,
    extras: dict[str, str] | None = None,
) -> dict[str, Any]:
    """Same as [build_dashboard_config] without blocking the event loop on file I/O."""
    views = await aload_reference_views(hass)
    return _assemble_dashboard_config(
        grill,
        views,
        hex_suffix=hex_suffix,
        theme_entity=theme_entity,
        extras=extras,
    )


def has_config_view(config: dict[str, Any] | None) -> bool:
    if not config:
        return False
    return any(v.get("path") == "config" for v in config.get("views", ()))

