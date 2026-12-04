// Observe page media elements and MediaSession action handlers.
(() => {
  if (window.__rediwmMedia) return;
  window.__rediwmMedia = true;

  const STATE_EVENT = "rediwm-media-state";
  const COMMAND_EVENT = "rediwm-media-command";

  // Firefox may use the isolated world; access page prototypes through wrappedJSObject and exportFunction.
  const page = window.wrappedJSObject;
  const WORLD = page ? "isolated" : "main";
  function hook(proto, name, wrapper) {
    const orig = proto[name];
    const f = function () { return wrapper.call(this, orig, arguments); };
    if (page) exportFunction(f, proto, { defineAs: name });
    else proto[name] = f;
  }
  const forPage = (obj) => (page ? cloneInto(obj, window) : obj);
  const global = page || window;

  const handlers = {};
  if ("mediaSession" in navigator) {
    hook(global.MediaSession.prototype, "setActionHandler", function (orig, args) {
      handlers[args[0]] = args[1] || null;
      schedule();
      return orig.apply(this, args);
    });
  }

  const mediaElements = new Set();
  // Ignore muted autoplay; retain media that has previously been audible.
  const previouslyAudible = new WeakSet();
  let current = null;

  function register(el) {
    if (!(el instanceof HTMLMediaElement)) return;
    if (!mediaElements.has(el)) {
      mediaElements.add(el);
      // Media events do not escape shadow roots; listen directly on the element.
      for (const ev of EVENTS) el.addEventListener(ev, onMediaEvent, true);
    }
  }

  const EVENTS = ["play", "playing", "pause", "ended", "emptied", "durationchange",
                   "loadedmetadata", "seeked", "ratechange", "timeupdate", "volumechange"];

  hook(global.HTMLMediaElement.prototype, "play", function (orig, args) {
    register(this);
    return orig.apply(this, args);
  });
  for (const ev of EVENTS) document.addEventListener(ev, (e) => register(e.target), true);

  let lastTimeUpdate = 0;
  function onMediaEvent(e) {
    const el = e.target;
    // A play() request can succeed before playback actually starts.
    // Only mark media as previously audible after playback/time advances.
    if ((e.type === "playing" || e.type === "timeupdate" || e.type === "volumechange")
        && !el.paused && !el.muted && el.volume > 0 && el.readyState > 0) {
      previouslyAudible.add(el);
    }
    if (!previouslyAudible.has(el)) return;
    if (e.type === "play" || e.type === "playing") current = el;
    if (e.type === "timeupdate") {
      // The host extrapolates position; resynchronize periodically.
      const now = Date.now();
      if (now - lastTimeUpdate < 5000) return;
      lastTimeUpdate = now;
    }
    schedule(e.type === "seeked" && el === selectMedia());
  }

  function audible(el) {
    return previouslyAudible.has(el) && el.isConnected && !el.paused && !el.ended && el.readyState > 0;
  }

  function selectMedia() {
    for (const el of mediaElements) if (!el.isConnected) mediaElements.delete(el);
    if (current && audible(current)) return current;
    for (const el of mediaElements) if (audible(el)) return (current = el);
    if (current && previouslyAudible.has(current) && current.isConnected && current.currentSrc) return current;
    return null;
  }

  function metadata() {
    const md = navigator.mediaSession && navigator.mediaSession.metadata;
    if (!md) return {};
    let art = "";
    let best = -1;
    for (const a of md.artwork || []) {
      const size = parseInt(String(a.sizes || "0").split(/[x ]/)[0], 10) || 0;
      if (size > best) { best = size; art = a.src; }
    }
    return { title: md.title || "", artist: md.artist || "", album: md.album || "", art };
  }

  let pending = null;
  let seekPending = false;
  function schedule(seek) {
    if (seek) seekPending = true;
    if (pending) return;
    pending = setTimeout(send, 150);
  }

  function send() {
    pending = null;
    const el = selectMedia();
    const md = metadata();
    const dur = el && isFinite(el.duration) ? el.duration : 0;
    const state = el ? {
      media: true,
      playing: !el.paused && !el.ended,
      position: el.currentTime || 0,
      duration: dur,
      rate: el.playbackRate || 1,
      title: md.title || "",
      artist: md.artist || "",
      album: md.album || "",
      art: md.art || "",
      canNext: !!handlers.nexttrack,
      canPrev: !!handlers.previoustrack,
      canSeek: dur > 0 || !!handlers.seekto,
      seeked: seekPending,
      world: WORLD,
    } : { media: false };
    seekPending = false;
    window.dispatchEvent(new CustomEvent(STATE_EVENT, { detail: JSON.stringify(state) }));
  }

  function invoke(action, details) {
    const h = handlers[action];
    if (!h) return false;
    try { h(forPage(Object.assign({ action: action }, details || {}))); } catch (_) {}
    return true;
  }

  window.addEventListener(COMMAND_EVENT, (e) => {
    let c;
    try { c = JSON.parse(e.detail); } catch (_) { return; }
    const el = selectMedia() || current;
    switch (c.cmd) {
      case "play":
        if (!invoke("play") && el) el.play().catch(() => {});
        break;
      case "pause":
        if (!invoke("pause") && el) el.pause();
        break;
      case "playpause":
        if (el && !el.paused) { if (!invoke("pause")) el.pause(); }
        else if (!invoke("play") && el) el.play().catch(() => {});
        break;
      case "stop":
        if (!invoke("stop") && el) el.pause();
        break;
      case "next":
        invoke("nexttrack");
        break;
      case "prev":
        invoke("previoustrack");
        break;
      case "seek":     // Absolute position in seconds.
        if (!el) break;
        if (!invoke("seekto", { seekTime: c.to, fastSeek: false })) {
          el.currentTime = Math.max(0, Math.min(c.to, el.duration || c.to));
        }
        schedule(true);
        break;
      case "refresh":
        schedule();
        break;
    }
  });

  // Detect metadata changes without media events (for example, playlists).
  let previousMetadata = "";
  setInterval(() => {
    if (!mediaElements.size) return;
    const md = JSON.stringify(metadata());
    if (md !== previousMetadata) { previousMetadata = md; schedule(); }
  }, 2000);
})();
