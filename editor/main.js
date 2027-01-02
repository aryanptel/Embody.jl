import { call, sayGoodbye } from "./api.js";
import { byId, html, toast } from "./dom.js";
import { allBlocks, app, ask, canRedo, canUndo, check, copySelection, deleteSelection, edit, emptyDocument, enter, fetchChanges, flipSelection,
  fullName, groupSelection, isDirty, isReference, isSubsystem, markSaved, moveSelection, paste, redo, replaceDocument, setRunProblems, settled, showLibrary, snapshot, turnSwitch, undo, usedFromWorkspace, wouldLose } from "./model.js";
import { addAt, addInMiddle, busyWithMouse, cancelGesture, draw, fit, fullSize, onOpenBlock, onOpenEmpty, showValues, zoom } from "./canvas.js";
import { openAnalysis } from "./analysis.js";
import { arrangeDiagram } from "./arrange.js";
import { openCode, openTest } from "./code.js";
import { openDialog } from "./dialog.js";
import { openShortcuts } from "./help.js";
import { hideReport, importSimulink, isSimulink, showReport } from "./simulink.js";
import { drawInspector, onOpenReference } from "./inspector.js";
import { isOffered, openPackages } from "./packages.js";
import { closeMenu, menuItem, openMenu } from "./points.js";
import { anyOpen, followResults, keepScopes, openPlots, openScope, setResults, setStale } from "./scopes.js";
import { thumbnail } from "./shapes.js";

// Where Save writes: a file Julia opened, one chosen in this window, or nowhere yet.
let file = null;           // { path, text } or { handle, name, text }. The text is the last one read or saved
let running = false;
let paused = false, canContinue = false;
let liveKeys = new Set();     // the keys that the running model listens to
const held = new Set();
let plotsOnly = false;     // a window from `plot_signals`, without a model
let modelOfRun = null;     // what the results shown belong to: see `describeRun`

// ---- Drawing everything ----

// Everything that affects the results of a run, so not where blocks and wires are, nor how a scope shows its signals.
const isLayout = (key, value, owner) => (key === "layout" && (owner.type === "Scope" || typeof value === "object" && !Array.isArray(value))) || (key === "bends" && Array.isArray(value));
const essentials = () => { const { name, analysis, linear_points, ...rest } = app.root;
  if (rest.simulation.from === "trim") rest.analysis = analysis;
  return JSON.stringify([rest, usedFromWorkspace()], function (key, value) { return isLayout(key, value, this) || key === "input" && this.type === "ManualSwitch" ? undefined : value; }); };
// Manual switches are kept apart, because they can be turned during a run, which then follows.
const switchPositions = () => Object.fromEntries([...allBlocks()].filter(({ block }) => block.type === "ManualSwitch").map(({ block, name }) => [name, block.input ?? "in1"]));
const describeRun = () => ({ model: essentials(), switches: switchPositions() });

