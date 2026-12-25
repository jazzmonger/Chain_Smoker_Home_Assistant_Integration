/**
 * Appium / WebDriverIO battery: Control tab cook commands on a real iPhone.
 *
 * Prereqs: Appium + XCUITest, phone unlocked, CST 1-Pot on home Wi-Fi with controller.
 *   appium --port 4723 &
 *   CST_LAN_HOST=192.168.x.x npm run cook-battery
 */
import { remote } from 'webdriverio';
import WebSocket from 'ws';
import { tapIosAllowPrompts } from './ios-allow-taps.mjs';

const udid = process.env.CST_IOS_DEVICE_ID || '00008110-000E698C11BA601E';
const host = process.env.APPIUM_HOST || '127.0.0.1';
const port = Number(process.env.APPIUM_PORT || 4723);
const cycles = Number(process.env.CST_BATTERY_CYCLES || 10);
const lanHost = (process.env.CST_LAN_HOST || '192.168.1.156').trim();
const wsPort = Number(process.env.CST_WS_PORT || 8080);
const cmdWaitMs = Number(process.env.CST_BATTERY_CMD_MS || 12000);

const caps = {
  platformName: 'iOS',
  'appium:automationName': 'XCUITest',
  'appium:udid': udid,
  'appium:bundleId': 'com.chainsmoker.cst1pot',
  'appium:noReset': true,
  'appium:newCommandTimeout': 900,
  'appium:autoAcceptAlerts': false,
};

const labels = {
  connected: 'cst_smoker_connected',
  heat: 'cst_mode_heat',
  smoke: 'cst_mode_smoke',
  off: 'cst_mode_off',
  plus: 'cst_setpoint_plus',
  minus: 'cst_setpoint_minus',
};

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function tapLabel(driver, label) {
  const el = await driver.$(`~${label}`);
  await el.waitForDisplayed({ timeout: 15000 });
  await el.click();
}

function pageHasFailure(src) {
  const t = src.toLowerCase();
  return (
    t.includes("didn't confirm") ||
    t.includes('did not confirm') ||
    t.includes('controller rejected')
  );
}

async function waitConnected(driver, timeoutMs = 120000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    await tapIosAllowPrompts(driver, { maxRounds: 2 });
    const src = await driver.getPageSource();
    if (pageHasFailure(src)) {
      throw new Error(`connect failure banner: ${extractFailLine(src)}`);
    }
    if (src.includes(labels.connected)) {
      return;
    }
    await sleep(1500);
  }
  throw new Error(`not ${labels.connected} after ${timeoutMs}ms`);
}

function extractFailLine(src) {
  const m = src.match(/Controller didn[^<]{0,80}/i);
  return m ? m[0] : 'unknown';
}

class WsWatch {
  constructor(url) {
    this.url = url;
    this.frames = [];
    this.last = null;
    this.ws = null;
    this.open = false;
  }

  start() {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(this.url);
      this.ws = ws;
      ws.on('open', () => {
        this.open = true;
        resolve();
      });
      ws.on('message', (data) => {
        try {
          const j = JSON.parse(String(data));
          if (j && j.kind === 'cmd') return;
          this.frames.push(j);
          this.last = j;
        } catch {
          // ignore
        }
      });
      ws.on('error', reject);
      setTimeout(() => reject(new Error('WS open timeout')), 8000);
    });
  }

  async waitField(key, want, fromIndex) {
    const deadline = Date.now() + cmdWaitMs;
    while (Date.now() < deadline) {
      for (let i = fromIndex; i < this.frames.length; i++) {
        const f = this.frames[i];
        if (f && `${f[key]}` === `${want}`) return f;
      }
      await sleep(150);
    }
    return null;
  }

  close() {
    try {
      this.ws?.close();
    } catch {
      // ignore
    }
  }
}

async function assertNoUiFailure(driver) {
  const src = await driver.getPageSource();
  if (pageHasFailure(src)) {
    throw new Error(extractFailLine(src));
  }
}

async function runCycle(driver, ws, cycle, wsOk) {
  console.log(`--- cycle ${cycle}/${cycles} ---`);
  await assertNoUiFailure(driver);

  const settle = async () => {
    await sleep(wsOk ? 400 : 2500);
    await assertNoUiFailure(driver);
  };

  const base = ws.frames.length;

  await tapLabel(driver, labels.heat);
  await settle();
  if (wsOk) {
    const heat = await ws.waitField('cook_mode', 'Heat', base);
    if (!heat) {
      throw new Error(`cycle ${cycle}: WS never saw cook_mode=Heat`);
    }
  } else {
    await sleep(6000);
    await assertNoUiFailure(driver);
  }

  const base2 = ws.frames.length;
  await tapLabel(driver, labels.smoke);
  await settle();
  if (wsOk) {
    const smoke = await ws.waitField('cook_mode', 'Smoke', base2);
    if (!smoke) {
      throw new Error(`cycle ${cycle}: WS never saw cook_mode=Smoke`);
    }
  } else {
    await sleep(6000);
    await assertNoUiFailure(driver);
  }

  await tapLabel(driver, labels.plus);
  await sleep(300);
  await assertNoUiFailure(driver);
  await tapLabel(driver, labels.minus);
  await sleep(300);
  await assertNoUiFailure(driver);

  const base3 = ws.frames.length;
  await tapLabel(driver, labels.off);
  await settle();
  if (wsOk) {
    const off = await ws.waitField('cook_mode', 'Off', base3);
    if (!off) {
      throw new Error(`cycle ${cycle}: WS never saw cook_mode=Off`);
    }
    if (off.go === true) {
      throw new Error(`cycle ${cycle}: Off left go=true on WS status`);
    }
  } else {
    await sleep(6000);
    await assertNoUiFailure(driver);
  }

  console.log(`cycle ${cycle}: OK`);
}

const wsUrl = `ws://${lanHost}:${wsPort}/cst/ws`;
const ws = new WsWatch(wsUrl);
let wsOk = false;

const driver = await remote({
  hostname: host,
  port,
  path: '/',
  capabilities: caps,
  connectionRetryCount: 2,
});

let failed = null;
try {
  await tapIosAllowPrompts(driver, { maxRounds: 10 });
  try {
    await ws.start();
    wsOk = true;
    console.log(`WS watch: ${wsUrl}`);
  } catch (e) {
    console.warn(`WS watch failed (${e.message || e}); UI-only checks (Mac may be off smoker LAN)`);
  }

  await waitConnected(driver);

  for (let c = 1; c <= cycles; c++) {
    await runCycle(driver, ws, c, wsOk);
  }
  console.log(`Cook control battery: ${cycles}/${cycles} passed`);
} catch (e) {
  failed = e;
  console.error(`Cook control battery FAILED: ${e.message || e}`);
  process.exitCode = 1;
} finally {
  ws.close();
  await driver.deleteSession();
}

if (failed) {
  process.exit(process.exitCode || 1);
}
