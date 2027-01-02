// How blocks look and where their ports are, using the usual symbols of control
// engineering. A type not mentioned here is shown as a box with its name, so new
// blocks work without any change to this file.
import { svg } from "./dom.js";
import { app, controlPort, fullName, place, portsOf, settingValue, typeOf } from "./model.js";
import { formatValue } from "./values.js";

export const GRID = 10;
export const PORT_GAP = 20;
const SIZE_STEP = 20;
const LOW = 20;            // height of a block made as low as it can be, for columns of many constants
const BAR_GAP = 5;         // between the bar of a Mux or Demux and its outputs, which are on the grid

// Line drawings around the middle of a block: faint axes, then the main line.
const DRAWINGS = {
  Step: ["", "M-12 9H0V-9H12"],
  SignalGenerator: ["M-14 0H14", "M-13 0V-9H-4V9H5V-9H13V0"],
  Noise: ["M-14 0H14", "M-13 2L-10 -7L-7 5L-4 -3L-1 10L2 -9L5 4L8 -5L11 7L13 0"],
  Quantiser: ["M-14 0H14M0 -13V13", "M-12 10H-6V5H-1V0H4V-5H9V-10H13"],
  Relay: ["M-14 0H14M0 -13V13", "M-13 8H6V-8H13M-6 8V-8H6"],
  Backlash: ["M-14 0H14M0 -13V13", "M-4 10L-10 10L4 -10H10L-4 10"],
  Sine: ["M-13 0H13M-13 -12V12", "M-13 0C-9 -14 -4 -14 0 0S9 14 13 0"],
  Saturation: ["M-14 0H14M0 -13V13", "M-13 9H-7L7 -9H13"],
  RateLimiter: ["M-13 9H-7V-9H13", "M-13 9H-7L7 -9H13"],
  DeadZone: ["M-14 0H14M0 -13V13", "M-13 9L-5 0H5L13 -9"],
  TimeDelay: ["M-14 9H-7V-9H-2", "M-7 9H3V-9H14"],
  LowPassFilter: ["M-13 -13V11H14", "M-13 -8H-2C4 -8 6 2 11 9"],
  Lookup1D: ["M-13 -13V11H14", "M-13 7L-6 5L1 -4L12 -9"],
  Lookup2D: ["", "M-12 -12H12V12H-12ZM-12 -4H12M-12 4H12M-4 -12V12M4 -12V12"],
  Clock: ["", "M0 -13A13 13 0 1 0 0 13A13 13 0 1 0 0 -13M0 -8V0L6 4"],
  Switch: ["", "M-20 -20H-9L9 0H20M-20 20H-9M-20 0H-10"],
  ZeroOrderHold: ["", "M-14 10H-7V3H0V-4H7V-10H14"],
  Scope: ["", "M-13 -14H13V4H-13Z"],
};
// How a subsystem is made to run, drawn below that port.
const CONTROLS = {
  enabled: "M-8 4H-4V-4H4V4H8",
  rising: "M-6 4H0V-4H6M-3 1L0 -2L3 1",
  falling: "M-6 -4H0V4H6M-3 -1L0 2L3 -1",
  either: "M-8 4H-4V-4H4V4H8M-6 1L-4 -2L-2 1M2 -1L4 2L6 -1",
};
const SIGNS = { Sum: "signs", Product: "operations" };
const SHOWN_FUNCTION = { exp: "eᵘ", log: "ln", log10: "log₁₀", square: "u²", reciprocal: "1/u" };
const LONG_FORMULA = "f(u)";      // shown instead of a formula that does not fit
const SHOWN_KEY = { ArrowUp: "↑", ArrowDown: "↓", ArrowLeft: "←", ArrowRight: "→" };
const SHOWN_OPERATOR = { "==": "=", "!=": "≠", "<=": "≤", ">=": "≥" };
const SHOWN_SIGN = { "-": "−", "*": "×", "/": "÷" };

const value = (block, name) => {
  const setting = typeOf(block)?.settings.find(s => s.name === name);
  return setting ? formatValue(settingValue(block, setting), setting.kind) : "";
};

