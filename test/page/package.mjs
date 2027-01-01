// A package with blocks that is loaded in Julia while the page is open. Started by run.jl.
import assert from "node:assert/strict";
import { once } from "node:events";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const [url] = process.argv.slice(2);
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
const errors = [];
page.on("pageerror", error => errors.push(error.message));
await page.goto(url);
await page.waitForSelector(".library-item");

const blocks = () => page.evaluate(async () => (await import("./model.js")).app.root.blocks.map(b => b.name));
// The text of an item also has what its picture shows, so find it by the start of its title.
const SUMMARIES = { Gain: "Multiplies by a constant", Tank: "The water level in a tank", Valve: "The flow out of a tank" };
const item = name => page.locator(`.library-item[title^="${SUMMARIES[name]}"]`);
await item("Gain").click();
assert.deepEqual(await blocks(), ["gain"]);
assert.equal(await item("Tank").count(), 0);

console.log("ready");                                   // Julia loads the package, and answers
await once(process.stdin, "data");
await page.evaluate(() => window.dispatchEvent(new Event("focus")));       // as when going back to the window
await item("Tank").waitFor();
assert.equal(await page.locator("#library-list summary", { hasText: /^WaterWaterBlocks$/ }).count(), 1);
await item("Tank").click();
await item("Valve").click();
await page.waitForFunction(async () => {
  const { app } = await import("./model.js");
  return app.ports.tank?.inputs.length === 2 && app.ports.valve?.outputs.length === 1;
});
assert.deepEqual(await blocks(), ["gain", "tank", "valve"]);              // and what was there is kept
assert.equal(await page.textContent("#state"), "Ready");
if (process.env.PICTURE_PACKAGE) await page.screenshot({ path: process.env.PICTURE_PACKAGE });
console.log("  ✓ the blocks of a package appear in a page that is open");

assert.deepEqual(errors, []);
await browser.close();
process.exit();                                         // it would wait for more from Julia
