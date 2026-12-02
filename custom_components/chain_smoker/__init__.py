"""Set up Chain Smoker from a config entry."""

from __future__ import annotations

import logging

from homeassistant.config_entries import ConfigEntry
from homeassistant.const import CONF_HOST, Platform
from homeassistant.core import HomeAssistant
from homeassistant.helpers import config_validation as cv

from .const import (
    CONF_MQTT_PASSWORD,
    CONF_MQTT_PORT,
    CONF_MQTT_USERNAME,
    CONF_USE_TLS,
    CONF_VERIFY_TLS,
    DEFAULT_LAN_MQTT_PASSWORD,
    DEFAULT_LAN_MQTT_PORT,
    DEFAULT_LAN_MQTT_USERNAME,
    DOMAIN,
    LEGACY_CONF_WS_PORT,
)
from .coordinator import ChainSmokerCoordinator
from .dashboard import async_remove_dashboard_for_entry, async_schedule_dashboard
from .mqtt_client import ChainSmokerMqttClient
from .panel import async_register_panel, async_unregister_panel
from .ws_api import async_setup as async_setup_ws_api
from .registry import (
    async_cleanup_leftover_devices,
    async_migrate_entity_ids,
    async_remove_config_entry_device,
)

_LOGGER = logging.getLogger(__name__)

CONFIG_SCHEMA = cv.config_entry_only_config_schema(DOMAIN)


async def async_setup(hass: HomeAssistant, config: dict) -> bool:
    """Register shared Lovelace helpers (adjust-setpoint script)."""
    from .dashboard_assets import async_ensure_adjust_setpoint_script

    async def _ensure_script() -> None:
        await async_ensure_adjust_setpoint_script(hass)

    hass.async_create_background_task(
        _ensure_script(), "chain_smoker_adjust_setpoint_script"
    )
    async_setup_ws_api(hass)

    async def _load_recipes() -> None:
        from .recipes_store import async_get_recipes_store

        await async_get_recipes_store(hass)

    hass.async_create_background_task(_load_recipes(), "chain_smoker_recipes_store")

    async def _portal_recipes() -> None:
        from .portal_recipes import async_setup_portal_recipes

        await async_setup_portal_recipes(hass)

    hass.async_create_background_task(_portal_recipes(), "chain_smoker_portal_recipes")

    async def _load_alerts() -> None:
        from .alerts_store import async_get_alerts_store

        await async_get_alerts_store(hass)

    hass.async_create_background_task(_load_alerts(), "chain_smoker_alerts_store")
    await async_register_panel(hass)
    return True


PLATFORMS = [
    Platform.SENSOR,
    Platform.BINARY_SENSOR,
    Platform.NUMBER,
    Platform.SELECT,
    Platform.SWITCH,
]


async def async_migrate_entry(hass: HomeAssistant, config_entry: ConfigEntry) -> bool:
    """Migrate WebSocket (v1) entries to on-grill MQTT (v2)."""
    if config_entry.version >= 2:
        return True
    data = {**config_entry.data}
    data.pop(LEGACY_CONF_WS_PORT, None)
    data.setdefault(CONF_MQTT_PORT, DEFAULT_LAN_MQTT_PORT)
    data.setdefault(CONF_MQTT_USERNAME, DEFAULT_LAN_MQTT_USERNAME)
    data.setdefault(CONF_MQTT_PASSWORD, DEFAULT_LAN_MQTT_PASSWORD)
    data.setdefault(CONF_USE_TLS, False)
    data.setdefault(CONF_VERIFY_TLS, True)
    hass.config_entries.async_update_entry(config_entry, data=data, version=2)
    return True


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    host = entry.data[CONF_HOST]
    port = int(entry.data.get(CONF_MQTT_PORT, DEFAULT_LAN_MQTT_PORT))
    username = entry.data.get(CONF_MQTT_USERNAME, DEFAULT_LAN_MQTT_USERNAME)
    password = entry.data.get(CONF_MQTT_PASSWORD, DEFAULT_LAN_MQTT_PASSWORD)
    use_tls = bool(entry.data.get(CONF_USE_TLS, False))
    verify_tls = entry.data.get(CONF_VERIFY_TLS, True)

    from .alerts import ChainSmokerAlertEngine
    from .alerts_store import async_get_alerts_store

    coordinator = ChainSmokerCoordinator(hass, entry, mqtt_client=None)  # type: ignore[arg-type]
    alerts_store = await async_get_alerts_store(hass)
    alert_engine = ChainSmokerAlertEngine(hass, entry, coordinator, alerts_store)
    coordinator.attach_alert_engine(alert_engine)
    mqtt_client = ChainSmokerMqttClient(
        hass,
        host,
        port,
        username,
        password,
        use_tls=use_tls,
        verify_tls=bool(verify_tls),
        on_message=coordinator.handle_message,
        on_alert=alert_engine.handle_alert_topic,
        on_connected=coordinator.handle_connected,
    )
    coordinator.mqtt = mqtt_client

    await coordinator.async_config_entry_first_refresh()
    hass.data.setdefault(DOMAIN, {})[entry.entry_id] = coordinator
    hass.data[DOMAIN].setdefault("alerts", {})[entry.entry_id] = alert_engine

    mqtt_client.start()
    await hass.config_entries.async_forward_entry_setups(entry, PLATFORMS)
    async_migrate_entity_ids(hass, entry)
    async_cleanup_leftover_devices(hass, entry)
    async_schedule_dashboard(hass, entry)
    await async_register_panel(hass)
    return True


async def async_unload_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    coordinator: ChainSmokerCoordinator | None = hass.data.get(DOMAIN, {}).get(
        entry.entry_id
    )
    alerts = hass.data.get(DOMAIN, {}).get("alerts")
    if isinstance(alerts, dict):
        alerts.pop(entry.entry_id, None)
    if coordinator is not None:
        await coordinator.async_shutdown()
        if coordinator.mqtt is not None:
            await coordinator.mqtt.stop()
    if unload_ok := await hass.config_entries.async_unload_platforms(entry, PLATFORMS):
        hass.data[DOMAIN].pop(entry.entry_id, None)
    if not hass.config_entries.async_entries(DOMAIN):
        await async_unregister_panel(hass)
    return unload_ok


async def async_remove_entry(hass: HomeAssistant, entry: ConfigEntry) -> None:
    await async_remove_dashboard_for_entry(hass, entry)
