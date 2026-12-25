/**
 * Phone half of dual cook battery: 10 fast Off/Heat/Off/Smoke/Off rounds.
 */
import { remote } from 'webdriverio';
import { tapIosAllowPrompts } from './ios-allow-taps.mjs';

const udid = process.env.CST_IOS_DEVICE_ID || '00008110-000E698C11BA601E';
const host = process.env.APPIUM_HOST || '127.0.0.1';
const port = Number(process.env.APPIUM_PORT || 4723);
const rounds = Number(process.env.CST_PHONE_ROUNDS || 10);
const gapMs = Number(process.env.CST_PHONE_TAP_MS || 180);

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
};

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function tapLabel(driver, label) {
  const el = await driver.$(`~${label}`);
  await el.waitForDisplayed({ timeout: 20000 });
  await el.click();
}

function pageHasFailure(src) {
  const t = src.toLowerCase();
  return t.includes("didn't confirm") || t.includes('did not confirm');
}

async function assertNoFailure(driver) {
  const src = await driver.getPageSource();
  if (pageHasFailure(src)) {
    const m = src.match(/Controller didn[^<]{0,80}/i);
    throw new Error(m ? m[0] : 'confirm failure on screen');
  }
}

async function waitConnected(driver) {
  const deadline = Date.now() + 120000;
  while (Date.now() < deadline) {
    await tapIosAllowPrompts(driver, { maxRounds: 2 });
    const src = await driver.getPageSource();
    if (pageHasFailure(src)) throw new Error('failure while connecting');
    if (src.includes(labels.connected)) return;
    await sleep(1200);
  }
  throw new Error('not connected');
}

const driver = await remote({
  hostname: host,
  port,
  path: '/',
  capabilities: caps,
  connectionRetryCount: 2,
});

try {
  await tapIosAllowPrompts(driver, { maxRounds: 8 });
  await waitConnected(driver);

  for (let r = 1; r <= rounds; r++) {
    await tapLabel(driver, labels.off);
    await sleep(gapMs);
    await assertNoFailure(driver);
    await tapLabel(driver, labels.heat);
    await sleep(gapMs);
    await assertNoFailure(driver);
    await tapLabel(driver, labels.off);
    await sleep(gapMs);
    await assertNoFailure(driver);
    await tapLabel(driver, labels.smoke);
    await sleep(gapMs);
    await assertNoFailure(driver);
    await tapLabel(driver, labels.off);
    await sleep(gapMs);
    await assertNoFailure(driver);
  }
  console.log(`phone dual battery: ${rounds} rounds OK`);
} finally {
  await driver.deleteSession();
}
