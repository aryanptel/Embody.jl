// Changing the size of blocks, with a real mouse. Started by run.jl.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const [url, file] = process.argv.slice(2);
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
const errors = [];
page.on("pageerror", error => errors.push(error.message));
await page.goto(url);
await page.waitForSelector("path.wire", { state: "attached" });
await page.waitForTimeout(500);

const place = name => page.evaluate(async name => ({ ...(await import("./model.js")).place(name) }), name);
const box = name => page.evaluate(async name => {
  const { x, y, w, h } = (await import("./shapes.js")).boxOf((await import("./model.js")).findBlock(name));
  return { x, y, w, h };
}, name);
const ports = name => page.evaluate(async name =>
  (await import("./shapes.js")).allPorts((await import("./model.js")).findBlock(name)).map(({ x, y }) => ({ x, y })), name);
const wireEnds = () => page.evaluate(() => [...document.querySelectorAll("path.wire")].map(p => p.getAttribute("d").slice(1).split("L"))
  .map(list => [list[0], list.at(-1)]));
const textOf = name => page.evaluate(name => [...document.querySelectorAll("#canvas g.block")]
  .find(g => g.querySelector(".name").textContent === name).querySelector("text").textContent, name);
const corners = () => page.locator("rect.corner").count();
const select = names => page.evaluate(async names => { const { app } = await import("./model.js"); app.selection = new Set(names); app.wire = null; app.onChange(); }, names);
const onScreen = p => page.evaluate(({ x, y }) => {
  const q = new DOMPoint(x, y).matrixTransform(document.querySelector("#canvas > g").getScreenCTM());
  return { x: q.x, y: q.y };
}, p);
async function drag(from, dx, dy, { drop = true } = {}) {
  const a = await onScreen(from), b = await onScreen({ x: from.x + dx, y: from.y + dy });
  await page.mouse.move(a.x, a.y);
  await page.mouse.down();
  await page.mouse.move((a.x + b.x) / 2, (a.y + b.y) / 2);
  await page.mouse.move(b.x, b.y);
  if (drop) await page.mouse.up();
}
// Drag a corner of a block, such as "right bottom".
async function resize(name, corner, dx, dy, options) {
  await select([name]);
  const { x, y, w, h } = await box(name);
  await drag({ x: corner.includes("left") ? x : x + w, y: corner.includes("top") ? y : y + h }, dx, dy, options);
}
const undo = () => page.keyboard.press("Control+z");

async function check(name, action) {
  await action();
  assert.deepEqual(errors, [], name);
  console.log("  ✓ " + name);
}

await check("corners are shown for one selected block", async () => {
  assert.equal(await corners(), 0);
  await select(["k"]);
  assert.equal(await corners(), 4);
  await select(["k", "m"]);
  assert.equal(await corners(), 0);
});

await check("a corner changes the size, and undo takes it back", async () => {
  const at = await place("x");
  await resize("x", "right bottom", 43, 38);
  assert.deepEqual(await box("x"), { x: at.x, y: at.y, w: 80, h: 80 });
  assert.deepEqual(await place("x"), { ...at, width: 80, height: 80 });
  await undo();
  assert.deepEqual(await place("x"), at);
});

await check("the opposite corner stays in place", async () => {
  const at = await place("x");
  await resize("x", "left top", -40, -20);
  assert.deepEqual(await box("x"), { x: at.x - 40, y: at.y - 20, w: 80, h: 60 });
  await undo();
  await resize("x", "left bottom", -20, 40);
  assert.deepEqual(await box("x"), { x: at.x - 20, y: at.y, w: 60, h: 80 });
  await undo();
  assert.deepEqual(await place("x"), at);
});

await check("a block does not become too small, nor move when pushed", async () => {
  const at = await place("m");
  await resize("m", "left top", 200, 200);
  assert.deepEqual(await place("m"), at);
  await resize("x", "right bottom", 40, 40);
  await resize("x", "right bottom", -300, -300);
  assert.deepEqual(Object.keys(await place("x")).sort(), ["x", "y"]);      // back to the automatic size
  await undo();
  await undo();
});

await check("only a constant can be low, with its name beside it", async () => {
  const at = await place("low");
  await resize("low", "right bottom", 0, -300);
  assert.deepEqual(await box("low"), { x: at.x, y: at.y, w: 40, h: 20 });
  assert.equal((await place("low")).height, 20);
  assert.deepEqual(await ports("low"), [{ x: at.x + 40, y: at.y + 10 }]);
  const name = () => page.evaluate(() => {
    const block = [...document.querySelectorAll("#canvas g.block")].find(g => g.querySelector(".name").textContent === "low");
    const text = block.querySelector(".name").getBBox();
    return { left: text.x, right: text.x + text.width, top: text.y, bottom: text.y + text.height };
  });
  let text = await name();
  assert.ok(text.right <= 0 && text.top >= 0 && text.bottom <= 20, JSON.stringify(text));
  await resize("low", "right bottom", 0, 20);
  assert.deepEqual(await place("low"), at);                 // the usual height is not kept
  text = await name();
  assert.ok(text.top >= 40, JSON.stringify(text));
  await undo();
  await undo();
  assert.deepEqual(await place("low"), at);
});

