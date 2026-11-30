"""Switch platform."""

from __future__ import annotations

from typing import Any

from homeassistant.components.switch import SwitchEntity, SwitchEntityDescription
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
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
    for entity in entities:
        apply_chain_smoker_entity_id(entity, "switch")
    async_add_entities(entities)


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