app.onChange = () => {
  draw();
  drawInspector();
  drawProblems();
  byId("undo").disabled = !canUndo();
  byId("redo").disabled = !canRedo();
  byId("flip").disabled = app.selection.size === 0;
  byId("group").disabled = app.selection.size === 0;
  byId("delete").disabled = app.selection.size === 0 && !app.wire;
  byId("arrange").disabled = app.doc.blocks.length < 2;
  byId("hint").hidden = app.doc.blocks.length > 0;
  const stop = byId("stop-time");
  if (document.activeElement !== stop) stop.value = app.root.simulation.stop ?? 10;
  const { solver = "variable", step = 0.001, from } = app.root.simulation, fixed = isFixed(solver);
  if (document.activeElement !== byId("step")) byId("step").value = step;
  byId("solver").value = solver;
  byId("step-size").hidden = !fixed;
  byId("solver-name").textContent = (fixed ? `Fixed step of ${step} s, ${byId("solver").selectedOptions[0]?.text.slice(7) ?? solver}` : `Variable step, ${VARIABLE_SOLVERS[solver]}`)
    + (from === "trim" ? ", from the trimmed point" : "");
  const name = file?.path?.split(/[\\/]/).at(-1) ?? file?.name ?? (app.linked ? "In the Julia workspace, not saved to a file" : "Not saved to a file");
  byId("file-name").textContent = (isDirty() ? "● " : "") + name;
  byId("file-name").title = isDirty() ? "There are unsaved changes" : "";
  byId("path-bar").replaceChildren(...[app.root.name, ...app.path].flatMap((name, k) => [k > 0 && html("span", { "aria-hidden": "true" }, "›"),
    k === app.path.length ? html("strong", {}, name) : html("button", { class: "link", onclick: () => goTo(app.path.slice(0, k)) }, name)]).filter(Boolean));
  byId("state").textContent = running ? paused ? "Paused" : "Running…" : app.linked && app.behind ? "The model in the workspace waits until this is put right" : app.problems.length ? `${app.problems.length} problem(s)` : "Ready";
  byId("status").dataset.state = running ? "running" : app.problems.length || app.linked && app.behind ? "problems" : "ready";
  document.body.classList.toggle("running", running);
  byId("run").disabled = running;
  byId("stop").disabled = byId("pause").disabled = !running;
  byId("pause").setAttribute("aria-pressed", paused);
  byId("continue").disabled = running || !canContinue;
  byId("real-time").checked = (app.root.simulation.pace ?? 0) > 0;
  byId("real-time").disabled = running;
  keepScopes(new Set([...allBlocks()].filter(({ block }) => block.type === "Scope").map(({ name }) => name)));
  document.title = `${isDirty() ? "● " : ""}${app.root.name} – Embody`;
  if (runNow) sendSwitches();
  const isStale = modelOfRun !== null && JSON.stringify(describeRun()) !== JSON.stringify(modelOfRun);
  if (modelOfRun !== null) setStale(isStale);
  document.body.classList.toggle("stale", isStale && !running);     // the numbers on Display blocks
};

// Show another diagram of the model.
const VARIABLE_SOLVERS = { variable: "Tsit5", ode45: "ode45 (Dormand–Prince)", ode23: "ode23 (Bogacki–Shampine)", stiff: "Rodas5P" };
const isFixed = solver => !(solver in VARIABLE_SOLVERS);

function goTo(path) {
  enter(path);
  app.onChange();
  fit();
}

function drawProblems() {
  const panel = byId("problems");
  panel.hidden = app.problems.length + app.notes.length === 0;
  panel.classList.toggle("only-notes", app.problems.length === 0);
  const notes = app.notes.map(note => ({ ...note, isNote: true, connection: null }));
  panel.replaceChildren(...[...app.problems, ...notes].map(p => {
    const inWire = p.connection !== null, path = (inWire ? p.at : p.blocks[0] ?? "").split("/").slice(0, -1);
    const show = () => { if (path.join("/") !== app.path.join("/")) goTo(path); };
    const choose = () => {
      show();
      app.selection = new Set(p.blocks.map(name => name.split("/")).filter(parts => parts.slice(0, -1).join("/") === path.join("/")).map(parts => parts.at(-1)));
      app.wire = inWire ? app.doc.connections[p.connection - 1]?.to ?? null : null;
      app.onChange();
    };
    const remove = () => { show(); edit(doc => { doc.connections.splice(p.connection - 1, 1); }); };
    const where = p.blocks.length === 1 ? p.blocks[0] + ": " : "";
    return html("div", { class: p.isNote ? "problem note" : "problem" }, html("span", { "aria-hidden": "true" }, p.isNote ? "ⓘ" : "⚠"),
      p.blocks.length || inWire ? html("button", { class: "link", onclick: choose }, where + p.message) : html("span", {}, p.message),
      inWire && html("button", { onclick: remove }, "Remove wire"));
  }));
  if (file?.name && app.place === "unknown" && app.problems.some(p => /there is no file/.test(p.message))) {
    panel.append(html("div", { class: "problem" }, html("span", {}, "The browser does not tell Embody the folder of this model. To use the files beside it, open it at the Julia prompt: "
      + `open_editor("path/to/${file.name}")`)));
  }
}