function polynomial(block, name, variable) {
  const raw = settingValue(block, typeOf(block).settings.find(s => s.name === name));
  if (!Array.isArray(raw) || raw.some(Array.isArray)) return formatValue(raw);
  const power = n => n === 0 ? "" : n === 1 ? variable : variable + String(n).replace(/\d/g, d => "⁰¹²³⁴⁵⁶⁷⁸⁹"[d]);
  let text = "";
  raw.forEach((c, k) => {
    const n = raw.length - 1 - k;
    if (c === 0) return;
    const size = Math.abs(c) === 1 && n > 0 ? "" : String(Math.abs(c));
    text += (text ? (c < 0 ? " − " : " + ") : (c < 0 ? "−" : "")) + size + power(n);
  });
  return text || "0";
}

const cut = (text, limit) => text.length > limit ? text.slice(0, limit - 1) + "…" : text;

// Number shown on a port block: its place among the ports of the subsystem.
const portNumber = block => Math.max(1, app.doc.blocks.filter(b => b.type === block.type).indexOf(block) + 1);

const LABEL = 5.6;       // width of a character in a port's name
const labelWidth = ports => Math.max(0, ...ports.map(p => p.name.length)) * LABEL;

// ---- Numbers on a Display block ----

const MOST_ROWS = 10, MOST_COLUMNS = 6;      // of a larger signal, only these are shown
const FRAME = 5;         // between the edge of the block and its screen, as on a multimeter
const unitOf = block => cut(value(block, "unit").trim(), 12);
const digitsOf = block => Math.min(15, Math.max(1, Math.round(Number(value(block, "digits"))) || 5));

function numberText(x, digits) {
  if (typeof x !== "number") return { inf: "∞", "-inf": "−∞" }[x] ?? "NaN";      // JSON has no such numbers
  const size = Math.abs(x);
  const text = Number.isInteger(x) && size < 10 ** digits ? String(size) : size < 1e-4 ? size.toExponential(digits - 1) : size.toPrecision(digits);
  return (x < 0 ? "−" : "") + text.replace("e+", "e").replace("e-", "e−");
}

// The number with this index in the signal. The picture in the library has an example.
export function displayText(block, index) {
  if (!block.name) return "1.25";
  const x = app.displays[fullName(block.name)]?.[index];
  return x === undefined ? "–" : numberText(x, digitsOf(block));
}

// Wide enough for any number, so that the block keeps its size while the numbers change.
function displayForm(block, { inputs }) {
  const [rows = 1, columns = 1] = inputs[0]?.size ?? [], column = block.name ? (digitsOf(block) + 7) * 6.6 : 40;
  const table = { rows, columns, shownRows: Math.min(rows, MOST_ROWS), shownColumns: Math.min(columns, MOST_COLUMNS), column };
  const more = { below: rows > MOST_ROWS, beside: columns > MOST_COLUMNS, unit: unitOf(block) };
  more.unitWidth = more.unit && more.unit.length * 7 + 6;
  return { outline: "box", texts: [], table: { ...table, ...more },
    w: Math.ceil((table.shownColumns * column + (more.beside ? 20 : 0) + Number(more.unitWidth) + 2 * FRAME + 10) / 20) * 20,
    h: Math.max(40, Math.ceil(((table.shownRows + (more.below ? 1 : 0)) * 16 + 2 * FRAME + 6) / 20) * 20) };
}

// The screen with the numbers, which stand below each other and end at the right side of their columns.
function displayTable(block, { w, h, table: { rows, shownRows, shownColumns, column, below, beside, unit, unitWidth } }) {
  const left = (w - shownColumns * column - (beside ? 20 : 0) - unitWidth) / 2, top = h / 2 - (shownRows + (below ? 1 : 0) - 1) * 8;
  const parts = [svg("rect", { class: "display", x: FRAME, y: FRAME, width: w - 2 * FRAME, height: h - 2 * FRAME, rx: 3 })];
  for (let k = 0; k < shownColumns; k++) for (let i = 0; i < shownRows; i++) {
    const index = k * rows + i;
    parts.push(svg("text", { class: "number", "data-block": block.name, "data-index": index, x: left + (k + 1) * column - 2, y: top + i * 16 }, displayText(block, index)));
  }
  if (below) parts.push(svg("text", { x: w / 2, y: top + shownRows * 16 }, "⋮"));
  const end = left + shownColumns * column;
  if (beside) parts.push(svg("text", { x: end + 10, y: h / 2 }, "…"));
  if (unit) parts.push(svg("text", { class: "unit", x: end + (beside ? 20 : 0) + 4, y: h / 2 }, unit));
  return parts;
}

