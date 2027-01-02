// The diagram: drawing it, and everything done to it with the mouse.
import { byId, svg, toast } from "./dom.js";
import { addBlock, app, commit, connect, connectToDisplay, connectToScope, controlPort, findBlock, place, portsOf, problemsHere, putBetween, setBends, shiftBends, signalName, snapshot, split, typeOf, wiresWithin, wireTo } from "./model.js";
import { allPorts, boxOf, displayText, drawBlock, GRID, portPosition, setSize, sizeOfNew } from "./shapes.js";
import { openNameBox, openPointMenu, pointMark, pointOn } from "./points.js";
import { branchPoints, goesAcross, movePiece, pathThrough, routeAll, segments } from "./routing.js";

const canvas = byId("canvas");
const view = { x: 0, y: 0, scale: 1 };
let wires = [];          // { to, from, points } as last drawn
let gesture = null;      // what the mouse is doing
let lastClick = {};
let aim = null;          // the wire that a block being dragged would be put into: see `aimAt`
let openBlock = () => {}, openEmpty = () => {};
export const onOpenBlock = handler => { openBlock = handler; };
export const onOpenEmpty = handler => { openEmpty = handler; };      // a double-click beside the blocks and wires

const snap = v => Math.round(v / GRID) * GRID;
const toModel = event => {
  const frame = canvas.getBoundingClientRect();
  return { x: (event.clientX - frame.left - view.x) / view.scale, y: (event.clientY - frame.top - view.y) / view.scale };
};

// ---- Drawing ----

function routeWires() {
  // A block that can be put into a wire must not push that wire away.
  const boxes = app.doc.blocks.filter(b => !(gesture?.moved && b.name === gesture.free)).map(boxOf), bySource = new Map();
  wires = app.doc.connections.flatMap(({ from, to, bends }, index) => {
    const [source, output] = split(from), [target, input] = split(to);
    const a = findBlock(source), b = findBlock(target);
    if (!a || !b) return [];
    const start = portPosition(a, output, true), end = portPosition(b, input, false);
    return [{ from, to, index, start, end, points: bends ? pathThrough(start, end, bends) : null,
      size: portsOf(a).outputs.find(p => p.name === output)?.size ?? [] }];
  });
  for (const wire of routeAll(wires, boxes)) {
    bySource.set(wire.from, [...(bySource.get(wire.from) ?? []), wire]);
  }
  return bySource;
}

function drawWire({ from, to, points, size, index }, first, wrongWires) {
  const wrong = wrongWires.has(index) ? " wrong" : "";
  const end = points.at(-1), before = points.at(-2) ?? end;
  const angle = Math.atan2(end.y - before.y, end.x - before.x) * 180 / Math.PI;
  const d = "M" + points.map(p => `${p.x} ${p.y}`).join("L");
  return [
    (app.wire === to || aim?.fits && aim.tos.includes(to)) && svg("path", { class: "wire-halo", d }),
    svg("path", { class: "wire" + (size.length ? " vector" : "") + wrong, d }),
    svg("path", { class: "arrow" + wrong, d: "M0 0L-8 -3.5V3.5Z", transform: `translate(${end.x} ${end.y}) rotate(${angle})` }),
    size.length > 0 && first && svg("text", { class: "wire-size", x: points[0].x + (points[1].x > points[0].x ? 6 : -22), y: points[0].y - 6 }, size.join("×")),
    first && signalName(from) && nameLabel(signalName(from), points),
    first && pointOn(from) && pointMark(pointOn(from), points[0].x + 8, points[0].y),
  ].filter(Boolean);
}

// Below the longest stretch of a wire that goes across.
function nameLabel(name, points) {
  const across = segments(points).filter(([a, b]) => a.y === b.y).sort(([a, b], [c, d]) => Math.abs(d.x - c.x) - Math.abs(b.x - a.x))[0] ?? [points[0], points[0]];
  return svg("text", { class: "signal-name", x: (across[0].x + across[1].x) / 2, y: across[0].y + 12 }, name);
}

