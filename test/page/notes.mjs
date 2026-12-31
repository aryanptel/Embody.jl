// The note about an algebraic loop, which does not stop a run. Started by run.jl.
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
await page.waitForFunction(async () => (await import("./model.js")).app.library.size > 0);

const change = more => page.evaluate(async more => {
  const { edit } = await import("./model.js");
  edit(doc => {
    doc.blocks = [{ name: "r", type: "Constant" }, { name: "e", type: "Sum", signs: "+-" }, { name: "k", type: more }];
    doc.connections = [["r.out", "e.in1"], ["k.out", "e.in2"], ["e.out", "k.in"]].map(([from, to]) => ({ from, to }));
    doc.layout = { r: { x: 60, y: 60 }, e: { x: 200, y: 60 }, k: { x: 340, y: 60 } };
  });
}, more);

await change("Gain");
const note = page.locator("#problems .note");
await note.waitFor();
assert.match(await note.innerText(), /algebraic loop: `e` → `k` → `e`/);
assert.equal(await page.locator("#problems .problem:not(.note)").count(), 0);
assert.equal(await page.locator("#state").innerText(), "Ready");
assert.equal(await page.locator("#problems").evaluate(panel => panel.classList.contains("only-notes")), true);
await note.locator("button").click();
assert.deepEqual(await page.evaluate(async () => [...(await import("./model.js")).app.selection].sort()), ["e", "k"]);
if (process.env.PICTURE_NOTES) await page.screenshot({ path: process.env.PICTURE_NOTES });
console.log("  ✓ an algebraic loop gives a note that selects its blocks");

await change("Integrator");
await page.locator("#problems").waitFor({ state: "hidden" });
console.log("  ✓ the note goes away with the loop");
assert.deepEqual(errors, []);
await browser.close();
