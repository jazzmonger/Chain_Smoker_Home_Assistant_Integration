"""Shared helpers and script for per-controller Lovelace dashboards."""

from __future__ import annotations

import logging

from homeassistant.config_entries import ConfigEntry
from homeassistant.components.input_select import CONF_INITIAL, CONF_OPTIONS
from homeassistant.const import CONF_ID, CONF_NAME
from homeassistant.core import HomeAssistant
from .entity_ids import controller_hex_suffix

_LOGGER = logging.getLogger(__name__)

SCRIPT_OBJECT_ID = "chain_smoker_adjust_setpoint"
SCRIPT_ENTITY_ID = f"script.{SCRIPT_OBJECT_ID}"
THEME_OPTIONS = ("Modern", "Classic")
THEME_DEFAULT = "Modern"

_ADJUST_SETPOINT_SCRIPT = {
    "alias": "Chain Smoker adjust setpoint",
    "description": "Step a grill setpoint number up or down using its step, min, and max.",
    "icon": "mdi:thermometer-plus",
    "mode": "queued",
    "max": 10,
    "fields": {
        "entity_id": {
            "name": "Setpoint entity",
            "required": True,
            "selector": {"entity": {"domain": ["number"]}},
        },
        "direction": {
            "name": "Direction",
            "required": True,
            "selector": {"select": {"options": ["up", "down"]}},
        },
    },
    "sequence": [
        {
            "variables": {
                "ent": "{{ entity_id }}",
                "step": "{{ state_attr(ent, 'step') | float(5) }}",
                "min_v": "{{ state_attr(ent, 'min') | float(0) }}",
                "max_v": "{{ state_attr(ent, 'max') | float(500) }}",
                "cur": "{{ states(ent) | float(0) }}",
                "delta": "{{ step if direction == 'up' else (0 - step) }}",
                "next_v": "{{ [min_v, [max_v, cur + delta] | min] | max }}",
            }
        },
        {
            "service": "number.set_value",
            "target": {"entity_id": "{{ ent }}"},
            "data": {"value": "{{ next_v }}"},
        },
    ],
}


def theme_helper_object_id(hex_suffix: str) -> str:
    return f"chain_smoker_{hex_suffix}_dashboard_theme"


def _input_select_storage_collection(hass: HomeAssistant):
    """Find the input_select storage collection (HA 2024+ helpers API)."""
    try:
        from homeassistant.components.input_select import InputSelectStorageCollection
    except ImportError:
        return None
    for value in hass.data.values():
        if isinstance(value, InputSelectStorageCollection):
            return value
    return None


def theme_helper_entity_id(hex_suffix: str) -> str:
    from homeassistant.components.input_select import DOMAIN as INPUT_SELECT_DOMAIN

    return f"{INPUT_SELECT_DOMAIN}.{theme_helper_object_id(hex_suffix)}"


async def async_ensure_adjust_setpoint_script(hass: HomeAssistant) -> None:
    """Create shared script.chain_smoker_adjust_setpoint once."""
    if hass.states.get(SCRIPT_ENTITY_ID) is not None:
        return
    if "script" not in hass.config.components:
        _LOGGER.debug("script component not loaded; defer adjust-setpoint script")
        return
    from homeassistant.components.script import DOMAIN as SCRIPT_DOMAIN, _async_process_config
    from homeassistant.components.script.config import async_validate_config

    try:
        validated = await async_validate_config(
            hass, {"script": {SCRIPT_OBJECT_ID: _ADJUST_SETPOINT_SCRIPT}}
        )
    except Exception as err:  # noqa: BLE001
        _LOGGER.warning("Could not validate adjust-setpoint script: %s", err)
        return
    component = hass.data.get(SCRIPT_DOMAIN)
    if component is None:
        return
    await _async_process_config(hass, validated, component)
    _LOGGER.info("Registered %s", SCRIPT_ENTITY_ID)


async def async_ensure_theme_helper(
    hass: HomeAssistant, entry: ConfigEntry, display_name: str
) -> str:
    """Per-controller input_select for Modern vs Classic (dashboard-local)."""
    device_id = entry.unique_id
    if not device_id:
        return ""
    hex_suffix = controller_hex_suffix(device_id)
    entity_id = theme_helper_entity_id(hex_suffix)
    if hass.states.get(entity_id) is not None:
        return entity_id

    from homeassistant.components.input_select import DOMAIN as ISD, InputSelect
    from homeassistant.helpers.entity_component import EntityComponent

    object_id = theme_helper_object_id(hex_suffix)
    if ISD not in hass.config.components:
        _LOGGER.debug("input_select not loaded; skip theme helper %s", object_id)
        return ""
    payload = {
        CONF_ID: object_id,
        CONF_NAME: f"{display_name} dashboard theme",
        CONF_OPTIONS: list(THEME_OPTIONS),
        CONF_INITIAL: THEME_DEFAULT,
        "icon": "mdi:palette-outline",
    }

    component = hass.data.get(ISD)
    if isinstance(component, EntityComponent):
        try:
            ent = InputSelect.from_yaml(payload)
            await component.async_add_entities([ent])
            return entity_id
        except Exception as err:  # noqa: BLE001
            _LOGGER.warning(
                "Could not register yaml input_select %s: %s", object_id, err
            )

    coll = _input_select_storage_collection(hass)
    if coll is not None:
        try:
            await coll.async_create_item(payload)
            return entity_id
        except Exception as err:  # noqa: BLE001
            if hass.states.get(entity_id) is not None:
                return entity_id
            _LOGGER.warning(
                "Could not create input_select helper %s: %s", object_id, err
            )

    return entity_id if hass.states.get(entity_id) is not None else ""


async def async_ensure_dashboard_assets(
    hass: HomeAssistant, entry: ConfigEntry, display_name: str
) -> None:
    await async_ensure_adjust_setpoint_script(hass)
    await async_ensure_theme_helper(hass, entry, display_name)
