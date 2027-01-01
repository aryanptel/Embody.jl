// Plots of signals over time, with the tools of a scope: zoom, cursors, measurements, spectrum,
// comparing runs, and saving. Julia sends what is shown, and measures it: src/plots.jl.
import { call } from "./api.js";
import { html, svg, toast } from "./dom.js";
import { drawFrame, lineDashes, lineStyle, MOST_LINES, show, withMargin } from "./plot.js";

let runs = [];              // the ones Julia keeps, oldest first: { number, name, from, to, signals }
export const setRuns = list => { runs = list; };
export const followRun = (from, to) => Object.assign(runs.at(-1) ?? {}, { from, to });

const MOST_LISTED = 300;
const LEAST_HEIGHT = 110, LEAST_WIDTH = 200;      // of one of several plots
const DEEPEST = 1e-6;       // of the highest peak, 120 dB below it: the least shown in dB
const MEASURES = [["minimum", "Min"], ["maximum", "Max"], ["mean", "Mean"], ["rms", "RMS"], ["std", "Std dev"], ["peak_to_peak", "Peak to peak"]];
const STEP_MEASURES = [["rise_time", "Rise (s)"], ["settling_time", "Settling (s)"], ["overshoot", "Overshoot (%)"]];
let views = 0;

// Where `x` belongs in a sorted list: the last place not above it, or -1.
function placeOf(list, x) {
  let a = -1, b = list.length;
  while (b - a > 1) { const c = (a + b) >> 1; if (list[c] <= x) a = c; else b = c; }
  return a;
}

function valueAt({ across, values }, x) {
  const k = placeOf(across, x);
  if (k < 0 || (k === across.length - 1 && across[k] !== x)) return null;
  const a = values[k], b = values[k + 1];
  return across[k] === x || a === null || b === null ? a : a + (x - across[k]) / (across[k + 1] - across[k]) * (b - a);
}

function download(name, blob) {
  const link = html("a", { download: name, href: URL.createObjectURL(blob) });
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 10000);
}

