"""Number platform."""

from __future__ import annotations

from homeassistant.components.number import NumberEntity, NumberEntityDescription, NumberMode
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import UnitOfTemperature
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN, SETPOINT_MAX_F, SETPOINT_MIN_F
from .coordinator import ChainSmokerCoordinator
from .entity import ChainSmokerEntity, apply_chain_smoker_entity_id
from .protocol import build_command


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
) -> None:
    coordinator: ChainSmokerCoordinator = hass.data[DOMAIN][entry.entry_id]
    entity = ChainSmokerSetpointNumber(coordinator)
    apply_chain_smoker_entity_id(entity, "number")
    async_add_entities([entity])


class ChainSmokerSetpointNumber(ChainSmokerEntity, NumberEntity):
    """Smoker set temperature (setpoint_f)."""

    _attr_translation_key = "smoker_set_temperature"
    _attr_native_unit_of_measurement = UnitOfTemperature.FAHRENHEIT
    _attr_mode = NumberMode.AUTO
    _attr_native_min_value = SETPOINT_MIN_F
    _attr_native_max_value = SETPOINT_MAX_F
    _attr_native_step = 5.0

    def __init__(self, coordinator: ChainSmokerCoordinator) -> None:
        super().__init__(
            coordinator,
            NumberEntityDescription(
                key="smoker_set_temperature",
                translation_key="smoker_set_temperature",
            ),
        )

    @property
    def native_value(self) -> float | None:
        value = self.coordinator.data.get("setpoint_f")
        if value is None:
            return None
        return float(value)

    async def async_set_native_value(self, value: float) -> None:
        await self.coordinator.async_send(
            build_command(setpoint_f=round(float(value), 1))
        )
