// Aggregate frame state and publish one MPRIS player per tab.
const HOST = "rediwm_media";

// tabId -> { info: {title, url, favIconUrl, windowId}, frames: Map(frameId -> {port, state, t}) }
const tabs = new Map();
let nativePort = null;
let retryDelay = 2000;

function connectNative() {
  const port = browser.runtime.connectNative(HOST);
  nativePort = port;
  port.onMessage.addListener((msg) => {
    if (nativePort === port) onCommand(msg);
  });
  port.onDisconnect.addListener(() => {
    // Ignore disconnects from an obsolete native-host connection.
    if (nativePort !== port) return;
    console.warn("rediwm-browser-integration: host disconnected", port.error && port.error.message);
    nativePort = null;
    setTimeout(connectNative, retryDelay);
    retryDelay = Math.min(retryDelay * 2, 60000);
  });
  // A restarted host has no players; replay only the current live frames.
  for (const id of tabs.keys()) publish(id);
}

function send(msg) {
  if (!nativePort) return;
  try { nativePort.postMessage(msg); retryDelay = 2000; } catch (e) { console.warn(e); }
}

function activeFrame(p) {
  let best = null;
  for (const [frameId, f] of p.frames) {
    if (!f.state || !f.state.media) continue;
    if (!best
        || (f.state.playing && !best.f.state.playing)
        || (f.state.playing === best.f.state.playing && f.t > best.f.t)) {
      best = { frameId, f };
    }
  }
  return best;
}

function site(url) {
  try { return new URL(url).hostname.replace(/^www\./, ""); } catch (_) { return ""; }
}

function publish(tabId) {
  const p = tabs.get(tabId);
  const m = p && activeFrame(p);
  if (!m) {
    send({ type: "remove", id: tabId });
    return;
  }
  const e = m.f.state;
  const info = p.info;
  send({
    type: "update",
    id: tabId,
    site: site(info.url),
    url: info.url || "",
    title: e.title || info.title || "",
    artist: e.artist || "",
    album: e.album || "",
    art: e.art || info.favIconUrl || "",
    playing: e.playing,
    position: e.position,
    duration: e.duration,
    rate: e.rate,
    canNext: e.canNext,
    canPrev: e.canPrev,
    canSeek: e.canSeek,
    seeked: !!e.seeked,
    world: e.world,
  });
  e.seeked = false;
}

browser.runtime.onConnect.addListener((port) => {
  if (port.name !== "media" || !port.sender.tab) return;
  const tab = port.sender.tab;
  const tabId = tab.id;
  const frameId = port.sender.frameId || 0;
  let p = tabs.get(tabId);
  if (!p) {
    p = { info: {}, frames: new Map() };
    tabs.set(tabId, p);
  }
  p.info = { title: tab.title, url: tab.url, favIconUrl: tab.favIconUrl, windowId: tab.windowId };
  const f = { port, state: null, t: 0 };
  p.frames.set(frameId, f);

  port.onMessage.addListener((state) => {
    // A replaced frame can still deliver buffered messages during navigation.
    if (tabs.get(tabId) !== p || p.frames.get(frameId) !== f) return;
    f.state = state;
    f.t = Date.now();
    publish(tabId);
  });
  port.onDisconnect.addListener(() => {
    // Don't remove a newer frame (or tab) when an obsolete port disconnects.
    if (tabs.get(tabId) !== p || p.frames.get(frameId) !== f) return;
    p.frames.delete(frameId);
    if (!p.frames.size) tabs.delete(tabId);
    publish(tabId);
  });
});

browser.tabs.onUpdated.addListener((tabId, change, tab) => {
  const p = tabs.get(tabId);
  if (!p || !("title" in change || "favIconUrl" in change || "url" in change)) return;
  p.info = { title: tab.title, url: tab.url, favIconUrl: tab.favIconUrl, windowId: tab.windowId };
  publish(tabId);
});

browser.tabs.onRemoved.addListener((tabId) => {
  tabs.delete(tabId);
  send({ type: "remove", id: tabId });
});

function onCommand(msg) {
  const p = tabs.get(msg.id);
  if (!p) {
    send({ type: "remove", id: msg.id });
    return;
  }
  if (msg.cmd === "raise") {
    browser.tabs.update(msg.id, { active: true });
    if (p.info.windowId !== undefined) browser.windows.update(p.info.windowId, { focused: true });
    return;
  }
  if (msg.cmd === "close") {
    browser.tabs.remove(msg.id);
    return;
  }
  const m = activeFrame(p);
  if (m) m.f.port.postMessage({ cmd: msg.cmd, to: msg.to });
}

connectNative();
