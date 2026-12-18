"""Portal sign-in state on each grill device (diagnostic, no secrets)."""

from __future__ import annotations

from datetime import datetime
from typing import Any

from homeassistant.components.binary_sensor import (
    BinarySensorDeviceClass,
    BinarySensorEntity,
    BinarySensorEntityDescription,
)
from homeassistant.components.sensor import (
    SensorDeviceClass,
    SensorEntity,
    SensorEntityDescription,
)
from homeassistant.const import EntityCategory
from homeassistant.core import callback
from homeassistant.helpers.dispatcher import async_dispatcher_connect

from .coordinator import ChainSmokerCoordinator
from .entity import ChainSmokerEntity
from .portal_account_store import async_get_portal_account_store
from .portal_status import SIGNAL_PORTAL_STATUS, get_portal_status

STATE_SIGNED_IN = "signed_in"
STATE_SIGNED_OUT = "signed_out"

PORTAL_CONNECTED = BinarySensorEntityDescription(
    key="portal_connected",
    translation_key="portal_connected",
    device_class=BinarySensorDeviceClass.CONNECTIVITY,
    entity_category=EntityCategory.DIAGNOSTIC,
)
PORTAL_ACCOUNT = SensorEntityDescription(
    key="portal_account",
    translation_key="portal_account",
    entity_category=EntityCategory.DIAGNOSTIC,
)
PORTAL_LAST_SYNC = SensorEntityDescription(
    key="portal_last_sync",
    translation_key="portal_last_sync",
    device_class=SensorDeviceClass.TIMESTAMP,
    entity_category=EntityCategory.DIAGNOSTIC,
)


class _PortalStatusMixin(ChainSmokerEntity):
    """Follows the saved portal session, not the grill link."""

    @property
    def available(self) -> bool:
        return True

    def _portal(self) -> dict[str, Any]:
        return get_portal_status(self.hass).snapshot()

    async def async_added_to_hass(self) -> None:
        await super().async_added_to_hass()

        await async_get_portal_account_store(self.hass)

        @callback
        def _refresh() -> None:
            self.async_write_ha_state()

        self.async_on_remove(
            async_dispatcher_connect(self.hass, SIGNAL_PORTAL_STATUS, _refresh)
        )


class PortalConnectedBinarySensor(_PortalStatusMixin, BinarySensorEntity):
    entity_description: BinarySensorEntityDescription

    def __init__(self, coordinator: ChainSmokerCoordinator) -> None:
        super().__init__(coordinator, PORTAL_CONNECTED)

    @property
    def is_on(self) -> bool | None:
        return self._portal()["connected"]

    @property
    def extra_state_attributes(self) -> dict[str, Any]:
        snap = self._portal()
        return {
            "last_sync": snap["last_ok"],
            "detail": snap["error"],
        }


class PortalAccountSensor(_PortalStatusMixin, SensorEntity):
    entity_description: SensorEntityDescription
    _attr_device_class = SensorDeviceClass.ENUM
    _attr_options = [STATE_SIGNED_IN, STATE_SIGNED_OUT]

    def __init__(self, coordinator: ChainSmokerCoordinator) -> None:
        super().__init__(coordinator, PORTAL_ACCOUNT)

    @property
    def native_value(self) -> str:
        return STATE_SIGNED_IN if self._portal()["has_session"] else STATE_SIGNED_OUT


class PortalLastSyncSensor(_PortalStatusMixin, SensorEntity):
    entity_description: SensorEntityDescription

    def __init__(self, coordinator: ChainSmokerCoordinator) -> None:
        super().__init__(coordinator, PORTAL_LAST_SYNC)

    @property
    def native_value(self) -> datetime | None:
        raw = self._portal()["last_ok"]
        return datetime.fromisoformat(raw) if raw else None