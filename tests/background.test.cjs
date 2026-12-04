// Regression tests for browser frame lifetime and native host reconnection.
// Run with: node --test tests/background.test.cjs
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname, "../extension/background.js"), "utf8");

function event() {
  const callbacks = [];
  return {
    addListener(cb) { callbacks.push(cb); },
    emit(...args) { for (const cb of [...callbacks]) cb(...args); },
  };
}

function harness() {
  const hosts = [];
  const timers = [];
  const tabActions = [];
  function port() {
    return {
      onMessage: event(),
      onDisconnect: event(),
      messages: [],
      postMessage(msg) { this.messages.push(msg); },
    };
  }
  const browser = {
    runtime: {
      onConnect: event(),
      connectNative(name) {
        assert.equal(name, "zen_mpris_tabs");
        const p = port();
        hosts.push(p);
        return p;
      },
    },
    tabs: {
      onUpdated: event(),
      onRemoved: event(),
      update(id, options) { tabActions.push({ id, options }); },
      remove(id) { tabActions.push({ id, remove: true }); },
    },
    windows: {
      update(id, options) { tabActions.push({ windowId: id, options }); },
    },
  };
  vm.runInNewContext(script, {
    browser,
    URL,
    Date,
    Map,
    console: { warn() {} },
    setTimeout(cb) { timers.push(cb); },
  }, { filename: "background.js" });
  function frame(tabId = 17, frameId = 0) {
    const p = port();
    p.name = "medios";
    p.sender = { tab: {
      id: tabId,
      title: "Browser Tab",
      url: "https://example.org/watch",
      favIconUrl: "",
      windowId: 4,
    }, frameId };
    browser.runtime.onConnect.emit(p);
    return p;
  }
  return { browser, hosts, timers, tabActions, frame };
}

const playing = { media: true, playing: true, title: "First", position: 3 };
const paused = { media: true, playing: false, title: "Paused", position: 4 };

test("navigation invalidates an old frame without replacing new state", () => {
  const h = harness();
  const oldFrame = h.frame();
  oldFrame.onMessage.emit(playing);
  assert.equal(h.hosts[0].messages.at(-1).playing, true);
  const nextFrame = h.frame();
  nextFrame.onMessage.emit(paused);
  const before = h.hosts[0].messages.length;
  oldFrame.onMessage.emit(playing);
  oldFrame.onDisconnect.emit();
  assert.equal(h.hosts[0].messages.length, before);
  assert.equal(h.hosts[0].messages.at(-1).title, "Paused");
  nextFrame.onDisconnect.emit();
  assert.equal(h.hosts[0].messages.at(-1).type, "remove");
});

test("tab removal ignores buffered events from its former frame", () => {
  const h = harness();
  const f = h.frame();
  f.onMessage.emit(playing);
  h.browser.tabs.onRemoved.emit(17);
  assert.equal(h.hosts[0].messages.at(-1).type, "remove");
  const count = h.hosts[0].messages.length;
  f.onMessage.emit(playing);
  f.onDisconnect.emit();
  assert.equal(h.hosts[0].messages.length, count);
});

test("native host restart replays only current player state", () => {
  const h = harness();
  const f = h.frame();
  f.onMessage.emit(playing);
  const oldHost = h.hosts[0];
  oldHost.onDisconnect.emit();
  assert.equal(h.timers.length, 1);
  f.onMessage.emit(paused); // Host disconnected: the latest state is retained.
  h.timers.shift()();
  assert.equal(h.hosts.length, 2);
  assert.equal(h.hosts[1].messages.at(-1).playing, false);
  assert.equal(h.hosts[1].messages.at(-1).title, "Paused");
  oldHost.onMessage.emit({ id: 17, cmd: "close" });
  oldHost.onDisconnect.emit();
  assert.equal(h.tabActions.length, 0);
  assert.equal(h.timers.length, 0);
});

test("newly connected native host removes closed tabs", () => {
  const h = harness();
  const f = h.frame();
  f.onMessage.emit(playing);
  h.hosts[0].onDisconnect.emit();
  h.browser.tabs.onRemoved.emit(17);
  h.timers.shift()();
  assert.equal(h.hosts.length, 2);
  assert.equal(h.hosts[1].messages.length, 0);
});