const closedCategories = new Set();      // the ones folded away in the library

const findTypes = wanted => [...app.library.values()].filter(t => isOffered(t) && `${t.name} ${t.summary} ${t.category} ${t.package ?? ""}`.toLowerCase().includes(wanted));
const origin = type => type.package ? ` From the package ${type.package}.` : "";
const breakable = name => name.replace(/(?<=[a-z])(?=[A-Z])/g, "\u200b");

function drawLibrary() {
  const wanted = byId("search").value.trim().toLowerCase();
  const types = findTypes(wanted);
  // The blocks of a package have groups of their own, also in a category that Embody has too.
  const groupOf = t => t.package ? `${t.category}/${t.package}` : t.category;
  byId("library-list").replaceChildren(...[...Map.groupBy(types, groupOf)].map(([group, members]) => html("details", { open: wanted !== "" || !closedCategories.has(group),
    ontoggle: event => { if (!wanted) closedCategories[event.target.open ? "delete" : "add"](group); } },
    html("summary", {}, members[0].category, members[0].package && html("small", { title: `From the package ${members[0].package}` }, members[0].package)),
    html("div", { class: "library-grid" }, members.map(t => html("button", {
      class: "library-item", draggable: "true", title: `${t.summary}. Drag it in, or click to add it.${origin(t)}`,
      ondragstart: event => event.dataTransfer.setData("text/plain", t.name),
      onclick: () => addInMiddle(t.name),
    }, thumbnail(t), breakable(t.name)))),
  )), types.length === 0 ? html("p", {}, "No blocks match.") : "");
}

app.onLibrary = drawLibrary;

// ---- Running ----

async function run(goOn = false) {
  if (running) return;
  running = true;
  paused = false;
  await finishTyping();
  await check();            // the workspace may have changed
  app.onChange();
  const thisRun = runNow = describeRun();
  try {
    const request = ask("simulate", { go_on: goOn });
    watchRun();
    const answer = await request;
    if (answer.problems) {
      setRunProblems(answer.problems);
      if (shownLive) { setResults([]); showValues({}); modelOfRun = null; }
    }
    else {
      setRunProblems([]);
      const first = modelOfRun === null;      // and no signals were shown while it ran
      setResults(answer.scopes, answer.runs);
      showValues(answer.displays);
      if (first && !anyOpen() && answer.scopes.length) openScope(answer.scopes[0].name);
      if (answer.scopes.length === 0 && Object.keys(answer.displays).length === 0) toast("The model ran. Use Plot signals to see any signal, or add a Scope.");
      if (answer.not_set.length) toast(`Not stored in the workspace: ${answer.not_set.join(", ")}. The name is already something else there.`, 8);
      modelOfRun = thisRun;
      canContinue = true;
      if (answer.stopped) toast(`Stopped at ${Number(answer.time.toPrecision(5))} s. Continue goes on from there.`);
      else if (answer.behind > 0.5) toast(`The model could not keep up with real time, and lost ${answer.behind.toFixed(1)} s. A longer step or sample time helps.`, 8);
    }
  } catch (error) {
    toast(error.message, 8);
  }
  running = false;
  runNow = null;
  liveKeys = new Set();
  held.clear();
  app.onChange();
}

// ---- While it runs ----

let shownLive = false;        // whether the scopes show a run that is still going on
const wait = seconds => new Promise(done => setTimeout(done, 1000 * seconds));

async function watchRun() {
  let number = null;
  shownLive = false;
  while (running) {
    await wait(0.2);
    if (!running) return;
    let answer;
    try { answer = await call("live", { plots: true, run: number }); } catch { continue; }
    if (!running || !answer.running) continue;
    if (liveKeys.size === 0 && answer.keys.length) {
      liveKeys = new Set(answer.keys);
      toast(`This window sends these keys to the model: ${answer.keys.join(", ")}`, 6);
    }
    if (answer.displays) showValues(answer.displays);
    if (answer.runs) {
      number = answer.runs.at(-1).number;
      const first = modelOfRun === null && !shownLive;
      shownLive = true;
      modelOfRun = runNow;
      setResults(answer.scopes, answer.runs);
      if (first && !anyOpen() && answer.scopes.length) openScope(answer.scopes[0].name);
    } else if (number !== null) followResults(answer.from, answer.to);
    if (!paused && answer.to !== undefined) byId("state").textContent = `Running: ${answer.to.toFixed(1)} s`;
  }
}

