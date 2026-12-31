// Dropping blocks on wires, with a real mouse. Started by run.jl.
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
page.setDefaultTimeout(10000);
page.on("dialog", dialog => dialog.accept());       // leave the page with unsaved changes
const errors = [];
page.on("pageerror", error => errors.push(error.message));
await page.goto(process.argv[2]);
await page.waitForSelector(".library-item");

const start = size => page.evaluate(async size => {
  const { app, edit } = await import("./model.js");
  app.selection = new Set();
  edit((doc, root) => {
    root.linear_points = [{ signal: "u.out", type: "input" }];
    doc.blocks = [{ name: "u", type: "Constant", value: size ? Array(size).fill(1) : 1 }, { name: "x", type: "Abs", ...(size ? { size: [size] } : {}) },
      { name: "y", type: "Abs", ...(size ? { size: [size] } : {}) }, { name: "g", type: "Gain" }, { name: "v", type: "Scope", ...(size ? { size: [size] } : {}) }];
    doc.connections = [{ from: "u.out", to: "x.in", name: "speed" }, { from: "u.out", to: "y.in", name: "speed", bends: [250] }, { from: "x.out", to: "v.in" }];
    doc.layout = { u: { x: 60, y: 60 }, x: { x: 400, y: 60 }, y: { x: 400, y: 200 }, g: { x: 100, y: 300 }, v: { x: 560, y: 60 } };
  });
}, size);
const wires = () => page.evaluate(async () => Object.fromEntries((await import("./model.js")).app.doc.connections.map(c => [c.to, c.name ? `${c.from} (${c.name})` : c.from])));
const at = name => page.evaluate(async name => ({ ...(await import("./model.js")).place(name) }), name);
const onScreen = (x, y) => page.evaluate(([x, y]) => {
  const q = new DOMPoint(x, y).matrixTransform(document.querySelector("#canvas > g").getScreenCTM());
  return { x: q.x, y: q.y };
}, [x, y]);
const halos = () => page.locator("path.wire-halo").count();
const before = { "x.in": "u.out (speed)", "y.in": "u.out (speed)", "v.in": "x.out" };

async function check(name, action) {
  await action();
  assert.deepEqual(errors, [], name);
  console.log("  ✓ " + name);
}
// Move a block so that its middle is at a point of the diagram.
async function move(name, x, y, { drop = true, w = 50, h = 40 } = {}) {
  const { x: left, y: top } = await at(name), a = await onScreen(left + w / 2, top + h / 2), b = await onScreen(x, y);
  await page.mouse.move(a.x, a.y);
  await page.mouse.down();
  await page.mouse.move((a.x + b.x) / 2, (a.y + b.y) / 2);
  await page.mouse.move(b.x, b.y);
  if (drop) await page.mouse.up();
}
async function dropNew(type, x, y) {
  const frame = await page.locator("#canvas").boundingBox(), spot = await onScreen(x, y);
  await page.locator(`.library-item[title^="${type}"]`).dragTo(page.locator("#canvas"), { targetPosition: { x: spot.x - frame.x, y: spot.y - frame.y } });
}

await check("a new block dropped on a wire is put into it, and one undo takes it back", async () => {
  await start();
  await dropNew("Adds up its input over time", 500, 80);
  assert.deepEqual(await wires(), { "x.in": "u.out (speed)", "y.in": "u.out (speed)", "v.in": "integrator.out", "integrator.in": "x.out" });
  assert.equal((await at("integrator")).y, 60);
  await page.locator("#undo").click();
  assert.deepEqual(await wires(), before);
  assert.equal(await page.evaluate(async () => (await import("./model.js")).app.doc.blocks.length), 5);
});

await check("a block moved onto a wire is put into it, with the branches there", async () => {
  await start();
  await move("g", 140, 85, { drop: false });
  assert.equal(await halos(), 2);
  await page.mouse.up();
  assert.deepEqual(await wires(), { "x.in": "g.out", "y.in": "g.out", "v.in": "x.out", "g.in": "u.out (speed)" });
  assert.equal((await at("g")).y, 60);         // on the wire
  assert.equal(await page.evaluate(async () => (await import("./model.js")).app.root.linear_points[0].signal), "u.out");
  assert.equal(await halos(), 0);
  await page.locator("#undo").click();
  assert.deepEqual(await wires(), before);
  assert.deepEqual(await at("g"), { x: 100, y: 300 });
});

await check("only the branch under the block is split", async () => {
  await start();
  await move("g", 340, 80);
  assert.deepEqual(await wires(), { "x.in": "g.out", "y.in": "u.out (speed)", "v.in": "x.out", "g.in": "u.out (speed)" });
});

await check("Escape and a drop beside the wire change nothing", async () => {
  await start();
  await move("g", 500, 80, { drop: false });
  assert.equal(await halos(), 1);
  await page.keyboard.press("Escape");
  await page.mouse.up();
  assert.deepEqual(await wires(), before);
  assert.equal(await halos(), 0);
  await move("g", 500, 300);
  assert.deepEqual(await wires(), before);
});

await check("a block that has wires is only moved", async () => {
  await start();
  await move("y", 500, 80, { w: 40 });
  assert.deepEqual(await wires(), before);
});

await check("a block without an output is only put there", async () => {
  await start();
  await dropNew("Plots one", 500, 80);
  assert.deepEqual(await wires(), before);
});

await check("on a wire that goes left, the block is flipped", async () => {
  await start();
  await page.evaluate(async () => (await import("./model.js")).edit(doc => { doc.layout.v = { x: 60, y: 400 }; doc.layout.x = { x: 400, y: 400, flipped: true }; doc.layout.v.flipped = true; doc.connections = doc.connections.filter(c => c.to === "v.in"); }));
  await move("g", 250, 420);
  assert.deepEqual(await wires(), { "v.in": "g.out", "g.in": "x.out" });
  assert.equal((await at("g")).flipped, true);
});

await check("the size of the signal counts", async () => {
  await start(3);
  // Julia tells the sizes, so they come a moment later.
  for (let tries = 0; tries < 200 && await page.locator("path.wire.vector").count() !== 3; tries++) await page.waitForTimeout(50);
  // The starting value of an integrator sets its size, so it does not fit here.
  await dropNew("Adds up its input over time", 500, 80);
  assert.deepEqual(await wires(), before);
  assert.match(await page.locator("#toast").innerText(), /another size/);
  await page.locator("#undo").click();
  await move("g", 300, 80);
  assert.equal((await wires())["g.in"], "u.out (speed)");
  await dropNew("Limits a signal to a range", 500, 80);
  assert.equal((await wires())["saturation.in"], "x.out");
  assert.deepEqual(await page.evaluate(async () => (await import("./model.js")).findBlock("saturation").size), [3]);
  await page.waitForTimeout(500);
  assert.deepEqual(await page.evaluate(async () => (await import("./model.js")).app.problems.map(p => p.message)), []);
});
await browser.close();