// The outline, size and text of a block, at the smallest size that shows it well.
// `room` is how many more characters of a long text fit in a block made wider.
function form(block, { inputs, outputs }, room = 0) {
  const shorten = (text, limit) => cut(text, limit + room);
  const control = controlPort(block) !== null && inputs.length > 0;      // the last input, on top
  const rows = Math.max(inputs.length - (control ? 1 : 0), outputs.length);
  const box = (texts = []) => {
    const longest = Math.max(0, ...texts.map(t => t.length));
    return { outline: "box", w: Math.max(40, Math.ceil((longest * 6.6 + 16) / 20) * 20), h: Math.max(40, PORT_GAP * rows), texts };
  };
  // A box with the names of its ports inside: `left` and `right` tell which sides.
  const labelled = (texts, left, right) => {
    const sides = [left ? labelWidth(control ? inputs.slice(0, -1) : inputs) + 6 : 0, right ? labelWidth(outputs) + 6 : 0], shape = box(texts);
    return { ...shape, w: Math.ceil((shape.w + sides[0] + sides[1]) / 20) * 20, labels: { left, right, sides } };
  };
  switch (block.type) {
    case "Subsystem": return { ...labelled([], true, true), control };
    case "ModelReference": return { ...labelled([shorten((block.file || "no file").split("/").at(-1).replace(/\.(toml|ya?ml)$/, ""), 20)], true, true), control };
    case "Inport": case "Outport": return { outline: "pill", w: 40, h: 20, texts: [String(portNumber(block))] };
    case "Goto": case "From": {
      const tag = shorten(value(block, "tag"), 20);
      const texts = [block.type === "Goto" && value(block, "scope") === "local" ? `[${tag}]` : tag];
      return { outline: "tag", w: Math.max(60, Math.ceil((texts[0].length * 6.6 + 26) / 20) * 20), h: 24, texts };
    }
    case "BusCreator": return labelled([], true, false);
    case "BusSelector": return labelled([], false, true);
    case "Formula": {
      // A long formula is only shown in a block made wide enough for it. The smallest block has room for 6 characters.
      const text = value(block, "expression");
      return labelled([text.length <= Math.max(26, 6 + room) ? text : LONG_FORMULA], inputs.length > 1, false);
    }
    case "JuliaFunction": return labelled([shorten(value(block, "function"), 20)], true, true);
    case "Lookup2D": return labelled([], true, false);
    case "Trigonometry": return labelled([value(block, "function")], inputs.length > 1, false);
    case "MathFunction": return box([SHOWN_FUNCTION[value(block, "function")] ?? value(block, "function")]);
    case "Atmosphere": case "Gravity": case "FlightGear": case "FlightGearControls": case "ArduPilot":
      return labelled([], inputs.length > 1, outputs.length > 1);
    case "Keyboard": return box([shorten([value(block, "increase"), value(block, "decrease")].filter(Boolean).map(key => SHOWN_KEY[key] ?? key).join(" "), 16)]);
    case "Joystick": return labelled([], false, true);
    case "UDPSend": case "UDPReceive": return box([`UDP ${value(block, "port")}`]);
    case "Abs": return box(["|u|"]);
    case "Sqrt": return box(["√u"]);
    case "MinMax": return box([value(block, "which")]);
    case "DotProduct": return box(["a·b"]);
    case "CrossProduct": return box(["a×b"]);
    case "PID": return box([Number(value(block, "period")) === 0 ? "PID(s)" : "PID(z)"]);
    case "Compare": return box([SHOWN_OPERATOR[value(block, "operator")] ?? value(block, "operator")]);
    case "Logic": return box([value(block, "operator").toUpperCase()]);
    case "Selector": return box([shorten(`u[${value(block, "indices").replace(/^\[|\]$/g, "")}]`, 20)]);
    case "Display": return displayForm(block, { inputs });
    case "ToWorkspace": return box([shorten(value(block, "variable"), 20)]);
    case "MultiportSwitch": {
      const first = Number(value(block, "first"));
      return labelled([`${first}…${first + inputs.length - 2}`], true, false);
    }
    case "DFlipFlop": return labelled(["D"], true, true);
    case "Switch": return { ...box(), h: 60 };
    case "ManualSwitch": return box();
    case "Derivative": return { ...box(), fraction: ["du", "dt"] };
    case "DiscreteIntegrator": {
      const fraction = { backward: ["Tz", "z − 1"], trapezoidal: ["T(z + 1)", "2(z − 1)"] }[value(block, "method")] ?? ["T", "z − 1"];
      return { ...labelled(fraction, inputs.length > 1, false), texts: [], fraction };
    }
    case "DiscreteStateSpace": return { ...box(), w: 120, rows: ["xₖ₊₁ = Axₖ + Buₖ", "yₖ = Cxₖ + Duₖ"] };
    case "Gain": {
      const text = value(block, "k");
      if (text.length <= 4) return { outline: "triangle", w: 50, h: 40, texts: [text] };
      return { outline: "triangle", w: 80, h: 60, texts: [text.length <= 8 + Math.floor(room * 0.7) ? text : "-K-"] };
    }
    case "Sum": return inputs.length === 2 || inputs.length === 3 ? { outline: "circle", w: 40, h: 40, texts: [] } : box(["Σ"]);
    case "Product": return box(["×"]);
    case "Mux": case "Demux": return { outline: "bar", w: 10, h: Math.max(40, PORT_GAP * rows), texts: [], vectors: outputs.map(p => p.size?.length > 0) };
    case "UnitDelay": return { ...box(), fraction: ["1", "z"] };
    case "Integrator": return { ...labelled([], inputs.length > 1, false), fraction: ["1", "s"] };
    case "TransferFunction": case "DiscreteTransferFunction": {
      const fraction = ["num", "den"].map(name => shorten(polynomial(block, name, block.type === "TransferFunction" ? "s" : "z"), 28));
      return { ...box(fraction), texts: [], fraction };
    }
    case "StateSpace": return { ...box(), w: 80, rows: ["ẋ = Ax + Bu", "y = Cx + Du"] };
    case "Constant": return { ...box([shorten(value(block, "value"), 20)]), lowest: LOW };
    default: return box(block.type in DRAWINGS ? [] : [shorten(block.type, 20)]);
  }
}

