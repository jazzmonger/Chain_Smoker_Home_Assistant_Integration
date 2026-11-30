"""Select platform."""

from __future__ import annotations

from homeassistant.components.select import SelectEntity, SelectEntityDescription
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddEntitiesCallback

from .const import COOK_MODE_OPTIONS, DOMAIN, P_LEVEL_OPTIONS
from .coordinator import ChainSmokerCoordinator
from .entity import ChainSmokerEntity, apply_chain_smoker_entity_id
from .protocol import build_command


async def async_setup_entry(
    hass: HomeAssistant,
    entry: ConfigEntry,
    async_add_entities: AddEntitiesCallback,
) -> None:
    coordinator: ChainSmokerCoordinator = hass.data[DOMAIN][entry.entry_id]
    entities = [
        ChainSmokerCookModeSelect(coordinator),
        ChainSmokerPLevelSelect(coordinator),
    ]
    apply_chain_smoker_entity_id(entities[0], "select")
    apply_chain_smoker_entity_id(entities[1], "select")
    async_add_entities(entities)


class ChainSmokerCookModeSelect(ChainSmokerEntity, SelectEntity):
    """Heat / Smoke / Off selection."""

    _attr_translation_key = "cook_mode"
    _attr_options = COOK_MODE_OPTIONS

    def __init__(self, coordinator: ChainSmokerCoordinator) -> None:
        super().__init__(
            coordinator,
            SelectEntityDescription(key="cook_mode", translation_key="cook_mode"),
        )

    @property
    def current_option(self) -> str | None:
        mode = self.coordinator.data.get("cook_mode")
        if mode in COOK_MODE_OPTIONS:
            return str(mode)
        return None

    async def async_select_option(self, option: str) -> None:
        payload = build_command(cook_mode=option)
        if option == "Off":
            payload["go"] = False
        else:
            payload["go"] = True
        await self.coordinator.async_send(payload)


class ChainSmokerPLevelSelect(ChainSmokerEntity, SelectEntity):
    """Smoke P-level dosing."""

    _attr_translation_key = "p_select"
    _attr_options = P_LEVEL_OPTIONS

    def __init__(self, coordinator: ChainSmokerCoordinator) -> None:
        super().__init__(
            coordinator,
            SelectEntityDescription(key="p_select", translation_key="p_select"),
        )

    @property
    def current_option(self) -> str | None:
        level = self.coordinator.data.get("p_level")
        if level in P_LEVEL_OPTIONS:
            return str(level)
        return None

    async def async_select_option(self, option: str) -> None:
        await self.coordinator.async_send(build_command(p_level=option))
