// The Package explorer: load packages of blocks, see why one fails, and hide the blocks of another. Started by run.jl.
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const [url, secondUrl] = process.argv.slice(2);
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const context = await browser.newContext({ viewport: { width: 1400, height: 900 } });
const errors = [];
const open = async address => {
  const page = await context.newPage();
  page.on("pageerror", error => errors.push(error.message));
  await page.goto(address);
  await page.waitForSelector(".library-item");
  return page;
};
const picture = async name => { if (process.env.PICTURE_EXPLORER) await page.screenshot({ path: `${process.env.PICTURE_EXPLORER}-${name}.png` }); };
const page = await open(url);
const entry = name => page.locator(`.package[data-package="${name}"]`);
const state = name => entry(name).locator(".package-state").textContent();
const until = (name, wanted) => page.waitForFunction(([name, wanted]) => document.querySelector(`.package[data-package="${name}"] .package-state`)?.textContent === wanted, [name, wanted], { timeout: 180000 });
const group = (name, on = page) => on.locator("#library-list summary", { has: on.locator("small", { hasText: name }) });
const item = (summary, on = page) => on.locator(`.library-item[title^="${summary}"]`);

// Opening the window loads nothing.
await page.click("#packages");
await entry("StarBlocks").waitFor();
for (const name of ["StarBlocks", "MoonBlocks", "BrokenBlocks", "OrbitTools"]) assert.equal(await state(name), "Not loaded");
assert.equal(await entry("PlainPackage").count(), 0);
assert.match(await entry("StarBlocks").textContent(), /0\.2\.0.*From .*StarBlocks/);
assert.match(await page.getAttribute(".packages a", "href"), /blockPackages\.md$/);
assert.equal(await group("StarBlocks").count(), 0);
await picture("list");
console.log("  ✓ the explorer lists the packages of the project");

// The page can be used while a package loads. This one is compiled first, which takes a while, and then fails.
await page.click("#load-BrokenBlocks");
await until("BrokenBlocks", "Loading…");
assert.ok(await page.isDisabled("#load-StarBlocks"));
await picture("loading");
await page.click(".packages .close");
assert.equal(await page.getAttribute("#packages", "aria-busy"), "true");
await item("Multiplies by a constant").click();
await page.waitForFunction(async () => (await import("./model.js")).app.ports.gain?.inputs.length === 1);
assert.equal(await page.getAttribute("#packages", "aria-busy"), "true");           // Julia has checked the model in the meantime
await page.waitForFunction(() => /BrokenBlocks could not be loaded/.test(document.querySelector("#toast.shown")?.textContent), null, { timeout: 180000 });
assert.equal(await page.getAttribute("#packages", "aria-busy"), "false");
await page.click("#packages");
await until("BrokenBlocks", "Failed");
assert.match(await entry("BrokenBlocks").textContent(), /could not compile/);
assert.equal(await page.textContent("#load-BrokenBlocks"), "Try again");
console.log("  ✓ the page works while a package loads");

await page.click("#load-StarBlocks");
await until("StarBlocks", "Loaded");
assert.deepEqual(await entry("StarBlocks").locator("li strong").allTextContents(), ["Star", "Twice"]);
assert.deepEqual(await entry("StarBlocks").locator("li small").allTextContents(), ["Shines", "Doubles a signal"]);
assert.equal(await page.locator("#load-StarBlocks").count(), 0);
assert.deepEqual(await group("StarBlocks").allTextContents(), ["StarsStarBlocks", "MathsStarBlocks"]);       // Embody has a group Maths too
assert.match(await item("Doubles a signal").getAttribute("title"), /From the package StarBlocks/);
await page.click("#load-MoonBlocks");
await until("MoonBlocks", "Failed");
assert.match(await entry("MoonBlocks").textContent(), /`Twice` is already registered, by the package `StarBlocks`.*Restart Julia/);
assert.equal(await page.locator("#load-MoonBlocks").count(), 0);
assert.equal(await group("MoonBlocks").count(), 0);
await picture("loaded");
console.log("  ✓ loading a package adds its blocks, and one that fails says why");

// Hide the blocks of a package that the model uses.
await page.click(".packages .close");
await item("Doubles a signal").click();
const model = () => page.evaluate(async () => JSON.stringify((await import("./model.js")).app.root));
await page.waitForFunction(async () => (await import("./model.js")).app.ports.twice?.outputs.length === 1);
const before = await model();
await picture("library");
await page.click("#packages");
await page.click("#show-StarBlocks");
assert.equal(await group("StarBlocks").count(), 0);
await page.click(".packages .close");
await page.fill("#search", "doubles");
assert.equal(await page.locator(".library-item").count(), 0);
await page.fill("#search", "");
assert.equal(await model(), before);
assert.equal(await page.textContent("#state"), "Ready");
// The choice stays for another editor, which has an address of its own.
const second = await open(secondUrl);
assert.equal(await group("StarBlocks", second).count(), 0);
await second.click("#packages");
assert.equal(await second.isChecked("#show-StarBlocks"), false);
await second.click("#show-StarBlocks");
assert.equal(await group("StarBlocks", second).count(), 2);
await second.close();
await page.reload();
await group("StarBlocks").first().waitFor();
console.log("  ✓ hiding the blocks of a package changes only the library, and is remembered");

assert.deepEqual(errors, []);
await browser.close();
