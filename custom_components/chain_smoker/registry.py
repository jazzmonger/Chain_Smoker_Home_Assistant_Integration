"""Entity registry migration and device naming."""

from __future__ import annotations

import logging

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant
from homeassistant.helpers import device_registry as dr
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.device_registry import DeviceEntry

from .const import CONF_CREATE_DASHBOARD, DEFAULT_CREATE_DASHBOARD, DOMAIN
from .entity_ids import (
    entity_key_from_unique_id,
    format_entity_id,
)
from .entity_ids import dashboard_sidebar_title as sidebar_title

_LOGGER = logging.getLogger(__name__)


def async_migrate_entity_ids(hass: HomeAssistant, entry: ConfigEntry) -> None:
    """Rename registry entity_ids to chain_smoker_XXXXXX_key when safe."""
    device_id = entry.unique_id
    if not device_id:
        return
    registry = er.async_get(hass)
    for ent in er.async_entries_for_config_entry(registry, entry.entry_id):
        if ent.platform != DOMAIN:
            continue
        key = entity_key_from_unique_id(device_id, ent.unique_id)
        if not key:
            continue
        target = format_entity_id(ent.domain, device_id, key)
        if ent.entity_id == target:
            continue
        if registry.async_get(target) is not None:
            _LOGGER.warning(
                "Cannot migrate %s -> %s (target exists); rename manually or remove conflict",
                ent.entity_id,
                target,
            )
            continue
        _LOGGER.info("Migrating entity_id %s -> %s", ent.entity_id, target)
        registry.async_update_entity(ent.entity_id, new_entity_id=target)


def async_update_controller_device_name(
    hass: HomeAssistant, entry: ConfigEntry, display_name: str | None
) -> None:
    """Keep device registry name aligned with smoker_display_name."""
    device_id = entry.unique_id
    if not device_id or not display_name:
        return
    name = str(display_name).strip()
    if not name:
        return
    dev_reg = dr.async_get(hass)
    device = _grill_device(dev_reg, entry, device_id)
    if device is None:
        return
    if device.name == name:
        return
    dev_reg.async_update_device(device.id, name=name)


async def async_sync_controller_display_name(
    hass: HomeAssistant, entry: ConfigEntry, display_name: str | None
) -> None:
    """Update device name and dashboard sidebar title when the grill reports a new name."""
    from .dashboard import async_update_dashboard_title

    async_update_controller_device_name(hass, entry, display_name)
    if not display_name or not entry.options.get(
        CONF_CREATE_DASHBOARD, DEFAULT_CREATE_DASHBOARD
    ):
        return
    title = sidebar_title(display_name)
    await async_update_dashboard_title(hass, entry, title)


def _grill_device(
    dev_reg: dr.DeviceRegistry, entry: ConfigEntry, device_id: str
) -> dr.DeviceEntry | None:
    """Device for this grill (HA 2026.11: scoped by config entry)."""
    identifier = (DOMAIN, device_id)
    if hasattr(dev_reg, "async_get_device_by_identifier"):
        return dev_reg.async_get_device_by_identifier(identifier, entry.entry_id)
    return dev_reg.async_get_device(identifiers={identifier})


def _devices_for_entry(dev_reg: dr.DeviceRegistry, entry_id: str) -> list[dr.DeviceEntry]:
    """Devices linked to a config entry (HA 2026.11: async_get_devices needs identifiers)."""
    if hasattr(dr, "async_entries_for_config_entry"):
        return dr.async_entries_for_config_entry(dev_reg, entry_id)
    return [
        device
        for device in dev_reg.devices.values()
        if entry_id in device.config_entries
    ]


def _entities_on_device(
    ent_reg: er.EntityRegistry, device_registry_id: str
) -> list[er.RegistryEntry]:
    return [
        ent
        for ent in ent_reg.entities.values()
        if ent.device_id == device_registry_id
    ]


def is_live_grill_device(device: DeviceEntry, entry: ConfigEntry) -> bool:
    """True when this device is the active grill for the config entry."""
    device_id = entry.unique_id
    if not device_id:
        return False
    return (DOMAIN, device_id) in device.identifiers


def async_cleanup_leftover_devices(hass: HomeAssistant, entry: ConfigEntry) -> None:
    """Drop empty devices linked to this entry (legacy entry_id shells)."""
    dev_reg = dr.async_get(hass)
    ent_reg = er.async_get(hass)
    for device in _devices_for_entry(dev_reg, entry.entry_id):
        if is_live_grill_device(device, entry):
            continue
        if _entities_on_device(ent_reg, device.id):
            continue
        _LOGGER.info(
            "Removing empty Chain Smoker device %r (%s)",
            device.name,
            device.id,
        )
        dev_reg.async_remove_device(device.id)


async def async_remove_config_entry_device(
    hass: HomeAssistant, entry: ConfigEntry, device: DeviceEntry
) -> bool:
    """Allow the UI to remove any grill device.

    Each grill is its own config entry. Returning True lets Home Assistant
    drop the device; if this is that entry's live grill we also remove the
    config entry so the coordinator cannot recreate it on the next refresh.

    A live grill on the LAN may show up again through zeroconf discovery or
    a manual add. A stale or offline grill stays gone.
    """
    if is_live_grill_device(device, entry):
        hass.async_create_task(
            hass.config_entries.async_remove(entry.entry_id),
            name=f"chain_smoker_remove_entry_{entry.entry_id}",
        )
    return True