await check("Escape leaves the size as it was", async () => {
  const at = await place("x");
  await resize("x", "left top", -60, -60, { drop: false });
  assert.equal((await box("x")).w, 100);
  await page.keyboard.press("Escape");
  await page.mouse.up();
  assert.deepEqual(await place("x"), at);
});

await check("ports spread, stay on the grid, and keep their wires", async () => {
  await resize("m", "right bottom", 20, 60);
  const spots = await ports("m"), { y, h } = await box("m");
  assert.deepEqual(spots.map(p => p.y - y), [20, 60, 100, 60]);
  assert.equal(h, 120);
  const ends = (await wireEnds()).flat();
  for (const p of spots) assert.ok(ends.includes(`${p.x} ${p.y}`), JSON.stringify([p, ends]));
});

await check("the bar of a mux is thin, and its output has no gap", async () => {
  const spots = await page.evaluate(() => {
    const block = [...document.querySelectorAll("#canvas g.block")].find(g => g.querySelector(".name").textContent === "m");
    const bar = block.querySelector(".body.bar").getBBox(), line = block.querySelector("path.stem").getBBox();
    return { thick: bar.width, end: bar.x + bar.width, from: line.x, to: line.x + line.width };
  });
  await undo();                     // the usual size again
  const thick = await page.evaluate(() => [...document.querySelectorAll("#canvas g.block")]
    .find(g => g.querySelector(".name").textContent === "m").querySelector(".body.bar").getBBox().width);
  assert.equal(thick, 5);
  await page.locator("#redo").click();
  assert.deepEqual([spots.end, spots.to], [spots.from, (await box("m")).w]);
});

await check("a sum stays round", async () => {
  await resize("e", "right bottom", 40, 0);
  const { w, h } = await box("e");
  assert.deepEqual([w, h], [80, 80]);
});

await check("a formula that does not fit is shown as f(u)", async () => {
  assert.equal(await textOf("short"), "0.5 * a^2 * b");
  assert.equal(await textOf("long"), "f(u)");
  assert.ok((await box("long")).w <= 80);
  await resize("long", "right bottom", 80, 0);
  assert.equal(await textOf("long"), "f(u)");                    // still too narrow
  await resize("long", "right bottom", 120, 0);
  assert.equal(await textOf("long"), "0.5 * 1.225 * a^2 * 10.18 * b");
  const inside = await page.evaluate(() => {
    const block = [...document.querySelectorAll("#canvas g.block")].find(g => g.querySelector(".name").textContent === "long");
    const text = block.querySelector("text").getBBox(), body = block.querySelector(".body").getBBox();
    const label = Math.max(...[...block.querySelectorAll(".label")].map(l => l.getBBox()).map(b => b.x + b.width));
    return text.x >= label && text.x + text.width <= body.x + body.width;
  });
  assert.ok(inside);
  await undo();
  await undo();
  assert.equal(await textOf("long"), "f(u)");
});

await check("a wider block shows more of its text", async () => {
  assert.equal(await textOf("k"), "-K-");
  await resize("k", "right bottom", 100, 40);
  assert.equal(await textOf("k"), "0.123456789");
});

await check("Automatic size", async () => {
  const at = await place("k");
  await page.getByRole("button", { name: "Automatic size" }).click();
  assert.equal(await textOf("k"), "-K-");
  assert.equal(await page.getByRole("button", { name: "Automatic size" }).count(), 0);
  await page.locator("#undo").click();
  assert.deepEqual(await place("k"), at);
});

await check("the middle of a block still moves it, and a double-click on a corner opens it", async () => {
  const at = await place("x"), { x, y, w, h } = await box("x");
  await select(["x"]);
  await drag({ x: x + w / 2, y: y + h / 2 }, 20, 20);
  assert.deepEqual(await place("x"), { ...at, x: at.x + 20, y: at.y + 20 });
  await undo();
  await select([]);
  const corner = await onScreen({ x: x + 2, y: y + 2 });
  await page.waitForTimeout(500);
  await page.mouse.dblclick(corner.x, corner.y);
  await page.locator("dialog[open]").waitFor();
  await page.keyboard.press("Escape");
  await page.locator("dialog[open]").waitFor({ state: "detached" }).catch(() => {});
  assert.deepEqual(await place("x"), at);
});

await check("copies keep the size", async () => {
  await select(["m"]);
  await page.keyboard.press("Control+c");
  await page.keyboard.press("Control+v");
  const { w, h } = await box("m2");
  assert.deepEqual([w, h], [(await box("m")).w, (await box("m")).h]);
  await undo();
});

await check("the file keeps the size", async () => {
  const before = await Promise.all(["k", "m", "e", "x"].map(box));
  await page.keyboard.press("Control+s");
  await page.waitForFunction(() => document.body.innerText.includes("Saved."));
  const text = readFileSync(file, "utf8");
  assert.match(text, /\[layout\.m\]\nx = \d+\ny = \d+\nwidth = 30\nheight = 120\n/);
  await page.reload();
  await page.waitForSelector("path.wire", { state: "attached" });
  assert.deepEqual(await Promise.all(["k", "m", "e", "x"].map(box)), before);
});

if (process.env.PICTURE) {
  for (const name of ["s", "x", "clock", "view", "tf", "tag", "sine", "choice"]) await resize(name, "right bottom", 40, 60);
  await page.keyboard.press("Space");
  await page.screenshot({ path: process.env.PICTURE });
}
await browser.close();
