// Opening and saving YAML files with comments, with the file windows of the browser. Started by run.jl.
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
// A test cannot use the file windows of the system, so these files are only in the page.
await page.addInitScript(() => {
  const handles = {};
  window.files = { "other.yaml": "# the other header\nformat_version: 1\nname: other\n" };
  const handle = name => handles[name] ??= {
    name,
    getFile: async () => new File([files[name] ?? ""], name),
    createWritable: async () => ({ write: async text => { files[name] = text; }, close: async () => {} }),
    isSameEntry: async other => other.name === name,
  };
  window.showOpenFilePicker = async () => [handle(window.chosen)];
  window.showSaveFilePicker = async options => { window.suggested = options.suggestedName; return handle(window.chosen); };
});
await page.goto(url);
await page.waitForSelector(".library-item");
await page.waitForTimeout(500);

const text = name => page.evaluate(name => files[name], name);
const choose = name => page.evaluate(name => { window.chosen = name; }, name);
async function press(keys) {
  await page.keyboard.press(keys);
  await page.waitForTimeout(700);
}
const message = () => page.evaluate(() => document.body.innerText);

// A new model becomes a YAML file.
await choose("first.yaml");
await press("Control+s");
assert.match(await page.evaluate(() => suggested), /\.yaml$/);
assert.match(await text("first.yaml"), /^format_version: 1/);
console.log("  ✓ a new model becomes a YAML file");

await page.evaluate(() => { files["a.yaml"] = `# a header
format_version: 1
name: a
simulation: {stop: 3}
blocks:
  - {name: one, type: Step}      # the first
  - {name: two, type: Gain}      # the second
layout:
  one: {x: 100, y: 100}
  two: {x: 250, y: 100}
`; });
await choose("a.yaml");
await press("Control+o");
assert.equal(await page.evaluate(async () => (await import("./model.js")).app.root.name), "a");

// Changed by hand while it is open.
await page.evaluate(() => { files["a.yaml"] = files["a.yaml"].replace("# the first", "# the very first"); });
await page.fill("#stop-time", "8");
await press("Control+s");
let saved = await text("a.yaml");
assert.match(saved, /stop: 8/);
for (const comment of ["# a header", "# the very first", "# the second"]) assert.ok(saved.includes(comment), comment);
console.log("  ✓ comments in a YAML file stay when it is saved");

await choose("other.yaml");
await press("Control+Shift+s");
assert.equal(await page.evaluate(() => suggested), "a.yaml");
saved = await text("other.yaml");
for (const comment of ["# a header", "# the other header", "# the very first"]) assert.ok(saved.includes(comment), comment);
await choose("b.toml");
await press("Control+Shift+s");
assert.match(await text("b.toml"), /^format_version = 1/);
await choose("new.yml");
await press("Control+Shift+s");
assert.equal(await page.evaluate(() => suggested), "a.toml");         // the model is a TOML file now, so it stays one
assert.match(await text("new.yml"), /^format_version: 1/);
console.log("  ✓ and when it is saved as another file, as YAML or TOML");

await choose("a.yaml");
await press("Control+o");
await page.evaluate(async () => {
  const { app, edit } = await import("./model.js");
  edit((_, doc) => { doc.blocks = doc.blocks.filter(block => block.name !== "two"); delete doc.layout.two; });
});
await press("Control+s");
assert.ok(!(await text("a.yaml")).includes("# the second"));
assert.match(await message(), /comments were left out.*# the second/);
console.log("  ✓ a comment that goes with its block is shown");

// Without these windows, as in Firefox, the browser downloads the file.
const plain = await browser.newPage();
plain.on("pageerror", error => errors.push(error.message));
await plain.addInitScript(() => { for (const name of ["showOpenFilePicker", "showSaveFilePicker"]) { delete window[name]; delete Window.prototype[name]; } });
await plain.goto(url);
await plain.waitForSelector(".library-item");
await plain.waitForTimeout(500);
async function download() {
  const arriving = plain.waitForEvent("download");
  await plain.keyboard.press("Control+s");
  return (await arriving).suggestedFilename();
}
assert.match(await download(), /\.yaml$/);
await plain.setInputFiles("#file-input", { name: "old.toml", mimeType: "application/toml", buffer: Buffer.from('format_version = 1\nname = "old"\n') });
await plain.waitForTimeout(1000);
assert.equal(await download(), "old.toml");
console.log("  ✓ also in browsers without a window for saving, and a TOML file stays TOML there");

assert.deepEqual(errors, []);
await browser.close();
