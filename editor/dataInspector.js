// The data inspector: a window that lists the signals of many runs, and plots or compares them.
// Julia keeps the runs: src/inspector.jl.
import { call, sayGoodbye } from "./api.js";
import { byId, html, toast } from "./dom.js";
import { show } from "./plot.js";
import { setRuns, signalView } from "./signals.js";

const LAYOUTS = [[1, 1, "One plot"], [2, 1, "Two rows"], [3, 1, "Three rows"], [1, 2, "Two columns"], [2, 2, "2 × 2 plots"], [3, 2, "3 × 2 plots"]];
const MOST_LISTED = 300;
const side = byId("run-side");

let runs = [], changes = null, comparing = false, renaming = false;
// What is plotted, kept when the page is loaded again. `plots` has a list of { run, signal } for each plot, also
// for those that the layout has no room for at the moment. `known` is the highest number of a run seen so far.
const choice = { layout: 0, active: 0, plots: null, known: 0, takeOver: true,
  ...JSON.parse(sessionStorage.getItem("choice") ?? "null") };
choice.plots ??= Array.from({ length: Math.max(...LAYOUTS.map(([down, beside]) => down * beside)) }, () => []);
const remember = () => sessionStorage.setItem("choice", JSON.stringify(choice));

const folded = new Map();        // number of a run => whether its signals are hidden, if chosen by the user
const runOf = number => runs.find(run => run.number === number);
const signalOf = (number, name) => runOf(number)?.signals.find(s => s.name === name);
const rows = () => LAYOUTS[choice.layout][0], columns = () => LAYOUTS[choice.layout][1];

// ---- The plots ----

const comparison = { baseline: null, other: null, absolute: 0, relative: 0, signals: [], missing: 0, chosen: null };

function plottedItems() {
  if (comparing) {
    const { baseline, other, chosen } = comparison, title = signalOf(baseline, chosen)?.title;
    if (!title || !signalOf(other, chosen)) return [];
    const item = { run: baseline, signal: chosen, label: title };
    return [{ ...item, pane: 0, after: `, ${runOf(baseline).name}` }, { ...item, run: other, pane: 0, after: `, ${runOf(other).name}` },
      { ...item, minus: other, pane: 1, after: `: ${runOf(baseline).name} − ${runOf(other).name}` }];
  }
  const items = choice.plots.slice(0, rows() * columns()).flatMap((plot, pane) => plot.map(item => ({ ...item, pane })));
  const several = new Set(items.map(item => item.run)).size > 1;
  return items.map(item => ({ ...item, label: signalOf(item.run, item.signal).title, after: several ? `, ${runOf(item.run).name}` : "" }));
}

const view = signalView({
  grid: { items: plottedItems, count: () => comparing ? 2 : rows() * columns(), columns: () => comparing ? 1 : columns(),
    active: () => comparing ? -1 : choice.active,
    onActive: k => { if (!comparing && k !== choice.active) { choice.active = k; remember(); fillSide(); } } },
  onStatus: (text, clock) => { byId("message").textContent = comparing && text ? "Choose a signal on the left" : text || "Ready"; byId("clock").textContent = clock; },
  onTable: () => {},
});
side.after(view.node);

const plotChanged = () => { remember(); view.update(); };

// ---- The list of runs ----

const search = html("input", { type: "search", placeholder: "Search signals", "aria-label": "Search signals", oninput: () => fillRuns() });
const runList = html("div", {});
const request = async (action, body) => { try { take(await call(action, { ...body, changes })); } catch (error) { toast(error.message, 8); } };

function fillSide() {
  if (comparing) fillComparison();
  else {
    if (search.parentNode !== side) side.replaceChildren(search, runList);
    fillRuns();
  }
}