function pause() {
  if (!running) return;
  paused = !paused;
  app.onChange();
  return call("live", { paused });
}

// Tell the run which manual switches were turned since it began, also by an undo or in the panel.
let runNow = null, sendingSwitches = false;
async function sendSwitches() {
  if (sendingSwitches) return;
  sendingSwitches = true;
  try {
    while (runNow) {
      const run = runNow;
      const turned = Object.entries(switchPositions()).filter(([name, input]) => name in run.switches && run.switches[name] !== input);
      if (turned.length === 0) break;
      const answer = await call("live", { switches: Object.fromEntries(turned) });
      if (!answer.running) { await wait(0.1); continue; }        // it has not begun yet, or has just ended
      for (const [name, input] of turned) run.switches[name] = input;
      app.onChange();
    }
  } catch { /* the run itself reports that the server is gone */ }
  sendingSwitches = false;
}

const keyName = event => event.key === " " ? "space" : event.key.toLowerCase();
// One request after the other, or a release could overtake its press. A short press lasts long enough
// for the model to see it.
let sending = false, unsent = [];
async function sendKeys() {
  unsent.push([...held]);
  if (sending) return;
  sending = true;
  try {
    while (running && unsent.length) {
      // After a pause, only the first change and the last state matter.
      if (unsent.length > 4) unsent.splice(1, unsent.length - 2);
      await call("live", { keys: unsent.shift() });
      await wait(0.03);
    }
  } catch { /* the run itself reports that the server is gone */ }
  unsent = [];
  sending = false;
}
function pilotKey(event, down) {
  const key = keyName(event);
  if (!running || !liveKeys.has(key)) return false;
  if (down && (event.ctrlKey || event.metaKey || event.target.matches("input, select, textarea"))) return false;
  event.preventDefault();
  if (down !== held.has(key)) {
    if (down) held.add(key); else held.delete(key);
    sendKeys();
  }
  return true;
}
// In front of everything else, because a scope or button may have the focus.
window.addEventListener("keydown", event => { if (pilotKey(event, true)) event.stopPropagation(); }, true);
window.addEventListener("keyup", event => { if (pilotKey(event, false)) event.stopPropagation(); }, true);
window.addEventListener("blur", () => { if (held.size) { held.clear(); sendKeys(); } });

onOpenBlock(block => {
  if (block.type === "Scope") openScope(fullName(block.name));
  else if (isSubsystem(block)) goTo([...app.path, block.name]);
  else if (isReference(block) && block.file) openReference(block);
  else if (block.type === "ManualSwitch") turnSwitch(block);
  else openDialog(block);
});

// Another model that this one uses. Its changes count here once it is saved.
const openReference = guard(async block => { await ask("open_file", { file: block.file }); toast(`Opening ${block.file}…`); });
onOpenReference(openReference);

// A box in the menu of the empty canvas that finds a block and puts it where the double-click was.
function blockFinder(x, y) {
  const MOST = 7, found = html("div", { class: "found" });
  const search = html("input", { type: "search", placeholder: "Add a block", "aria-label": "Add a block", spellcheck: "false", autocomplete: "off", oninput: () => list() });
  const add = type => { closeMenu(); addAt(type.name, x, y); byId("canvas").focus({ preventScroll: true }); };
  // The names that begin with what is typed come first, then other names, then descriptions.
  const rank = (type, wanted) => { const at = type.name.toLowerCase().indexOf(wanted); return at === 0 ? 0 : at > 0 ? 1 : 2; };
  const matches = () => {
    const wanted = search.value.trim().toLowerCase();
    return wanted ? findTypes(wanted).sort((a, b) => rank(a, wanted) - rank(b, wanted)).slice(0, MOST) : [];
  };
  const list = () => found.replaceChildren(...matches().map(type => html("button", { type: "button", role: "menuitem", title: `${type.summary}.${origin(type)}`, onclick: () => add(type) }, thumbnail(type), type.name)),
    search.value.trim() && matches().length === 0 ? html("div", { class: "menu-title" }, "No blocks match.") : "");
  return html("form", { onsubmit: event => { event.preventDefault(); if (matches().length) add(matches()[0]); } }, search, found);
}

