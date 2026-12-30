// Changing settings in the panel on the right, with a real keyboard. Started by run.jl.
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
page.setDefaultTimeout(10000);
const errors = [];
page.on("pageerror", error => errors.push(error.message));
await page.goto(process.argv[2]);
await page.locator('.library-item[title^="Adds or subtracts"]').click();

const signs = page.locator('[data-key="set-signs"]'), hint = page.getByText("Press Enter to apply");
const inputs = () => page.evaluate(async () => { const { findBlock, portsOf } = await import("./model.js"); return portsOf(findBlock("sum")).inputs.length; });
// Julia tells which ports the block has, so they come a moment later.
async function haveInputs(count) {
  for (let tries = 0; tries < 100 && await inputs() !== count; tries++) await page.waitForTimeout(50);
  assert.equal(await inputs(), count);
}

async function check(name, action) {
  await action();
  assert.deepEqual(errors, [], name);
  console.log("  ✓ " + name);
}

await check("a value being typed waits for Enter, and the panel says so", async () => {
  assert.equal(await hint.count(), 0);
  await signs.click();
  await page.keyboard.press("End");
  await page.keyboard.type("+");
  assert.equal(await hint.count(), 1);
  assert.equal(await inputs(), 2);
});

await check("Enter gives a sum its third input", async () => {
  await page.keyboard.press("Enter");
  await haveInputs(3);
  assert.equal(await hint.count(), 0);
});

await check("leaving the box applies the value too", async () => {
  await signs.fill("++++");
  await page.keyboard.press("Tab");
  await haveInputs(4);
  assert.equal(await hint.count(), 0);
});

await check("Escape takes back what was typed", async () => {
  await signs.fill("+");
  assert.equal(await hint.count(), 1);
  await page.keyboard.press("Escape");
  assert.equal(await signs.inputValue(), "++++");
  assert.equal(await hint.count(), 0);
  assert.equal(await inputs(), 4);
});

await check("a wrong value is refused with a reason", async () => {
  await page.locator('[data-key="name"]').fill("1 2");
  await page.keyboard.press("Enter");
  assert.equal(await hint.count(), 0);
  assert.equal(await page.getByText("use letters, digits and _").count(), 1);
});
await browser.close();