function fillRuns() {
  if (renaming) return;
  const words = search.value.trim().toLowerCase(), plot = choice.plots[choice.active];
  let left = MOST_LISTED;
  const newest = runs.at(-1)?.number;
  runList.replaceChildren(...runs.toReversed().flatMap(run => {
    const found = run.signals.filter(s => `${s.title} ${s.name}`.toLowerCase().includes(words));
    if (words && !found.length) return [];
    const isOpen = words !== "" || !(folded.get(run.number) ?? (run.number !== newest && !choice.plots.some(p => p.some(item => item.run === run.number))));
    const listed = isOpen ? found.slice(0, Math.max(0, left)) : [];
    left -= listed.length;
    return html("section", { class: "run", "aria-label": run.name }, runHead(run, isOpen), listed.map(({ name, title, size }) =>
      html("label", { title: name }, html("input", { type: "checkbox", checked: plot.some(item => item.run === run.number && item.signal === name),
        onchange: event => tick(run.number, name, event.target.checked) }), " ", title, size.length > 0 && html("small", {}, ` ${size.join("×")}`))),
      listed.length < found.length && isOpen && html("p", {}, `${found.length - listed.length} more. Search to find them.`));
  }));
  if (!runs.length) runList.append(html("p", {}, "No runs yet. Run a model in the editor, load a CSV file, or type open_inspector(out) at the Julia prompt."));
  else if (!runList.children.length) runList.append(html("p", {}, "No signals match."));
}

function runHead(run, isOpen) {
  const head = html("div", { class: "run-head" },
    html("button", { type: "button", class: "run-name", "aria-expanded": String(isOpen), title: `${show(run.from)} to ${show(run.to)} s. Click to show or hide its signals`,
      onclick: () => { folded.set(run.number, isOpen); fillRuns(); } }, `${isOpen ? "▾" : "▸"} ${run.name}`),
    html("button", { type: "button", class: "small", title: "Rename this run", "aria-label": `Rename ${run.name}`, onclick: () => rename(run, head) }, "✎"),
    html("button", { type: "button", class: "small", title: "Remove this run from the window", "aria-label": `Remove ${run.name}`, onclick: () => request("delete_runs", { runs: [run.number] }) }, "×"));
  return head;
}

function rename(run, head) {
  renaming = true;
  const done = save => {
    if (!renaming) return;
    renaming = false;
    const name = box.value.trim();
    if (save && name && name !== run.name) request("rename_run", { run: run.number, name }); else fillRuns();
  };
  const box = html("input", { value: run.name, "aria-label": "Name of the run", onblur: () => done(true),
    onkeydown: event => { if (event.key === "Enter") done(true); else if (event.key === "Escape") done(false); } });
  head.replaceChildren(box);
  box.focus();
  box.select();
}

function tick(run, signal, on) {
  const plot = choice.plots[choice.active];
  choice.plots[choice.active] = on ? [...plot, { run, signal }] : plot.filter(item => item.run !== run || item.signal !== signal);
  plotChanged();
}

// ---- Comparing two runs ----

function fillComparison() {
  const pick = (label, key) => [html("span", {}, label), html("select", { "aria-label": label, onchange: event => { comparison[key] = Number(event.target.value); compare(); } },
    runs.toReversed().map(run => html("option", { value: run.number, selected: run.number === comparison[key] }, run.name)))];
  const amount = (label, key, factor, title) => [html("span", { title }, label), html("input", { value: comparison[key] * factor, inputmode: "decimal", title, "aria-label": label, onchange: event => {
    const value = Number(event.target.value);
    if (event.target.value.trim() !== "" && Number.isFinite(value) && value >= 0) { comparison[key] = value / factor; compare(); }
    else { toast("A tolerance must be 0 or more."); event.target.value = comparison[key] * factor; }
  } })];
  const { signals, missing, chosen } = comparison, failed = signals.filter(s => !s.passed).length;
  side.replaceChildren(...(runs.length < 2 ? [html("p", {}, "Comparing needs at least two runs.")] : [
    html("div", { class: "compare-form" }, pick("Baseline", "baseline"), pick("Compared with", "other"),
      amount("Absolute tolerance", "absolute", 1, "In the unit of each signal"), amount("Relative tolerance (%)", "relative", 100, "Of the baseline at that time. The larger of the two tolerances counts")),
    html("p", {}, !signals.length ? "These runs have no signals with the same names." : failed ? `${failed} of ${signals.length} signals are outside the tolerance.` : `All ${signals.length} signals are within the tolerance.`,
      missing > 0 && ` ${missing} more are only in the baseline.`),
    signals.length ? html("table", { class: "compare-table" }, html("tr", {}, ["Signal", "Result", "Largest", "At (s)"].map(text => html("th", {}, text))),
      signals.map(s => html("tr", { class: s.name === chosen ? "chosen" : "" }, html("td", {}, html("button", { type: "button", title: s.name, onclick: () => { comparison.chosen = s.name; fillComparison(); view.update(); } }, s.title)),
        html("td", { class: s.passed ? "passed" : "failed" }, s.passed ? "Pass" : "Fail"), html("td", {}, s.reason || show(s.largest)), html("td", {}, s.at === null ? "" : show(s.at))))) : ""]));
}

