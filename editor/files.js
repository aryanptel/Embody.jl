// A window to choose a file. Julia lists the folders, so it knows where the file is, and in which folder to begin.
import { call } from "./api.js";
import { byId, html, svg } from "./dom.js";

const dialog = byId("file-window");
const FOLDER = "M2.5 16V4.5h5l1.8 2h8.2V16z", FILE = "M5 2.5h6.5L15 6v11.5H5zM11.5 2.5V6H15";
const dateOf = seconds => new Date(seconds * 1000).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });

// `purpose` is "model" or "script". `open` gets { name, path } of the file, and the window stays open with a message if
// that fails. `browse` opens the browser's own window instead.
export async function chooseFile({ title, purpose, open, browse }) {
  let chosen = null, latest = 0;
  const path = html("input", { "aria-label": "Folder", spellcheck: "false", autocomplete: "off" });
  const up = html("button", { type: "button", title: "The folder around this one", onclick: () => go(up.dataset.path) }, "Up");
  const places = html("div", { class: "places" }), entries = html("div", { class: "entries", "aria-label": "Files", role: "group" });
  const complaint = html("div", { class: "complaint", role: "alert" });
  const start = html("button", { class: "primary", disabled: true }, "Open");
  const close = () => dialog.close();

  function choose(file, row) {
    chosen = file;
    for (const other of entries.querySelectorAll("[aria-pressed]")) other.setAttribute("aria-pressed", other === row);
    start.disabled = !file;
  }
  const entry = ({ name, changed }, shape, attributes) => html("button", { type: "button", class: "entry", ...attributes },
    svg("svg", { viewBox: "0 0 20 20", "aria-hidden": "true" }, svg("path", { d: shape })), html("span", {}, name), changed && html("small", {}, dateOf(changed)));

  // Show a folder, or the one that Julia suggests.
  async function go(folder) {
    const number = ++latest;
    try {
      const answer = await call("list_folder", { purpose, path: folder });
      if (number !== latest) return;                 // the user has gone on in the meantime
      complaint.textContent = "";
      path.value = answer.folder;
      up.disabled = answer.parent === null;
      up.dataset.path = answer.parent ?? "";
      places.replaceChildren(...answer.places.map(place => html("button", { type: "button", class: "link", title: place.path, onclick: () => go(place.path) }, place.name)));
      choose(null);
      const folders = answer.folders.map(inner => entry(inner, FOLDER, { onclick: () => go(inner.path), onfocus: () => choose(null) }));
      const files = answer.files.map(file => {
        const row = entry(file, FILE, { "aria-pressed": "false", onclick: () => choose(file, row), onfocus: () => choose(file, row), ondblclick: () => finish(file),
          onkeydown: event => { if (event.key === "Enter") { event.preventDefault(); finish(file); } } });
        return row;
      });
      entries.replaceChildren(...folders, ...files);
      if (!answer.files.length) entries.append(html("p", {}, `No ${purpose === "script" ? "MATLAB files (.m)" : "models (.toml or .slx)"} in this folder.`));
      if (answer.left_out) entries.append(html("p", {}, `${answer.left_out} more are not shown. Type the path of a file above.`));
      const chosenRow = files[answer.files.findIndex(file => file.path === answer.chosen?.path)];
      if (answer.chosen) choose(answer.chosen, chosenRow);
      entries.scrollTop = 0;
      (chosenRow ?? files[0] ?? folders[0] ?? path).focus();
    } catch (error) {
      if (number === latest) complaint.textContent = error.message;
    }
  }

  let busy = false;
  async function finish(file) {
    if (busy || !file) return;
    busy = start.disabled = true;
    complaint.textContent = "";
    try {
      await open(file);
      close();
    } catch (error) {
      complaint.textContent = error.message;
      start.disabled = false;
    } finally {
      busy = false;
    }
  }

  entries.addEventListener("keydown", event => {
    const rows = [...entries.querySelectorAll(".entry")], k = rows.indexOf(document.activeElement);
    const step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
    if (step) { event.preventDefault(); rows[Math.min(rows.length - 1, Math.max(0, k + step))]?.focus(); }
    if (event.key === "Backspace" && !up.disabled) { event.preventDefault(); go(up.dataset.path); }
  });
  // Enter in the box goes to that folder. The Open button takes the chosen file.
  path.addEventListener("keydown", event => { if (event.key === "Enter") { event.preventDefault(); go(path.value); } });
  dialog.replaceChildren(html("form", { onsubmit: event => { event.preventDefault(); finish(chosen); } },
    html("header", {}, title, html("button", { type: "button", class: "close", "aria-label": "Close", onclick: close }, "×")),
    html("div", { class: "where" }, path, up), places, complaint, entries,
    html("footer", {}, html("button", { type: "button", class: "link", title: "For a file on this computer if Julia runs on another one", onclick: () => { close(); browse(); } }, "Use the browser's file window"),
      start, html("button", { type: "button", onclick: close }, "Cancel"))));
  dialog.showModal();
  await go(null);
}
