/**
 * Tap through iOS system permission sheets (Bluetooth, Local Network, etc.).
 */
export async function tapIosAllowPrompts(driver, { maxRounds = 40 } = {}) {
  const labels = [
    'Allow',
    'Allow Once',
    'Allow While Using App',
    'OK',
    'Continue',
  ];
  for (let round = 0; round < maxRounds; round++) {
    let tapped = false;
    for (const label of labels) {
      try {
        const el = await driver.$(`~${label}`);
        if (await el.isDisplayed()) {
          await el.click();
          tapped = true;
          await driver.pause(400);
        }
      } catch {
        // ignore missing element
      }
    }
    try {
      const predicate =
        "type == 'XCUIElementTypeButton' && (name == 'Allow' || name CONTAINS 'Allow')";
      const el = await driver.$(`-ios predicate string:${predicate}`);
      if (await el.isDisplayed()) {
        await el.click();
        tapped = true;
        await driver.pause(400);
      }
    } catch {
      // ignore
    }
    if (!tapped) {
      await driver.pause(500);
    }
  }
}