let comparisonRequest = 0;
async function compare() {
  if (!runOf(comparison.baseline)) comparison.baseline = (runs.at(-2) ?? runs.at(-1))?.number ?? null;
  if (!runOf(comparison.other)) comparison.other = runs.filter(run => run.number !== comparison.baseline).at(-1)?.number ?? null;
  const mine = ++comparisonRequest, { baseline, other, absolute, relative } = comparison;
  comparison.signals = [];
  if (baseline !== null && other !== null) {
    try {
      const answer = await call("compare_runs", { baseline, other, absolute, relative });
      if (mine !== comparisonRequest) return;
      // What fails comes first.
      comparison.signals = answer.signals.sort((a, b) => a.passed - b.passed);
      comparison.missing = answer.missing_in_other;
    } catch (error) { toast(error.message, 8); }
  }
  if (mine !== comparisonRequest || !comparing) return;
  if (!comparison.signals.some(s => s.name === comparison.chosen)) comparison.chosen = comparison.signals[0]?.name ?? null;
  fillComparison();
  view.update();
}

function setMode(compares) {
  comparing = compares;
  document.body.classList.toggle("comparing", compares);
  byId("show-plots").setAttribute("aria-pressed", !compares);
  byId("show-comparison").setAttribute("aria-pressed", compares);
  byId("grid").disabled = compares;
  if (compares) compare(); else { fillSide(); view.update(); }
}

// ---- What Julia has ----

// New runs, or a run that is still going on and has become longer.
function take(answer) {
  if (answer.runs) {
    runs = answer.runs;
    changes = answer.changes;
    setRuns(runs);
    for (const run of runs.filter(run => run.number > choice.known)) {
      const before = choice.known, has = item => run.signals.some(s => s.name === item.signal);
      if (run.ticks.length) choice.plots[choice.active].push(...run.ticks.map(signal => ({ run: run.number, signal })));
      else if (choice.takeOver) choice.plots = choice.plots.map(plot => plot.map(item => item.run === before && has(item) ? { ...item, run: run.number } : item));
      choice.known = run.number;
    }
    // Runs may have been removed.
    choice.plots = choice.plots.map(plot => plot.filter(item => signalOf(item.run, item.signal)));
    remember();
    if (comparing) compare(); else { fillSide(); view.update(); }
    return;
  }
  let longer = false;
  for (const { number, from, to } of answer.spans) {
    const run = runOf(number);
    if (run && (run.from !== from || run.to !== to)) { Object.assign(run, { from, to }); longer = true; }
  }
  if (longer) view.follow();
}

async function watch() {
  let lost = false;
  for (;;) {
    try {
      take(await call("inspect", { changes }));
      lost = false;
    } catch {
      if (!lost) toast("Julia is not responding. It may have been closed.", 8);
      lost = true;
    }
    await new Promise(done => setTimeout(done, lost ? 3000 : 400));
  }
}

// ---- The bar at the top ----

byId("show-plots").addEventListener("click", () => setMode(false));
byId("show-comparison").addEventListener("click", () => setMode(true));
byId("grid").append(...LAYOUTS.map(([, , text], k) => html("option", { value: k, selected: k === choice.layout }, text)));
byId("grid").addEventListener("change", event => {
  choice.layout = Number(event.target.value);
  choice.active = Math.min(choice.active, rows() * columns() - 1);
  fillSide();
  plotChanged();
});
byId("take-over").checked = choice.takeOver;
byId("take-over").addEventListener("change", event => { choice.takeOver = event.target.checked; remember(); });
byId("load-csv").addEventListener("click", () => byId("csv-input").click());
byId("csv-input").addEventListener("change", async event => {
  const files = [...event.target.files];
  event.target.value = "";
  for (const file of files) await request("load_csv", { name: file.name, text: await file.text() });
});
byId("delete-runs").addEventListener("click", () => request("delete_runs", { runs: runs.map(run => run.number) }));

window.addEventListener("pagehide", sayGoodbye);

// Beside the editor and not over all of it, when first opened. Browsers allow this only for a window of its own.
if (!sessionStorage.getItem("opened")) {
  sessionStorage.setItem("opened", "yes");
  resizeTo(Math.min(1200, screen.availWidth), Math.min(800, screen.availHeight));
}

fillSide();
watch();
