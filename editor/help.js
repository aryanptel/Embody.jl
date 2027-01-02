// The window that lists what the mouse and the keys do.
import { byId, html } from "./dom.js";

const dialog = byId("dialog");
const GROUPS = {
  "Blocks": [["/", "Search the block library"], ["Double-click an empty place", "Add a block there, or arrange the diagram"], ["Double-click a block", "Its settings, scope or contents. A manual switch changes to its other input"],
    ["Drag a corner", "Change the size of the selected block"], ["Shift+click", "Select several"], ["F", "Flip"], ["Ctrl+G", "Group into a subsystem"], ["Esc", "Leave a subsystem"]],
  "Signals": [["Drag from port to port", "Connect"], ["Drag a wire", "Move that part of it"], ["Drop a block on a wire", "Put it into the wire"], ["Double-click a wire", "Name the signal"], ["Right-click a wire", "Name, linear analysis point"]],
  "View": [["Wheel", "Zoom"], ["Right-drag", "Move the view"], ["Space", "Fit the model in the window"]],
  "Edit, files and runs": [["Delete", "Delete"], ["Ctrl+C, X, V, D", "Copy, cut, paste, duplicate"], ["Ctrl+Z, Y", "Undo, redo"], ["Ctrl+A", "Select all"],
    ["Ctrl+O, S", "Open, save"], ["Ctrl+Shift+S", "Save as"], ["Ctrl+Enter", "Run"], ["?", "Show this list"]],
};

export function openShortcuts() {
  const close = () => dialog.close();
  dialog.replaceChildren(html("div", { class: "help" },
    html("header", {}, "Mouse and keyboard", html("button", { class: "close", "aria-label": "Close", onclick: close }, "×")),
    html("div", { class: "columns" }, Object.entries(GROUPS).map(([title, rows]) => html("section", {}, html("h2", {}, title),
      html("table", { class: "shortcuts" }, html("tbody", {}, rows.map(([keys, what]) => html("tr", {}, html("td", {}, html("kbd", {}, keys)), html("td", {}, what))))))))));
  dialog.showModal();
}