onOpenEmpty((x, y) => openMenu(x, y, blockFinder(x, y), html("div", { class: "menu-title" }, "Diagram"),
  menuItem("Auto arrange", autoArrange, { disabled: app.doc.blocks.length < 2, title: "Place the blocks and wires so that few wires cross" }),
  menuItem("Fit in the window", fit, { disabled: app.doc.blocks.length === 0 })));

let arranging = false;
const autoArrange = guard(async () => {
  if (arranging) return;
  await finishTyping();
  arranging = true;
  toast("Arranging the diagram …", 6);
  let crossings;
  try { crossings = await arrangeDiagram(); } finally { arranging = false; }
  if (!crossings) return toast("The diagram changed while it was being arranged, so it was left as it is.");
  fit();
  const { before, after, resized } = crossings;
  toast(`Arranged. Wire crossings: ${before} before, ${after} now.${resized ? ` ${resized} ${resized === 1 ? "block has" : "blocks have"} a new size.` : ""} Undo brings the old diagram back.`, 6);
});

function group() {
  const { problem } = groupSelection();
  if (problem) toast(problem);
}

// ---- Files ----

const pickers = "showOpenFilePicker" in window;     // Edge and Chrome
const toml = { description: "Embody model as TOML", accept: { "application/toml": [".toml"] } };
const yaml = { description: "Embody model", accept: { "application/yaml": [".yaml", ".yml"] } };
const readable = { types: [{ description: "Embody and Simulink® models", accept: { ...yaml.accept, ...toml.accept, "application/octet-stream": [".slx"] } }] };
const isYaml = name => /\.ya?ml$/i.test(name);
const mayDiscard = () => !wouldLose() || confirm("Discard the unsaved changes to this model?");

function show(doc, newFile, place = newFile?.path ? "file" : "unknown", linked = false, modelPath = null) {
  if (app.linked && !linked) toast("This window no longer shows the model of the workspace. That model stays as it was.", 6);
  app.linked = linked;
  app.behind = false;
  file = newFile;
  app.place = place;
  app.modelPath = modelPath;
  modelOfRun = null;
  canContinue = false;
  setResults([]);
  app.displays = {};
  keepScopes(new Set());
  hideReport();
  const lost = replaceDocument(doc);
  fit();
  if (lost) toast(`${lost} entries could not be shown and will be left out when you save.`, 8);
}

// An imported model is new, so it has to be saved as a file of its own.
async function openFile(chosen, handle) {
  if (!isSimulink(chosen.name)) return openText(await chosen.text(), { ...(handle && { handle }), name: chosen.name });
  await importSimulink(chosen, answer => {
    show(answer.document, null);
    markSaved("");
    showReport(chosen.name, answer, goToBlock);
    fit();
  });
}

// Select a block anywhere in the model, by its full name.
function goToBlock(name) {
  if (![...allBlocks()].some(block => block.name === name)) return toast(`There is no longer a block named ${name}.`);
  const path = name.split("/");
  goTo(path.slice(0, -1));
  app.selection = new Set(path.slice(-1));
  app.wire = null;
  app.onChange();
}

async function openText(text, newFile) {
  const { document: doc } = await call("parse", { text, name: newFile.name }), path = await findFile(newFile.name, text);
  show(doc, { ...newFile, text }, path ? "file" : "unknown", false, path);
}

// The browser does not tell this page the folder of a file, so Julia looks for it.
const findFile = async (name, text) => (await call("find_file", { name, text })).path;