export function draw() {
  const { wrong, wires: wrongWires } = problemsHere();
  const connected = new Set(app.doc.connections.flatMap(c => [c.from, c.to]));
  const bySource = routeWires();
  const overlay = [];
  if (gesture?.kind === "wire") {
    const { port, point, target } = gesture;
    overlay.push(svg("path", { class: "pending" + (target ? " ready" : ""), d: `M${port.x} ${port.y}L${target?.x ?? point.x} ${target?.y ?? point.y}` }));
    if (target) overlay.push(svg("circle", { class: "target", cx: target.x, cy: target.y, r: 8 }));
  } else if (gesture?.kind === "marquee") {
    overlay.push(svg("rect", { class: "marquee", ...area(gesture.start, gesture.point), "stroke-width": 1 / view.scale }));
  }
  if (sizable()) {
    const { x, y, w, h } = boxOf(sizable()), side = 6 / view.scale;
    for (const cx of [x, x + w]) for (const cy of [y, y + h])
      overlay.push(svg("rect", { class: "corner", x: cx - side / 2, y: cy - side / 2, width: side, height: side, "stroke-width": 1 / view.scale }));
  }
  byId("zoom-level").textContent = `${Math.round(view.scale * 100)}%`;
  canvas.replaceChildren(
    svg("g", { transform: `translate(${view.x} ${view.y}) scale(${view.scale})` },
      [...bySource.values()].flatMap(group => [
        ...group.flatMap((wire, k) => drawWire(wire, k === 0, wrongWires)),
        ...branchPoints(group.map(w => w.points)).map(p => svg("circle", { class: "branch", cx: p.x, cy: p.y, r: 2.6 })),
      ]),
      app.doc.blocks.map(b => drawBlock(b, wrong.has(b.name), connected)),
      overlay));
}

// New numbers for the Display blocks, several times a second during a run, so without drawing all the rest again.
export function showValues(displays) {
  app.displays = displays;
  for (const node of canvas.querySelectorAll("text.number")) {
    const block = findBlock(node.dataset.block);
    if (block) node.textContent = displayText(block, Number(node.dataset.index));
  }
}

const area = (a, b) => ({ x: Math.min(a.x, b.x), y: Math.min(a.y, b.y), width: Math.abs(a.x - b.x), height: Math.abs(a.y - b.y) });

// ---- Finding what is under the mouse ----

const near = distance => distance / Math.min(1, view.scale);   // easier targets when zoomed out

function findPort(point, wanted = () => true, reach = near(10)) {
  let best = null, bestDistance = reach;
  for (const block of app.doc.blocks) for (const port of allPorts(block)) {
    const distance = Math.hypot(port.x - point.x, port.y - point.y);
    if (distance < bestDistance && wanted(port)) { best = port; bestDistance = distance; }
  }
  return best;
}

const findBlockAt = (point, margin = 0) => app.doc.blocks.findLast(block => {
  const b = boxOf(block);
  return point.x >= b.x + margin && point.x <= b.x + b.w - margin && point.y >= b.y + margin && point.y <= b.y + b.h - margin;
});

// The block whose corners can be dragged: the only one selected.
const sizable = () => app.selection.size === 1 && !app.wire ? findBlock([...app.selection][0]) : undefined;

function findCorner(point) {
  const block = sizable();
  if (!block) return null;
  const { x, y, w, h } = boxOf(block), reach = Math.min(near(6), Math.max(5, Math.min(w, h) / 4));      // the middle still moves it
  const left = Math.abs(point.x - x) <= reach, top = Math.abs(point.y - y) <= reach;
  if (!left && Math.abs(point.x - x - w) > reach || !top && Math.abs(point.y - y - h) > reach) return null;
  return { block, left, top, x, y, w, h };
}

// What pressing the mouse here would act on. Ports are taken from outside a block
// or just within its edge, so that small blocks can still be picked up.
function under(point) {
  const corner = findCorner(point);
  if (corner) return { corner, block: corner.block };
  const port = findBlockAt(point, 3) ? null : findPort(point);
  const block = port ? null : findBlockAt(point) ?? findBlockAt(point, -near(3));
  return { port, block, wire: port || block ? null : findWireAt(point) };
}

const isOn = (point, [a, b]) => point.x > Math.min(a.x, b.x) - near(6) && point.x < Math.max(a.x, b.x) + near(6)
  && point.y > Math.min(a.y, b.y) - near(6) && point.y < Math.max(a.y, b.y) + near(6);
const findWireAt = point => wires.findLast(w => segments(w.points).some(piece => isOn(point, piece)));

