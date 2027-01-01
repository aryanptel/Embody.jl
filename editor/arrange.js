// Arranging the diagram shown, so that few wires cross. The places come from the layout library ELK
// (elk.bundled.js), which is loaded when it is first needed.
import { html } from "./dom.js";
import { app, edit, findBlock, place, setBends, snapshot, split } from "./model.js";
import { allPorts, boxOf, GRID, portPosition } from "./shapes.js";
import { bendsOf, countCrossings, pathThrough, routeAll, segments } from "./routing.js";

const NAME = 20;         // height of the name above or below a block
const OPTIONS = {
  "elk.algorithm": "layered", "elk.direction": "RIGHT", "elk.edgeRouting": "ORTHOGONAL",
  "elk.layered.nodePlacement.strategy": "NETWORK_SIMPLEX", "elk.layered.thoroughness": "20",
  "elk.spacing.nodeNode": "30", "elk.spacing.edgeNode": "15", "elk.spacing.edgeEdge": "10", "elk.spacing.componentComponent": "50",
  "elk.layered.spacing.nodeNodeBetweenLayers": "50", "elk.layered.spacing.edgeNodeBetweenLayers": "20", "elk.layered.spacing.edgeEdgeBetweenLayers": "10",
};

let loading = null;
const loadLibrary = () => loading ??= new Promise((done, fail) => document.head.append(html("script", {
  src: "elk.bundled.js", onload: () => done(new window.ELK()),
  onerror: () => { loading = null; fail(new Error("The file elk.bundled.js of the editor could not be loaded.")); },
})));

const snap = v => Math.round(v / GRID) * GRID;
const snapWire = v => Math.round(v / 5) * 5;       // ports can lie at 5

// Room for the name of a block. A port on that side leaves none, because wires have to reach it.
function roomFor(block) {
  const { nameAbove: above, nameLeft: left, nameRight: right } = boxOf(block), side = above ? -1 : 1;
  const taken = allPorts(block).some(p => p.dy === side);
  return { left, right, top: above && !taken ? NAME : 0, bottom: !above && !taken && !left && !right ? NAME : 0 };
}

function describe(doc) {
  const known = new Set();
  const children = doc.blocks.map(block => {
    const { x, y, w, h } = boxOf(block), { left, right, top, bottom } = roomFor(block);
    const ports = allPorts(block).map(p => {
      const id = (p.output ? "out:" : "in:") + p.path;
      known.add(id);
      return { id, x: p.x - x + left, y: p.y - y + top, width: 0, height: 0,
        layoutOptions: { "elk.port.side": p.dy > 0 ? "SOUTH" : p.dy < 0 ? "NORTH" : p.dx > 0 ? "EAST" : "WEST" } };
    });
    return { id: block.name, width: w + left + right, height: h + top + bottom, ports, layoutOptions: { "elk.portConstraints": "FIXED_POS" } };
  });
  const edges = doc.connections.flatMap(({ from, to }, index) => {
    const ends = ["out:" + from, "in:" + to];
    if (!ends.every(id => known.has(id))) return [];
    // A flipped block belongs in a path that runs back to the left.
    const back = [from, to].some(path => place(split(path)[0]).flipped);
    if (back) ends.reverse();
    return [{ id: String(index), back, sources: [ends[0]], targets: [ends[1]] }];
  });
  return { id: "diagram", children, edges };
}

// The wires of the diagram as they would be drawn.
const wiresOf = doc => routeAll(doc.connections.flatMap(({ from, to, bends }) => {
  const [a, output] = split(from), [b, input] = split(to);
  if (!findBlock(a) || !findBlock(b)) return [];
  const start = portPosition(findBlock(a), output, true), end = portPosition(findBlock(b), input, false);
  return [{ from, to, start, end, points: bends ? pathThrough(start, end, bends) : null }];
}), doc.blocks.map(boxOf));

// The library starts from a random order of the blocks, and some orders end with fewer crossings than others. So try
// several, always the same ones, but no new one after a while in a very large diagram.
const TRIES = 8, ENOUGH_MS = 1000;
async function findLayouts(doc) {
  const library = await loadLibrary(), diagram = describe(doc), began = performance.now(), found = [];
  for (let seed = 1; seed <= TRIES && (seed === 1 || performance.now() - began < ENOUGH_MS); seed++) {
    found.push(await library.layout({ ...structuredClone(diagram), layoutOptions: { ...OPTIONS, "elk.randomSeed": String(seed) } }));
  }
  return found;
}

const lengthOf = wires => wires.flatMap(w => segments(w.points)).reduce((sum, [a, b]) => sum + Math.abs(a.x - b.x) + Math.abs(a.y - b.y), 0);
const judge = doc => { const wires = wiresOf(doc); return { crossings: countCrossings(wires), length: lengthOf(wires) }; };

// Put the blocks and wires where the library found places for them, with the corner of the diagram at `left`, `top`.
// Returns how good the result is.
function apply(doc, { children, edges }, left, top) {
  for (const { id, x, y } of children) {
    const room = roomFor(findBlock(id));
    Object.assign(place(id), { x: snap(left + x + room.left), y: snap(top + y + room.top) });
  }
  forgetPaths(doc);
  for (const { id, back, sections } of edges) {
    const { startPoint, bendPoints = [], endPoint } = sections[0], points = [startPoint, ...bendPoints, endPoint];
    if (back) points.reverse();
    setBends(doc.connections[id].to, bendsOf(points).map((at, k) => snapWire(at + (k % 2 === 0 ? left : top))));
  }
  return judge(doc);
}
const forgetPaths = doc => { for (const { to } of doc.connections) setBends(to, null); };

// Give the blocks and wires of the diagram shown new places, as one change that can be undone. Returns how many
// crossings there were and are, or null if the diagram was changed in the meantime.
export async function arrangeDiagram() {
  const before = snapshot(), shown = app.path.join("/"), found = await findLayouts(app.doc);
  if (snapshot() !== before || app.path.join("/") !== shown) return null;
  const counts = { before: countCrossings(wiresOf(app.doc)) };
  edit(doc => {
    const left = Math.min(...doc.blocks.map(b => place(b.name).x)), top = Math.min(...doc.blocks.map(b => place(b.name).y));
    // Best first: the fewest crossings, and then the shortest wires.
    const results = found.map(layout => ({ layout, ...apply(doc, layout, left, top) }))
      .sort((a, b) => a.crossings - b.crossings || a.length - b.length);
    const { layout: best, crossings: fewest } = results[0], began = performance.now();
    // Wires that find their own way adapt better when a block is moved later, so
    // keep the paths of the library only if they cross less.
    for (const { layout, crossings } of results) {
      if (crossings > fewest || layout !== best && performance.now() - began > ENOUGH_MS) break;
      apply(doc, layout, left, top);
      forgetPaths(doc);
      counts.after = countCrossings(wiresOf(doc));
      if (counts.after <= fewest) return;
    }
    apply(doc, best, left, top);
    for (const { to, points } of wiresOf(doc)) if (points.length === 2) setBends(to, null);       // straight anyway
    counts.after = countCrossings(wiresOf(doc));
  });
  return counts;
}