async function open() {
  if (!mayDiscard()) return;
  if (!pickers) { byId("file-input").click(); return; }
  const [handle] = await window.showOpenFilePicker(readable);
  await openFile(await handle.getFile(), handle);
}

byId("file-input").addEventListener("change", guard(async event => {
  const [chosen] = event.target.files;
  event.target.value = "";
  if (chosen) await openFile(chosen);
}));

// Apply a value still being typed.
async function finishTyping() {
  document.activeElement?.blur();
  await settled();
}

async function save() {
  await finishTyping();
  const state = snapshot();
  let saved;
  if (file?.path) {
    try {
      saved = await call("save", { document: app.root });
    } catch (error) {
      if (error.status !== 409) throw error;
      if (!confirm("Another program has changed this file. Replace it with the model shown here?")) return;
      saved = await call("save", { document: app.root, overwrite: true });
    }
  } else if (file?.handle) saved = await writeTo(file.handle);
  else return saveAs();
  file.text = saved.text;
  markSaved(state);
  tellSaved(saved);
}

// A comment in a YAML file goes with the part of the model that it belongs to.
function tellSaved({ lost }) {
  if (lost.length) toast(`Saved. These comments were left out, as what they belong to is no longer in the model: ${lost.join(" ")}`, 12);
  else toast("Saved.", 1.5);
}

// The text for a file, with the comments of `earlier` texts in YAML.
const format = (name, earlier) => call("format", { document: app.root, name, earlier: earlier.filter(Boolean) });
const nameOfFile = () => file?.path ?? file?.name ?? "";

// The file may have been changed by hand, so its comments are read again.
async function writeTo(handle, more = null) {
  const replaced = isYaml(handle.name) ? await (await handle.getFile()).text() : null;
  const answer = await format(handle.name, [more, replaced]);
  const stream = await handle.createWritable();
  await stream.write(answer.text);
  await stream.close();
  return answer;
}

async function saveAs() {
  await finishTyping();
  // A new model becomes a YAML file, and an opened file keeps its format, unless the user chooses another one.
  const earlier = isYaml(nameOfFile()) ? file.text : null, isToml = /\.toml$/i.test(nameOfFile());
  const suggestedName = (app.root.name.replace(/[^\p{L}\p{N}_-]+/gu, "_") || "model") + (isToml ? ".toml" : ".yaml");
  if (pickers) {
    const handle = await window.showSaveFilePicker({ suggestedName, types: isToml ? [toml, yaml] : [yaml, toml] });
    const state = snapshot();
    const isSame = file?.handle && await file.handle.isSameEntry(handle);
    const saved = await writeTo(handle, isSame ? null : earlier);
    file = { handle, name: handle.name, text: saved.text };
    app.modelPath = await findFile(handle.name, saved.text);
    app.place = app.modelPath ? "file" : "unknown";
    markSaved(state);
    tellSaved(saved);
  } else {
    const { text } = await format(suggestedName, [earlier]);
    const link = html("a", { download: suggestedName, href: URL.createObjectURL(new Blob([text])) });
    link.click();
    URL.revokeObjectURL(link.href);
    markSaved();
  }
}

// Show a failure instead of losing it in the console. Closing a file dialog is not one.
function guard(action) {
  return async (...args) => {
    try { await action(...args); } catch (error) { if (error.name !== "AbortError") toast(error.message, 8); }
  };
}

// ---- Buttons and keys ----

const duplicate = () => { if (copySelection()) paste(); };
const showRunProblems = problems => { setRunProblems(problems); app.onChange(); };
const showTestRuns = answer => {
  setResults(answer.scopes, answer.runs);
  modelOfRun = describeRun();
  app.onChange();
};

// The toolbar opens as it was left.
function showTools(open) {
  byId("toolbar").hidden = !open;
  byId("tools").setAttribute("aria-expanded", open);
  byId("tools").title = `${open ? "Hide" : "Show"} the toolbar with tools for analysis and code`;
  localStorage.setItem("tools", open ? "open" : "closed");
}
showTools(localStorage.getItem("tools") === "open");

