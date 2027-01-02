// The settings of one block, in a dialog opened by double-clicking it.
import { byId, control, html } from "./dom.js";
import { changeSettings, findBlock, isUsed, origin, shortName, typeOf, usableTags } from "./model.js";
import { canBeLong, formatValue, parseValue, placeholder } from "./values.js";

const dialog = byId("dialog");

export function openDialog(block) {
  const type = typeOf(block), name = block.name;
  if (!type) return;
  const message = html("p", { class: "complaint", role: "alert" });
  const rows = type.settings.map(setting => {
    const text = formatValue(block[setting.name] ?? setting.default, setting.kind);
    const complaint = html("small", { class: "complaint", role: "alert" });
    const input = control(text, setting.options, { id: "dialog-" + setting.name, spellcheck: "false", autocomplete: "off",
      placeholder: placeholder(setting) }, canBeLong(setting));
    const node = html("div", { class: "field" }, html("label", { for: input.id }, setting.label + ":"), input, html("small", {}, setting.help), complaint);
    return { setting, input, complaint, node, applied: text };
  });
  const showUsed = () => {
    for (const row of rows) row.node.hidden = !isUsed(row.setting, type.settings, other => rows.find(r => r.setting === other).input.value);
  };
  for (const row of rows) row.input.addEventListener("change", showUsed);
  showUsed();

  // A From block suggests the tags there are.
  const tags = type.name === "From" && html("datalist", { id: "dialog-tags" }, usableTags().map(tag => html("option", { value: tag })));
  if (tags) rows.find(row => row.setting.name === "tag").input.setAttribute("list", "dialog-tags");

  // Returns whether everything is in order.
  async function apply() {
    const values = {};
    let first = null;
    for (const row of rows) {
      row.complaint.textContent = "";
      row.input.classList.remove("wrong");
      if (row.node.hidden || row.input.value === row.applied) continue;
      try {
        values[row.setting.name] = parseValue(row.input.value, row.setting.kind);
      } catch (error) {
        row.complaint.textContent = error.message;
        row.input.classList.add("wrong");
        first ??= row.input;
      }
    }
    if (first) { first.focus(); return false; }
    if (Object.keys(values).length === 0 || !findBlock(name)) return true;
    const problems = await changeSettings(name, values);
    for (const row of rows) if (!row.node.hidden) row.applied = row.input.value;
    message.textContent = problems.length ? "⚠ " + problems.join(" ") : "";
    return problems.length === 0;
  }

  const button = (label, action, attributes = {}) => html("button", { type: "button", onclick: action, ...attributes }, label);
  const form = html("form", {},
    html("header", {}, `Block parameters: ${name}`, button("×", () => dialog.close(), { class: "close", "aria-label": "Close" })),
    html("fieldset", {}, html("legend", {}, shortName(type.name)), type.summary + "." + origin(type)),
    html("fieldset", {}, html("legend", {}, "Parameters"), tags,
      rows.length === 0 ? "This block has no parameters." : rows.map(row => row.node), message),
    html("footer", {}, html("button", { class: "primary" }, "OK"), button("Cancel", () => dialog.close()), button("Apply", apply)));
  form.addEventListener("submit", async event => {
    event.preventDefault();
    if (await apply()) dialog.close();
  });
  dialog.replaceChildren(form);
  dialog.showModal();
  rows[0]?.input.focus();
  rows[0]?.input.select?.();
}
