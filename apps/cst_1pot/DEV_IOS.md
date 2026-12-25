# CST 1-Pot iOS — developer install

## Keep setup when installing a new build

`flutter install` often **uninstalls** the old app first, which wipes:

- Tailnet IP, LAN host, cached LAN MQTT passwords
- In-app Tailscale node state (`Application Support/cst-tailscale/`)

### Preferred: install without uninstall

From `apps/cst_1pot`:

```bash
CST_IOS_DEVICE=JeffsiPhone ./scripts/ios-install-keep-data.sh
```

Uses `xcrun devicectl device install app` when available so **SharedPreferences and tsnet data stay**.

### After a full delete

Run **full setup** again (Bluetooth setup, controller host, Remote access if you use Tailscale). LAN MQTT passwords live in the **iOS Keychain** and are wiped with the app; pairing over Bluetooth refreshes monolithic LAN login. **2-board** cook control uses WebSocket, not port 1883.
