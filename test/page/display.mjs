// Display blocks, also while the model runs in real time. Started by run.jl.
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
const errors = [];
page.on("pageerror", error => errors.push(error.message));
await page.goto(process.argv[2]);
await page.locator(".library-item").first().waitFor();       // the page has started
await page.evaluate(async () => {
  const { edit } = await import("./model.js");
  edit(doc => {
    doc.simulation = { stop: 60, pace: 1 };
    doc.blocks = [{ name: "t", type: "Clock" }, { name: "now", type: "Display", unit: "Hz" }, { name: "m", type: "Constant", value: [[1, -0.5], [1e-7, 123456789]] }, { name: "table", type: "Display" }];
    doc.connections = [{ from: "t.out", to: "now.in" }];
    doc.layout = { t: { x: 60, y: 60 }, now: { x: 200, y: 60 }, m: { x: 60, y: 200 }, table: { x: 300, y: 200 } };
  });
});
const shown = name => page.evaluate(name => [...document.querySelectorAll(`#canvas text.number[data-block="${name}"]`)].map(node => node.textContent), name);
const check = (name, action) => action().then(() => { assert.deepEqual(errors, [], name); console.log("  ✓ " + name); });

await check("a display takes on the size of the signal dragged onto it", async () => {
  assert.deepEqual(await shown("table"), ["–"]);
  // Julia tells the size of the signal, so it comes a moment later.
  const sizeOf = () => page.evaluate(async () => { const { portsOf, findBlock } = await import("./model.js"); return portsOf(findBlock("m")).outputs[0].size.length; });
  for (let tries = 0; tries < 200 && await sizeOf() !== 2; tries++) await page.waitForTimeout(50);
  const spot = (name, output) => page.evaluate(async ([name, output]) => {
    const { x, y } = (await import("./shapes.js")).allPorts((await import("./model.js")).findBlock(name)).find(p => p.output === output);
    const q = new DOMPoint(x, y).matrixTransform(document.querySelector("#canvas > g").getScreenCTM());
    return { x: q.x, y: q.y };
  }, [name, output]);
  const a = await spot("m", true), b = await spot("table", false);
  await page.mouse.move(a.x, a.y);
  await page.mouse.down();
  await page.mouse.move((a.x + b.x) / 2, a.y);
  await page.mouse.move(b.x, b.y);
  await page.mouse.up();
  await page.waitForFunction(() => document.querySelectorAll('#canvas text.number[data-block="table"]').length === 4);
});

await check("the number follows the signal in real time", async () => {
  await page.locator("#run").click();
  await page.waitForFunction(() => Number(document.querySelector('text.number[data-block="now"]').textContent) > 0.5);
  const width = () => page.evaluate(async () => (await import("./shapes.js")).boxOf((await import("./model.js")).findBlock("now")).w);
  const first = Number(await shown("now")), wide = await width();
  await page.waitForTimeout(1000);
  const second = Number(await shown("now"));
  assert.ok(second - first > 0.5 && second - first < 2, `${first} ${second}`);
  assert.equal(await width(), wide);
  assert.deepEqual(await page.locator("#canvas text.unit").allTextContents(), ["Hz"]);        // the other has none
  // Every number and unit is inside the screen of its block.
  assert.ok(await page.evaluate(() => [...document.querySelectorAll("#canvas :is(text.number, text.unit)")].every(node => {
    const a = node.getBoundingClientRect(), b = node.parentNode.querySelector("rect.display").getBoundingClientRect();
    return a.left >= b.left && a.right <= b.right && a.top >= b.top && a.bottom <= b.bottom;
  })));
  assert.deepEqual(await shown("table"), ["1", "1.0000e−7", "−0.50000", "1.2346e8"]);
});

await check("it keeps the last value, which is grey after a change", async () => {
  await page.locator("#stop").click();
  await page.waitForFunction(() => !document.querySelector("#run").disabled);
  const last = await shown("now");
  assert.ok(Number(last) > 1);
  const isStale = () => page.evaluate(() => document.body.classList.contains("stale"));
  assert.equal(await isStale(), false);
  await page.evaluate(async () => (await import("./model.js")).edit(doc => { doc.blocks.find(b => b.name === "m").value = [[1, 2], [3, 4]]; }));
  assert.equal(await isStale(), true);
  assert.deepEqual(await shown("now"), last);
});
await check("the unit can be typed in the panel, and makes the block wider", async () => {
  const wide = () => page.evaluate(async () => (await import("./shapes.js")).boxOf((await import("./model.js")).findBlock("table")).w), before = await wide();
  await page.evaluate(async () => { const { app } = await import("./model.js"); app.selection = new Set(["table"]); app.onChange(); });
  await page.locator('[data-key="set-unit"]').fill("rad/s");
  await page.keyboard.press("Enter");
  await page.locator("#canvas text.unit", { hasText: "rad/s" }).waitFor();
  assert.ok(await wide() > before);
  if (process.env.PICTURE_DISPLAY) await page.screenshot({ path: process.env.PICTURE_DISPLAY });
});
await browser.close();