// Sizes change in steps that keep the ports on the grid. Only a few blocks can also be lower than their usual size.
const grown = (smallest, wanted) => smallest + Math.max(0, Math.round((wanted - smallest) / SIZE_STEP)) * SIZE_STEP;

function sizeFor({ outline, w, h, lowest = h }, width = w, height = h) {
  if (outline === "circle") width = height = Math.max(width, height);
  return { w: grown(w, width), h: height < h ? Math.max(lowest, h + Math.round((height - h) / SIZE_STEP) * SIZE_STEP) : grown(h, height) };
}

// The shape of a block in the diagram, which can have been made larger there. `taller`
// tells by how much, so that the ports can spread, and `scale` enlarges its drawing.
function shapeOf(block, ports) {
  const smallest = form(block, ports), { width, height } = place(block.name);
  const { w, h } = sizeFor(smallest, width, height);
  if (w === smallest.w && h === smallest.h) return smallest;
  const { texts, fraction } = form(block, ports, Math.floor((w - smallest.w) / 6.6));
  return { ...smallest, w, h, texts, fraction, taller: h - smallest.h, scale: { x: w / smallest.w, y: h / smallest.h } };
}

// Give a block the size nearest to the one wanted. The usual size is not kept, so
// that such a block still follows its settings. Returns the size it has now.
export function setSize(block, width, height) {
  const smallest = form(block, portsOf(block)), size = sizeFor(smallest, width, height), at = place(block.name);
  delete at.width;
  delete at.height;
  if (size.w > smallest.w) at.width = size.w;
  if (size.h !== smallest.h) at.height = size.h;
  return size;
}

