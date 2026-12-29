# Chain Smoker (Home Assistant)

Local Home Assistant integration for a Chain Smoker controller. The ESP32 runs an **MQTT 3.1.1 broker on port 1883** (`includes/cs1pot_local_mqtt.h`); this integration opens its **own** connection to that broker (it does not use Home Assistant’s global MQTT integration).

## Brand images (integration + Marketplace)

Since Home Assistant **2026.3**, the integration ships icons and logos under `brand/` (256 and 512 px `icon*.png`, `logo*.png`, optional `dark_*` variants). They appear in Settings → Devices & services and HACS. A staging copy for the public [home-assistant/brands](https://github.com/home-assistant/brands) repo lives at `docs/brands/custom_integrations/chain_smoker/` (no separate PR opened from this branch).

The Flutter web panel favicon and PWA icons are copied from `custom_components/chain_smoker/brand/icon.png` when you run `build-ha-panel-web.sh`.

## Home Assistant sidebar panel (phone cook UI on web)

When at least one grill is configured, the integration registers:

- **Sidebar:** **Chain Smoker** (iframe panel, not admin-only)
- **Static URL:** `/chain_smoker_panel/` (Flutter web bundle)
- **Frontend path:** `/chain-smoker`

Cook commands and live `cst/live` snapshots go through Home Assistant’s authenticated WebSocket API (works on LAN and over **Nabu Casa HTTPS** without opening port 1883 to the browser).

### Build the Flutter bundle

The panel source is `apps/cst_1pot/`. Publishing a GitHub release tagged like `2.5.23` (no `v` prefix; `v2.5.23` also works) runs `.github/workflows/release.yaml`. That workflow pins Flutter 3.50.3, runs `apps/cst_1pot/scripts/build-ha-panel-web.sh`, and attaches `chain_smoker.zip` to the release. Compiled files under `custom_components/chain_smoker/www/panel/` are not committed.

To build locally with Flutter 3.50.3:

```bash
./apps/cst_1pot/scripts/build-ha-panel-web.sh
```

Copy `custom_components/chain_smoker/` into `/config/custom_components/chain_smoker/` (including `www/panel/`). Restart Home Assistant.

### Auth (how the panel logs in)

The panel loads in a **same-origin** iframe under your HA URL. Flutter reads `hassTokens` from `localStorage` (written by the main HA frontend when you sign in). The panel opens `/api/websocket`, sends `auth` with the **access token**, and subscribes to integration commands (`chain_smoker/subscribe_live`, `chain_smoker/send_cmd`). If the access token is expired, it refreshes via **`POST /auth/token`** and the stored **refresh token**. You must be signed in to Home Assistant in the same browser; no extra MQTT credentials in the panel.

### WebSocket API (for developers)

| Type | Purpose |
|------|---------|
| `chain_smoker/list_grills` | Configured grills (`entry_id`, `display_name`, `connected`, …). `can_remove` is true for an administrator. |
| `chain_smoker/remove_grill` | Remove one Chain Smoker config entry (`entry_id`). Administrator only. |
| `chain_smoker/subscribe_live` | Stream `cst/live`-shaped JSON for one `entry_id` (immediate snapshot, then updates) |
| `chain_smoker/unsubscribe_live` | Stop subscription (use the same `id` as subscribe) |
| `chain_smoker/send_cmd` | Publish JSON to `cst/cmd` via the integration MQTT client (max **1280** bytes). Administrator only. |
| `chain_smoker/alert_targets` | Notify entities for the panel Settings > Notifications picker |
| `chain_smoker/notify_settings/get` | Per-grill alert prefs (`.storage`) for the embedded panel |
| `chain_smoker/notify_settings/set` | Save alert prefs. Administrator only. |
| `chain_smoker/alert/ack` | Publish `alert_ack` on `cst/cmd` (clears retained `cst/alert`). Administrator only. |

## Install

### Copy (manual)

1. Copy the folder `custom_components/chain_smoker` into your Home Assistant config directory:

   ```text
   /config/custom_components/chain_smoker/
   ```

   Brand icons live in `custom_components/chain_smoker/brand/` (`icon.png`, `logo.png`, and the `@2x` sizes).

2. Restart Home Assistant. Home Assistant 2026.11 or newer already includes paho-mqtt 2.1, which this integration imports. Do not pin a second copy.

3. **Settings → Devices & services → Add integration → Chain Smoker**

### HACS (custom repository)

1. HACS or the Marketplace → add custom repository `jazzmonger/Chain_Smoker_Home_Assistant_Integration`, category **Integration**.
2. Install **Chain Smoker** (release zip) and restart HA.

## Setup

- **Host:** LAN hostname (e.g. `chainsmoker1pot-a1b2c.local`) or IPv4 (e.g. `192.168.1.157`). Same host you use for OTA or ping.
- **MQTT port:** default **1883** (plain TCP; no TLS on the current production broker — `kLocalMqttPort` in firmware).
- **Username / password:** default **`chainsmoker`** / **`smokestuff`** (`includes/cs1pot_local_mqtt_auth.h`, same as the phone app `GrillMqtt.lanUsername` / `lanPassword`). NVS may store the same fixed pair.
- **TLS:** off for the on-device broker. Leave TLS disabled unless you are testing a custom TLS front-end.

The config flow connects, subscribes to **`cst/live`**, and uses **`device_id`** from the retained JSON snapshot as the config entry unique id (duplicate protection).

### Discovery (mDNS)

Grills advertise **`_cst1pot._tcp`**. The advertised **service port** is still the **legacy WebSocket listener** (TXT `ws_port`) on split C5+S3 stacks; **LAN cook control uses MQTT on the grill at 1883**, not that port. ZC discovery confirms the host and device id; the integration uses **MQTT port 1883** unless you change it in the form.

Existing entries that only stored **`ws_port`** are **migrated** automatically: `ws_port` is dropped and **`mqtt_port`** defaults to **1883** with the default credentials. Reconfigure if you changed the grill hostname.

### Entity IDs (one namespace per controller)

Each grill’s MQTT **`device_id`** includes a stable 6‑hex suffix (for example `cst1pot-ce9d64` → **`ce9d64`**). Entities use:

**`<domain>.chain_smoker_<XXXXXX>_<entity_key>`**

Example for **Back Yard2** (`cst1pot-ce9d64`):

| Entity ID | Entity |
|-----------|--------|
| `sensor.chain_smoker_ce9d64_chamber_temperature` | Chamber temperature |
| `sensor.chain_smoker_ce9d64_firepot_temperature` | Firepot temperature |
| `number.chain_smoker_ce9d64_smoker_set_temperature` | Setpoint |
| `select.chain_smoker_ce9d64_cook_mode` | Cook mode |
| `select.chain_smoker_ce9d64_p_select` | P level |
| `select.chain_smoker_ce9d64_dashboard_theme` | Dashboard theme (Modern / Classic) |
| `switch.chain_smoker_ce9d64_system_on_off` | Go / system on |
| `switch.chain_smoker_ce9d64_fan` / `auger` / `hotrod` | Live output state (`fan_on`, `auger_on`/`prime_active`, `hotrod_on`); attribute `manual_hold` shows phone hold flags |

**Unique ids** stay `{device_id}_{key}` in the registry (stable across renames). On upgrade from integration **2.0.4** or ESPHome-era ids, setup **migrates** registry `entity_id` values to the scheme above when the target id is free.

Multiple controllers in one Home Assistant each get their own hex suffix — no shared legacy `chain_smoker_1_pot_*` ids.

## Protocol summary (on-grill MQTT)

Aligned with `includes/cs1pot_local_mqtt.h` and `apps/cst_1pot/lib/grill_mqtt.dart`.

### Transport

- **URL:** `mqtt://<host>:1883` (TCP). **Not** TLS on the embedded broker today.
- **Auth:** MQTT 3.1.1 **CONNECT** must include username and password (defaults above).
- **Subscribe:** `cst/live` (retained full snapshot JSON, ~5 s cadence).

### Topics (LAN)

| Topic | Direction | Retain | Payload |
|-------|-----------|--------|---------|
| `cst/live` | Grill → client | Yes | Single JSON object (`kind`: `live`, `mqtt_schema`, temps, cook state, …) |
| `cst/cmd` | Client → grill | No | JSON object with command fields (merge of keys; see below) |
| `smoker/<device_id>/telemetry/*` | Grill → client | Yes (snapshots) | Same JSON fragments as cloud schema (`/telemetry/live`, `/telemetry/temp`, …) |

The broker is **standalone** on the controller — it does not bridge to the **cloud** broker (`mqtt.cst`, portal). Use **only** the grill’s LAN address for this integration.

### Optional YAML package (not required)

This integration already owns a dedicated MQTT client. Add the **optional** `homeassistant/packages/chain_smoker_grill_lan_mqtt.yaml` package only if you want raw `cst/live` topics in YAML automations (see `docs/HA_GRILL_LAN_MQTT.md`). Use client id **`homeassistant_cst1pot_grill`** so reconnects do not crowd the grill broker.

### Live snapshot (`cst/live`)

Important fields (non-exhaustive — see firmware `local_mqtt_publish_snapshots`):

- `device_id`, `smoker_display_name`, `firmware_version`, `hw_revision`
- `go`, `cook_mode` (`Heat` / `Smoke`), `mode` (`off` / `hold` / `smoke_all` telemetry mode)
- `setpoint_f`, `chamber_f`, `firepot_f` (negative or omitted when invalid)
- `p_level`, `p_index`, `fan_on` / `auger_on` / `hotrod_on`, `prime_active`, `manual_auger`, `manual_hotrod`, `manual_fan`
- `status` (panel line), `prime_active`, lighting flags, pellet telemetry when TOF enabled
- `wifi_sta_up`, `wifi_ip`, `ble_paired`, `cloud_mqtt_link_ok`

### Commands (`cst/cmd`)

JSON object. The firmware parses keys with simple string/number/bool extraction (see `local_mqtt_apply_cmd`). Typical keys used by this integration:

- `go` (bool), `cook_mode` (`Heat` / `Smoke`), `setpoint_f` (float)
- `p_level` (`P0`–`P4`, `Adaptive`)
- `manual_auger`, `manual_hotrod`, `fan_on` (bool)
- `prime_s` (float, seconds ≥ 90), `prime_active` (bool, cancel when false)

**Not** routed through this integration: portal/cloud MQTT credentials — use the phone app or `cst/cmd` cloud keys only when intended.

## Lovelace — per controller

The integration does not create or edit a dashboard. On Home Assistant 2026.5 or newer, add one from **Settings → Dashboards → Add dashboard → Community dashboards → Chain Smoker**. The strategy discovers controllers and entity ids on its own. Optional YAML: `strategy: { type: custom:chain-smoker }`. Use `device_id` to limit the dashboard to one grill.

On older Home Assistant, copy the YAML from the repository [README](../../README.md#dashboard), create a dashboard, and paste it into the raw configuration editor. Replace `ce9d64` with this controller's hex suffix and replace the sample display name with the grill name.

[Gauge Card Pro](https://github.com/benjamin-dcs/gauge-card-pro) (`custom:gauge-card-pro`), [button-card](https://github.com/custom-cards/button-card) (`custom:button-card`), and [card-mod](https://github.com/thomasloven/lovelace-card-mod) (`card-mod`) are optional enhancements. The strategy falls back to built-in cards when they are not loaded.

The views are **Control**, **Temps**, **Recipes**, and **Config**, using that controller's `chain_smoker_XXXXXX_*` entity ids. Set ± calls `chain_smoker.adjust_setpoint`. **Modern** / **Classic** follows `select.chain_smoker_XXXXXX_dashboard_theme` (default Modern). That select is an integration entity, not an `input_select` helper, and it does not change the Home Assistant theme.

Dashboards you already created, including YAML dashboards such as **`chain-smoker`** and **`chain-smoker-technology`**, are left unchanged.

## Entities exposed

**Minimum:** chamber & firepot temperature, setpoint number, cook mode & P-level selects, system on switch, auger/fan/hotrod switches.

**Additional:** status text, inferred cook phase, pellet level/distance, auger on/off intervals, Wi-Fi IP (disabled by default), lighting/relight/failure/prime binary sensors, Wi-Fi/BLE/cloud connectivity binary sensors.

**Not on `cst/live` for HA:** ThermoWorks / Meater probe tiles (those follow cloud/local probe topics in the phone app). They are not folded into this integration unless firmware adds them to the live snapshot.

## MQTT client resilience (v2.0.3+)

The integration uses a **dedicated paho-mqtt client** (not HA core MQTT) with a **supervisor** that starts after the first `cst/live` message and rebuilds the client when the network thread dies. A malformed broker packet can crash paho’s internal parser; in that case `threading.excepthook` schedules reconnect with exponential backoff (3–90 s), and a 5 s loop checks that the paho worker thread is still alive.

**Entity availability** uses `link_ok`: MQTT session healthy **and** a `cst/live` snapshot received within the last **15 seconds**. Stale or frozen values are marked unavailable even if an old “connected” flag would still read true.

## Diagnostics

**Settings → Devices & services → Chain Smoker → Download diagnostics** includes `link_ok`, session/thread health, snapshot age, `device_id`, and a redacted live JSON (SSID and **MQTT password** redacted).

## Development / tests

From the repo root:

```bash
python3 -m venv .venv-ha-test
source .venv-ha-test/bin/activate
pip install -r requirements_test.txt
pytest tests/
```

### Manual test with fake broker + Home Assistant

Terminal 1 (repo root):

```bash
./scripts/run-fake-grill-mqtt.sh
# optional: FAKE_GRILL_MQTT_PORT=1884 ./scripts/run-fake-grill-mqtt.sh
```

Terminal 2: add integration in HA (host `127.0.0.1`, port as printed, user/password defaults).

| Where HA runs | Host to enter in config flow |
|---------------|------------------------------|
| **Same machine** as the fake broker | `127.0.0.1`, port **1883** (or override) |
| **HA OS / Docker / VM** | LAN IP of the machine running the fake, **not** `127.0.0.1` from inside the container unless using host networking |
| **Real grill** | Bonjour hostname or grill Wi‑Fi IP, port **1883**, default credentials unless changed in NVS |

### Install to `/config` (Mac on smoker LAN)

```bash
./scripts/install-ha-chain-smoker-to-config.sh
```

The script **deletes** `/config/custom_components/chain_smoker/` first, then rsyncs from this repo. After install, **restart HA**.

If entities still look like the old ESPHome integration, remove or disable the **ESPHome** entry for the grill — that is a separate integration.
