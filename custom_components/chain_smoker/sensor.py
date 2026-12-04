"""Sensor platform."""

from __future__ import annotations

from homeassistant.components.sensor import (
    SensorDeviceClass,
    SensorEntity,
    SensorEntityDescription,
    SensorStateClass,
)
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import UnitOfTemperature
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN
from .coordinator import ChainSmokerCoordinator
from .entity import ChainSmokerEntity, apply_chain_smoker_entity_id
from .portal_entities import PortalAccountSensor, PortalLastSyncSensor

SENSORS: tuple[SensorEntityDescription, ...] = (
    SensorEntityDescription(
        key="chamber_temperature",
        translation_key="chamber_temperature",
        native_unit_of_measurement=UnitOfTemperature.FAHRENHEIT,
        device_class=SensorDeviceClass.TEMPERATURE,
        state_class=SensorStateClass.MEASUREMENT,
    ),
    SensorEntityDescription(
        key="firepot_temperature",
        translation_key="firepot_temperature",
        native_unit_of_measurement=UnitOfTemperature.FAHRENHEIT,
        device_class=SensorDeviceClass.TEMPERATURE,
        state_class=SensorStateClass.MEASUREMENT,
    ),
    SensorEntityDescription(
        key="status_message",
        translation_key="status_message",
    ),
    SensorEntityDescription(
        key="phase",
        translation_key="phase",
    ),
    SensorEntityDescription(
        key="pellet_level",
        translation_key="pellet_level",
        native_unit_of_measurement="%",
        state_class=SensorStateClass.MEASUREMENT,
    ),
    SensorEntityDescription(
        key="pellet_distance",
        translation_key="pellet_distance",
        native_unit_of_measurement="mm",
        state_class=SensorStateClass.MEASUREMENT,
    ),
    SensorEntityDescription(
        key="auger_on_seconds",
        translation_key="auger_on_seconds",
        native_unit_of_measurement="s",
        state_class=SensorStateClass.MEASUREMENT,
    ),
    SensorEntityDescription(
        key="auger_off_seconds",
        translation_key="auger_off_seconds",
        native_unit_of_measurement="s",
        state_class=SensorStateClass.MEASUREMENT,
    ),
    SensorEntityDescription(
        key="wifi_ip",
        translation_key="wifi_ip",
        entity_registry_enabled_default=False,
    ),
)


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
) -> None:
    coordinator: ChainSmokerCoordinator = hass.data[DOMAIN][entry.entry_id]
    entities = [ChainSmokerSensorEntity(coordinator, description) for description in SENSORS]
    entities.extend([PortalAccountSensor(coordinator), PortalLastSyncSensor(coordinator)])
    for entity in entities:
        apply_chain_smoker_entity_id(entity, "sensor")
    async_add_entities(entities)


class ChainSmokerSensorEntity(ChainSmokerEntity, SensorEntity):
    """Telemetry sensors from STATUS JSON."""

    entity_description: SensorEntityDescription

    def __init__(
        self,
        coordinator: ChainSmokerCoordinator,
        description: SensorEntityDescription,
    ) -> None:
        super().__init__(coordinator, description)

    @property
    def native_value(self):
        data = self.coordinator.data
        key = self.entity_description.key
        if key == "chamber_temperature":
            return data.get("chamber_f")
        if key == "firepot_temperature":
            return data.get("firepot_f")
        if key == "status_message":
            return data.get("status")
        if key == "phase":
            return data.get("phase")
        if key == "pellet_level":
            return data.get("pellet_level_pct")
        if key == "pellet_distance":
            return data.get("pellet_distance_mm")
        if key == "auger_on_seconds":
            return data.get("auger_on_s")
        if key == "auger_off_seconds":
            return data.get("auger_off_s")
        if key == "wifi_ip":
            return data.get("wifi_ip")
        return None
