// The data inspector: a window for the signals of many runs. Started by run.jl with the runs `one` and `two`,
// the address of an editor and a CSV file.
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const [, , inspectorUrl, editorUrl, csvFile] = process.argv;
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const context = await browser.newContext({ viewport: { width: 1200, height: 800 }, deviceScaleFactor: process.env.PICTURE_INSPECTOR ? 2 : 1 });
const page = await context.newPage(), errors = [];
page.setDefaultTimeout(15000);
page.on("pageerror", error => errors.push(error.message));
await page.goto(inspectorUrl);

const check = (name, action) => action().then(() => { assert.deepEqual(errors, [], name); console.log("  ✓ " + name); });
const legend = k => page.locator(".pane").nth(k).locator(".legend button");
const legendText = async k => (await legend(k).allInnerTexts()).map(text => text.replace(/\s+\S*$/, "").trim());
const run = name => page.locator(`.run[aria-label="${name}"]`);
const runNames = () => page.locator(".run").evaluateAll(list => list.map(node => node.getAttribute("aria-label")));

await check("signals named in Julia are plotted at once, from both runs", async () => {
  await legend(0).nth(1).waitFor();
  assert.deepEqual(await runNames(), ["two", "one"]);
  assert.deepEqual(await legendText(0), ["x, one", "x, two"]);
  assert.equal(await page.locator(".plot-svg .curve").count(), 2);
});

await check("each plot of a grid has its own signals", async () => {
  await page.locator("#rows").selectOption("2");
  await page.locator("#columns").selectOption("2");
  await page.waitForFunction(() => document.querySelectorAll(".pane").length === 4);
  await page.locator(".pane").nth(1).click();
  assert.equal(await run("two").locator("label", { hasText: "x" }).locator("input").isChecked(), false);
  await run("two").locator("label", { hasText: "y" }).locator("input").check();
  await legend(1).first().waitFor();
  assert.deepEqual([await legendText(0), await legendText(1)], [["x, one", "x, two"], ["y, two"]]);
  const boxes = await page.locator(".pane").evaluateAll(list => list.map(node => { const { x, y } = node.getBoundingClientRect(); return [x, y]; }));
  assert.ok(boxes[1][0] > boxes[0][0] && boxes[1][1] === boxes[0][1] && boxes[2][1] > boxes[0][1]);
});

await check("a plot keeps its signals when the number of rows or columns changes", async () => {
  const count = number => page.waitForFunction(number => document.querySelectorAll(".pane").length === number, number);
  await page.locator("#columns").selectOption("3");
  await count(6);
  assert.deepEqual([await legendText(0), await legendText(1), await legendText(3)], [["x, one", "x, two"], ["y, two"], []]);
  await page.locator("#columns").selectOption("1");
  await count(2);
  assert.deepEqual([await legendText(0), await legendText(1)], [["x, one", "x, two"], []]);
  // Many plots scroll, so that each stays large enough to see.
  await page.locator("#rows").selectOption("8");
  await page.locator("#columns").selectOption("8");
  await count(64);
  await page.waitForFunction(() => [...document.querySelectorAll(".pane .screen")].length === 64 && document.querySelectorAll(".curve").length === 3);
  await page.locator("#rows").selectOption("2");
  await page.locator("#columns").selectOption("2");
  await count(4);
  await page.locator(".pane").nth(1).click();
  assert.deepEqual(await legendText(1), ["y, two"]);
});

await check("a picture of all plots can be saved", async () => {
  const saved = page.waitForEvent("download");
  await page.locator('select[aria-label="Save"]').selectOption("png");
  assert.equal((await saved).suggestedFilename(), "plot.png");
  if (process.env.PICTURE_INSPECTOR) await (await saved).saveAs(process.env.PICTURE_INSPECTOR.replace(".png", "-saved.png"));
});

await check("a CSV file becomes a run", async () => {
  await page.locator("#csv-input").setInputFiles(csvFile);
  await run("flight").waitFor();
  await run("flight").locator("label", { hasText: "speed" }).locator("input").check();
  await page.waitForFunction(() => document.querySelectorAll(".pane")[1].querySelectorAll(".curve").length === 2);
  if (process.env.PICTURE_INSPECTOR) await page.screenshot({ path: process.env.PICTURE_INSPECTOR });
});

await check("two runs are compared with a tolerance", async () => {
  await page.locator("#show-comparison").click();
  await page.locator('select[aria-label="Baseline"]').selectOption({ label: "one" });
  await page.locator('select[aria-label="Compared with"]').selectOption({ label: "two" });
  const result = page.locator(".compare-table tr", { hasText: "x" }).locator("td").nth(1);
  await page.locator(".compare-table .failed").first().waitFor();
  assert.equal(await result.innerText(), "Fail");
  await page.waitForFunction(() => document.querySelectorAll(".pane").length === 2 && document.querySelectorAll(".curve").length === 3);
  if (process.env.PICTURE_INSPECTOR) await page.screenshot({ path: process.env.PICTURE_INSPECTOR.replace(".png", "-compare.png") });
  await page.locator('input[aria-label="Absolute tolerance"]').fill("100");
  await page.keyboard.press("Enter");
  await page.waitForFunction(() => document.querySelectorAll(".compare-table .failed").length === 0 && document.querySelectorAll(".compare-table .passed").length > 0);
  await page.locator("#show-plots").click();
  assert.deepEqual(await legendText(0), ["x, one", "x, two"]);
});

await check("runs can be renamed and removed", async () => {
  await page.locator('[aria-label="Rename flight"]').click();
  await page.keyboard.type("measured");
  await page.keyboard.press("Enter");
  await run("measured").waitFor();
  await page.locator('[aria-label="Remove one"]').click();
  await run("one").waitFor({ state: "detached" });
  await page.waitForFunction(() => document.querySelectorAll(".pane")[0].querySelectorAll(".curve").length === 1);
});

await check("a run of the editor arrives by itself, and the next one takes its place in the plots", async () => {
  const editor = await context.newPage();
  editor.on("pageerror", error => errors.push(error.message));
  await editor.goto(editorUrl);
  await editor.locator(".library-item").first().waitFor();
  await editor.evaluate(async () => (await import("./model.js")).edit((doc, root) => {
    root.name = "wave";
    root.simulation = { stop: 5 };
    doc.blocks = [{ name: "x", type: "Sine" }, { name: "seen", type: "Scope" }];
    doc.connections = [{ from: "x.out", to: "seen.in" }];
    doc.layout = { x: { x: 60, y: 60 }, seen: { x: 200, y: 60 } };
  }));
  if (!await editor.locator("#toolbar").isVisible()) await editor.locator("#tools").click();
  await editor.locator("#data-inspector").click();
  await editor.locator("#toast", { hasText: "already open" }).waitFor();
  await editor.locator("#run").click();
  await run("wave: Run 1").waitFor();
  await run("wave: Run 1").locator("label", { hasText: "x" }).locator("input").check();
  await editor.waitForFunction(() => !document.querySelector("#run").disabled);
  await editor.locator("#run").click();
  await run("wave: Run 2").waitFor();
  await page.waitForFunction(() => document.querySelectorAll(".pane")[1].textContent.includes("wave: Run 2"));
  assert.equal((await legendText(1)).some(text => text.includes("wave: Run 1")), false);
});

await check("the choice of plots is still there after a reload", async () => {
  await page.reload();
  await page.waitForFunction(() => document.querySelectorAll(".pane").length === 4 && document.querySelectorAll(".pane")[1].textContent.includes("wave: Run 2"));
});
await browser.close();
