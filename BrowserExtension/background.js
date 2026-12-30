const api = globalThis.browser ?? globalThis.chrome;
const manifest = api.runtime.getManifest();
const safari = manifest.background?.page === "safari-background.html";
const nativeHost = "local.cove.notch.media";
const instance = crypto.randomUUID();
const sessions = new Map();
let sequence = 0;
let bridge;
let selected;
let timer;
let inFlight = false;
let pending = false;
let lastConnection = 0;
let receipt;

function originFor(url) {
  try {
    const parsed = new URL(url);
    if (parsed.protocol !== "https:" || parsed.port ||
        !["www.youtube.com", "youtube.com", "music.youtube.com"].includes(parsed.hostname)) return null;
    return parsed.origin + "/*";
  } catch { return null; }
}

async function isAuthorized(origin) {
  if (!origin) return false;
  try { return await api.permissions.contains({ origins: [origin] }); }
  catch { return false; }
}

function winner() {
  const now = Date.now();
  for (const [tab, session] of sessions) {
    if (now - session.updated > 4500) sessions.delete(tab);
  }
  const candidates = [...sessions].sort(([leftTab, left], [rightTab, right]) =>
    Number(right.media.playing) - Number(left.media.playing) || right.activity - left.activity ||
    Number(rightTab === selected) - Number(leftTab === selected)
  );
  const first = candidates[0];
  if (!first) { selected = undefined; return null; }
  if (!sessions.has(selected) || first[1].media.playing) selected = first[0];
  return sessions.get(selected);
}

function native(report) {
  if (safari) {
    return api.runtime.sendNativeMessage(nativeHost, JSON.stringify(report)).then(reply =>
      typeof reply === "string" ? JSON.parse(reply) : reply
    );
  }
  if (!bridge) {
    if (!report.media || Date.now() - lastConnection < 2500) return Promise.resolve();
    lastConnection = Date.now();
    const port = api.runtime.connectNative(nativeHost);
    bridge = port;
    port.onDisconnect.addListener(() => {
      void api.runtime.lastError;
      if (bridge === port) bridge = undefined;
    });
  }
  const port = bridge;
  return new Promise((resolve, reject) => {
    function finish(error, reply) {
      clearTimeout(deadline);
      port.onDisconnect.removeListener(disconnected);
      port.onMessage.removeListener(received);
      if (error) reject(error);
      else resolve(reply);
    }
    function disconnected() { finish(new Error("Host unavailable")); }
    function received(reply) { finish(null, reply); }
    const deadline = setTimeout(() => {
      finish(new Error("No native reply"));
      if (bridge === port) bridge = undefined;
      port.disconnect();
    }, 2000);
    port.onDisconnect.addListener(disconnected);
    port.onMessage.addListener(received);
    try { port.postMessage(report); }
    catch (error) { finish(error); }
  });
}

async function dispatch(command, tab, origin) {
  if (!command || typeof command.id !== "string") return;
  let applied = false;
  try {
    const id = command.id.toLowerCase();
    if (sessions.get(tab)?.media.id === id && await isAuthorized(origin)) {
      applied = await api.tabs.sendMessage(tab, { type: "command", command }, { frameId: 0 }) === true;
      if (applied && command.action === "focus") {
        if (sessions.get(tab)?.media.id !== id) throw new Error("The tab changed");
        const active = await api.tabs.update(tab, { active: true });
        await api.windows.update(active.windowId, { focused: true });
      }
    }
  } catch { applied = false; }
  if (command.request) {
    receipt = { request: command.request, id: command.id, applied };
    pending = true;
  }
}

async function update() {
  if (inFlight) { pending = true; return; }
  inFlight = true;
  try {
    let active;
    let tab;
    // Authorization can change while the worker awaits a browser API. Re-read the
    // winner after deleting a tab or receiving a newer sample.
    for (let attempt = 0; attempt < 16; attempt++) {
      const candidate = winner();
      tab = selected;
      if (!candidate) break;
      if (!await isAuthorized(candidate.origin)) {
        if (sessions.get(tab) === candidate) sessions.delete(tab);
        continue;
      }
      if (sessions.get(tab) !== candidate) continue;
      if (Date.now() - candidate.updated > 1900) {
        // Paused tabs can be throttled. Verify with their content script before renewing a native sample.
        let media;
        try { media = await api.tabs.sendMessage(tab, { type: "sample" }, { frameId: 0 }); }
        catch { /* The content script may have lost access or the tab may be closed. */ }
        if (sessions.get(tab) !== candidate) continue;
        if (!media) {
          sessions.delete(tab);
          continue;
        }
        const changed = candidate.media.id !== media.id || candidate.media.playing !== media.playing;
        sessions.set(tab, { media, updated: Date.now(), origin: candidate.origin,
          activity: changed ? Date.now() : candidate.activity });
        continue;
      }
      active = candidate;
      break;
    }
    const previousReceipt = receipt;
    try {
      const reply = await native({ instance, sequence: ++sequence, sentAt: Date.now(), media: active?.media ?? null, receipt });
      if (receipt === previousReceipt) receipt = undefined;
      await dispatch(reply?.command, tab, active?.origin);
    } catch { /* Reconnect on the next live report or heartbeat. */ }
    if (sessions.size === 0) {
      if (bridge) { bridge.disconnect(); bridge = undefined; }
      clearInterval(timer);
      timer = undefined;
    } else if (timer === undefined) {
      timer = setInterval(update, 1000);
    }
  } finally {
    inFlight = false;
    if (pending) { pending = false; void update(); }
  }
}

api.runtime.onMessage.addListener((message, sender) => {
  const tab = sender.tab?.id;
  const origin = originFor(sender.url);
  if (sender.id !== api.runtime.id || message?.type !== "report" || !Number.isInteger(tab) || sender.frameId !== 0 ||
      sender.tab.incognito !== false || !origin) return;
  const media = message.media;
  if (!media) sessions.delete(tab);
  else {
    const past = sessions.get(tab);
    const now = Date.now();
    const changed = past?.media.id !== media.id || past.media.playing !== media.playing;
    sessions.set(tab, { media, origin, updated: now, activity: changed ? now : past.activity });
  }
  void update();
});

api.permissions.onRemoved?.addListener(() => { void update(); });
function remove(tab) { if (sessions.delete(tab)) void update(); }
api.tabs.onRemoved.addListener(remove);
api.tabs.onUpdated.addListener((tab, info) => {
  if (info.status === "loading" || (info.url && !originFor(info.url))) remove(tab);
});
