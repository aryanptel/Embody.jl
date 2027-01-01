// Arranging the diagram shown, so that few wires cross and most run straight. The places come from the layout
// library ELK (elk.bundled.js), which arrangeWorker.js runs when it is first needed. ELK takes the sizes of the blocks as
// given, so the sizes are found here, by trying them out.
import { app, edit, findBlock, place, setBends, snapshot, split } from "./model.js";
import { allPorts, boxOf, GRID, PORT_GAP, portPosition, setSize } from "./shapes.js";
import { bendsOf, countCrossings, countHits, pathThrough, routeAll, segments } from "./routing.js";

const NAME = 20;         // height of the name above or below a block
const OPTIONS = {
  "elk.algorithm": "layered", "elk.direction": "RIGHT", "elk.edgeRouting": "ORTHOGONAL",
  "elk.layered.nodePlacement.strategy": "NETWORK_SIMPLEX", "elk.layered.thoroughness": "20",
  "elk.spacing.nodeNode": "30", "elk.spacing.edgeNode": "15", "elk.spacing.edgeEdge": "10", "elk.spacing.componentComponent": "50",
  "elk.layered.spacing.nodeNodeBetweenLayers": "50", "elk.layered.spacing.edgeNodeBetweenLayers": "20", "elk.layered.spacing.edgeEdgeBetweenLayers": "10",
};

// Finding many layouts takes some time, so workers of the browser find several at once while the page stays usable.
const WORKERS = 4;
let loading = null;
const answerOf = worker => new Promise((done, fail) => {
  worker.onmessage = ({ data }) => data.problem ? fail(new Error(data.problem)) : done(data.layout);
  worker.onerror = () => fail(new Error("The file arrangeWorker.js or elk.bundled.js of the editor could not be loaded."));
});
async function startWorkers() {
  const workers = Array.from({ length: WORKERS }, () => new Worker("arrangeWorker.js"));
  try { await Promise.all(workers.map(answerOf)); } catch (error) { loading = null; throw error; }
  return workers;
}
const loadWorkers = () => loading ??= startWorkers();
// Each worker finds one layout at a time.
const findLayout = (worker, diagram) => { const answer = answerOf(worker); worker.postMessage(diagram); return answer; };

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

// ---- How good an arrangement is ----

// What counts against an arrangement, in the unit of the length of the wires. Few crossings matter most.
const COST = { crossing: 2000, hit: 4000, bend: 60, growth: 1 };

// `heights` tells how much higher than necessary blocks are.
function judge(doc, heights) {
  const wires = wiresOf(doc), crossings = countCrossings(wires), pieces = wires.flatMap(w => segments(w.points));
  const length = pieces.reduce((sum, [a, b]) => sum + Math.abs(a.x - b.x) + Math.abs(a.y - b.y), 0);
  const growth = [...heights.values()].reduce((sum, extra) => sum + extra, 0);
  const cost = crossings * COST.crossing + countHits(wires, doc.blocks.map(boxOf)) * COST.hit
    + (pieces.length - wires.length) * COST.bend + length + growth * COST.growth;
  return { crossings, cost };
}

// Do something that only changes places, sizes and paths in the diagram, and take these changes back.
function tryOut(doc, action) {
  const { layout, connections } = doc;
  Object.assign(doc, { layout: structuredClone(layout), connections: structuredClone(connections) });
  try { return action(); } finally { Object.assign(doc, { layout, connections }); }
}

// ---- Sizes ----

// The ports on the left and on the right side, where there are at least two. A higher block has more space
// between these, so that wires from blocks above each other can arrive straight.
function sidesOf(block) {
  const ports = allPorts(block);
  if (block.type === "Sum" && ports.some(p => p.dy !== 0)) return [];        // round, with its ports around it
  return [true, false].map(output => ports.filter(p => p.output === output && p.dy === 0)).filter(side => side.length > 1);
}

// Make the blocks with several ports on a side as high as necessary, and by `heights` higher. Other blocks
// and all widths stay as they are.
function setHeights(doc, heights) {
  for (const block of doc.blocks) {
    if (sidesOf(block).length === 0) continue;
    const { width = 0 } = place(block.name), { h } = setSize(block, width, 0);
    setSize(block, width, h + (heights.get(block.name) ?? 0));
  }
}