// The nearest piece of a wire. At a corner, where two are equally near, the longer one.
function pieceAt(wire, point) {
  const pieces = segments(wire.points);
  const away = ([a, b]) => Math.hypot(Math.max(Math.min(a.x, b.x) - point.x, 0, point.x - Math.max(a.x, b.x)), Math.max(Math.min(a.y, b.y) - point.y, 0, point.y - Math.max(a.y, b.y)));
  const length = ([a, b]) => Math.abs(a.x - b.x) + Math.abs(a.y - b.y);
  return pieces.map((piece, k) => ({ piece, k })).sort((p, q) => away(p.piece) - away(q.piece) || length(q.piece) - length(p.piece))[0];
}

// What dragging a piece of a wire moves: that piece, and those of other branches that lie on it.
function piecesToMove(wire, point) {
  const { piece, k } = pieceAt(wire, point), across = goesAcross(piece);
  const [line, along] = across ? ["y", "x"] : ["x", "y"];
  const low = Math.min(piece[0][along], piece[1][along]), high = Math.max(piece[0][along], piece[1][along]);
  const liesOn = ([a, b]) => a[line] === piece[0][line] && b[line] === piece[0][line] && Math.max(a[along], b[along]) > low && Math.min(a[along], b[along]) < high;
  const branches = wires.filter(w => w !== wire && w.from === wire.from)
    .map(w => ({ wire: w, k: segments(w.points).findIndex(liesOn) })).filter(w => w.k >= 0);
  return { line, at: piece[0][line], pieces: [{ wire, k }, ...branches]
    .map(({ wire: { to, points }, k }) => ({ to, points, k, bends: wireTo(to).bends })) };
}

// Where a wire being drawn would end: a port, a block with a free input, or,
// when drawn backwards from an input, an existing wire to branch from.
function findTarget(port, point) {
  const direct = findPort(point, p => p.output !== port.output, near(16));
  if (direct) return direct;
  const block = findBlockAt(point);
  if (block) {
    const ports = allPorts(block).filter(p => p.output !== port.output);
    const free = ports.find(p => !app.doc.connections.some(c => c.to === p.path));
    if (port.output && !free && block.type === "Scope") {       // a scope gets another input
      const box = boxOf(block);
      return { path: `${block.name}.`, output: false, x: box.x, y: box.y + box.h };
    }
    if (port.output) return free ?? null;
    return ports.length === 1 ? ports[0] : null;
  }
  const wire = port.output ? null : findWireAt(point);
  return wire ? { path: wire.from, output: true, ...point } : null;
}

// ---- Putting a block into a wire ----

// Whether a block has an input and an output for that, and no wires yet.
const isFree = (block, ports) => ports.inputs.length > (controlPort(block) !== null ? 1 : 0) && ports.outputs.length > 0
  && !app.doc.connections.some(c => split(c.from)[0] === block.name || split(c.to)[0] === block.name);

// The wire under a block at this place: the one nearest to its middle. `tos` are the inputs that it and its
// branches lead to there, and `fits` tells whether the ports of the block have the size of the signal.
function aimAt(block, ports, box) {
  const x = box.x + box.w / 2, y = box.y + box.h / 2, margin = 5;
  let best = null;
  for (const wire of wires) for (const [a, b] of segments(wire.points)) {
    const spot = { x: Math.min(Math.max(x, Math.min(a.x, b.x)), Math.max(a.x, b.x)), y: Math.min(Math.max(y, Math.min(a.y, b.y)), Math.max(a.y, b.y)) };
    const dx = Math.abs(spot.x - x), dy = Math.abs(spot.y - y);
    if (dx < box.w / 2 - margin && dy < box.h / 2 - margin && !(best?.away <= dx + dy)) best = { away: dx + dy, spot, wire, a, b };
  }
  if (!best) return null;
  const { spot, wire: { from, size }, a, b } = best;
  const touches = ([p, q]) => spot.x >= Math.min(p.x, q.x) && spot.x <= Math.max(p.x, q.x) && spot.y >= Math.min(p.y, q.y) && spot.y <= Math.max(p.y, q.y);
  const tos = wires.filter(w => w.from === from && segments(w.points).some(touches)).map(w => w.to);
  const [input, output] = [ports.inputs[0], ports.outputs[0]];
  const fits = [input, output].every(p => String(p.size) === String(size));
  // Many blocks have a setting for the size of their signals.
  const takesSize = !fits && size.length > 0 && !block.size && typeOf(block).settings.some(s => s.name === "size");
  return { from, tos, fits: fits || takesSize, size: takesSize ? size : null, input: input.name, output: output.name,
    y: a.y === b.y ? a.y : null, back: a.y === b.y && b.x < a.x };
}

