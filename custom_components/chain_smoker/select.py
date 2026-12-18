"""Select platform."""

from __future__ import annotations

from homeassistant.components.select import SelectEntity, SelectEntityDescription
from homeassistant.config_entries import ConfigEntry
from homeassistant.const import EntityCategory
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddEntitiesCallback
from homeassistant.helpers.restore_state import RestoreEntity

from .const import (
    COOK_MODE_OPTIONS,
    DASHBOARD_THEME_OPTIONS,
    DOMAIN,
    P_LEVEL_OPTIONS,
)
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
        ChainSmokerDashboardThemeSelect(coordinator),
    ]
    for entity in entities:
        apply_chain_smoker_entity_id(entity, "select")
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


class ChainSmokerDashboardThemeSelect(ChainSmokerEntity, RestoreEntity, SelectEntity):
    """Modern or Classic layout for this controller's dashboard.

    Stored by Home Assistant like any other select. It does not send a grill command.
    """

    _attr_translation_key = "dashboard_theme"
    _attr_options = list(DASHBOARD_THEME_OPTIONS)
    _attr_icon = "mdi:palette-outline"
    _attr_entity_category = EntityCategory.CONFIG
    _attr_current_option = DASHBOARD_THEME_OPTIONS[0]

    def __init__(self, coordinator: ChainSmokerCoordinator) -> None:
        super().__init__(
            coordinator,
            SelectEntityDescription(
                key="dashboard_theme",
                translation_key="dashboard_theme",
                entity_category=EntityCategory.CONFIG,
            ),
        )

    @property
    def available(self) -> bool:
        return True

    async def async_added_to_hass(self) -> None:
        await super().async_added_to_hass()
        last = await self.async_get_last_state()
        if last is not None and last.state in DASHBOARD_THEME_OPTIONS:
            self._attr_current_option = last.state

    async def async_select_option(self, option: str) -> None:
        if option not in DASHBOARD_THEME_OPTIONS:
            return
        self._attr_current_option = option
        self.async_write_ha_state()