// The size of a new block of this type.
export const sizeOfNew = type => { const { w, h } = form({ name: "", type: type.name }, type.ports); return { w, h }; };

// Port positions relative to the block, and the direction (dx, dy) they face.
function portSpots({ outline, w, h, control, taller = 0 }, count, output, flipped) {
  if (control && !output) return [...portSpots({ outline, w, h, taller }, count - 1, output, flipped), { x: w / 2, y: 0, dx: 0, dy: -1 }];
  const turn = p => flipped ? { ...p, x: w - p.x, dx: -p.dx } : p;
  if (outline === "circle" && !output) {
    const left = { x: 0, y: h / 2, dx: -1, dy: 0 }, below = { x: w / 2, y: h, dx: 0, dy: 1 }, above = { x: w / 2, y: 0, dx: 0, dy: -1 };
    return (count === 2 ? [left, below] : [above, left, below]).map(turn);
  }
  const gap = PORT_GAP + Math.floor(taller / count / PORT_GAP) * PORT_GAP;
  return Array.from({ length: count }, (_, k) => turn({ x: output ? w : 0, y: h / 2 + (k - (count - 1) / 2) * gap, dx: output ? 1 : -1, dy: 0 }));
}

// A sum with an input below has its name above, clear of the wire.
const nameIsAbove = (shape, ports) => shape.outline === "circle" && ports.inputs.length === 2;
// A low block has its name beside it, where it has no port, so that the next one can be close below. This is the
// space that the name needs there, or 0.
const nameBeside = (block, shape) => shape.h < 40 && shape.lowest ? block.name.length * 6.2 + 5 : 0;

export function boxOf(block) {
  const ports = portsOf(block), shape = shapeOf(block, ports), at = place(block.name);
  const beside = nameBeside(block, shape);
  return { x: at.x, y: at.y, w: shape.w, h: shape.h, nameAbove: nameIsAbove(shape, ports),
    nameLeft: at.flipped ? 0 : beside, nameRight: at.flipped ? beside : 0 };
}

// Every port of a block, with its full name and position.
export function allPorts(block) {
  const ports = portsOf(block), shape = shapeOf(block, ports), at = place(block.name);
  return [[ports.inputs, false], [ports.outputs, true]].flatMap(([list, output]) => {
    const spots = portSpots(shape, list.length, output, !!at.flipped);
    return list.map((p, k) => ({ path: `${block.name}.${p.name}`, output, size: p.size, ...spots[k], x: at.x + spots[k].x, y: at.y + spots[k].y }));
  });
}

export function portPosition(block, name, output) {
  const found = allPorts(block).find(p => p.output === output && p.path === `${block.name}.${name}`);
  if (found) return found;
  // The port does not exist, so point at the middle of the side it would be on.
  const box = boxOf(block), right = output !== !!place(block.name).flipped;
  return { x: box.x + (right ? box.w : 0), y: box.y + box.h / 2, dx: right ? 1 : -1, dy: 0 };
}

function outlineOf({ outline, w, h }, flipped, attributes) {
  if (outline === "triangle") return svg("path", { d: flipped ? `M${w} 0L0 ${h / 2}L${w} ${h}Z` : `M0 0L${w} ${h / 2}L0 ${h}Z`, "stroke-linejoin": "round", ...attributes });
  // Points the way the signal goes.
  if (outline === "tag") return svg("path", { d: flipped ? `M${w} 0H10L0 ${h / 2}L10 ${h}H${w}Z` : `M0 0H${w - 10}L${w} ${h / 2}L${w - 10} ${h}H0Z`, "stroke-linejoin": "round", ...attributes });
  if (outline === "bar") return svg("rect", { x: flipped ? BAR_GAP : 0, width: w - BAR_GAP, height: h, ...attributes });
  if (outline === "circle") return svg("circle", { cx: w / 2, cy: h / 2, r: w / 2, ...attributes });
  return svg("rect", { width: w, height: h, rx: outline === "pill" ? Math.min(w, h) / 2 : null, ...attributes });
}