// Do that. The block then lies on the wire, and faces the way the signal goes.
function putInto(doc, name, { from, tos, size, input, output, y, back }) {
  const block = findBlock(name), at = place(name);
  if (size) block.size = size;
  if (y !== null) {
    if (back) at.flipped = true; else delete at.flipped;
    at.y = snap(at.y + y - portPosition(block, input, false).y);
  }
  putBetween(doc, from, tos, name, { input, output });
}

const sayMisfit = () => toast(`The block was not put into the wire from ${aim.from}, because its ports have another size than the signal.`, 6);

// ---- Mouse ----

canvas.addEventListener("pointerdown", event => {
  canvas.focus({ preventScroll: true });
  document.getSelection()?.removeAllRanges();
  const point = toModel(event);
  canvas.setPointerCapture(event.pointerId);
  if (event.button !== 0) {
    gesture = { kind: "pan", x: event.clientX - view.x, y: event.clientY - view.y, startX: event.clientX, startY: event.clientY, wire: event.button === 2 ? under(point).wire : null };
    return;
  }
  const { corner, port, block, wire } = under(point);
  if (port) {
    gesture = { kind: "wire", port, point, target: null, from: point };
  } else if (block) {
    const adds = event.shiftKey || event.ctrlKey || event.metaKey;
    if (adds) {
      if (!app.selection.delete(block.name)) app.selection.add(block.name);
    } else if (!app.selection.has(block.name)) {
      app.selection = new Set([block.name]);
    }
    app.wire = null;
    gesture = { kind: "move", corner: adds ? null : corner, start: point, before: snapshot(), wires: wiresWithin(app.selection),
      blocks: [...app.selection].map(name => ({ name, ...place(name) })), clicked: block.name };
    const [only] = app.selection;
    if (!corner && app.selection.size === 1 && isFree(findBlock(only), portsOf(findBlock(only)))) gesture.free = only;
    app.onChange();
  } else if (wire) {
    app.selection.clear();
    app.wire = wire.to;
    app.onChange();
    const twice = lastClick.wire === wire.from && event.timeStamp - lastClick.time < 450;
    lastClick = twice ? {} : { wire: wire.from, time: event.timeStamp };
    if (twice) {
      event.preventDefault();             // or the canvas takes the focus from the box
      openNameBox(wire.from, event.clientX, event.clientY);
    } else gesture = { kind: "bend", start: point, before: snapshot(), ...piecesToMove(wire, point) };
  } else if (lastClick.empty && event.timeStamp - lastClick.time < 450 && Math.hypot(event.clientX - lastClick.x, event.clientY - lastClick.y) < 5) {
    lastClick = {};
    event.preventDefault();             // or the canvas takes the focus from the menu
    openEmpty(event.clientX, event.clientY);
  } else {
    lastClick = { empty: true, x: event.clientX, y: event.clientY, time: event.timeStamp };
    gesture = { kind: "marquee", start: point, point, kept: event.shiftKey ? new Set(app.selection) : new Set() };
    app.selection = new Set(gesture.kept);
    app.wire = null;
    app.onChange();
  }
});

