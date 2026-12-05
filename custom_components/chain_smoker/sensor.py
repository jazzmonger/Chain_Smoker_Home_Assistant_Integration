"""Sensor platform."""

from __future__ import annotations

from homeassistant.components.sensor import (
    SensorDeviceClass,
    SensorEntity,
    SensorEntityDescription,
    SensorStateClass,
)
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import EntityCategory, UnitOfTemperature
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN
from .coordinator import ChainSmokerCoordinator
from .entity import ChainSmokerEntity, apply_chain_smoker_entity_id
from .pellet_level import (
    drop_pellet_level_entities,
    pellet_level_hardware_available,
)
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
    SensorEntityDescription(
        key="wifi_signal",
        translation_key="wifi_signal",
        native_unit_of_measurement="dBm",
        device_class=SensorDeviceClass.SIGNAL_STRENGTH,
        state_class=SensorStateClass.MEASUREMENT,
        entity_category=EntityCategory.DIAGNOSTIC,
    ),
    SensorEntityDescription(
        key="recipe_status",
        translation_key="recipe_status",
    ),
)

# Meat probe jacks P1 to P4. An entity exists for each jack the controller
# reports as enabled (``meat_probe_en``), added as soon as it is enabled.
MEAT_PROBE_COUNT = 4


def meat_probe_description(n: int) -> SensorEntityDescription:
    return SensorEntityDescription(
        key=f"meat_probe_{n}",
        translation_key=f"meat_probe_{n}",
        native_unit_of_measurement=UnitOfTemperature.FAHRENHEIT,
        device_class=SensorDeviceClass.TEMPERATURE,
        state_class=SensorStateClass.MEASUREMENT,
    )


def meat_probe_enabled(data: dict, n: int) -> bool:
    """True when the controller reports meat probe jack ``n`` (1-4) enabled."""
    flags = data.get("meat_probe_en")
    if not isinstance(flags, list) or n > len(flags):
        return False
    return bool(flags[n - 1])


def meat_probe_reading(data: dict, n: int) -> float | None:
    """Latest temperature for jack ``n``; the controller omits dead probes."""
    rows = data.get("meat_probes")
    if not isinstance(rows, list):
        return None
    for row in rows:
        if isinstance(row, dict) and row.get("probe_id") == f"meat{n}":
            value = row.get("temp_f")
            if isinstance(value, bool) or not isinstance(value, (int, float)):
                return None
            return float(value)
    return None


PELLET_SENSORS: tuple[SensorEntityDescription, ...] = (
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
)


def firepot_enabled(data: dict) -> bool | None:
    """Fire pot thermocouple flag from the controller, None when not reported."""
    value = data.get("firepot_tc")
    return None if value is None else bool(value)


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

    pellet_added = False

    def _device_id() -> str:
        return entry.unique_id or coordinator.device_id or entry.entry_id

    @callback
    def _sync_pellet_sensors() -> None:
        nonlocal pellet_added
        if pellet_level_hardware_available(coordinator.data):
            if pellet_added:
                return
            new = []
            for description in PELLET_SENSORS:
                entity = ChainSmokerSensorEntity(coordinator, description)
                apply_chain_smoker_entity_id(entity, "sensor")
                new.append(entity)
            async_add_entities(new)
            pellet_added = True
            return
        drop_pellet_level_entities(hass, device_id=_device_id())

    known: set[int] = set()

    @callback
    def _add_enabled_probes() -> None:
        new: list[ChainSmokerSensorEntity] = []
        for n in range(1, MEAT_PROBE_COUNT + 1):
            if n in known or not meat_probe_enabled(coordinator.data, n):
                continue
            known.add(n)
            entity = ChainSmokerSensorEntity(coordinator, meat_probe_description(n))
            apply_chain_smoker_entity_id(entity, "sensor")
            new.append(entity)
        if new:
            async_add_entities(new)

    _add_enabled_probes()
    _sync_pellet_sensors()
    entry.async_on_unload(coordinator.async_add_listener(_add_enabled_probes))
    entry.async_on_unload(coordinator.async_add_listener(_sync_pellet_sensors))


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
            # Exists whenever the grill reports a fire pot temperature, whether
            # or not the sensor is enabled; the switch carries the enabled flag.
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
        if key == "wifi_signal":
            value = data.get("rssi")
            if isinstance(value, bool) or not isinstance(value, (int, float)):
                return None
            return value
        if key == "recipe_status":
            recipe = data.get("recipe")
            if isinstance(recipe, dict):
                status = recipe.get("status")
                return str(status) if status else None
            return None
        if key.startswith("meat_probe_"):
            return meat_probe_reading(data, int(key.rsplit("_", 1)[1]))
        return None

    @property
    def extra_state_attributes(self) -> dict | None:
        data = self.coordinator.data
        key = self.entity_description.key
        if key == "firepot_temperature":
            enabled = firepot_enabled(data)
            return {} if enabled is None else {"sensor_enabled": enabled}
        if key.startswith("meat_probe_"):
            n = int(key.rsplit("_", 1)[1])
            names = data.get("probe_names")
            label = names[n - 1] if isinstance(names, list) and n <= len(names) else None
            attrs: dict = {"jack": f"P{n}"}
            if label:
                attrs["probe_name"] = label
            cal = data.get("meat_probe_cal_f")
            if isinstance(cal, list) and n <= len(cal):
                attrs["calibration_f"] = cal[n - 1]
            return attrs
        if key == "recipe_status":
            recipe = data.get("recipe")
            if not isinstance(recipe, dict):
                return None
            keep = ("name", "step_index", "step_count", "remaining_s", "suspended")
            return {k: recipe[k] for k in keep if k in recipe}
        return None