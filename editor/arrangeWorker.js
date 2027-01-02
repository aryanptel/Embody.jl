// Runs the layout library ELK beside the page, so that the page stays usable. Started by arrange.js.
// Gets a diagram, and answers with { layout } or { problem }. After the start, it answers with {}.
importScripts("elk.bundled.js");
const library = new self.ELK();
self.onmessage = ({ data }) => library.layout(data)
  .then(layout => postMessage({ layout }), error => postMessage({ problem: String(error?.message ?? error) }));
postMessage({});