const actions = {
  "new": () => { if (mayDiscard()) show(emptyDocument(), null); },
  open: guard(open), save: guard(save), "save-as": guard(saveAs), run: guard(() => run()), continue: guard(() => run(true)), pause: guard(pause), stop: guard(() => call("stop")),
  analyse: guard(async () => { await finishTyping(); openAnalysis(showRunProblems); }),
  signals: () => openPlots(),
  "c-code": guard(async () => { await finishTyping(); await openCode(showRunProblems, showTestRuns); }),
  sil: guard(async () => { await finishTyping(); await openTest(showRunProblems, showTestRuns); }),
  "data-inspector": guard(async () => {
    const { opened, shown, url } = await call("inspector", { document: app.root });
    if (!shown) toast(`No window could be opened. Open this address in a browser: ${url}`, 20);
    else if (opened) toast("The data inspector is already open. It gets every run.");
  }),
  packages: guard(openPackages),
  tools: () => showTools(byId("toolbar").hidden),
  undo, redo, arrange: () => autoArrange(), help: openShortcuts, "zoom-level": fullSize, flip: flipSelection, group, delete: deleteSelection, fit, "zoom-in": () => zoom(1.25), "zoom-out": () => zoom(0.8),
};
for (const [id, action] of Object.entries(actions)) byId(id).addEventListener("click", () => action());

byId("examples").addEventListener("change", guard(async event => {
  const name = event.target.value;
  event.target.value = "";
  if (name && mayDiscard()) show((await call("example", { name })).document, null, "example");
}));

byId("stop-time").addEventListener("change", event => {
  const stop = Number(event.target.value);
  if (stop > 0 && Number.isFinite(stop)) edit((_, doc) => { doc.simulation.stop = stop; });
  else { toast("The stop time must be a positive number of seconds."); event.target.value = app.root.simulation.stop; }
});
byId("solver").addEventListener("change", event => edit((_, doc) => {
  const solver = event.target.value;
  if (solver === "variable") delete doc.simulation.solver; else doc.simulation.solver = solver;
  if (isFixed(solver)) doc.simulation.step ??= 0.001; else delete doc.simulation.step;
}));
byId("real-time").addEventListener("change", event => edit((_, doc) => {
  if (event.target.checked) doc.simulation.pace = 1; else delete doc.simulation.pace;
}));
byId("step").addEventListener("change", event => {
  const step = Number(event.target.value);
  if (step > 0 && Number.isFinite(step)) edit((_, doc) => { doc.simulation.step = step; });
  else { toast("The step must be a positive number of seconds."); event.target.value = app.root.simulation.step; }
});
byId("search").addEventListener("input", drawLibrary);

document.addEventListener("keydown", event => {
  if (byId("dialog").open || plotsOnly) return;
  if (event.target.closest(".scope-window") && !(event.ctrlKey || event.metaKey)) return;
  const typing = event.target.matches("input, select, textarea"), key = event.key.toLowerCase();
  const does = action => { event.preventDefault(); action(); };
  if (event.ctrlKey || event.metaKey) {
    if (key === "s") return does(event.shiftKey ? actions["save-as"] : actions.save);
    if (key === "o") return does(actions.open);
    if (key === "enter") return does(actions.run);
    if (typing) return;
    if (key === "z") return does(event.shiftKey ? redo : undo);
    if (key === "y") return does(redo);
    if (key === "c") return does(copySelection);
    if (key === "x") return does(() => { if (copySelection()) deleteSelection(); });
    if (key === "v") return does(paste);
    if (key === "d") return does(duplicate);
    if (key === "g") return does(group);
    if (key === "a") return does(() => { app.selection = new Set(app.doc.blocks.map(b => b.name)); app.wire = null; app.onChange(); });
    return;
  }
  if (typing) return;
  if (key === "delete" || key === "backspace") return does(deleteSelection);
  if (key === "escape") return does(() => {
    if (!cancelGesture() && app.selection.size === 0 && !app.wire && app.path.length) return goTo(app.path.slice(0, -1));
    app.selection.clear(); app.wire = null; app.onChange();
  });
  if (event.target.matches("button")) return;       // Space presses the button
  if (key === "/") return does(() => { if (byId("library").hidden) byId("toggle-library").click(); byId("search").select(); });
  if (key === "?") return does(openShortcuts);
  if (key === "f") return does(flipSelection);
  if (key === " ") return does(fit);
  const step = { arrowleft: [-10, 0], arrowright: [10, 0], arrowup: [0, -10], arrowdown: [0, 10] }[key];
  if (step && app.selection.size) does(() => moveSelection(...step));
});

