// Choosing files in the window of the editor. Started by run.jl, in a folder with winch.slx, params.m and inside/gain.toml.
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const load = name => { try { return require(name); } catch { return null; } };
const { chromium } = load("playwright-core") ?? require("playwright");
const [url] = process.argv.slice(2);
const executablePath = process.env.BROWSER_PATH;
const browser = await chromium.launch(executablePath ? { executablePath } : process.env.CI ? { channel: "chrome" } : {});
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
const errors = [];
page.on("pageerror", error => errors.push(error.message));
page.on("dialog", dialog => dialog.accept());            // discard changes
await page.goto(url);
await page.waitForSelector(".library-item");
await page.waitForTimeout(500);

const rows = () => page.$$eval("#file-window .entry span", spans => spans.map(span => span.textContent));
const row = name => `#file-window .entry:has(span:text-is("${name}"))`;
const isOpen = () => page.evaluate(() => document.querySelector("#file-window").open);
const closed = () => page.waitForFunction(() => !document.querySelector("#file-window").open);
const name = () => page.evaluate(async () => (await import("./model.js")).app.root.name);

await page.keyboard.press("Control+o");
await page.waitForSelector(row("winch.slx"));
assert.deepEqual(await rows(), ["inside", "winch.slx"]);
if (process.env.PICTURE_FILES) await page.screenshot({ path: process.env.PICTURE_FILES });
await page.click(row("inside"));
await page.waitForSelector(row("gain.toml"));
assert.deepEqual(await rows(), ["broken.toml", "gain.toml"]);
await page.click("#file-window .where button");
await page.waitForSelector(row("winch.slx"));
console.log("  ✓ the file window begins in Julia's current folder and goes into others");

const folder = await page.inputValue("#file-window .where input");
await page.fill("#file-window .where input", folder + "/nowhere");
await page.keyboard.press("Enter");
await page.waitForFunction(() => /there is no folder/.test(document.querySelector("#file-window .complaint").textContent));
await page.fill("#file-window .where input", folder + "/inside/broken.toml");
await page.keyboard.press("Enter");
await page.waitForSelector(`${row("broken.toml")}[aria-pressed=true]`);
await page.click("#file-window .primary");
await page.waitForFunction(() => /not a valid model file/.test(document.querySelector("#file-window .complaint").textContent));
assert.ok(await isOpen());
await page.keyboard.press("ArrowDown");
await page.focus(row("broken.toml"));
await page.keyboard.press("ArrowDown");
await page.keyboard.press("Enter");
await closed();
assert.equal(await name(), "gain");
assert.equal(await page.textContent("#file-name"), "gain.toml");
console.log("  ✓ a typed path, a file that cannot be opened, and the keys");

await page.evaluate(async () => { const { edit } = await import("./model.js"); edit((_, doc) => { doc.name = "renamed"; }); });
await page.keyboard.press("Control+s");
await page.waitForFunction(() => document.querySelector("#file-name").textContent === "gain.toml" && document.querySelector("#toast").textContent === "Saved.");
await page.reload();
await page.waitForSelector(".library-item");
await page.waitForFunction(async () => (await import("./model.js")).app.root.name === "renamed");
console.log("  ✓ Save writes to the file that was opened");

// It begins where the last file was, so go up. A Simulink model asks for its variables, which a script gives.
await page.click("#open");
await page.waitForSelector(row("gain.toml"));
await page.click("#file-window .where button");
await page.dblclick(row("winch.slx"));
await page.waitForSelector("#dialog .import");
await closed();
await page.fill("#value-MODE", "1");
await page.click("text=Read a MATLAB file");
await page.waitForSelector(row("params.m"));
await page.dblclick(row("params.m"));
await closed();
assert.match(await page.textContent("#dialog .summary"), /2 of 3 values are from params.m/);
await page.click("#dialog .primary");
await page.waitForSelector("#import-report:not([hidden])");
assert.equal(await name(), "winch");
assert.match(await page.textContent("#file-name"), /Not saved to a file/);
console.log("  ✓ a Simulink model and a MATLAB script");

await page.click("#open");
await page.waitForSelector(row("winch.slx"));
await page.keyboard.press("Escape");
assert.ok(!await isOpen());
assert.equal(await name(), "winch");

assert.deepEqual(errors, []);
await browser.close();
