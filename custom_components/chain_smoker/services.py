"""Public services: setpoint step and opt-in dashboard install."""

from __future__ import annotations

import inspect
import logging
from typing import Any

import voluptuous as vol

from homeassistant.core import HomeAssistant, ServiceCall, SupportsResponse
from homeassistant.exceptions import ServiceValidationError
from homeassistant.helpers import config_validation as cv
from homeassistant.helpers.service import async_register_admin_service

from .const import DOMAIN
from .dashboard import (
    SERVICE_ADJUST_SETPOINT,
    SERVICE_INSTALL_DASHBOARD,
    STATUS_CREATED,
    STATUS_EXISTS,
    async_install_dashboard,
)

_LOGGER = logging.getLogger(__name__)

ADJUST_SETPOINT_SCHEMA = vol.Schema(
    {
        vol.Required("entity_id"): cv.entity_id,
        vol.Required("direction"): vol.In(("up", "down")),
    }
)
INSTALL_DASHBOARD_SCHEMA = vol.Schema(
    {
        vol.Optional("entry_id"): cv.string,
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


def _entry_for_install(hass: HomeAssistant, entry_id: str | None):
    entries = hass.config_entries.async_entries(DOMAIN)
    if entry_id:
        entry = hass.config_entries.async_get_entry(entry_id)
        if entry is None or entry.domain != DOMAIN:
            raise ServiceValidationError("Unknown Chain Smoker controller")
        return entry
    if len(entries) == 1:
        return entries[0]
    if not entries:
        raise ServiceValidationError("No Chain Smoker controller is configured")
    raise ServiceValidationError(
        "entry_id is required when more than one controller is configured"
    )


async def async_handle_install_dashboard(call: ServiceCall) -> dict[str, Any]:
    """Install a sidebar dashboard unless one already exists at that url."""
    entry = _entry_for_install(call.hass, call.data.get("entry_id"))
    result = await async_install_dashboard(call.hass, entry)
    status = result["status"]
    if status in {STATUS_CREATED, STATUS_EXISTS}:
        _LOGGER.info("%s", result["message"])
        return result
    raise ServiceValidationError(result["message"])


def async_setup_services(hass: HomeAssistant) -> None:
    """Register integration services. Dashboard install is admin-only."""
    hass.services.async_register(
        DOMAIN,
        SERVICE_ADJUST_SETPOINT,
        async_handle_adjust_setpoint,
        schema=ADJUST_SETPOINT_SCHEMA,
    )
    admin_kwargs: dict[str, Any] = {
        "schema": INSTALL_DASHBOARD_SCHEMA,
    }
    # HA 2026.11 forwards supports_response. The 2025.1 helper this repo's
    # tests use does not, and rejects the keyword.
    if "supports_response" in inspect.signature(async_register_admin_service).parameters:
        admin_kwargs["supports_response"] = SupportsResponse.OPTIONAL
    async_register_admin_service(
        hass,
        DOMAIN,
        SERVICE_INSTALL_DASHBOARD,
        async_handle_install_dashboard,
        **admin_kwargs,
    )