// `choose` adds a list of all signals. `compare` is "none", "all", or the number of an earlier run.
// `onStatus(message, clock)` is told what to show below the plot, and `onTable(shown)` when the table comes or goes.
// `onLayout(layout)` is told when the user chooses one plot or separate ones, and `onPlots(count, height)` how many
// plots there are now, and how high the place for them is.
// The data inspector chooses the signals itself: `grid` then has `items()`, each { run, signal, pane, label, after } and
// perhaps `minus`, with the number of plots `count()` and of plots beside each other `columns()`. `active()` is
// the plot that signals go to, and `onActive(k)` is called when another one is clicked.
export function signalView({ signals = [], layout = "overlay", choose = false, compare = "none", grid = null, onStatus, onTable, onLayout, onPlots }) {
  const id = ++views;
  const zooms = { time: null, spectrum: null };     // null shows everything
  let kind = "time", cursors = null, measuring = false, difference = false, decibels = false;
  let following = false, panes = [], shown = [], complete = false, request = 0, timer, measureTimer, gesture = null, columns = 1;
  const hidden = new Set(), heights = new Map();    // lines switched off, and limits chosen by zooming, for each plot

  // ---- What to show ----

  const latest = () => runs.at(-1);
  const has = (run, name) => run.signals.some(s => s.name === name);
  const earlier = () => runs.slice(0, -1).filter(run => signals.some(s => has(run, s.signal))).reverse();
  const compared = () => compare === "all" ? earlier() : earlier().filter(run => String(run.number) === compare);
  const comparing = () => compared().length === 1 && difference;

  // The latest run comes first, so that its colours stay when others are added.
  function items() {
    if (!runs.length) return [];
    if (grid) return grid.items();
    const others = compared(), several = others.length > 0;
    if (comparing()) return signals.flatMap(({ signal, label }, k) => has(latest(), signal) && has(others[0], signal)
      ? [{ run: latest().number, minus: others[0].number, signal, pane: k, label, after: `: ${latest().name} − ${others[0].name}` }] : []);
    return [latest(), ...others].flatMap(run => signals.flatMap(({ signal, label }, k) => has(run, signal)
      ? [{ run: run.number, signal, pane: k, label, after: several ? `, ${run.name}` : "" }] : []));
  }

  function wholeTime() {
    if (!runs.length) return [0, 10];
    const shownRuns = grid && new Set(grid.items().map(item => item.run));
    const used = grid ? runs.filter(run => shownRuns.has(run.number)) : comparing() ? [latest()] : [latest(), ...compared()];
    if (!used.length) return [0, 10];
    const from = Math.min(...used.map(r => r.from)), to = Math.max(...used.map(r => r.to));
    return [from, to > from ? to : from + 1];
  }
  const timeRange = () => zooms.time ?? wholeTime();
  // Measurements and spectra are of what is between the cursors, or else of what is on screen.
  const measuredRange = () => cursors ? [...cursors].sort((a, b) => a - b) : timeRange();

  function acrossRange() {
    if (kind === "time") return timeRange();
    if (zooms.spectrum) return zooms.spectrum;
    // As far as there is anything to see, which in dB is much weaker.
    let last = -Infinity, top = 0;
    const lines = shown.flatMap(p => p.lines).filter(l => !hidden.has(l.key));
    for (const { amplitudes } of lines) for (const v of amplitudes) top = Math.max(top, v ?? 0);
    const least = top / (decibels ? 1e4 : 100);
    for (const { across, amplitudes } of lines) amplitudes.forEach((v, k) => { if (v > least) last = Math.max(last, across[k]); });
    if (!decibels) return [0, last > 0 ? last * 1.4 : 1.4];
    const first = Math.min(...lines.map(line => line.across[0] ?? 0));
    return last >= first ? [first, last + Math.log10(1.4)] : [0, 1];
  }

  // The numbers to draw for a spectrum. In dB, `across` holds the exponents of the frequencies, for a logarithmic axis. Zeros and rounding errors would stretch an axis in dB without end.
  function scaleSpectrum() {
    if (kind !== "spectrum") return;
    for (const { lines } of shown) {
      const top = lines.reduce((most, line) => line.amplitudes.reduce((a, v) => Math.max(a, v ?? 0), most), 0);
      const least = (top || 1) * DEEPEST;
      for (const line of lines) {
        line.across = decibels ? line.frequencies.map(Math.log10) : line.frequencies;
        line.values = !decibels ? line.amplitudes : line.amplitudes.map(v => v === null ? null : 20 * Math.log10(Math.max(v, least)));
      }
    }
  }

  // ---- Asking Julia ----

  const body = list => list.map(({ run, minus, signal }) => ({ run, signal, ...(minus ? { minus } : {}) }));

  function load(delay = 0) {
    clearTimeout(timer);
    timer = setTimeout(fetchLines, delay);
    measure(delay);
  }

  async function fetchLines() {
    const mine = ++request, list = items(), wanted = kind;
    const range = wanted === "spectrum" ? measuredRange() : zooms.time;
    let series = [];
    try {
      if (list.length) ({ series } = await call(wanted === "spectrum" ? "spectrum" : "signals", { items: body(list), ...(range ? { from: range[0], to: range[1] } : {}) }));
    } catch (error) {
      if (mine === request) toast(error.message, 6);
      return;
    }
    if (mine !== request) return;          // something newer was asked for
    complete = wanted === "time" && !range && series.every(s => !s.thinned);
    const separate = grid || layout === "separate", count = grid ? grid.count() : separate ? Math.max(1, signals.length) : 1;
    shown = Array.from({ length: count }, () => ({ lines: [], total: 0 }));
    list.forEach((item, k) => {
      const pane = shown[separate ? item.pane : 0];
      for (const line of series[k].lines) {
        pane.total++;
        if (pane.lines.length === MOST_LINES) continue;
        // The average, at frequency 0, would hide the rest.
        const skip = wanted === "spectrum" ? 1 : 0;
        const values = line.values.slice(skip), across = (series[k].time ?? series[k].frequency).slice(skip);
        pane.lines.push({ key: `${item.run} ${item.minus} ${item.signal} ${line.label}`, label: item.label + line.label + item.after,
          across, values, frequencies: across, amplitudes: values });
      }
    });
    scaleSpectrum();
    makePanes();
    draw();
  }

  function measure(delay = 0) {
    clearTimeout(measureTimer);
    const wasHidden = table.hidden;
    table.hidden = !(measuring || cursors);
    if (wasHidden !== table.hidden) onTable(!table.hidden);
    if (!table.hidden) measureTimer = setTimeout(fetchMeasures, delay);
  }

  let measureRequest = 0;
  async function fetchMeasures() {
    const mine = ++measureRequest, list = items(), [from, to] = measuredRange();
    if (!list.length) { table.replaceChildren(); return; }
    let series;
    try {
      ({ series } = await call("measure", { items: body(list), from, to, at: cursors ?? [] }));
    } catch (error) {
      if (mine === measureRequest) toast(error.message, 6);
      return;
    }
    if (mine === measureRequest && !table.hidden) drawTable(list.flatMap((item, k) => series[k].lines.map(line => ({ ...line, label: item.label + line.label + item.after }))), from, to);
  }

  // ---- The parts of the window ----

  const button = (text, title, onclick) => html("button", { type: "button", title, onclick }, text);
  const pick = (label, options, onchange) => html("select", { "aria-label": label, title: label, onchange }, options.map(([value, text]) => html("option", { value }, text)));
  const tabs = {
    time: button("Time", "Plot against time", () => setKind("time")),
    spectrum: button("Spectrum", "How strong each frequency is", () => setKind("spectrum")),
  };
  const decibelButton = button("dB", "Amplitudes in decibels and a logarithmic frequency axis, to see weak frequencies beside strong ones. 0 dB is an amplitude of 1", () => {
    decibels = !decibels;
    heights.clear();
    zooms.spectrum = null;
    scaleSpectrum();
    mark();
    draw();
  });
  const fitButton = button("Fit", "Show everything (double-click the plot)", () => fit());
  const cursorButton = button("Cursors", "Two lines to drag, to read values and time differences", () => {
    const [from, to] = timeRange();
    cursors = cursors ? null : [from + (to - from) / 3, from + (to - from) * 2 / 3];
    if (kind === "spectrum") load(); else { draw(); measure(); }
    mark();
  });
  const measureButton = button("Measure", "Average, RMS, rise time, overshoot and more", () => { measuring = !measuring; mark(); measure(); });
  const layoutPick = pick("Plots", [["overlay", "One plot"], ["separate", "Separate plots"]], () => { setLayout(layoutPick.value); onLayout?.(layout); });
  const comparePick = pick("Compare the latest run with an earlier one", [], () => { compare = comparePick.value; heights.clear(); fillCompare(); load(); });
  const differenceBox = html("input", { type: "checkbox", onchange: () => { difference = differenceBox.checked; heights.clear(); load(); } });
  const differenceLabel = html("label", { title: "The latest run minus the earlier one" }, differenceBox, " Difference");
  const savePick = pick("Save", [["", "Save…"], ["csv", "Data (CSV)"], ["png", "Picture (PNG)"]], () => {
    const what = savePick.value;
    savePick.value = "";
    (what === "csv" ? saveData : savePicture)().catch(error => toast(error.message, 8));
  });
  const plots = html("div", { class: "panes" }), table = html("div", { class: "measures", hidden: true });
  const search = html("input", { type: "search", placeholder: "Search signals", "aria-label": "Search signals", oninput: () => fillList() });
  const list = html("div", { class: "signal-list" });
  const node = html("div", { class: "signal-view" },
    choose && html("div", { class: "signal-side" }, search, list),
    html("div", { class: "signal-main" },
      html("div", { class: "signal-bar", role: "toolbar", "aria-label": "Plot tools" }, html("span", { class: "tabs", role: "group", "aria-label": "Plot" }, tabs.time, tabs.spectrum),
        decibelButton, fitButton, cursorButton, measureButton, !grid && [layoutPick, comparePick, differenceLabel], savePick),
      plots, table));

  function mark() {
    for (const [name, tab] of Object.entries(tabs)) tab.setAttribute("aria-pressed", name === kind);
    decibelButton.hidden = kind !== "spectrum";
    decibelButton.setAttribute("aria-pressed", decibels);
    cursorButton.setAttribute("aria-pressed", cursors !== null);
    measureButton.setAttribute("aria-pressed", measuring);
  }

  function setKind(name) {
    kind = name;
    heights.clear();
    zooms.spectrum = null;
    mark();
    load();
  }

  function fillCompare() {
    const options = earlier();
    if (compare !== "all" && !options.some(run => String(run.number) === compare)) compare = "none";
    comparePick.replaceChildren(...[["none", "No comparison"], ...options.map(run => [String(run.number), `With ${run.name}`]),
      ...(options.length > 1 || compare === "all" && options.length ? [["all", "With all earlier runs"]] : [])]
      .map(([value, text]) => html("option", { value, selected: value === compare }, text)));
    comparePick.disabled = options.length === 0;
    differenceLabel.hidden = compared().length !== 1;
  }

  function fillList() {
    if (!choose) return;
    const words = search.value.trim().toLowerCase(), all = latest()?.signals ?? [];
    const found = all.filter(s => `${s.title} ${s.name}`.toLowerCase().includes(words));
    list.replaceChildren(...found.slice(0, MOST_LISTED).map(({ name, title, size }) => {
      const box = html("input", { type: "checkbox", checked: signals.some(s => s.signal === name), onchange: () => {
        signals = box.checked ? [...signals, { signal: name, label: title }] : signals.filter(s => s.signal !== name);
        heights.clear();
        fillCompare();
        load();
      } });
      return html("label", { title: name }, box, " ", title, size.length > 0 && html("small", {}, ` ${size.join("×")}`));
    }), found.length > MOST_LISTED ? html("p", {}, `${found.length - MOST_LISTED} more. Search to find them.`) : "",
      all.length > 0 && found.length === 0 ? html("p", {}, "No signals match.") : "");
  }

  function drawTable(rows, from, to) {
    const cell = v => html("td", {}, show(v)), heads = names => names.map(name => html("th", {}, name));
    const box = k => html("input", { value: show(cursors[k]), inputmode: "decimal", "aria-label": `Time of cursor ${k + 1}`, onchange: event => {
      const t = Number(event.target.value), [first, last] = wholeTime();
      if (event.target.value.trim() !== "" && t >= first && t <= last) { cursors[k] = t; draw(); moved(); }
      else { toast(`Give a time from ${show(first)} to ${show(last)} s.`); event.target.value = show(cursors[k]); }
    } });
    const gap = cursors && cursors[1] - cursors[0];
    table.replaceChildren(
      html("p", {}, ...(cursors ? ["Cursor 1 at ", box(0), " s, cursor 2 at ", box(1), ` s. Apart: ${show(gap)} s`, gap ? `, or ${show(1 / Math.abs(gap))} Hz.` : "."] : []),
        measuring && ` Measured from ${show(from)} to ${show(to)} s. Rise and settling are about the change from the first value to the last, and settling counts from ${show(from)} s.`),
      html("table", { class: "numbers" },
        html("tr", {}, heads(["Signal", ...(cursors ? ["At 1", "At 2", "Change"] : []), ...(measuring ? [...MEASURES, ...STEP_MEASURES].map(m => m[1]) : [])])),
        rows.map(({ label, at, statistics, step }) => html("tr", {}, html("th", {}, label),
          cursors && [cell(at[0]), cell(at[1]), cell(at[0] == null || at[1] == null ? null : at[1] - at[0])],
          measuring && [...MEASURES.map(([key]) => cell(statistics[key])), ...STEP_MEASURES.map(([key]) => cell(step[key]))]))));
  }

  // ---- Drawing ----

  function setLayout(name) {
    if (name === layout) return;
    layoutPick.value = layout = name;
    heights.clear();
    load();
  }

  // Separate plots are below each other. Where they would be too low, they stand in several columns.
  function setColumns() {
    if (grid) { columns = grid.columns(); return; }
    const most = Math.max(1, Math.floor(plots.clientWidth / LEAST_WIDTH));
    for (columns = 1; columns < most && Math.ceil(panes.length / columns) * LEAST_HEIGHT > plots.clientHeight;) columns++;
    plots.style.setProperty("--columns", columns);
  }

  function markActive() {
    if (!grid) return;
    plots.style.setProperty("--columns", grid.columns());
    panes.forEach((pane, k) => pane.node.classList.toggle("active", panes.length > 1 && k === grid.active()));
  }

  function makePanes() {
    if (panes.length === shown.length) { markActive(); return; }
    panes = shown.map((_, k) => {
      const legend = html("div", { class: "legend" });
      const chart = svg("svg", { class: "plot-svg", role: "img" });
      const pane = { legend, chart, node: html("div", { class: "pane" }, legend, chart), k, frame: null, readouts: [] };
      if (grid) pane.node.addEventListener("pointerdown", () => { grid.onActive(k); markActive(); });
      listen(pane);
      return pane;
    });
    plots.replaceChildren(...panes.map(p => p.node));
    plots.classList.toggle("grid", grid !== null);
    plots.classList.toggle("several", !grid && panes.length > 1);
    onPlots?.(panes.length, plots.clientHeight);
    markActive();
  }

  const visible = k => shown[k].lines.map((line, colour) => ({ ...line, colour })).filter(line => !hidden.has(line.key));

  function limits(k, [from, to]) {
    if (heights.has(k)) return heights.get(k);
    let low = Infinity, high = -Infinity;
    const take = v => { if (v != null) { low = Math.min(low, v); high = Math.max(high, v); } };
    for (const line of visible(k)) {
      take(valueAt(line, from)); take(valueAt(line, to));
      for (let i = Math.max(0, placeOf(line.across, from)); i < line.across.length && line.across[i] <= to; i++) if (line.across[i] >= from) take(line.values[i]);
    }
    return withMargin(low, high);
  }

  function drawPane(pane) {
    const { chart, legend, k } = pane, { lines, total } = shown[k], range = acrossRange(), last = k >= panes.length - columns;
    // With values already, since longer text can take another row from the plot.
    pane.readouts = lines.map(line => html("strong", {}, kind === "spectrum" ? "" : show(valueAt(line, range[1]))));
    legend.replaceChildren(...lines.map((line, i) => html("button", { type: "button", "aria-pressed": !hidden.has(line.key), title: "Show or hide this line",
      onclick: () => { if (!hidden.delete(line.key)) hidden.add(line.key); drawAll(); } },
      html("span", { class: "key", style: `border-top: 3px ${i < 4 ? "solid" : "dashed"} var(--s${i + 1})` }), line.label, " ", pane.readouts[i])),
      ...(total > lines.length ? [html("span", {}, `Showing ${lines.length} of ${total} lines`)] : []));
    chart.replaceChildren();
    chart.setAttribute("aria-label", `Plot of ${lines.map(l => l.label).join(", ") || "nothing yet"}`);
    const frame = pane.frame = drawFrame(chart, range, ...limits(k, range), { xLabel: !last ? "" : kind === "time" ? "Time (s)" : "Frequency (Hz)", yLabel: kind === "spectrum" && (decibels ? "Amplitude (dB)" : "Amplitude"), log: kind === "spectrum" && decibels });
    if (!frame) return;
    const clip = `clip-${id}-${k}`;
    chart.append(svg("clipPath", { id: clip }, svg("rect", { x: frame.left, y: frame.top, width: frame.right - frame.left, height: frame.bottom - frame.top })));
    for (const line of visible(k)) {
      let d = "", down = false;
      for (let i = Math.max(0, placeOf(line.across, range[0]) - 1); i < line.across.length; i++) {
        const v = line.values[i];
        if (v !== null) d += `${down ? "L" : "M"}${frame.x(line.across[i]).toFixed(1)} ${frame.y(v).toFixed(1)}`;
        down = v !== null;
        if (line.across[i] > range[1]) break;
      }
      chart.append(svg("path", { class: "curve", d, "clip-path": `url(#${clip})`, "stroke-dasharray": lineDashes(line.colour), style: lineStyle(line.colour) }));
    }
    if (cursors && kind === "time") cursors.forEach((t, i) => {
      if (t < range[0] || t > range[1]) return;
      const x = frame.x(t);
      chart.append(svg("line", { class: "cursor", x1: x, x2: x, y1: frame.top, y2: frame.bottom }), svg("text", { x: x + 4, y: frame.top + 12 }, i + 1));
    });
    pane.crosshair = svg("line", { class: "crosshair", y1: frame.top, y2: frame.bottom, visibility: "hidden" });
    pane.area = svg("rect", { class: "zoom-area", visibility: "hidden" });
    chart.append(pane.crosshair, pane.area);
  }

  function drawAll() {
    setColumns();
    panes.forEach(drawPane);
    readOut();
  }
  function draw() {
    if (!plots.isConnected || !shown.length || panes.length !== shown.length) return;
    drawAll();
  }

  // Values where the pointer is, or the last ones.
  function readOut(x) {
    const at = x ?? acrossRange()[1];
    for (const pane of panes) {
      if (!pane.frame) continue;
      pane.crosshair.setAttribute("visibility", x === undefined ? "hidden" : "visible");
      if (x !== undefined) for (const end of ["x1", "x2"]) pane.crosshair.setAttribute(end, pane.frame.x(x));
      shown[pane.k].lines.forEach((line, i) => { pane.readouts[i].textContent = kind === "spectrum" && x === undefined ? "" : show(valueAt(line, at)) + (kind === "spectrum" && decibels ? " dB" : ""); });
    }
    const any = shown.some(p => p.lines.length > 0);
    onStatus(any || !runs.length ? "" : grid ? "Tick signals on the left to plot them" : choose && !signals.length ? "Choose signals on the left" : "These signals are not in the latest run",
      !any ? "" : kind === "time" ? `T = ${show(at)}` : x === undefined ? "" : `${show(decibels ? 10 ** at : at)} Hz`);
  }

  // ---- Zooming and moving ----

  function setAcross(from, to) {
    const [first, last] = kind === "time" ? wholeTime() : [decibels ? -Infinity : 0, Infinity];
    const least = Math.max(1e-9, Math.abs(to) * 1e-9), wide = Math.max(least, Math.min(to - from, last - first));
    from = Math.min(Math.max(first, from), last - wide);
    zooms[kind] = kind === "time" && wide >= last - first ? null : [from, from + wide];
    draw();
    // Julia sends more detail when a long run was thinned.
    if (kind === "time" && !complete) load(120); else if (kind === "time") measure(120);
  }

  function fit() {
    const wasZoomed = zooms[kind] !== null;
    zooms[kind] = null;
    heights.clear();
    draw();
    if (kind === "time" && wasZoomed) load();
  }

  const moved = () => { if (kind === "spectrum") load(120); else measure(120); };

  function listen(pane) {
    const { chart } = pane;
    const at = event => { const box = chart.getBoundingClientRect(); return { x: event.clientX - box.left, y: event.clientY - box.top }; };
    const inside = p => ({ x: Math.min(pane.frame.right, Math.max(pane.frame.left, p.x)), y: Math.min(pane.frame.bottom, Math.max(pane.frame.top, p.y)) });
    const cursorNear = p => cursors && kind === "time" ? cursors.map(t => Math.abs(pane.frame.x(t) - p.x)).reduce((best, d, k, all) => d < 7 && (best < 0 || d < all[best]) ? k : best, -1) : -1;
    chart.addEventListener("contextmenu", event => event.preventDefault());
    chart.addEventListener("pointerdown", event => {
      if (!pane.frame || gesture) return;
      const p = at(event), cursor = cursorNear(p);
      if (event.button === 0 && (p.x < pane.frame.left - 1 || p.x > pane.frame.right + 1)) return;
      chart.setPointerCapture(event.pointerId);
      gesture = event.button !== 0 ? { kind: "pan", start: p, range: acrossRange(), limits: limits(pane.k, acrossRange()), frame: pane.frame }
        : cursor >= 0 ? { kind: "cursor", cursor } : { kind: "zoom", start: inside(p) };
    });
    chart.addEventListener("pointermove", event => {
      if (!pane.frame) return;
      const p = at(event), q = inside(p);
      if (!gesture) {
        chart.style.cursor = cursorNear(p) >= 0 ? "ew-resize" : "crosshair";
        if (p.x >= pane.frame.left && p.x <= pane.frame.right) readOut(pane.frame.timeAt(p.x)); else readOut();
      } else if (gesture.kind === "cursor") {
        cursors[gesture.cursor] = pane.frame.timeAt(q.x);
        draw();
        moved();
      } else if (gesture.kind === "zoom") {
        const { across, up, box } = zoomBox(gesture.start, q, pane.frame);
        for (const [key, value] of Object.entries(box)) pane.area.setAttribute(key, value);
        pane.area.setAttribute("visibility", across || up ? "visible" : "hidden");
      } else {
        const { start, range, frame, limits: [low, high] } = gesture;
        const dt = frame.timeAt(start.x) - frame.timeAt(p.x), dv = frame.valueAt(start.y) - frame.valueAt(p.y);
        // Moving up or down needs a real movement, or limits would no longer follow the lines.
        if (heights.has(pane.k) || Math.abs(p.y - start.y) > 12) heights.set(pane.k, [low + dv, high + dv]);
        setAcross(range[0] + dt, range[1] + dt);
      }
    });
    const finish = event => {
      const done = gesture;
      gesture = null;
      if (done?.kind !== "zoom") return;
      const { frame } = pane, q = inside(at(event)), { across, up } = zoomBox(done.start, q, frame);
      if (up) heights.set(pane.k, [done.start.y, q.y].map(frame.valueAt).sort((a, b) => a - b));
      if (across) setAcross(...[done.start.x, q.x].map(frame.timeAt).sort((a, b) => a - b)); else draw();
    };
    chart.addEventListener("pointerup", finish);
    chart.addEventListener("pointercancel", () => { gesture = null; draw(); });
    chart.addEventListener("pointerleave", () => { if (!gesture && pane.frame) readOut(); });
    chart.addEventListener("dblclick", fit);
    chart.addEventListener("wheel", event => {
      if (!pane.frame) return;
      event.preventDefault();
      const [from, to] = acrossRange(), t = pane.frame.timeAt(inside(at(event)).x), factor = Math.exp(event.deltaY * 0.0012);
      setAcross(t - (t - from) * factor, t + (to - t) * factor);
    }, { passive: false });
  }

  // A drag mostly sideways zooms in on that time, one mostly up or down on those values, and others on both.
  function zoomBox(a, b, frame) {
    const across = Math.abs(a.x - b.x) > 14, up = Math.abs(a.y - b.y) > 14;
    return { across, up, box: { x: across ? Math.min(a.x, b.x) : frame.left, width: across ? Math.abs(a.x - b.x) : frame.right - frame.left,
      y: up ? Math.min(a.y, b.y) : frame.top, height: up ? Math.abs(a.y - b.y) : frame.bottom - frame.top } };
  }

  // ---- Saving ----

  async function saveData() {
    const list = items(), range = zooms.time;
    if (!list.length) throw new Error("There is nothing to save yet.");
    const { text } = await call("csv", { items: body(list), ...(range ? { from: range[0], to: range[1] } : {}) });
    download("signals.csv", new Blob([text], { type: "text/csv" }));
  }

  // On white, for documents.
  async function savePicture() {
    if (!shown.some(p => p.lines.length)) throw new Error("There is nothing to save yet.");
    const wide = grid || columns > 1 ? panes[0].node.offsetWidth : plots.clientWidth;
    const width = wide * columns, root = getComputedStyle(document.documentElement);
    const colours = Array.from({ length: MOST_LINES }, (_, k) => `--s${k + 1}: ${root.getPropertyValue(`--s${k + 1}`)}`).join(";");
    const measureText = document.createElement("canvas").getContext("2d");
    measureText.font = "12px Arial";
    let top = 6, rowTop = 6, bottom = 6;
    const parts = panes.flatMap((pane, k) => {
      const left = k % columns * wide;
      if (k % columns === 0) rowTop = bottom;
      top = rowTop + 14;
      let x = 52;
      const legend = visible(pane.k).flatMap(line => {
        const room = 40 + measureText.measureText(line.label).width;
        if (x > 52 && x + room > wide) { x = 52; top += 17; }
        const here = left + x;
        x += room;
        return [svg("path", { class: "curve", d: `M${here} ${top - 4}h18`, "stroke-dasharray": lineDashes(line.colour), style: lineStyle(line.colour) }),
          svg("text", { class: "name", x: here + 24, y: top }, line.label)];
      });
      const chart = svg("g", { transform: `translate(${left} ${top + 4})` }, [...pane.chart.children].filter(c => c !== pane.crosshair && c !== pane.area).map(c => c.cloneNode(true)));
      bottom = Math.max(bottom, top + pane.chart.clientHeight + 8);
      return [...legend, chart];
    });
    top = bottom;
    const image = svg("svg", { xmlns: "http://www.w3.org/2000/svg", width, height: top, viewBox: `0 0 ${width} ${top}` },
      svg("style", {}, `svg { ${colours} } text { font: 11px Arial, sans-serif; fill: #222; } .name { font-size: 12px; } .screen { fill: #fff; stroke: #666; }
        .rule { stroke: #d0d0d0; } .curve { fill: none; stroke-width: 2; stroke-linejoin: round; } .cursor { stroke: #444; stroke-dasharray: 5 3; }`),
      svg("rect", { width, height: top, fill: "#fff" }), parts);
    const picture = new Image();
    picture.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(new XMLSerializer().serializeToString(image));
    await picture.decode();
    const canvas = html("canvas", { width: width * 2, height: top * 2 });
    canvas.getContext("2d").drawImage(picture, 0, 0, width * 2, top * 2);
    download("plot.png", await new Promise(resolve => canvas.toBlob(resolve)));
  }

  const watcher = new ResizeObserver(draw);
  watcher.observe(plots);
  layoutPick.value = layout;
  mark();

  return {
    node,
    // After a run. The zoom and the cursors stay, to see what a change did.
    update(newSignals = signals, newLayout = layout) {
      signals = newSignals;
      const title = name => latest()?.signals.find(s => s.name === name)?.title;
      if (choose) signals = signals.map(s => ({ ...s, label: title(s.signal) ?? s.label }));      // a name may have changed
      layoutPick.value = layout = newLayout;
      heights.clear();
      const [first, last] = wholeTime();
      if (zooms.time && (zooms.time[0] < first || zooms.time[1] > last)) zooms.time = null;
      if (cursors) cursors = cursors.map(t => Math.min(last, Math.max(first, t)));
      fillCompare();
      fillList();
      load();
    },
    show: setLayout,
    // While a run goes on. Never ask again before the last answer has come.
    follow() {
      if (following || document.hidden) return;
      following = true;
      heights.clear();
      fetchLines().finally(() => { following = false; });
    },
    close() { watcher.disconnect(); clearTimeout(timer); clearTimeout(measureTimer); request++; measureRequest++; },
  };
}
