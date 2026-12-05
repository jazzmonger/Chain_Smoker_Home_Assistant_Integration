"""Switch platform."""

from __future__ import annotations

from typing import Any

from homeassistant.components.switch import SwitchEntity, SwitchEntityDescription
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import DOMAIN
from .coordinator import ChainSmokerCoordinator
from .entity import ChainSmokerEntity, apply_chain_smoker_entity_id
from .protocol import build_command

SWITCHES: tuple[tuple[str, str, str], ...] = (
    ("system_on_off", "system_on_off", "go"),
    ("auger", "auger", "manual_auger"),
    ("fan", "fan", "fan_on"),
    ("hotrod", "hotrod", "manual_hotrod"),
)


def _output_state(data: dict[str, Any], key: str) -> bool | None:
    """Match phone app badges: real outputs first, manual hold only if output key absent."""
    if key == "go":
        value = data.get("go")
    elif key == "fan":
        if "fan_on" in data:
            value = data.get("fan_on")
        else:
            value = data.get("manual_fan")
    elif key == "auger":
        if "auger_on" in data or "prime_active" in data:
            value = bool(data.get("auger_on")) or bool(data.get("prime_active"))
        else:
            value = data.get("manual_auger")
    elif key == "hotrod":
        if "hotrod_on" in data:
            value = data.get("hotrod_on")
        else:
            value = data.get("manual_hotrod")
    else:
        value = data.get(key)
    if value is None:
        return None
    return bool(value)


def _manual_hold(data: dict[str, Any], key: str) -> bool | None:
    if key == "fan":
        if "manual_fan" not in data:
            return None
        return bool(data.get("manual_fan"))
    if key == "auger":
        if "manual_auger" not in data:
            return None
        return bool(data.get("manual_auger"))
    if key == "hotrod":
        if "manual_hotrod" not in data:
            return None
        return bool(data.get("manual_hotrod"))
    return None


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
) -> None:
    coordinator: ChainSmokerCoordinator = hass.data[DOMAIN][entry.entry_id]
    entities = [
        ChainSmokerSwitchEntity(coordinator, key, translation_key, field)
        for key, translation_key, field in SWITCHES
    ]
    entities.append(FirepotSensorSwitch(coordinator))
    for entity in entities:
        apply_chain_smoker_entity_id(entity, "switch")
    async_add_entities(entities)
    _drop_retired_firepot_binary_sensor(hass, coordinator)


def _drop_retired_firepot_binary_sensor(
    hass: HomeAssistant, coordinator: ChainSmokerCoordinator
) -> None:
    """2.5.16 shipped a read-only binary sensor; the switch replaces it."""
    entry = coordinator.config_entry
    device_id = entry.unique_id or coordinator.device_id or entry.entry_id
    registry = er.async_get(hass)
    entity_id = registry.async_get_entity_id(
        "binary_sensor", DOMAIN, f"{device_id}_firepot_sensor"
    )
    if entity_id:
        registry.async_remove(entity_id)


class ChainSmokerSwitchEntity(ChainSmokerEntity, SwitchEntity):
    """Cook power and manual actuator holds."""

    def __init__(
        self,
        coordinator: ChainSmokerCoordinator,
        key: str,
        translation_key: str,
        command_field: str,
    ) -> None:
        super().__init__(
            coordinator,
            SwitchEntityDescription(key=key, translation_key=translation_key),
        )
        self._command_field = command_field
        self._entity_key = key

    @property
    def is_on(self) -> bool | None:
        if self._command_field == "go":
            value = self.coordinator.data.get("go")
            if value is None:
                return None
            return bool(value)
        return _output_state(self.coordinator.data, self._entity_key)

    @property
    def extra_state_attributes(self) -> dict[str, Any] | None:
        if self._entity_key not in ("fan", "auger", "hotrod"):
            return None
        hold = _manual_hold(self.coordinator.data, self._entity_key)
        if hold is None:
            return None
        return {"manual_hold": hold}

    async def async_turn_on(self, **kwargs) -> None:
        if self._command_field == "go":
            mode = self.coordinator.data.get("cook_mode")
            payload = build_command(go=True)
            if mode in ("Heat", "Smoke"):
                payload["cook_mode"] = mode
            await self.coordinator.async_send(payload)
            return
        await self.coordinator.async_send(build_command(**{self._command_field: True}))

    async def async_turn_off(self, **kwargs) -> None:
        if self._command_field == "go":
            await self.coordinator.async_send(build_command(go=False))
            return
        await self.coordinator.async_send(build_command(**{self._command_field: False}))


class FirepotSensorSwitch(ChainSmokerEntity, SwitchEntity):
    """Fire pot thermocouple on/off, as the phone app's firepot_tc setting.

    The state is only what the grill reports (``firepot_tc``). Turning it on or
    off sends the setting; the switch changes when the grill echoes it back.
    Available whenever the grill reports the flag or a fire pot temperature,
    since either means a sensor is present.
    """

    def __init__(self, coordinator: ChainSmokerCoordinator) -> None:
        super().__init__(
            coordinator,
            SwitchEntityDescription(
                key="firepot_sensor",
                translation_key="firepot_sensor",
            ),
        )

    @property
    def available(self) -> bool:
        if not self.coordinator.link_ok:
            return False
        return firepot_sensor_present(self.coordinator.data)

    @property
    def is_on(self) -> bool | None:
        value = self.coordinator.data.get("firepot_tc")
        return None if value is None else bool(value)

    async def async_turn_on(self, **kwargs) -> None:
        await self.coordinator.async_send({"firepot_tc": True})

    async def async_turn_off(self, **kwargs) -> None:
        await self.coordinator.async_send({"firepot_tc": False})


def firepot_sensor_present(data: dict[str, Any]) -> bool:
    """The grill reports the enable flag or a fire pot temperature."""
    if data.get("firepot_tc") is not None:
        return True
    value = data.get("firepot_f")
    return isinstance(value, (int, float)) and not isinstance(value, bool)
