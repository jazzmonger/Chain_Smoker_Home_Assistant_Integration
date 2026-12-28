"""Data coordinator for on-grill MQTT push updates."""

from __future__ import annotations

import logging
from collections.abc import Callable
from datetime import datetime, timedelta
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from .alerts import ChainSmokerAlertEngine

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.event import async_track_time_interval
from homeassistant.helpers.update_coordinator import DataUpdateCoordinator

from .const import DOMAIN, LIVE_SNAPSHOT_MAX_AGE_S
from .mqtt_client import ChainSmokerMqttClient
from .protocol import parse_status
from .temp_history import TempHistoryBuffer

_LOGGER = logging.getLogger(__name__)


class ChainSmokerCoordinator(DataUpdateCoordinator[dict[str, Any]]):
    """Holds the latest live snapshot from the grill MQTT broker."""

    config_entry: ConfigEntry

    def __init__(
        self,
        hass: HomeAssistant,
        entry: ConfigEntry,
        mqtt_client: ChainSmokerMqttClient | None,
    ) -> None:
        super().__init__(
            hass,
            _LOGGER,
            name=DOMAIN,
            update_interval=None,
        )
        self.config_entry = entry
        self.mqtt = mqtt_client
        self.connected = False
        self.last_message_at: datetime | None = None
        self._device_id: str | None = None
        self._unsub_stale: Callable[[], None] | None = None
        self._alert_engine: ChainSmokerAlertEngine | None = None
        self.temp_history = TempHistoryBuffer()

    async def async_config_entry_first_refresh(self) -> None:
        """Push integration: seed empty data without polling."""
        self.async_set_updated_data({})
        self._unsub_stale = async_track_time_interval(
            self.hass,
            self._async_refresh_availability,
            timedelta(seconds=5),
        )

    async def async_shutdown(self) -> None:
        if self._unsub_stale is not None:
            self._unsub_stale()
            self._unsub_stale = None

    @property
    def device_id(self) -> str | None:
        return self._device_id or self.data.get("device_id")

    @property
    def link_ok(self) -> bool:
        """Session healthy and a recent cst/live snapshot (grill ~5s cadence)."""
        mqtt = self.mqtt
        if mqtt is None or not mqtt.session_ok:
            return False
        if self.last_message_at is None:
            return False
        age = (datetime.now() - self.last_message_at).total_seconds()
        return age <= LIVE_SNAPSHOT_MAX_AGE_S

    @callback
    def _async_refresh_availability(self, _now: datetime) -> None:
        """Re-evaluate entity availability when snapshots go stale without new state."""
        self.async_update_listeners()

    @callback
    def handle_message(self, message: dict[str, Any]) -> None:
        parsed = parse_status(message)
        if parsed.get("device_id"):
            self._device_id = str(parsed["device_id"])

        self.last_message_at = datetime.now()
        self.temp_history.record(parsed)
        self.async_set_updated_data(parsed)
        if self._alert_engine is not None:
            self._alert_engine.handle_live(parsed)
        display = parsed.get("smoker_display_name")
        if display:
            self.hass.async_create_task(
                self._async_sync_display_name(str(display))
            )

    async def _async_sync_display_name(self, display_name: str) -> None:
        from .registry import async_sync_controller_display_name

        await async_sync_controller_display_name(
            self.hass, self.config_entry, display_name
        )

    @callback
    def handle_connected(self, connected: bool) -> None:
        self.connected = connected
        self.async_update_listeners()

    def attach_alert_engine(self, engine: ChainSmokerAlertEngine) -> None:
        self._alert_engine = engine

    async def async_send(self, payload: dict[str, Any]) -> None:
        if self.mqtt is None:
            raise ConnectionError("MQTT client not initialized")
        await self.mqtt.publish_command(payload)
