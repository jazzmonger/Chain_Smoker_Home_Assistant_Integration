"""Shared entity helpers."""

from __future__ import annotations

from homeassistant.helpers.device_registry import DeviceInfo
from homeassistant.helpers.entity import EntityDescription
from homeassistant.helpers.update_coordinator import CoordinatorEntity

from .const import DOMAIN, MANUFACTURER, MODEL, PANEL_FRONTEND_PATH
from .coordinator import ChainSmokerCoordinator
from .entity_ids import format_entity_id


def apply_chain_smoker_entity_id(entity: ChainSmokerEntity, domain: str) -> None:
    """Pin entity_id to chain_smoker_XXXXXX_<key> before registry create."""
    entry = entity.coordinator.config_entry
    device_id = entry.unique_id or entity.coordinator.device_id or entry.entry_id
    key = entity.entity_description.key
    entity.entity_id = format_entity_id(domain, device_id, key)


class ChainSmokerEntity(CoordinatorEntity[ChainSmokerCoordinator]):
    """Base for Chain Smoker entities."""

    _attr_has_entity_name = True

    def __init__(
        self,
        coordinator: ChainSmokerCoordinator,
        description: EntityDescription,
    ) -> None:
        super().__init__(coordinator)
        self.entity_description = description
        entry = coordinator.config_entry
        self._entry_id = entry.entry_id
        device_id = entry.unique_id or coordinator.device_id or entry.entry_id
        self._attr_unique_id = f"{device_id}_{description.key}"
        if description.translation_key:
            self._attr_translation_key = description.translation_key

    @property
    def device_info(self) -> DeviceInfo:
        data = self.coordinator.data
        name = data.get("smoker_display_name") or self.coordinator.config_entry.title
        device_id = (
            self.coordinator.config_entry.unique_id
            or self.coordinator.device_id
            or self._entry_id
        )
        return DeviceInfo(
            identifiers={(DOMAIN, device_id)},
            name=name,
            manufacturer=MANUFACTURER,
            model=MODEL,
            sw_version=data.get("fw"),
            hw_version=data.get("hw_revision"),
            configuration_url=(
                f"homeassistant://{PANEL_FRONTEND_PATH}?entry_id={self._entry_id}"
            ),
        )

    @property
    def available(self) -> bool:
        return self.coordinator.link_ok
