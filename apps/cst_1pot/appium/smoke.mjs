/**
 * Appium smoke: launch CST 1 Pot on JeffsiPhone and wait for automation semantics.
 *
 * Prereqs: Appium server (appium), xcuitest driver, phone unlocked, WDA trusted.
 *   appium &
 *   npm install && npm run smoke
 */
import { remote } from 'webdriverio';
import { tapIosAllowPrompts } from './ios-allow-taps.mjs';

const udid = process.env.CST_IOS_DEVICE_ID || '00008110-000E698C11BA601E';
const host = process.env.APPIUM_HOST || '127.0.0.1';
const port = Number(process.env.APPIUM_PORT || 4723);
const requireConnected = process.env.CST_REQUIRE_DEVICE_TEST === '1';
const timeoutMs = Number(process.env.CST_APPIUM_TIMEOUT_MS || 120000);

const caps = {
  platformName: 'iOS',
  'appium:automationName': 'XCUITest',
  'appium:udid': udid,
  'appium:bundleId': 'com.chainsmoker.cst1pot',
  'appium:noReset': true,
  'appium:newCommandTimeout': 300,
};

const driver = await remote({
  hostname: host,
  port,
  path: '/',
  capabilities: caps,
  connectionRetryCount: 2,
});

try {
  await tapIosAllowPrompts(driver, { maxRounds: 8 });
  const deadline = Date.now() + timeoutMs;
  let state = 'unknown';
  while (Date.now() < deadline) {
    await tapIosAllowPrompts(driver, { maxRounds: 2 });
    const names = await driver.getPageSource();
    if (names.includes('cst_smoker_connected')) {
      state = 'connected';
      break;
    }
    if (names.includes('cst_smoker_disconnected')) {
      state = 'disconnected';
      break;
    }
    if (names.includes('cst_connecting')) {
      state = 'connecting';
    }
    await driver.pause(2000);
  }

  console.log(`Appium smoke: semantics state=${state}`);
  if (requireConnected && state !== 'connected') {
    process.exitCode = 1;
  } else if (state === 'unknown') {
    process.exitCode = requireConnected ? 1 : 0;
  }
} finally {
  await driver.deleteSession();
}
