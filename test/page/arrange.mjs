// Arranging a diagram from the menu of the empty canvas, with a real mouse. Started by run.jl.
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
page.setDefaultTimeout(10000);
page.on("dialog", dialog => dialog.accept());       // discard the changes to the model before
const errors = [];
page.on("pageerror", error => errors.push(error.message));
await page.goto(process.argv[2]);
await page.waitForSelector(".library-item");

const entry = page.getByRole("menuitem", { name: "Auto arrange" }), toast = page.locator("#toast");
const documentText = () => page.evaluate(async () => (await import("./model.js")).snapshot());
const boxes = () => page.evaluate(async () => {
  const { app } = await import("./model.js"), { boxOf } = await import("./shapes.js");
  return app.doc.blocks.map(block => ({ name: block.name, ...boxOf(block) }));
});
async function openMenu() {
  const { x, y } = await page.locator("#canvas").boundingBox();
  await page.mouse.dblclick(x + 5, y + 5);
}
async function show(example) {
  await page.selectOption("#examples", example);
  await page.waitForSelector("path.wire", { state: "attached" });
  await page.waitForTimeout(500);           // Julia tells the ports a moment later
}
// Returns the number of crossings before and after.
async function arrange() {
  await toast.evaluate(node => { node.textContent = ""; });
  await openMenu();
  await entry.click();
  await toast.filter({ hasText: "Arranged" }).waitFor();
  return (await toast.textContent()).match(/\d+/g).map(Number);
}
// What the model does, without where things are.
const meaning = text => JSON.stringify(JSON.parse(text), (key, value) => key === "layout" || key === "bends" ? undefined : value);

async function check(name, action) {
  await action();
  assert.deepEqual(errors, [], name);
  console.log("  ✓ " + name);
}

await check("an empty diagram has nothing to arrange", async () => {
  await openMenu();
  assert.equal(await entry.isDisabled(), true);
  await page.keyboard.press("Escape");
  assert.equal(await entry.count(), 0);
});

await check("a single click opens no menu", async () => {
  await show("fly_aircraft");
  const { x, y } = await page.locator("#canvas").boundingBox();
  await page.mouse.click(x + 5, y + 5);
  assert.equal(await entry.count(), 0);
  await page.waitForTimeout(500);           // or it would count for the next double-click
});

// With the most crossings that may be left. The ports of fly_aircraft are in an order that makes some unavoidable.
for (const [example, most] of [["fly_aircraft", 6], ["six_dof_aircraft", 0]]) await check(`${example} gets fewer crossings, and one undo takes it back`, async () => {
  await show(example);
  const old = await documentText(), [before, after] = await arrange(), text = await documentText();
  assert.ok(after < before && after <= most, `${before} crossings became ${after}`);
  assert.equal(meaning(text), meaning(old));
  const all = await boxes();
  for (const a of all) for (const b of all) {
    assert.ok(a.name >= b.name || a.x + a.w <= b.x || b.x + b.w <= a.x || a.y + a.h <= b.y || b.y + b.h <= a.y, `${a.name} lies on ${b.name}`);
  }
  await page.locator("#canvas").focus();
  await page.keyboard.press("Control+z");
  assert.equal(await documentText(), old);
});

// The places of both ends of the wires into a block.
const endsOf = name => page.evaluate(async name => {
  const { app, split, findBlock } = await import("./model.js"), { portPosition } = await import("./shapes.js");
  const at = (path, output) => { const [block, port] = split(path); return portPosition(findBlock(block), port, output).y; };
  return app.doc.connections.filter(c => split(c.to)[0] === name).map(c => [at(c.from, true), at(c.to, false)]);
}, name);

await check("a block with several ports grows, so that its wires run straight", async () => {
  await show("fly_aircraft");
  const height = async () => (await boxes()).find(b => b.name === "aircraft").h, old = await height();
  await arrange();
  const grown = await height();
  assert.ok(grown > old, `${old} became ${grown}`);
  assert.match(await toast.textContent(), /new size/);
  for (const [from, to] of await endsOf("aircraft")) assert.equal(from, to);
  await arrange();
  assert.equal(await height(), grown);        // it does not grow again
});

await check("a flipped block stays in the path that runs back", async () => {
  await show("digital_motor_control");
  await page.evaluate(async () => { const model = await import("./model.js"); model.enter(["motor"]); model.app.onChange(); });
  const flipped = await page.evaluate(async () => { const { app } = await import("./model.js"); return Object.keys(app.doc.layout).filter(name => app.doc.layout[name].flipped); });
  assert.equal(flipped.length, 1);
  await arrange();
  const ends = await page.evaluate(async name => {
    const { app, split, findBlock } = await import("./model.js"), { boxOf } = await import("./shapes.js");
    const x = path => boxOf(findBlock(split(path)[0])).x, wires = app.doc.connections;
    return { source: x(wires.find(c => split(c.to)[0] === name).from), target: x(wires.find(c => split(c.from)[0] === name).to) };
  }, flipped[0]);
  assert.ok(ends.target < ends.source);
});
await browser.close();
