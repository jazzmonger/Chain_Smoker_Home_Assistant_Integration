"""Diagnostics support."""

from __future__ import annotations

from typing import Any

from homeassistant.components.diagnostics import async_redact_data
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant

from .const import CONF_MQTT_PASSWORD, DOMAIN

REDACT = {"wifi_ssid", "childproof_pin", CONF_MQTT_PASSWORD}


async def async_get_config_entry_diagnostics(
    hass: HomeAssistant, entry: ConfigEntry
) -> dict[str, Any]:
    coordinator = hass.data[DOMAIN][entry.entry_id]
    mqtt = coordinator.mqtt
    last_age = None
    if coordinator.last_message_at is not None:
        from datetime import datetime

        last_age = (
            datetime.now() - coordinator.last_message_at
        ).total_seconds()
    return {
        "entry": async_redact_data(entry.data, REDACT),
        "connected": coordinator.connected,
        "link_ok": coordinator.link_ok,
        "session_ok": mqtt.session_ok if mqtt else False,
        "paho_thread_alive": mqtt.worker_thread_alive if mqtt else False,
        "last_snapshot_age_s": last_age,
        "device_id": coordinator.device_id,
        "last_message_at": (
            coordinator.last_message_at.isoformat()
            if coordinator.last_message_at
            else None
        ),
        "data_keys": sorted(coordinator.data.keys()),
        "snapshot": async_redact_data(coordinator.data, REDACT),
    }