// A drawing made larger. Its numbers change, not its lines, which stay as thin as before.
function enlarge(d, x, y) {
  return d.replace(/([MLHVCSA])([^A-Z]*)/g, (_, letter, rest) => letter + (rest.match(/-?[\d.]+/g) ?? []).map((n, k) =>
    letter === "A" ? n * ({ 0: x, 1: y, 5: x, 6: y }[k % 7] ?? 1) : n * (letter === "V" || letter !== "H" && k % 2 ? y : x)).join(" "));
}

// The lever of a manual switch, from the output to the contact of the input that is passed on. That contact is filled.
function lever(chosen, inputSpots, [output]) {
  const inner = ({ x, y, dx }) => ({ x: x - dx * 11, y }), pivot = inner(output), contacts = inputSpots.map(inner), end = contacts[chosen];
  return [svg("path", { class: "line", d: [...inputSpots, output].map(p => `M${p.x} ${p.y}H${inner(p).x}`).join("") }),
    svg("path", { class: "line lever", d: `M${pivot.x} ${pivot.y}L${end.x} ${end.y}` }),
    ...contacts.map((p, k) => svg("circle", { class: "contact" + (k === chosen ? " chosen" : ""), cx: p.x, cy: p.y, r: 2.5 }))];
}

// The symbol alone, without position, name or port marks.
function symbol(block, shape, inputSpots, outputSpots, flipped) {
  const { outline, w, h, texts, fraction, labels, rows = [] } = shape;
  const aside = labels ? (labels.sides[0] - labels.sides[1]) / 2 * (flipped ? -1 : 1) : 0;    // clear of the labels
  const cx = outline === "triangle" ? w * (flipped ? 0.63 : 0.37) : outline === "tag" ? w / 2 + (flipped ? 3 : -3) : w / 2 + aside, cy = h / 2;
  const parts = [outlineOf(shape, flipped, { class: "body" + (outline === "bar" ? " bar" : "") })];
  if (outline === "bar") outputSpots.forEach((p, k) => parts.push(
    svg("path", { class: "stem" + (shape.vectors[k] ? " vector" : ""), d: `M${p.x - p.dx * BAR_GAP} ${p.y}H${p.x}` })));
  if (fraction) {
    const width = Math.min(w - 10, Math.max(...fraction.map(t => t.length)) * 6.6 + 6);
    parts.push(svg("text", { x: cx, y: cy - 9 }, fraction[0]), svg("text", { x: cx, y: cy + 10 }, fraction[1]),
      svg("path", { class: "line", d: `M${cx - width / 2} ${cy}h${width}` }));
  }
  rows.forEach((row, k) => parts.push(svg("text", { x: cx, y: cy + (k - (rows.length - 1) / 2) * 16 }, row)));
  if (texts[0]) parts.push(svg("text", { x: cx, y: cy, class: texts[0] === LONG_FORMULA ? "formula" : "Σ×=≠<≤>≥".includes(texts[0]) ? "symbol" : null }, texts[0]));
  if (shape.table) parts.push(...displayTable(block, shape));
  if (shape.control) parts.push(svg("path", { class: "line", transform: `translate(${w / 2} 9)`, d: CONTROLS[block.runs] ?? "" }));
  // Folded corners show that the contents are in another file.
  if (block.type === "ModelReference") parts.push(svg("path", { class: "line", d: `M0 6L6 0M${w - 6} ${h}L${w} ${h - 6}` }));
  if (block.type === "ManualSwitch") parts.push(...lever(value(block, "input") === "in2" ? 1 : 0, inputSpots, outputSpots));
  let drawing = DRAWINGS[block.type];
  if (drawing && shape.scale) {
    // The lines of a switch end at its ports. Other drawings keep their proportions.
    const { x, y } = shape.scale, least = Math.min(x, y);
    drawing = drawing.map(d => block.type === "Switch" ? enlarge(d, x, (inputSpots[1].y - inputSpots[0].y) / PORT_GAP) : enlarge(d, least, least));
  }
  if (drawing) parts.push(svg("g", { transform: `translate(${cx} ${cy})` },
    svg("path", { class: "axes", d: drawing[0] }), svg("path", { class: "line" + (block.type === "Scope" ? " screen" : ""), d: drawing[1] })));

  if (labels) {
    const ports = portsOf(block);
    for (const [shown, list, output] of [[labels.left, ports.inputs, false], [labels.right, ports.outputs, true]]) {
      if (shown) portSpots(shape, list.length, output, flipped).forEach((p, k) => p.dy === 0 && parts.push(
        svg("text", { class: "label", x: p.x - p.dx * 5, y: p.y, style: `text-anchor: ${p.dx < 0 ? "start" : "end"}` }, list[k].name)));
    }
  }
  const signs = SIGNS[block.type] ? value(block, SIGNS[block.type]) : "";
  // A plain product needs no signs, only one that divides.
  if (block.type !== "Product" || signs.includes("/")) inputSpots.forEach((p, k) => {
    if (signs[k]) parts.push(svg("text", { class: "sign", x: p.x - p.dx * 9, y: p.y - p.dy * 9 }, SHOWN_SIGN[signs[k]] ?? signs[k]));
  });
  return parts;
}