canvas.addEventListener("pointermove", event => {
  const point = toModel(event);
  if (!gesture) {
    const { corner, port, block, wire } = under(point);
    canvas.style.cursor = corner ? (corner.left === corner.top ? "nwse-resize" : "nesw-resize") : port ? "crosshair" : block ? "move" : !wire ? "default" : goesAcross(pieceAt(wire, point).piece) ? "ns-resize" : "ew-resize";
    return;
  }
  if (gesture.kind === "pan") {
    view.x = event.clientX - gesture.x;
    view.y = event.clientY - gesture.y;
  } else if (gesture.kind === "move" && gesture.corner) {
    const { block, left, top, x, y, w, h } = gesture.corner, dx = point.x - gesture.start.x, dy = point.y - gesture.start.y;
    const size = setSize(block, w + (left ? -dx : dx), h + (top ? -dy : dy));
    // The opposite corner stays where it is.
    Object.assign(place(block.name), { x: left ? x + w - size.w : x, y: top ? y + h - size.h : y });
    gesture.moved ||= size.w !== w || size.h !== h;
  } else if (gesture.kind === "move") {
    const dx = snap(point.x - gesture.start.x), dy = snap(point.y - gesture.start.y);
    for (const b of gesture.blocks) Object.assign(place(b.name), { x: b.x + dx, y: b.y + dy });
    for (const { to, bends } of gesture.wires) setBends(to, shiftBends(bends, dx, dy));
    gesture.moved ||= dx !== 0 || dy !== 0;
    if (gesture.free && gesture.moved) {
      routeWires();
      const block = findBlock(gesture.free);
      aim = aimAt(block, portsOf(block), boxOf(block));
    }
  } else if (gesture.kind === "bend") {
    const { line, at, start, pieces } = gesture;
    // A click with a little movement only selects the wire.
    if (!gesture.moved && Math.abs(point[line] - start[line]) < near(4)) return;
    gesture.moved = true;
    const now = Math.round((at + point[line] - start[line]) / 5) * 5;       // ports can lie at 5
    for (const { to, points, k, bends: before } of pieces) {
      const bends = movePiece(points, k, now), path = pathThrough(points[0], points.at(-1), bends);
      if (String(path?.map(p => [p.x, p.y])) === String(points.map(p => [p.x, p.y]))) setBends(to, before);     // back where it was
      else if (path) setBends(to, bends);          // otherwise it would run back into its port
    }
  } else if (gesture.kind === "wire") {
    gesture.point = point;
    gesture.target = findTarget(gesture.port, point);
  } else if (gesture.kind === "marquee") {
    gesture.point = point;
    const m = area(gesture.start, point);
    const caught = app.doc.blocks.filter(block => {
      const b = boxOf(block);
      return b.x < m.x + m.width && b.x + b.w > m.x && b.y < m.y + m.height && b.y + b.h > m.y;
    });
    app.selection = new Set([...gesture.kept, ...caught.map(b => b.name)]);
  }
  draw();
});

canvas.addEventListener("pointerup", event => {
  const done = gesture;
  gesture = null;
  if (!done) return;
  if (done.kind === "pan") {
    if (done.wire && Math.hypot(event.clientX - done.startX, event.clientY - done.startY) < 4) {
      app.selection.clear();
      app.wire = done.wire.to;
      app.onChange();
      openPointMenu(done.wire.from, event.clientX, event.clientY);
      return;
    }
  } else if (done.kind === "bend") {
    if (done.moved) { lastClick = {}; commit(done.before); }
    return;
  } else if (done.kind === "move" && done.moved) {
    if (aim?.fits) putInto(app.doc, done.free, aim); else if (aim) sayMisfit();
    aim = null;
    commit(done.before);
  } else if (done.kind === "move" && !(event.shiftKey || event.ctrlKey || event.metaKey)) {
    app.selection = new Set([done.clicked]);
    // The browser's own double-click event is lost when the block is redrawn
    // between the clicks, so recognise it here.
    const twice = lastClick.name === done.clicked && event.timeStamp - lastClick.time < 450;
    lastClick = twice ? {} : { name: done.clicked, time: event.timeStamp };
    if (twice) {
      app.onChange();
      openBlock(findBlock(done.clicked));
      return;
    }
  } else if (done.kind === "wire") {
    const point = toModel(event), target = findTarget(done.port, point);
    const dragged = Math.hypot(point.x - done.from.x, point.y - done.from.y) > near(6);
    if (dragged && target) {
      const [from, to] = done.port.output ? [done.port.path, target.path] : [target.path, done.port.path];
      const [name, input] = split(to), taken = app.doc.connections.some(c => c.to === to);
      if (findBlock(name).type === "Scope" && !taken) connectToScope(from, findBlock(name), input);
      else if (findBlock(name).type === "Display" && !taken) connectToDisplay(from, findBlock(name));
      else if (connect(from, to)) toast(`${to} had another wire, which this one replaces.`);
    } else if (!dragged) {
      app.selection = new Set([split(done.port.path)[0]]);
      app.wire = null;
    }
  }
  app.onChange();
});

export const busyWithMouse = () => gesture !== null;
// Returns whether there was one.
export function cancelGesture() {
  const was = gesture !== null;
  if (was) lastClick = {};      // or the next press would count as a double-click
  if (gesture?.kind === "move") {
    for (const { name, ...at } of gesture.blocks) app.doc.layout[name] = at;
    for (const { to, bends } of gesture.wires) setBends(to, bends);
  }
  if (gesture?.kind === "bend") for (const { to, bends } of gesture.pieces) setBends(to, bends);
  gesture = aim = null;
  draw();
  return was;
}
canvas.addEventListener("pointercancel", cancelGesture);
canvas.addEventListener("contextmenu", event => event.preventDefault());

