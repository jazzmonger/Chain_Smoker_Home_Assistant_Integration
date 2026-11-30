# Chain Smoker 1-Pot

Local Home Assistant integration for a Chain Smoker 1-Pot controller. It talks to the MQTT broker on the controller (port 1883). It does not use Home Assistant's MQTT integration, and it does not use the cloud broker.

Home Assistant 2026.11 or newer.

<!-- hacs_hide -->

[![Open your Home Assistant instance and open a repository in the Marketplace.](https://my.home-assistant.io/badges/marketplace_repository.svg)](https://my.home-assistant.io/redirect/marketplace_repository/?owner=jazzmonger&repository=Chain_Smoker_Home_Assistant_Integration&category=integration)

[![Open your Home Assistant instance and open a repository inside the Home Assistant Community Store.](https://my.home-assistant.io/badges/hacs_repository.svg)](https://my.home-assistant.io/redirect/hacs_repository/?owner=jazzmonger&repository=Chain_Smoker_Home_Assistant_Integration&category=integration)

<!-- hacs_hide -->

## Install

<!-- hacs_hide -->

Home Assistant 2026.11 or newer: open the Marketplace badge above, add this repository (category Integration), and install **Chain Smoker 1-Pot**.

Earlier Home Assistant with HACS: open the Community Store badge, add `jazzmonger/Chain_Smoker_Home_Assistant_Integration`, category Integration, and install the release.

Restart Home Assistant after the first install and after each update. The Marketplace shows a repair with a restart button when an update needs one.

<!-- hacs_hide -->

After it is installed: **Settings → Devices & services → Add integration → Chain Smoker 1-Pot**.

[![Open your Home Assistant instance and start setting up a new integration.](https://my.home-assistant.io/badges/config_flow_start.svg)](https://my.home-assistant.io/redirect/config_flow_start/?domain=chain_smoker)

### Manual copy

Download `chain_smoker.zip` from the latest GitHub release. Extract it so these files sit directly in the integration folder:

```text
/config/custom_components/chain_smoker/manifest.json
/config/custom_components/chain_smoker/__init__.py
```

Restart Home Assistant, then add the integration.

## Setup

- **Host:** LAN hostname (for example `chainsmoker1pot-a1b2c.local`) or IPv4.
- **MQTT port:** 1883. Plain TCP. Leave TLS off.
- **Username / password:** `chainsmoker` / `smokestuff`.

The config flow connects, reads the retained `cst/live` snapshot, and uses `device_id` as the unique id.

Controllers advertise `_cst1pot._tcp`. Discovery confirms the host. Cook control still uses MQTT on port 1883.

Each controller gets its own entity ids:

```text
sensor.chain_smoker_<hex>_chamber_temperature
number.chain_smoker_<hex>_smoker_set_temperature
select.chain_smoker_<hex>_cook_mode
select.chain_smoker_<hex>_p_select
switch.chain_smoker_<hex>_system_on_off
```

`<hex>` is the last 6 characters of `device_id` (for example `cst1pot-ce9d64` → `ce9d64`).

## What you get

- Chamber and firepot temperature, setpoint, cook mode, P-level, and Go.
- Fan, auger, and hotrod state, plus lighting, relight, prime, and connection sensors.
- A sidebar dashboard per controller (`CS-<name>`, URL `/cs-<hex>`) when that option is on.
- A **Chain Smoker** sidebar panel (the cook UI) when at least one controller is configured. Commands go through Home Assistant's WebSocket, including over Nabu Casa, without opening port 1883 to the browser.

Recipes in the generated dashboard are a snapshot. Start, change, and skip a cook from the sidebar panel or from the entities.

## Topics

- `cst/live` — controller to Home Assistant, retained snapshot.
- `cst/cmd` — Home Assistant to the controller. JSON, at most 1280 bytes.

Typical command keys: `go`, `cook_mode` (`Heat` / `Smoke`), `setpoint_f`, `p_level` (`P0`–`P4`, `Adaptive`), `manual_auger`, `manual_hotrod`, `fan_on`, `prime_s`, `prime_active`.

## Support

Issues: https://github.com/jazzmonger/Chain_Smoker_Home_Assistant_Integration/issues
