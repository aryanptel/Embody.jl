// Linear analysis points: marks on wires that say where a linear model begins and ends.
import { byId, html, svg, toast } from "./dom.js";
import { app, edit, fullName, nameSignal, problemWithName, signalName } from "./model.js";

export const POINT_TYPES = {
  input: "Input", output: "Output", openinput: "Open-loop input", openoutput: "Open-loop output",
  loopbreak: "Loop break", looptransfer: "Loop transfer", sensitivity: "Sensitivity", compsensitivity: "Complementary sensitivity",
};

// `from` is an output in the diagram shown, such as "gain.out".
export const pointOn = from => (app.root.linear_points ?? []).find(p => p.signal === fullName(from))?.type ?? "";

export function setPoint(signal, type) {
  edit((_, root) => {
    const points = (root.linear_points ?? []).filter(p => p.signal !== signal);
    if (type) points.push({ signal, type });
    if (points.length) root.linear_points = points; else delete root.linear_points;
  });
}

export const pointChoice = (from, attributes) => html("select", { ...attributes, onchange: event => setPoint(fullName(from), event.target.value) },
  Object.entries({ "": "None", ...POINT_TYPES }).map(([value, text]) => html("option", { value, selected: value === pointOn(from) }, text)));

// An arrow into the wire for an input, one out of it for an output, and a cross for a cut.
export function pointMark(type, x, y) {
  const arrow = (dx, d) => svg("path", { d, transform: `translate(${dx} 0)` });
  const into = "M0 -16V-4M-3 -8L0 -4L3 -8", out = "M0 -4V-16M-3 -12L0 -16L3 -12", cross = "M-3 -3L3 3M-3 3L3 -3";
  const parts = { input: [into], output: [out], openinput: [cross, into], openoutput: [out, cross], loopbreak: [cross],
    looptransfer: [out, cross, into], sensitivity: [into, out], compsensitivity: [out, into] }[type] ?? [cross];
  return svg("g", { class: "linear-point", transform: `translate(${x} ${y})` },
    svg("title", {}, `Linear analysis point: ${POINT_TYPES[type] ?? type}`), parts.map((d, k) => arrow(k * 9, d)));
}

// A box on the wire to type the signal's name in. Enter keeps it, and Escape does not.
export function openNameBox(from, x, y) {
  const work = byId("work"), frame = work.getBoundingClientRect(), before = signalName(from);
  const box = html("input", { class: "name-box", value: before, "aria-label": `Name of the signal from ${from}`, placeholder: "Signal name", spellcheck: "false", autocomplete: "off" });
  let done = false;
  const finish = keep => {
    if (done) return;
    const name = box.value.trim(), problem = keep && name !== before && problemWithName(from, name);
    if (problem) toast(problem);
    done = true;
    box.remove();
    if (keep && !problem && name !== before) nameSignal(from, name);
  };
  box.addEventListener("keydown", event => {
    if (event.key !== "Enter" && event.key !== "Escape") return;
    event.stopPropagation();
    const problem = event.key === "Enter" && box.value.trim() !== before && problemWithName(from, box.value.trim());
    if (problem) toast(problem); else finish(event.key === "Enter");
  });
  box.addEventListener("blur", () => finish(true));
  work.append(box);
  box.style.left = `${Math.max(0, Math.min(x - frame.left - 60, work.clientWidth - box.offsetWidth))}px`;
  box.style.top = `${Math.max(0, Math.min(y - frame.top - 12, work.clientHeight - box.offsetHeight))}px`;
  box.focus();
  box.select();
}

let menu = null;
export function closeMenu() { menu?.remove(); menu = null; }

export function openPointMenu(from, x, y) {
  const now = pointOn(from), signal = fullName(from);
  const item = ([type, text]) => html("button", { role: "menuitemradio", "aria-checked": String(type === now),
    onclick: () => { closeMenu(); setPoint(signal, type); } }, (type === now ? "✓ " : "") + text);
  openMenu(x, y, menuItem("Name this signal…", () => openNameBox(from, x, y)),
    html("div", { class: "menu-title" }, "Linear analysis point"),
    Object.entries({ "": "None", ...POINT_TYPES }).map(item));
}

export const menuItem = (text, action, attributes) => html("button", { role: "menuitem", onclick: () => { closeMenu(); action(); }, ...attributes }, text);
export function openMenu(x, y, ...items) {
  closeMenu();
  menu = html("div", { class: "menu", role: "menu" }, ...items);
  document.body.append(menu);
  menu.style.left = Math.min(x, innerWidth - menu.offsetWidth - 4) + "px";
  menu.style.top = Math.min(y, innerHeight - menu.offsetHeight - 4) + "px";
  menu.querySelector("input, button:enabled")?.focus();
}
addEventListener("pointerdown", event => { if (menu && !menu.contains(event.target)) closeMenu(); }, true);
addEventListener("keydown", event => {
  if (!menu) return;
  event.stopPropagation();
  const move = { ArrowDown: 1, ArrowUp: -1 }[event.key];
  if (event.key === "Escape") closeMenu();
  else if (move) { event.preventDefault(); const items = [...menu.querySelectorAll("input, button:enabled")]; items[items.indexOf(document.activeElement) + move]?.focus(); }
}, true);
