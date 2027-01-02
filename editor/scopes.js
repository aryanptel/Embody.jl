// Windows that float over the diagram: one for each scope, and one to plot any signal.
import { byId, html } from "./dom.js";
import { allBlocks, edit } from "./model.js";
import { followRun, setRuns, signalView } from "./signals.js";

const layer = byId("scopes");
const PLOTS = "";                        // the name of the window for any signal; no block can have it
const windows = new Map();               // scope name => its open window
let scopes = new Map(), hasRuns = false, stale = false, front = 1;
const PLOT_HEIGHT = 150;                 // of each of several plots, as far as there is room

// The model keeps whether a scope has one plot or several.
const blockOf = name => [...allBlocks()].find(({ block, name: other }) => block.type === "Scope" && other === name)?.block;
const layoutOf = name => blockOf(name)?.layout === "separate" ? "separate" : "overlay";
const storeLayout = (name, layout) => edit(() => {
  const block = blockOf(name);
  if (block && layout === "separate") block.layout = layout; else delete block?.layout;
});

export function setResults(list, runs = []) {
  scopes = new Map(list.map(s => [s.name, s]));
  hasRuns = runs.length > 0;
  stale = false;
  setRuns(runs);
  for (const w of windows.values()) w.update();
}

// A run that is still going on has reached a new time.
export function followResults(from, to) {
  followRun(from, to);
  for (const w of windows.values()) w.follow();
}

export const anyOpen = () => windows.size > 0;

// The model has changed since the last run.
export function setStale(value) {
  if (value === stale) return;
  stale = value;
  for (const w of windows.values()) w.note();
}

// Close the windows of scopes that no longer exist. The others follow the model, also after an undo.
export function keepScopes(names) {
  for (const [name, w] of windows) if (name !== PLOTS) { if (names.has(name)) w.show(layoutOf(name)); else w.close(); }
}

export const openScope = name => openWindow(name, name, { layout: layoutOf(name), onLayout: layout => storeLayout(name, layout) });
export function openPlots({ signals = [], layout, compare } = {}) {
  if (signals.length) windows.get(PLOTS)?.close();      // show these instead
  openWindow(PLOTS, "Signals", { choose: true, layout, compare, signals: signals.map(signal => ({ signal, label: signal })) });
}

function openWindow(name, heading, options) {
  if (windows.has(name)) { windows.get(name).raise(); return; }
  const status = html("span", {}), clock = html("span", {});
  let message = "";
  const note = () => {
    status.textContent = !hasRuns ? "Run the model to see signals" : stale ? "The model has changed since this run"
      : name !== PLOTS && !scopes.has(name) ? "Run the model again to see this scope" : message || "Ready";
  };
  const setHeight = height => {
    node.style.height = `${height}px`;
    node.style.top = `${Math.max(0, Math.min(node.offsetTop, layer.clientHeight - height))}px`;
  };
  let fitted = null;         // the height that was set for the plots, and the one before
  const view = signalView({ ...options, onStatus: (text, time) => { message = text; clock.textContent = time; note(); },
    // Make room for the table, as far as there is any.
    onTable: shown => {
      const before = node.offsetHeight;
      setHeight(Math.max(200, before + (shown ? 170 : -170)));
      if (fitted?.height === before) fitted = { height: node.offsetHeight, before: Math.max(200, fitted.before + (shown ? 170 : -170)) };
    },
    // Make room for this many plots, of which the window now has `room` for. With fewer plots it gets its height
    // back, unless the user has changed it.
    onPlots: (count, room) => {
      if (document.body.classList.contains("plots-only")) return;
      const height = node.offsetHeight, before = fitted?.height === height ? fitted.before : height;
      setHeight(count > 1 ? Math.max(before, Math.min(layer.clientHeight, height - room + count * PLOT_HEIGHT)) : before);
      fitted = { height: node.offsetHeight, before };
    } });
  const close = () => { view.close(); node.remove(); windows.delete(name); };
  const raise = () => { node.style.zIndex = ++front; };
  const title = html("header", {}, heading, html("button", { class: "close", "aria-label": `Close ${heading}`, onclick: close }, "×"));
  const node = html("section", { class: "scope-window" + (options.choose ? " wide" : ""), role: "dialog", "aria-label": name === PLOTS ? heading : `Scope ${name}`, tabindex: "-1" },
    title, view.node, html("footer", {}, status, clock));
  const offset = 24 * (windows.size % 6);
  node.style.left = `${Math.max(10, layer.clientWidth - (options.choose ? 890 : 710) - offset)}px`;
  node.style.top = `${Math.max(10, layer.clientHeight - 460 - offset)}px`;
  node.addEventListener("pointerdown", raise);
  title.addEventListener("pointerdown", event => {
    if (event.target !== title) return;
    title.setPointerCapture(event.pointerId);
    const dx = event.clientX - node.offsetLeft, dy = event.clientY - node.offsetTop;
    title.onpointermove = move => {     // always leave part of the title bar in reach
      node.style.left = `${Math.min(layer.clientWidth - 60, Math.max(60 - node.offsetWidth, move.clientX - dx))}px`;
      node.style.top = `${Math.min(layer.clientHeight - 28, Math.max(0, move.clientY - dy))}px`;
    };
    title.onpointerup = title.onpointercancel = () => { title.onpointermove = null; };
  });
  const update = () => {
    if (name === PLOTS) view.update();
    else view.update(scopes.get(name)?.signals ?? [], layoutOf(name));
    note();
  };
  windows.set(name, { update, show: view.show, follow: view.follow, note, raise, close });
  layer.append(node);
  raise();
  update();
}
