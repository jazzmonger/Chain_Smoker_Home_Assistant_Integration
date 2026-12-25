# Appium smoke (optional)

Primary automated tests: **Flutter `integration_test`** via `./scripts/cst-iphone-integration-test.sh`.

Appium uses semantics labels:

- `cst_connecting`
- `cst_smoker_connected`
- `cst_smoker_disconnected`

## Run

```bash
flutter install -d JeffsiPhone   # from apps/cst_1pot
appium --port 4723 &
cd apps/cst_1pot/appium && npm install && npm run smoke
```

Or: `./scripts/cst-appium-smoke.sh`

## Cook control battery (10 cycles)

Uses **WebdriverIO** on a **already paired** app session (`noReset`). Phone on home Wi-Fi, Control tab reachable, controller WebSocket up.

```bash
brew install node   # once
npm install -g appium
appium driver install xcuitest

# Phone unlocked on Control; optional:
# export CST_LAN_HOST=192.168.1.156
./scripts/cst-appium-cook-battery.sh
```

Env: `CST_BATTERY_CYCLES=10`, `CST_SKIP_IOS_INSTALL=1`, `CST_IOS_DEVICE_ID=…`

Each cycle taps Heat, Smoke, setpoint +/-, Off and fails on any "didn't confirm" UI or (when Mac can reach the grill) WS status mismatch.

On iOS 26, Appium may require the [RemoteXPC tunnel](https://appium.github.io/appium-xcuitest-driver/latest/guides/remotexpc-tunnels-real-devices/) for real devices. If you see `bundle identifier unknown`, use Flutter integration tests instead (they passed on JeffsiPhone).

Strict: `CST_REQUIRE_DEVICE_TEST=1 npm run smoke`