// Heights worth trying for this arrangement, as pairs of a block and how much higher it is. They spread the ports of
// a side as far as the ports at the other ends of their wires, or a little.
function otherHeights(doc, arrangement) {
  return tryOut(doc, () => {
    apply(doc, arrangement, 0, 0);
    return doc.blocks.flatMap(block => {
      const found = new Set();
      for (const side of sidesOf(block)) {
        for (const spread of [0, 1]) found.add(spread * PORT_GAP * side.length);
        const ends = side.flatMap(({ path, output }, k) => {
          const ys = doc.connections.filter(c => (output ? c.from : c.to) === path).flatMap(c => {
            const [name, port] = split(output ? c.to : c.from), other = findBlock(name);
            return other ? [portPosition(other, port, !output).y] : [];
          });
          return ys.length ? [{ k, y: ys.reduce((a, b) => a + b, 0) / ys.length }] : [];
        });
        ends.slice(1).forEach(({ k, y }, i) => {
          const gaps = (y - ends[i].y) / (k - ends[i].k) / PORT_GAP;
          for (const n of [Math.floor(gaps), Math.ceil(gaps)]) if (n > 1 && n <= MOST_GAPS) found.add((n - 1) * PORT_GAP * side.length);
        });
      }
      found.delete(arrangement.heights.get(block.name) ?? 0);
      return [...found].map(extra => [block.name, extra]);
    });
  });
}
const MOST_GAPS = 9;       // the most space between two ports, in units of PORT_GAP

// ---- Searching ----

// The library finds only one arrangement, and which one depends on how it divides the blocks into columns, how it
// places them there, and on a random order at the start. So try several, always the same ones and the most useful first.
const COMPACT = { "elk.layered.nodePlacement.strategy": "BRANDES_KOEPF" }, THOROUGH = { "elk.layered.thoroughness": "100" };
const columns = strategy => ({ "elk.layered.layering.strategy": strategy });
const random = seed => ({ "elk.randomSeed": String(seed) });
const waysFor = count => {
  const short = { ...columns("COFFMAN_GRAHAM"), "elk.layered.layering.coffmanGraham.layerBound": String(Math.ceil(Math.sqrt(count))) };
  return [{}, { ...THOROUGH, ...COMPACT, ...random(2) }, { ...short, ...COMPACT }, { ...THOROUGH, ...random(3) },
    COMPACT, short, columns("STRETCH_WIDTH"), columns("MIN_WIDTH"), ...[4, 5, 6, 7].map(seed => ({ ...THOROUGH, ...COMPACT, ...random(seed) }))];
};
const WAYS_MS = 1500, ALL_MS = 3000;       // in a large diagram, try nothing new after this time
const STARTS = 3;                          // how many of these arrangements get better sizes

async function findArrangement(doc) {
  const workers = await loadWorkers(), began = performance.now(), late = limit => performance.now() - began > limit;
  // Arrange the diagram in several ways at once, one for each worker.
  const arrangeAll = plans => Promise.all(plans.map(async ({ way, heights }, k) => {
    const diagram = tryOut(doc, () => { setHeights(doc, heights); return describe(doc); });
    const layout = await findLayout(workers[k], { ...diagram, layoutOptions: { ...OPTIONS, ...random(1), ...way } });
    const arrangement = { layout, way, heights };
    return { ...arrangement, ...tryOut(doc, () => apply(doc, arrangement, 0, 0)) };
  }));
  const found = [], ways = waysFor(doc.blocks.length);
  for (let k = 0; k < ways.length && (k === 0 || !late(WAYS_MS)); k += WORKERS) {
    found.push(...await arrangeAll(ways.slice(k, k + WORKERS).map(way => ({ way, heights: new Map() }))));
  }
  found.sort((a, b) => a.cost - b.cost);
  const different = found.filter(({ cost }, k) => k === 0 || cost !== found[k - 1].cost).slice(0, STARTS);
  let best = different[0];
  for (let current of different) {
    for (let improved = true; improved;) {
      improved = false;
      const others = otherHeights(doc, current);
      for (let k = 0; k < others.length && !late(ALL_MS); k += WORKERS) {
        const { way, heights } = current;
        const next = await arrangeAll(others.slice(k, k + WORKERS).map(([name, extra]) => ({ way, heights: new Map(heights).set(name, extra) })));
        for (const one of next) if (one.cost < current.cost) { current = one; improved = true; }
      }
    }
    if (current.cost < best.cost) best = current;
  }
  return best;
}

