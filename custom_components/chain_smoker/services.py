"""Public services: setpoint step."""

from __future__ import annotations

import logging
from typing import Any

import voluptuous as vol

from homeassistant.core import HomeAssistant, ServiceCall
from homeassistant.exceptions import ServiceValidationError
from homeassistant.helpers import config_validation as cv

from .const import DOMAIN

_LOGGER = logging.getLogger(__name__)

SERVICE_ADJUST_SETPOINT = "adjust_setpoint"

ADJUST_SETPOINT_SCHEMA = vol.Schema(
    {
        vol.Required("entity_id"): cv.entity_id,
        vol.Required("direction"): vol.In(("up", "down")),
    }
)


def _entity_id(value: Any) -> str:
    if isinstance(value, list):
        if len(value) != 1:
            raise ServiceValidationError("Pass one setpoint entity_id")
        return str(value[0])
    return str(value)


async def async_handle_adjust_setpoint(call: ServiceCall) -> None:
    """Step a number entity up or down by its own step, clamped to min and max."""
    entity_id = _entity_id(call.data["entity_id"])
    direction = str(call.data["direction"])
    state = call.hass.states.get(entity_id)
    if state is None or state.domain != "number":
        raise ServiceValidationError(f"{entity_id} is not a number entity")
    if state.state in {"unknown", "unavailable", "none", ""}:
        raise ServiceValidationError(f"{entity_id} has no numeric state")
    try:
        current = float(state.state)
        step = float(state.attributes.get("step", 5))
        min_value = float(state.attributes.get("min", 0))
        max_value = float(state.attributes.get("max", 500))
    except (TypeError, ValueError) as err:
        raise ServiceValidationError(f"{entity_id} is not numeric") from err
    if step <= 0:
        step = 5.0
    delta = step if direction == "up" else -step
    next_value = max(min_value, min(max_value, current + delta))
    await call.hass.services.async_call(
        "number",
        "set_value",
        {"entity_id": entity_id, "value": next_value},
        blocking=True,
        context=call.context,
    )


def async_setup_services(hass: HomeAssistant) -> None:
    """Register integration services."""
    hass.services.async_register(
        DOMAIN,
        SERVICE_ADJUST_SETPOINT,
        async_handle_adjust_setpoint,
        schema=ADJUST_SETPOINT_SCHEMA,
    )
