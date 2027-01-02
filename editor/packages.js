// The Package explorer: the packages of blocks in the Julia project, and which of them the library shows.
import { call } from "./api.js";
import { byId, html, toast } from "./dom.js";
import { app, check, shortName } from "./model.js";
import { thumbnail } from "./shapes.js";

const dialog = byId("dialog");
const GUIDE = "https://github.com/aryanptel/Embody.jl/blob/main/docs/guide/blockPackages.md";
const wait = seconds => new Promise(done => setTimeout(done, 1000 * seconds));

// ---- Which packages the library shows ----

// A cookie, because each editor has an address of its own, and other stores of the browser belong to one address.
const COOKIE = "hidden_packages";
const hidden = new Set(document.cookie.split("; ").find(entry => entry.startsWith(COOKIE + "="))?.slice(COOKIE.length + 1).split("/").filter(Boolean).map(decodeURIComponent));

function showPackage(name, shown) {
  if (shown) hidden.delete(name); else hidden.add(name);
  document.cookie = `${COOKIE}=${[...hidden].map(encodeURIComponent).join("/")}; max-age=31536000; SameSite=Strict`;
  app.onLibrary();
}

// Whether the library offers a type of block. A model can use the others all the same.
export const isOffered = type => !hidden.has(type.package);

// ---- The window ----

let answer = null;          // what Julia said last about the packages
let list = null;            // where the window shows them
let shown = "";             // what it shows, so that nothing moves without a reason
const isOpen = () => list !== null && list.isConnected && dialog.open;
const blocksOf = name => [...app.library.values()].filter(type => type.package === name);
const count = (number, word) => `${number} ${word}${number === 1 ? "" : "s"}`;

function drawPackage({ name, version, source, state, reason, can_load }) {
  const loading = answer.loading === name, blocks = blocksOf(name);
  const label = loading ? "Loading…" : { loaded: "Loaded", failed: "Failed", "not loaded": "Not loaded" }[state];
  const button = (loading || can_load) && html("button", { id: "load-" + name, class: "primary", disabled: answer.loading !== null, onclick: () => load(name),
    title: "Load this package in Julia. This runs its code." }, state === "failed" ? "Try again" : "Load");
  const choice = state === "loaded" && blocks.length > 0 && html("label", { class: "setting", title: "Hiding the blocks changes no model, and a model that uses them still runs" },
    html("input", { id: "show-" + name, class: "switch", type: "checkbox", checked: !hidden.has(name), onchange: event => showPackage(name, event.target.checked) }), "Show in library");
  return html("section", { class: "package", "data-package": name },
    html("div", { class: "package-head" }, html("h2", {}, name), version && html("span", { class: "version" }, version),
      html("span", { class: "package-state", "data-state": loading ? "loading" : state }, label), html("span", { class: "push" }), choice, button),
    source && html("p", { class: "source" }, `From ${source}`),
    loading && html("p", {}, "The first time can take a minute or more, because Julia compiles the package. You can close this window and go on."),
    !loading && state === "failed" && html("p", { class: "complaint" }, `It could not be loaded: ${reason}${/[.!?]$/.test(reason) ? "" : "."}`,
      !can_load && " Restart Julia before you try again."),
    !loading && state === "loaded" && (blocks.length === 0 ? html("p", {}, "This package has no blocks for the library.")
      : html("ul", {}, blocks.map(type => html("li", {}, thumbnail(type), html("span", {}, html("strong", {}, shortName(type.name)), html("small", {}, type.summary)))))));
}

function drawPackages() {
  drawButton();
  if (!isOpen() || !answer) return;
  const present = JSON.stringify([answer, [...app.library.keys()], [...hidden]]);
  if (present === shown) return;
  shown = present;
  const focused = document.activeElement?.id;
  list.replaceChildren(...answer.packages.map(drawPackage),
    answer.packages.length === 0 ? html("div", { class: "nothing" }, html("strong", {}, "This project has no packages of blocks"),
      "Add one at the Julia prompt, then come back to this window. A package is listed here if it uses Embody.") : "",
    answer.project && html("p", { class: "project" }, `Julia project: ${answer.project}`));
  const target = focused && byId(focused);
  if (focused) (target && !target.disabled ? target : dialog.querySelector(".close")).focus();
}

// The button in the library also tells that a package is loading, because the window may be closed.
function drawButton() {
  const loading = answer?.loading ?? null, button = byId("packages");
  button.setAttribute("aria-busy", loading !== null);
  button.querySelector("span").textContent = loading ? "Loading…" : "Packages";
  button.title = loading ? `${loading} is loading. Press to see all packages` : "Packages with more blocks";
}

async function refresh() {
  await check();            // a package may have been loaded at the prompt
  answer = await call("packages");
  drawPackages();
  if (answer.loading) watch(answer.loading);
}

async function load(name) {
  try {
    answer = await call("load_package", { name });
    if (hidden.has(name)) showPackage(name, true);      // whoever loads a package wants to see its blocks
  } catch (error) {
    toast(error.message, 8);
    return refresh();
  }
  drawPackages();
  watch(name);
}

// Ask until the package is ready, also while the window is closed.
let watching = false;
async function watch(name) {
  if (watching) return;
  watching = true;
  try {
    do {
      await wait(0.5);
      const next = await call("packages");
      if (!next.loading) await check();       // the new blocks come first, and the model is tried with them
      answer = next;
      drawPackages();
    } while (answer.loading);
    if (!isOpen()) toast(answer.packages.find(entry => entry.name === name)?.state === "loaded"
      ? `${name} is loaded, with ${count(blocksOf(name).length, "block")}.` : `${name} could not be loaded. The Package explorer says why.`, 6);
  } catch (error) {
    answer = null;
    drawButton();
    toast(error.message, 8);
  } finally {
    watching = false;
  }
}

export async function openPackages() {
  const close = () => dialog.close();
  list = html("div", { class: "package-list" }, html("p", {}, "Looking for packages…"));
  shown = "";
  dialog.replaceChildren(html("div", { class: "packages" },
    html("header", {}, "Package explorer", html("button", { class: "close", "aria-label": "Close", onclick: close }, "×")),
    html("p", { class: "about" }, "Packages can add blocks to the library. These are the ones in your Julia project. Loading a package runs its code, so load only what you trust. ",
      html("a", { href: GUIDE, target: "_blank", rel: "noopener" }, "How to make a package of blocks")),
    list));
  dialog.showModal();
  await refresh();
}

// Back from the Julia prompt, where packages are installed.
window.addEventListener("focus", () => { if (isOpen() && !watching) refresh().catch(error => toast(error.message, 8)); });