// ---- Using an arrangement ----

// Put the blocks and wires where the library found places for them, with the corner of the diagram at `left`, `top`.
// Returns how good the result is.
function apply(doc, { layout: { children, edges }, heights }, left, top) {
  setHeights(doc, heights);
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
  return judge(doc, heights);
}
const forgetPaths = doc => { for (const { to } of doc.connections) setBends(to, null); };

// Whether a block would lie on another one or its name, or too close to it.
function isTight(doc, block) {
  const around = b => { const { x, y, w, h } = boxOf(b), { left, right, top, bottom } = roomFor(b); return { x: x - left, y: y - top, right: x + w + right, bottom: y + h + bottom }; };
  const a = around(block);
  return doc.blocks.map(b => b === block ? null : around(b))
    .some(b => b && a.x < b.right + GRID && b.x < a.right + GRID && a.y < b.bottom + GRID && b.y < a.bottom + GRID);
}

// Move single blocks up or down where that makes a wire straight and nothing else worse. The library keeps
// more space between blocks than that needs, and leaves small steps in wires. Returns how good the result is.
const FARTHEST = 60, STRAIGHTEN_MS = 500;
function straighten(doc, heights) {
  const began = performance.now();
  let now = judge(doc, heights);
  for (let improved = true; improved;) {
    improved = false;
    for (const { from, to } of doc.connections) for (const [path, other, output] of [[from, to, true], [to, from, false]]) {
      const [name, port] = split(path), [otherName, otherPort] = split(other), block = findBlock(name);
      if (!block || !findBlock(otherName) || name === otherName) continue;
      const a = portPosition(block, port, output), b = portPosition(findBlock(otherName), otherPort, !output), at = place(name), { y } = at;
      const step = b.y - a.y;
      if (step === 0 || a.dy !== 0 || b.dy !== 0 || Math.abs(step) > FARTHEST || step % GRID !== 0) continue;
      if (performance.now() - began > STRAIGHTEN_MS) return now;
      at.y = y + step;
      const next = isTight(doc, block) ? now : judge(doc, heights);
      if (next.cost < now.cost) { now = next; improved = true; } else at.y = y;
    }
  }
  return now;
}

// Give the blocks and wires of the diagram shown new places, and blocks with several ports new heights, as one change
// that can be undone. Returns how many crossings there were and are, and how many blocks have another size,
// or null if the diagram was changed in the meantime.
export async function arrangeDiagram() {
  const before = snapshot(), shown = app.path.join("/"), best = await findArrangement(app.doc);
  if (snapshot() !== before || app.path.join("/") !== shown) return null;
  const sizes = () => app.doc.blocks.map(block => boxOf(block).h), old = sizes(), { heights } = best;
  const counts = { before: countCrossings(wiresOf(app.doc)) };
  edit(doc => {
    const left = Math.min(...doc.blocks.map(b => place(b.name).x)), top = Math.min(...doc.blocks.map(b => place(b.name).y));
    const use = withPaths => {
      apply(doc, best, left, top);
      if (!withPaths) forgetPaths(doc);
      return straighten(doc, heights);
    };
    // Wires that find their own way adapt better when a block is moved later, so
    // keep the paths of the library only if they cross less.
    const kept = tryOut(doc, () => use(true));
    counts.after = use(false).crossings;
    if (counts.after <= kept.crossings) return;
    counts.after = use(true).crossings;
    for (const { to, points } of wiresOf(doc)) if (points.length === 2) setBends(to, null);       // straight anyway
  });
  return { ...counts, resized: sizes().filter((h, k) => h !== old[k]).length };
}
