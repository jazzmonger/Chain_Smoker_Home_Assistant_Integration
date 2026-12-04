"""Binary sensor platform."""

from __future__ import annotations

from homeassistant.components.binary_sensor import (
    BinarySensorDeviceClass,
    BinarySensorEntity,
    BinarySensorEntityDescription,
)
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN
from .coordinator import ChainSmokerCoordinator
from .entity import ChainSmokerEntity, apply_chain_smoker_entity_id
from .portal_entities import PortalConnectedBinarySensor

BINARY_SENSORS: tuple[BinarySensorEntityDescription, ...] = (
    BinarySensorEntityDescription(
        key="lighting",
        translation_key="lighting",
    ),
    BinarySensorEntityDescription(
        key="relighting",
        translation_key="relighting",
    ),
    BinarySensorEntityDescription(
        key="light_failed",
        translation_key="light_failed",
        device_class=BinarySensorDeviceClass.PROBLEM,
    ),
    BinarySensorEntityDescription(
        key="prime_active",
        translation_key="prime_active",
    ),
    BinarySensorEntityDescription(
        key="wifi_connected",
        translation_key="wifi_connected",
        device_class=BinarySensorDeviceClass.CONNECTIVITY,
    ),
    BinarySensorEntityDescription(
        key="ble_paired",
        translation_key="ble_paired",
    ),
    BinarySensorEntityDescription(
        key="cloud_mqtt",
        translation_key="cloud_mqtt",
        entity_registry_enabled_default=False,
    ),
)


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
) -> None:
    coordinator: ChainSmokerCoordinator = hass.data[DOMAIN][entry.entry_id]
    entities = [
        ChainSmokerBinarySensorEntity(coordinator, description)
        for description in BINARY_SENSORS
    ]
    entities.append(PortalConnectedBinarySensor(coordinator))
    for entity in entities:
        apply_chain_smoker_entity_id(entity, "binary_sensor")
    async_add_entities(entities)


class ChainSmokerBinarySensorEntity(ChainSmokerEntity, BinarySensorEntity):
    """Boolean telemetry flags."""

    entity_description: BinarySensorEntityDescription

    def __init__(
        self,
        coordinator: ChainSmokerCoordinator,
        description: BinarySensorEntityDescription,
    ) -> None:
        super().__init__(coordinator, description)

    @property
    def is_on(self) -> bool | None:
        data = self.coordinator.data
        key = self.entity_description.key
        mapping = {
            "lighting": "lighting",
            "relighting": "relighting",
            "light_failed": "light_failed",
            "prime_active": "prime_active",
            "wifi_connected": "wifi_sta_up",
            "ble_paired": "ble_paired",
            "cloud_mqtt": "cloud_mqtt_link_ok",
        }
        field = mapping.get(key)
        if field is None:
            return None
        value = data.get(field)
        if value is None:
            return None
        return bool(value)
