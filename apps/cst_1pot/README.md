# CST 1 Pot — iPhone app

Flutter remote for the **Chain Smoker 1-Pot** ESP32-S3 (`chain-smoker-1pot.yaml`).

## Connectivity

The board has **Wi-Fi + ESPHome `web_server`** (`common/wifi_1pot.yaml`). This app talks **directly on the LAN**:

- **REST** — read sensors, set switches/numbers/selects (`https://esphome.io/web-api/`)
- **SSE** — live updates from `http://<host>/events`

LAN control works without BLE or cloud MQTT. MQTT broker setup is optional in Settings.

Default hostname: `chain-smoker-1pot.local` (first OTA may still be `1-traeger-smoker.local`).

Phone and smoker must be on the same Wi-Fi subnet.

## Run (simulator or device)

```bash
cd apps/cst_1pot
flutter pub get
open ios/Runner.xcworkspace   # Xcode — set Team, pick device/simulator
flutter run -d ios
```

**UI:** Home cook controls plus a **Settings** tab (gear) with the GX hub — Wi-Fi, units, theme, brightness, relight, pellet cal/warnings, About. Matches the smoker panel SETTINGS tree. Device rows need firmware with `packages/cs1pot_web_api.yaml` (OTA after flash).

Release install (Mac with Xcode):

```bash
cd apps/cst_1pot
flutter build ios --release
```

## Entity map (firmware YAML name -> app use)

| ESPHome entity | Domain | App control |
|----------------|--------|-------------|
| System ON/OFF | switch | Power ON/OFF |
| Cook Mode | select | Heat / Smoke |
| P Select | select | P0-P4, Adaptive (+/-) |
| Smoker Set Temperature | number | Setpoint (+/-) |
| Chamber Temperature | sensor | Chamber readout + graph |
| FirePot Temperature | sensor | Firepot readout |
| Pellet Level | sensor | Pellet bar (%) |
| Status Message | text_sensor | Status line |

Source: `packages/cs1pot_control.yaml`, `packages/cs1pot_sensors.yaml`.

## MVP home screen

- System ON/OFF
- Cook mode Heat | Smoke
- Setpoint and chamber / firepot temperatures
- P-level stepper
- Chamber temperature graph (phone-local history + right-side +/- time zoom)
- Pellet level bar

## Version

Tracks `version/cs1pot_revision`. See `docs/CS1POT_REVISION.md`.

## Docs

- Firmware framework: `docs/CST_1POT_FRAMEWORK.md`
- Entry YAML: `chain-smoker-1pot.yaml`
