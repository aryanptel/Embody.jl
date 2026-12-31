// Opens a Simulink® model: asks for the variables that have no value, and shows what was not converted.
import { call } from "./api.js";
import { byId, html } from "./dom.js";
import { chooseFile } from "./files.js";
import { app } from "./model.js";

const dialog = byId("dialog");

// Files in the older `.mdl` format cannot be read, but Julia then says what to do.
export const isSimulink = name => /\.(slx|mdl)$/i.test(name);

const digits = bytes => Array.from(bytes, byte => byte.toString(16).padStart(2, "0")).join("");

// The content of a file from the browser's own window, in a form that Julia can read.
export const contentOf = async file => ({ content: digits(new Uint8Array(await file.arrayBuffer())) });

// `source` has the content of the file or its path. Calls `show` with the answer of Julia once the model is
// complete. Nothing happens if the user cancels.
export async function importSimulink(name, source, show) {
  const convert = variables => call("import", { name, ...source, variables });
  const answer = await convert({});
  if (answer.absent) askForValues(name, answer.absent, convert, show);
  else show(answer);
}

function askForValues(name, absent, convert, show) {
  const inputs = new Map();           // variable => its text box
  const remarks = new Map();          // variable => what is said about it below
  let fromFile = { values: {}, unclear: {} };        // what the last parameter file gave
  const rows = html("div");
  const add = list => {
    for (const { name, block } of list.filter(variable => !inputs.has(variable.name))) {
      const input = html("input", { id: "value-" + name, spellcheck: "false", autocomplete: "off" });
      const remark = html("small", { class: "remark" });
      inputs.set(name, input);
      remarks.set(name, remark);
      rows.append(html("div", { class: "field" }, html("label", { for: input.id }, name), input, html("small", {}, `Used by ${block}`), remark));
      fillIn(name);
    }
  };
  const fillIn = name => {
    if (name in fromFile.values) inputs.get(name).value = fromFile.values[name];
    remarks.get(name).textContent = name in fromFile.unclear ? `No value from the file: ${fromFile.unclear[name]}` : "";
  };
  // A value from the file read before is not one that the user typed, so it does not count when a file is read.
  const isTyped = name => inputs.get(name).value !== (fromFile.values[name] ?? "");
  const summary = html("p", { class: "summary", role: "status" });
  // `source` has the text of the script or its path. Throws if it cannot be read.
  const readFile = async (scriptName, source) => {
    complaint.textContent = summary.textContent = "";
    const typed = Object.fromEntries([...inputs].filter(([name]) => isTyped(name)).map(([name, input]) => [name, input.value]));
    const found = await call("read_parameters", { ...source, variables: typed });
    for (const [name, input] of inputs) if (!isTyped(name)) input.value = "";
    fromFile = found;
    [...inputs.keys()].forEach(fillIn);
    const count = [...inputs.keys()].filter(name => name in found.values).length, lines = found.unused;
    summary.textContent = `${count} of ${inputs.size} values are from ${scriptName}.`
      + (lines.length ? ` Not used, because only simple calculations are read: line${lines.length > 1 ? "s" : ""} ${lines.join(", ")}.` : "");
    ([...inputs.values()].find(input => !input.value.trim()) ?? start).focus();
  };
  const picker = html("input", { type: "file", id: "parameter-file", accept: ".m", hidden: true, onchange: async event => {
    const [chosen] = event.target.files;
    event.target.value = "";
    try {
      if (chosen) await readFile(chosen.name, { text: await chosen.text() });
    } catch (error) {
      complaint.textContent = error.message;
    }
  } });
  const complaint = html("p", { class: "complaint", role: "alert" });
  const start = html("button", { class: "primary" }, "Import");
  add(absent);
  const attempt = async () => {
    complaint.textContent = "";
    start.disabled = true;
    try {
      const answer = await convert(Object.fromEntries([...inputs].map(([name, input]) => [name, input.value])));
      if (!form.isConnected || !dialog.open) return;         // cancelled in the meantime
      if (!answer.absent) { dialog.close(); show(answer); return; }
      add(answer.absent);
      complaint.textContent = `Still without a value: ${answer.absent.map(variable => variable.name).join(", ")}`;
      inputs.get(answer.absent[0].name).focus();
    } catch (error) {
      complaint.textContent = error.message;
    } finally {
      start.disabled = false;
    }
  };
  const close = () => dialog.close();
  const form = html("form", { class: "import", onsubmit: event => { event.preventDefault(); attempt(); } },
    html("header", {}, `Import ${name}`, html("button", { type: "button", class: "close", "aria-label": "Close", onclick: close }, "×")),
    html("fieldset", {},
      html("p", {}, "This model uses variables of the MATLAB workspace. Give each a value, such as 0.5, 2*pi or [1 2 3]."
        + (app.sharesWorkspace ? " Or define them at the Julia prompt, leave the boxes empty and press Import." : "")),
      html("p", { class: "from-file" }, html("button", { type: "button", onclick: () => chooseFile({ title: "Read a MATLAB file", purpose: "script", open: ({ name, path }) => readFile(name, { path }), browse: () => picker.click() }) }, "Read a MATLAB file…"),
        " A script that sets the variables. It is read, not run.", picker),
      summary, rows, complaint),
    html("footer", {}, start, html("button", { type: "button", onclick: close }, "Cancel")));
  dialog.replaceChildren(form);
  dialog.showModal();
  inputs.values().next().value.focus();
}

// ---- The report, below the diagram ----

const panel = byId("import-report");
export const hideReport = () => { panel.hidden = true; };

export function showReport(file, { converted, notes }, goToBlock) {
  const group = (title, list) => list.length > 0 && [html("h2", {}, `${title} (${list.length})`),
    html("ul", {}, list.map(note => html("li", {}, note.name ? html("button", { class: "link", onclick: () => goToBlock(note.name) }, note.block) : note.type, ": " + note.message)))];
  panel.replaceChildren(html("header", {}, html("strong", {}, `Import of ${file}: ${converted} ${converted === 1 ? "block" : "blocks"} converted${notes.length ? "" : ", nothing left out"}`),
    html("button", { class: "close", "aria-label": "Close the report", title: "Close the report", onclick: hideReport }, "×")),
  ...[group("Not converted, now an empty subsystem that you have to fill", notes.filter(note => note.missing)),
    group("Not quite the same as in Simulink", notes.filter(note => !note.missing))].filter(Boolean).flat());
  panel.hidden = false;
}
