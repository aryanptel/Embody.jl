// The tools around the diagram, with a real mouse and keyboard. Started by run.jl.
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

const blocks = () => page.evaluate(async () => { const { app } = await import("./model.js"); return app.doc.blocks.map(b => ({ type: b.type, ...app.doc.layout[b.name] })); });
const corner = async () => { const { x, y } = await page.locator("#canvas").boundingBox(); return { x: x + 105, y: y + 85 }; };

async function check(name, action) {
  await action();
  assert.deepEqual(errors, [], name);
  console.log("  ✓ " + name);
}

await check("a double-click on an empty place finds a block and puts it there", async () => {
  const { x, y } = await corner();
  await page.mouse.dblclick(x, y);
  await page.keyboard.type("integ");
  await page.getByRole("menuitem", { name: "Integrator", exact: true }).waitFor();
  await page.keyboard.press("Enter");
  assert.deepEqual(await blocks(), [{ type: "Integrator", x: 90, y: 70 }]);       // the middle of the block is at the mouse
  assert.equal(await page.locator(".menu").count(), 0);
});

await check("words that fit no block add nothing", async () => {
  const { x, y } = await corner();
  await page.mouse.dblclick(x + 300, y + 200);
  await page.keyboard.type("no such block");
  await page.keyboard.press("Enter");
  assert.equal((await blocks()).length, 1);
  await page.keyboard.press("Escape");
  assert.equal(await page.locator(".menu").count(), 0);
});

await check("the arrow keys go from the search to the results", async () => {
  const { x, y } = await corner();
  await page.mouse.dblclick(x + 300, y + 200);
  await page.keyboard.type("gain");
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("Enter");
  assert.equal((await blocks())[1].type, "Gain");
});

await check("/ searches the library, also when it is hidden", async () => {
  await page.locator("#toggle-library").click();
  assert.equal(await page.locator("#library").isVisible(), false);
  await page.keyboard.press("/");
  await page.keyboard.type("gain");
  assert.equal(await page.locator("#search").inputValue(), "gain");
  assert.equal(await page.locator(".library-item").first().isVisible(), true);
  await page.locator("#search").fill("");
});

await check("a category of the library stays folded", async () => {
  await page.locator("#library summary").first().click();
  await page.waitForTimeout(100);
  await page.locator("#search").fill("gain");
  await page.locator("#search").fill("");
  assert.equal(await page.locator("#library details").first().getAttribute("open"), null);
  assert.notEqual(await page.locator("#library details").nth(1).getAttribute("open"), null);
});

await check("the zoom shown goes back to full size, and Fit leaves room for the tools", async () => {
  await page.locator("#zoom-in").click();
  assert.equal(await page.locator("#zoom-level").textContent(), "125%");
  await page.locator("#zoom-level").click();
  assert.equal(await page.locator("#zoom-level").textContent(), "100%");
  await page.locator("#fit").click();
  const tools = await page.locator("#view-tools").boundingBox();
  for (const block of await page.locator("#canvas g.block").all()) { const b = await block.boundingBox(); assert.ok(b.y + b.height <= tools.y); }
});

await check("? lists the shortcuts", async () => {
  await page.locator("#canvas").focus();
  await page.keyboard.press("?");
  assert.equal(await page.getByText("Mouse and keyboard").isVisible(), true);
  await page.keyboard.press("Escape");
  assert.equal(await page.locator("dialog[open]").count(), 0);
});

await check("Tools opens a toolbar, which is still open the next time", async () => {
  assert.equal(await page.locator("#toolbar").isVisible(), false);
  await page.locator("#tools").click();
  for (const id of ["analyse", "c-code", "sil"]) assert.equal(await page.locator("#toolbar #" + id).isVisible(), true, id);
  await page.reload();
  await page.locator("#toolbar").waitFor();
  assert.equal(await page.locator("#tools").getAttribute("aria-expanded"), "true");
});

await check("a test of C code asks for a subsystem", async () => {
  await page.locator("#sil").click();
  await page.locator("#toast").filter({ hasText: "Select the subsystem" }).waitFor();
  assert.equal(await page.locator("dialog[open]").count(), 0);
});

await check("each solver can be chosen", async () => {
  for (const [solver, name] of [["ode45", "Dormand"], ["ode23", "Bogacki"], ["stiff", "Rodas5P"], ["rk4", "RK4"], ["variable", "Tsit5"]]) {
    await page.selectOption("#solver", solver);
    await page.locator("#solver-name").filter({ hasText: name }).waitFor();
    assert.equal(await page.locator("#step-size").isVisible(), solver === "rk4", solver);      // only fixed steps have a length
  }
});

await check("nothing is cut off in a small window", async () => {
  await page.selectOption("#solver", "rk4");       // shows the step too
  for (const width of [1024, 1130, 1280, 1450, 1650, 1920]) {
    await page.setViewportSize({ width, height: 720 });
    assert.deepEqual(await page.evaluate(() => ["top-bar", "toolbar", "diagram-bar"].filter(id => { const bar = document.getElementById(id); return bar.scrollWidth > bar.clientWidth; })), [], `at ${width}`);
  }
});
await browser.close();