// ---- View ----

function zoomAt(x, y, factor) {
  const scale = Math.min(3, Math.max(0.2, view.scale * factor));
  view.x = x - (x - view.x) * scale / view.scale;
  view.y = y - (y - view.y) * scale / view.scale;
  view.scale = scale;
  draw();
}

canvas.addEventListener("wheel", event => {
  event.preventDefault();
  const frame = canvas.getBoundingClientRect();
  zoomAt(event.clientX - frame.left, event.clientY - frame.top, Math.exp(-event.deltaY * 0.0012));
}, { passive: false });

export const zoom = factor => zoomAt(canvas.clientWidth / 2, canvas.clientHeight / 2, factor);

export const fullSize = () => zoom(1 / view.scale);

// The tools for the view lie on the lower edge, so the model stays above them.
const BELOW = 46;

export function fit() {
  const boxes = app.doc.blocks.map(boxOf);
  if (boxes.length === 0) {
    Object.assign(view, { x: 0, y: 0, scale: 1 });
    return draw();
  }
  const left = Math.min(...boxes.map(b => b.x - b.nameLeft)) - 50, top = Math.min(...boxes.map(b => b.y)) - 50;
  const w = Math.max(...boxes.map(b => b.x + b.w + b.nameRight)) + 50 - left, h = Math.max(...boxes.map(b => b.y + b.h)) + 60 - top;
  const height = Math.max(100, canvas.clientHeight - BELOW);
  view.scale = Math.min(1.4, canvas.clientWidth / w, height / h);
  view.x = (canvas.clientWidth - w * view.scale) / 2 - left * view.scale;
  view.y = (height - h * view.scale) / 2 - top * view.scale;
  draw();
}

// ---- Adding blocks ----

export function addInMiddle(type) {
  const x = snap((canvas.clientWidth / 2 - view.x) / view.scale - 20), y = snap((canvas.clientHeight / 2 - view.y) / view.scale - 20);
  // Step aside from a block already there.
  let shift = 0;
  while (Object.values(app.doc.layout).some(at => at.x === x + shift && at.y === y + shift)) shift += 30;
  addBlock(type, x + shift, y + shift);
}

// At a place of the window.
export function addAt(type, clientX, clientY) {
  const point = toModel({ clientX, clientY });
  addBlock(type, snap(point.x - 20), snap(point.y - 20));
}

// The browser does not tell what is being dragged until it is dropped.
let draggedType = null;
document.addEventListener("dragstart", event => {
  draggedType = app.library.get(event.dataTransfer.getData("text/plain")) ?? null;
  // What is drawn is replaced when a wire lights up. A drop on something that is gone would be lost, so it
  // must always land on the canvas itself.
  canvas.classList.toggle("dropping", draggedType !== null);
});
document.addEventListener("dragend", () => { draggedType = null; canvas.classList.remove("dropping"); setAim(null); });

// The wire that a new block dropped here would be put into.
function aimNew(type, event) {
  const block = { name: "", type: type.name }, point = toModel(event);
  return isFree(block, type.ports) ? aimAt(block, type.ports, { x: snap(point.x - 20), y: snap(point.y - 20), ...sizeOfNew(type) }) : null;
}
function setAim(next) {
  const before = String(aim?.tos);
  aim = next;
  if (String(aim?.tos) !== before) draw();
}

canvas.addEventListener("dragover", event => { event.preventDefault(); if (draggedType) setAim(aimNew(draggedType, event)); });
canvas.addEventListener("dragleave", () => setAim(null));
canvas.addEventListener("drop", event => {
  event.preventDefault();
  const type = event.dataTransfer.getData("text/plain");
  if (!app.library.has(type)) return;
  const point = toModel(event);
  aim = aimNew(app.library.get(type), event);
  const target = aim?.fits ? aim : null;
  if (aim && !target) sayMisfit();
  aim = null;
  addBlock(type, snap(point.x - 20), snap(point.y - 20), target && ((doc, name) => putInto(doc, name, target)));
  canvas.focus({ preventScroll: true });
});

new ResizeObserver(draw).observe(canvas);
