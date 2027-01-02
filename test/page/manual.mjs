// A manual switch, turned by a double-click. Started by run.jl.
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
    doc.simulation = { stop: 1 };
    doc.blocks = [{ name: "a", type: "Constant", value: 1 }, { name: "b", type: "Constant", value: 2 }, { name: "s", type: "ManualSwitch" }];
    doc.connections = [{ from: "a.out", to: "s.in1" }, { from: "b.out", to: "s.in2" }];
    doc.layout = { a: { x: 60, y: 60 }, b: { x: 60, y: 160 }, s: { x: 200, y: 100 } };
  });
});
const check = (name, action) => action().then(() => { assert.deepEqual(errors, [], name); console.log("  ✓ " + name); });
const position = () => page.evaluate(async () => (await import("./model.js")).findBlock("s").input ?? "in1");
// The input at whose height the lever ends, and whose contact is filled.
const shown = () => page.evaluate(async () => {
  const { allPorts, boxOf } = await import("./shapes.js"), block = (await import("./model.js")).findBlock("s");
  const end = Number(document.querySelector("#canvas .lever").getAttribute("d").split(" ").at(-1)) + boxOf(block).y;
  const filled = Number(document.querySelector("#canvas .contact.chosen").getAttribute("cy")) + boxOf(block).y;
  return end === filled ? allPorts(block).find(p => !p.output && p.y === end)?.path : "unclear";
});
async function doubleClick() {
  await page.waitForTimeout(500);         // not a part of the double-click before
  const { x, y } = await page.evaluate(async () => {
    const { x, y, w, h } = (await import("./shapes.js")).boxOf((await import("./model.js")).findBlock("s"));
    const q = new DOMPoint(x + w / 2, y + h / 2).matrixTransform(document.querySelector("#canvas > g").getScreenCTM());
    return { x: q.x, y: q.y };
  });
  await page.mouse.dblclick(x, y);
}

await check("a double-click turns the switch, and its lever shows that", async () => {
  assert.equal(await shown(), "s.in1");
  await doubleClick();
  assert.deepEqual([await position(), await shown()], ["in2", "s.in2"]);
  assert.equal(await page.locator("dialog[open]").count(), 0);
  await doubleClick();
  assert.deepEqual([await position(), await shown()], ["in1", "s.in1"]);
});

await check("undo turns it back", async () => {
  await page.keyboard.press("Control+z");
  assert.deepEqual([await position(), await shown()], ["in2", "s.in2"]);
});

await check("the lever is right in a flipped and in a larger block", async () => {
  for (const change of [{ flipped: true }, { width: 80, height: 100 }]) {
    await page.evaluate(async change => (await import("./model.js")).edit(doc => Object.assign(doc.layout.s, change)), change);
    assert.equal(await shown(), "s.in2");
  }
  if (process.env.PICTURE_MANUAL) await page.screenshot({ path: process.env.PICTURE_MANUAL });
});

await check("a run follows a turn of the switch, and goes on", async () => {
  await page.evaluate(async () => (await import("./model.js")).edit(doc => {
    doc.simulation = { stop: 60, pace: 1 };
    doc.blocks.push({ name: "t", type: "Clock" }, { name: "now", type: "Display" }, { name: "d", type: "Display" }, { name: "v", type: "Scope" });
    doc.connections.push({ from: "t.out", to: "now.in" }, { from: "s.out", to: "d.in" }, { from: "s.out", to: "v.in" });
    Object.assign(doc.layout, { t: { x: 60, y: 300 }, now: { x: 200, y: 300 }, d: { x: 340, y: 60 }, v: { x: 340, y: 180 } });
  }));
  const number = name => page.evaluate(name => Number(document.querySelector(`text.number[data-block="${name}"]`).textContent), name);
  const shows = (name, value) => page.waitForFunction(([name, value]) => Number(document.querySelector(`text.number[data-block="${name}"]`).textContent) === value, [name, value]);
  await page.locator("#run").click();
  await page.waitForFunction(() => Number(document.querySelector('text.number[data-block="now"]').textContent) > 0.5);
  assert.equal(await number("d"), 2);
  for (const value of [1, 2, 1]) {
    const before = await number("now");
    await doubleClick();
    await shows("d", value);
    await page.waitForFunction(before => Number(document.querySelector('text.number[data-block="now"]').textContent) > before + 0.5, before);
    assert.ok(await number("now") < before + 4);           // it did not begin again, nor jump
  }
  await page.keyboard.press("Control+z");
  await shows("d", 2);
  assert.ok(await page.locator("#run").isDisabled());      // still the same run
  const isOld = () => page.locator(".scope-window footer", { hasText: "The model has changed" }).count();
  assert.equal(await page.locator(".scope-window footer").count(), 1);
  assert.equal(await isOld(), 0);
  await page.locator("#stop").click();
  await page.waitForFunction(() => !document.querySelector("#run").disabled);
  assert.equal(await isOld(), 0);
  await doubleClick();                                     // after the run, the results are old
  assert.equal(await isOld(), 1);
  await page.keyboard.press("Control+z");
  assert.equal(await isOld(), 0);
});

await check("the position is saved", async () => {
  await page.keyboard.press("Control+s");
  await page.waitForFunction(() => document.body.innerText.includes("Saved."));
});
await browser.close();
