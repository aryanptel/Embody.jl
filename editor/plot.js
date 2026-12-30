// Drawing charts, for signals and for linear models.
import { svg } from "./dom.js";

export const MOST_LINES = 8;      // as many as there are colours that can be told apart

// Whole powers of ten, given as exponents, or every few of them if there are many.
function decades(low, high, most) {
  const first = Math.ceil(low - 1e-9), last = Math.floor(high + 1e-9), every = Math.max(1, Math.ceil((last - first + 1) / most));
  return Array.from({ length: Math.max(0, Math.floor((last - first) / every) + 1) }, (_, k) => first + k * every);
}

function ticks(low, high, count, steps = []) {
  const rough = (high - low) / count, power = 10 ** Math.floor(Math.log10(rough));
  const step = steps.find(s => s >= rough) ?? [1, 2, 5, 10].map(m => m * power).find(s => s >= rough);
  const first = Math.ceil(low / step - 1e-9), last = Math.floor(high / step + 1e-9);
  return Array.from({ length: last - first + 1 }, (_, k) => (first + k) * step);
}

// For a logarithmic axis, as exponents: whole powers of ten, with 2 and 5 between them if there are few, or even steps
// within a small part of one.
function logTicks(low, high, most) {
  if (high - low < 0.7) return ticks(10 ** low, 10 ** high, Math.max(2, most * 0.75)).filter(v => v > 0).map(Math.log10);
  if (high - low > 2.5) return decades(low, high, most);
  return decades(Math.floor(low), high, Infinity).flatMap(t => [t, t + Math.log10(2), t + Math.log10(5)]).filter(t => t >= low - 1e-9 && t <= high + 1e-9);
}

export const show = v => v == null ? "–" : Number(v.toPrecision(5)).toString();

// The screen of a chart with its grid and numbers, for values between `low` and `high`. `across` is the range
// along the bottom. Returns how to turn values into places and back, or nothing if there is no room.
export function drawFrame(chart, across, low, high, { xLabel, yLabel, log = false, steps } = {}) {
  const w = chart.clientWidth, h = chart.clientHeight;
  if (w < 80 || h < 60) return null;
  const m = { left: yLabel ? 66 : 52, right: 14, top: 8, bottom: xLabel ? 34 : 20 };
  const [t0, t1] = across, wide = w - m.left - m.right, tall = h - m.top - m.bottom;
  const x = t => m.left + (t - t0) / (t1 - t0) * wide, y = v => h - m.bottom - (v - low) / (high - low) * tall;
  chart.append(svg("rect", { class: "screen", x: m.left, y: m.top, width: wide, height: tall }));
  for (const v of ticks(low, high, Math.max(2, h / 40), steps)) {
    chart.append(svg("line", { class: "rule", x1: m.left, x2: w - m.right, y1: y(v), y2: y(v) }),
      svg("text", { x: m.left - 7, y: y(v) + 4, "text-anchor": "end" }, show(v)));
  }
  for (const t of log ? logTicks(t0, t1, w / 60) : ticks(t0, t1, Math.max(2, w / 80))) {
    chart.append(svg("line", { class: "rule", x1: x(t), x2: x(t), y1: m.top, y2: h - m.bottom }),
      svg("text", { x: x(t), y: h - m.bottom + 15, "text-anchor": "middle" }, show(log ? 10 ** t : t)));
  }
  if (xLabel) chart.append(svg("text", { x: (m.left + w - m.right) / 2, y: h - 4, "text-anchor": "middle" }, xLabel));
  if (yLabel) chart.append(svg("text", { transform: `translate(13 ${(m.top + h - m.bottom) / 2}) rotate(-90)`, "text-anchor": "middle" }, yLabel));
  return { x, y, left: m.left, right: w - m.right, top: m.top, bottom: h - m.bottom,
    timeAt: px => t0 + (px - m.left) / wide * (t1 - t0), valueAt: py => low + (h - m.bottom - py) / tall * (high - low) };
}

// Limits a little beyond the lowest and highest value.
export function withMargin(low, high) {
  if (low > high) return [0, 1];
  const middle = (low + high) / 2, size = Math.abs(middle);
  if (high - low <= size * 1e-9) return size ? [middle - size / 10, middle + size / 10] : [-1, 1];       // constant
  const half = Math.max((high - low) / 2 * 1.08, 1e-12);
  return [middle - half, middle + half];
}

export const lineStyle = k => `stroke: var(--s${k + 1})`;
export const lineDashes = k => k < 4 ? null : "7 3";

// Draw lines with `values` at the numbers `across`. `readOut(k)` is told which point the pointer is at, or
// nothing when it leaves. Returns a function that puts the crosshair at a point.
export function drawChart(chart, across, lines, readOut, { xLabel = "Time (s)", yLabel, log = false, stairs = false, steps } = {}) {
  const time = log ? across.map(Math.log10) : across;
  let low = Infinity, high = -Infinity;
  for (const line of lines) for (const v of line.values) if (v !== null) { low = Math.min(low, v); high = Math.max(high, v); }
  const frame = drawFrame(chart, [time[0], time.at(-1)], ...withMargin(low, high), { xLabel, yLabel, log, steps });
  if (!frame) return () => {};
  const { x, y } = frame;

  lines.forEach((line, k) => {
    let d = "", down = false;
    line.values.forEach((v, i) => {
      if (v !== null) d += `${down ? stairs ? `H${x(time[i]).toFixed(1)}L` : "L" : "M"}${x(time[i]).toFixed(1)} ${y(v).toFixed(1)}`;
      down = v !== null;
    });
    chart.append(svg("path", { class: "curve", d, "stroke-dasharray": lineDashes(k), style: lineStyle(k) }));
  });

  readOut();
  if (lines.length === 0) return () => {};
  const crosshair = svg("line", { class: "crosshair", y1: frame.top, y2: frame.bottom, visibility: "hidden" });
  chart.append(crosshair);
  const point = k => {
    crosshair.setAttribute("visibility", k === undefined ? "hidden" : "visible");
    if (k === undefined) return;
    crosshair.setAttribute("x1", x(time[k]));
    crosshair.setAttribute("x2", x(time[k]));
  };
  chart.addEventListener("pointermove", event => {
    const t = frame.timeAt(event.clientX - chart.getBoundingClientRect().left);
    let a = 0, b = time.length - 1;
    while (b - a > 1) { const c = (a + b) >> 1; if (time[c] <= t) a = c; else b = c; }
    const k = t - time[a] < time[b] - t ? a : b;
    point(k);
    readOut(k);
  });
  chart.addEventListener("pointerleave", () => { point(); readOut(); });
  return point;
}
