// Isolated-world bridge between page.js and the extension background.
(() => {
  let port = null;

  function connect() {
    port = browser.runtime.connect({ name: "media" });
    port.onMessage.addListener((c) => {
      window.dispatchEvent(new CustomEvent("rediwm-media-command", { detail: JSON.stringify(c) }));
    });
    port.onDisconnect.addListener(() => { port = null; });
  }

  window.addEventListener("rediwm-media-state", (e) => {
    let state;
    try { state = JSON.parse(e.detail); } catch (_) { return; }
    // Frames without media never open a port.
    if (!state.media && !port) return;
    if (!port) connect();
    port.postMessage(state);
  });
})();
