"""Constants for the Chain Smoker Home Assistant integration."""

from __future__ import annotations

DOMAIN = "chain_smoker"

# On-grill broker (see includes/cs1pot_local_mqtt.h, apps/cst_1pot/lib/grill_mqtt.dart).
DEFAULT_MQTT_PORT = 1883
DEFAULT_MQTT_USERNAME = "chainsmoker"
DEFAULT_MQTT_PASSWORD = "smokestuff"

# Single connection alias (Dart GrillMqtt.lanUsername / lanPassword).
DEFAULT_LAN_MQTT_PORT = DEFAULT_MQTT_PORT
DEFAULT_LAN_MQTT_USERNAME = DEFAULT_MQTT_USERNAME
DEFAULT_LAN_MQTT_PASSWORD = DEFAULT_MQTT_PASSWORD

LIVE_TOPIC = "cst/live"
ALERT_TOPIC = "cst/alert"
CMD_TOPIC = "cst/cmd"

CONF_MQTT_PORT = "mqtt_port"
CONF_MQTT_USERNAME = "mqtt_username"
CONF_MQTT_PASSWORD = "mqtt_password"
CONF_USE_TLS = "use_tls"
CONF_VERIFY_TLS = "verify_tls"

# Legacy v1 config (WebSocket); migrated automatically.
LEGACY_CONF_WS_PORT = "ws_port"

ZEROCONF_SERVICE_TYPE = "_cst1pot._tcp.local."

SETPOINT_MIN_F = 140.0
SETPOINT_MAX_F = 450.0

COOK_MODE_OPTIONS = ["Off", "Heat", "Smoke"]
P_LEVEL_OPTIONS = ["P0", "P1", "P2", "P3", "P4", "Adaptive"]

MANUFACTURER = "Venture Crossing"
MODEL = "Chain Smoker"

# On-grill MQTT session (matches stable HA client id Jeff runs in production).
MQTT_CLIENT_ID = "homeassistant_cst1pot_grill"
MQTT_PROBE_CLIENT_ID = "homeassistant_cst1pot_grill_probe"
MQTT_KEEPALIVE_S = 30
MQTT_RECONNECT_MIN_S = 3
MQTT_RECONNECT_MAX_S = 90
MQTT_SUPERVISOR_INTERVAL_S = 5
# Grill publishes cst/live about every 5s (see kLocalMqttLiveIntervalMs).
LIVE_SNAPSHOT_MAX_AGE_S = 15

# Dashboard theme select (Modern / Classic). Values match the README dashboard YAML.
DASHBOARD_THEME_MODERN = "Modern"
DASHBOARD_THEME_CLASSIC = "Classic"
DASHBOARD_THEME_OPTIONS = (DASHBOARD_THEME_MODERN, DASHBOARD_THEME_CLASSIC)

CONF_PORTAL_EMAIL = "portal_email"
CONF_PORTAL_PASSWORD = "portal_password"
CONF_PORTAL_URL = "portal_url"
CONF_PORTAL_SIGN_OUT = "portal_sign_out"

# Phone/command frame limit (2CPU UART path; see smoker-operation gospel).
CMD_PAYLOAD_MAX_BYTES = 1280

DEFAULT_PORTAL_URL = "https://1pot.chainsmoker.net/1pot"
PORTAL_REQUEST_TIMEOUT_S = 25
PORTAL_RECIPES_REFRESH_INTERVAL_S = 15 * 60
PORTAL_RECIPES_PANEL_MIN_INTERVAL_S = 45

PANEL_STATIC_URL = "/chain_smoker_panel"
PANEL_FRONTEND_PATH = "chain-smoker"
PANEL_TUNING_FRONTEND_PATH = "chain-smoker-tuning"

# Lovelace dashboard strategy module (Community dashboards, HA 2026.5+).
STRATEGY_STATIC_URL = "/chain_smoker_frontend"
