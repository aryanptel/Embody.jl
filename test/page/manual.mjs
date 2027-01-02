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

await check("the position is saved", async () => {
  await page.keyboard.press("Control+s");
  await page.waitForFunction(() => document.body.innerText.includes("Saved."));
});
await browser.close();
