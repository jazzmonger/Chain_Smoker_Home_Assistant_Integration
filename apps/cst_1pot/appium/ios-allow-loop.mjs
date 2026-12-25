import { remote } from 'webdriverio';
import { tapIosAllowPrompts } from './ios-allow-taps.mjs';

const udid = process.env.CST_IOS_DEVICE_ID || '00008110-000E698C11BA601E';
const durationS = Number(process.env.CST_IOS_ALLOW_TAP_S || 180);
const host = process.env.APPIUM_HOST || '127.0.0.1';
const port = Number(process.env.APPIUM_PORT || 4723);

const caps = {
  platformName: 'iOS',
  'appium:automationName': 'XCUITest',
  'appium:udid': udid,
  'appium:bundleId': 'com.chainsmoker.cst1pot',
  'appium:noReset': true,
  'appium:autoAcceptAlerts': false,
  'appium:newCommandTimeout': 600,
};

const driver = await remote({
  hostname: host,
  port,
  path: '/',
  capabilities: caps,
  connectionRetryCount: 2,
});

try {
  const deadline = Date.now() + durationS * 1000;
  while (Date.now() < deadline) {
    await tapIosAllowPrompts(driver, { maxRounds: 3 });
    await driver.pause(800);
  }
  console.log('ios-allow-loop: finished');
} finally {
  await driver.deleteSession();
}