// Hide a side panel, or bring it back.
for (const button of document.querySelectorAll(".fold")) {
  button.addEventListener("click", event => {
    const panel = byId(button.getAttribute("aria-controls")), open = panel.hidden;
    panel.hidden = !open;
    button.setAttribute("aria-expanded", open);
    button.title = `${open ? "Hide" : "Show"} the ${button.dataset.panel}`;
    if (event.detail) byId("canvas").focus();     // after a click, Space fits the model rather than press this again
  });
}

// Drag the left edge of the panel with the settings to change its width.
const edge = byId("inspector-edge"), side = byId("inspector");
function setSideWidth(width) {
  side.style.width = width ? `${Math.round(Math.max(200, Math.min(width, innerWidth * .6)))}px` : "";
  localStorage.setItem("inspector-width", parseInt(side.style.width) || "");
}
setSideWidth(Number(localStorage.getItem("inspector-width")));
edge.addEventListener("pointerdown", event => {
  if (event.button !== 0) return;
  const right = event.clientX + side.offsetWidth, move = e => setSideWidth(right - e.clientX);
  edge.setPointerCapture(event.pointerId);
  edge.addEventListener("pointermove", move);
  edge.addEventListener("lostpointercapture", () => edge.removeEventListener("pointermove", move), { once: true });
});
edge.addEventListener("dblclick", () => setSideWidth(0));
edge.addEventListener("keydown", event => {
  const change = { ArrowLeft: 20, ArrowRight: -20 }[event.key];
  if (change) { event.preventDefault(); event.stopPropagation(); setSideWidth(side.offsetWidth + change); }
});

window.addEventListener("beforeunload", event => { if (!plotsOnly && wouldLose()) event.preventDefault(); });
window.addEventListener("pagehide", sayGoodbye);
window.addEventListener("focus", () => { if (!running && !plotsOnly) check(); });     // back from the Julia prompt

// A model of the workspace may be changed at the Julia prompt at any time.
async function watchWorkspace() {
  const busy = running || document.hidden || busyWithMouse() || document.querySelector("dialog[open]") || (document.hasFocus() && document.activeElement?.matches("input, textarea"));
  if (app.linked && !busy) {
    try { await fetchChanges(); } catch { /* the next check reports it */ }
  }
  setTimeout(watchWorkspace, 1000);
}

// ---- Start ----

// Fill the screen when first opened, but leave the size alone on a reload. Browsers allow this only for
// a window of its own, not for a tab.
if (!sessionStorage.getItem("opened")) {
  sessionStorage.setItem("opened", "yes");
  if (outerWidth < screen.availWidth || outerHeight < screen.availHeight) {
    moveTo(screen.availLeft ?? 0, screen.availTop ?? 0);
    resizeTo(screen.availWidth, screen.availHeight);
  }
}

try {
  const start = await call("start");
  if (start.plots) {
    plotsOnly = true;
    document.body.classList.add("plots-only");
    document.title = "Signals – Embody";
    setResults([], start.runs);
    openPlots({ ...start.plots, compare: "all" });
  } else {
    for (const name of start.examples) byId("examples").append(html("option", { value: name }, name.replaceAll("_", " ")));
    showLibrary(start.library);
    const linked = start.in_workspace;
    if (linked) app.drawing = start.drawing;
    show(start.document ?? emptyDocument(), start.path ? { path: start.path, text: start.text } : null, undefined, linked);
    if (start.unsaved) markSaved("");
    if (linked) watchWorkspace();
  }
} catch (error) {
  toast(error.message, 60);
}