// An open arrowhead marks a port with nothing connected to it.
function openPort({ x, y, dx, dy }, output) {
  const angle = Math.atan2(dy, dx) * 180 / Math.PI + (output ? 0 : 180);
  return svg("path", { class: "port", d: output ? "M1 -4L6 0L1 4" : "M-6 -4L-1 0L-6 4", transform: `translate(${x} ${y}) rotate(${angle})` });
}

export function drawBlock(block, wrong, connected) {
  const ports = portsOf(block), shape = shapeOf(block, ports), at = place(block.name), flipped = !!at.flipped;
  const { w, h, outline } = shape;
  const inputs = portSpots(shape, ports.inputs.length, false, flipped), outputs = portSpots(shape, ports.outputs.length, true, flipped);
  const open = (list, spots, output) => list.flatMap((p, k) => connected.has(`${block.name}.${p.name}`) ? [] : [openPort(spots[k], output)]);
  const name = nameBeside(block, shape) ? { x: flipped ? w + 5 : -5, y: h / 2 - 5, style: `text-anchor: ${flipped ? "start" : "end"}` } :
    outline !== "circle" ? { x: w / 2, y: h + 5 } : nameIsAbove(shape, ports) ? { x: w / 2, y: -16 } : { x: w / 2 + 6, y: h + 5, style: "text-anchor: start" };
  return svg("g", { class: ["block", wrong && "wrong", app.selection.has(block.name) && "selected"].filter(Boolean).join(" "),
      transform: `translate(${at.x} ${at.y})` },
    outlineOf(shape, flipped, { class: "halo" }),
    symbol(block, shape, inputs, outputs, flipped),
    open(ports.inputs, inputs, false), open(ports.outputs, outputs, true),
    svg("text", { class: "name", ...name }, (wrong ? "⚠ " : "") + block.name));
}

// A small picture of a block type for the library.
export function thumbnail(type) {
  const block = { name: "", type: type.name };
  if (type.name === "Subsystem") block.blocks = [{ name: "in1", type: "Inport" }, { name: "out1", type: "Outport" }];
  const shape = form(block, type.ports);
  const inputs = portSpots(shape, type.ports.inputs.length, false, false), outputs = portSpots(shape, type.ports.outputs.length, true, false);
  const scale = Math.max(1, (shape.w + 16) / 76);      // shrink a wide block to fit
  return svg("svg", { class: "thumbnail", viewBox: `${shape.w / 2 - 38 * scale} ${shape.h / 2 - 27 * scale} ${76 * scale} ${54 * scale}`, "aria-hidden": "true" },
    svg("g", { class: "block" }, symbol(block, shape, inputs, outputs, false), inputs.map(p => openPort(p, false)), outputs.map(p => openPort(p, true))));
}
