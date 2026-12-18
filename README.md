# Chain Smoker™ Pellet Grill Controller Integration

<img width="1154" height="617" alt="image" src="https://github.com/user-attachments/assets/f0dd0de6-21be-41d6-af9e-4ea39f21e880" />



Local Home Assistant integration for a Chain Smoker 1-Pot controller. It talks to the MQTT broker on the controller (port 1883). 

Control:

<img width="538" height="879" alt="image" src="https://github.com/user-attachments/assets/c5db53f7-6f13-453c-8aab-f5f47a632ef6" />

Temps:

<img width="840" height="883" alt="image" src="https://github.com/user-attachments/assets/1009cd3a-5fc1-4e63-b47c-b1078bb91bfe" />

Recipes:

<img width="839" height="876" alt="image" src="https://github.com/user-attachments/assets/6f5436e5-bc9c-4930-b79f-da5b2970f67c" />


Home Assistant 2026.11 or newer.

## iPhone app

iPhone: [install the Chain Smoker app with TestFlight](https://testflight.apple.com/join/NmAUu4u1).

<img width="297" height="634" alt="image" src="https://github.com/user-attachments/assets/1d3cd94a-1f3e-440d-bd80-49407de80414" />

## Android app

Download [Chain Smoker for Android](Apps/Chain-Smoker.apk) and install it.

## Mac app

Download [Chain Smoker Controller for Mac](Apps/Chain%20Smoker%20Controller.zip), unzip it, and open the app.

<img width="331" height="517" alt="image" src="https://github.com/user-attachments/assets/27d29ed9-16d7-4ee7-ade4-eba83b7e4bd6" />

<!-- ha-marketplace:exclude-start -->

## Install

[Add this repository in the Marketplace](https://my.home-assistant.io/redirect/marketplace_repository/?owner=jazzmonger&repository=Chain_Smoker_Home_Assistant_Integration&category=integration) (Home Assistant 2026.11 or newer, category Integration), then install **Chain Smoker**.

Home Assistant before 2026.11, with HACS installed: [add this repository in HACS](https://my.home-assistant.io/redirect/hacs_repository/?owner=jazzmonger&repository=Chain_Smoker_Home_Assistant_Integration&category=integration).

Restart Home Assistant after the first install and after each update. The Marketplace shows a repair with a restart button when an update needs one.

<!-- ha-marketplace:exclude-end -->

After it is installed: **Settings → Devices & services → Add integration → Chain Smoker**.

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
- An optional sidebar dashboard per controller (`CS-<name>`, URL `/cs-<hex>`). Install it from the integration options or with the `chain_smoker.install_dashboard` service. A dashboard that already exists is left unchanged.
- A **Chain Smoker** sidebar panel (the cook UI) when at least one controller is configured. Commands go through Home Assistant's WebSocket, including over Nabu Casa, without opening port 1883 to the browser.

Recipes in the generated dashboard are a snapshot. Start, change, and skip a cook from the sidebar panel or from the entities.

## Topics

- `cst/live` — controller to Home Assistant, retained snapshot.
- `cst/cmd` — Home Assistant to the controller. JSON, at most 1280 bytes.

Typical command keys: `go`, `cook_mode` (`Heat` / `Smoke`), `setpoint_f`, `p_level` (`P0`–`P4`, `Adaptive`), `manual_auger`, `manual_hotrod`, `fan_on`, `prime_s`, `prime_active`.

## Support

Issues: https://github.com/jazzmonger/Chain_Smoker_Home_Assistant_Integration/issues
