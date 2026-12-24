const api = globalThis.browser ?? globalThis.chrome;
const instance = crypto.randomUUID();
const sessions = new Map();
let bridge;
let lastConnection = 0;
let selected;
let timer;

function eligible(url) {
  try {
    const parsed = new URL(url);
    return parsed.protocol === "https:" && ["www.youtube.com", "youtube.com", "music.youtube.com"].includes(parsed.hostname);
  } catch { return false; }
}

function winner() {
  const now = Date.now();
  for (const [tab, session] of sessions) {
    if (now - session.updated > (session.media.playing ? 10000 : 20000)) sessions.delete(tab);
  }
  const candidates = [...sessions].sort(([leftTab, left], [rightTab, right]) =>
    Number(right.media.playing) - Number(left.media.playing) || right.activity - left.activity ||
    Number(rightTab === selected) - Number(leftTab === selected)
  );
  const first = candidates[0];
  if (!first) { selected = undefined; return null; }
  const current = sessions.get(selected);
  if (!current || first[1].media.playing) selected = first[0];
  return sessions.get(selected)?.media ?? null;
}

function update() {
  const media = winner();
  if (media && !bridge && Date.now() - lastConnection > 2500) {
    lastConnection = Date.now();
    try {
      const port = api.runtime.connectNative("local.cove.notch.media");
      bridge = port;
      port.onDisconnect.addListener(() => {
        void api.runtime.lastError;
        if (bridge === port) bridge = undefined;
      });
      port.onMessage.addListener(reply => {
        if (sessions.size === 0 && bridge === port) {
          bridge.disconnect();
          bridge = undefined;
          return;
        }
        const command = reply?.command;
        if (command && sessions.get(selected)?.media.id === command.id.toLowerCase()) {
          const tab = selected;
          api.tabs.sendMessage(tab, { type: "command", command }, { frameId: 0 }).then(async applied => {
            if (command.action !== "focus" || !applied || sessions.get(tab)?.media.id !== command.id.toLowerCase()) return;
            const active = await api.tabs.update(tab, { active: true });
            await api.windows.update(active.windowId, { focused: true });
          }).catch(() => {});
        }
      });
    } catch { /* The native host is installed only when authorized. */ }
  }
  if (bridge) {
    try { bridge.postMessage({ instance, media }); }
    catch { bridge = undefined; }
  }
  if (!media && timer !== undefined) {
    clearInterval(timer);
    timer = undefined;
  } else if (media && timer === undefined) {
    timer = setInterval(update, 1500);
  }
}

api.runtime.onMessage.addListener((message, sender) => {
  const tab = sender.tab?.id;
  if (message?.type !== "report" || tab === undefined || sender.frameId !== 0 ||
      sender.tab.incognito || !eligible(sender.url)) return;
  const media = message.media;
  if (!media) sessions.delete(tab);
  else {
    const past = sessions.get(tab);
    const now = Date.now();
    const changed = past?.media.id !== media.id || past.media.playing !== media.playing;
    sessions.set(tab, { media, updated: now, activity: changed ? now : past.activity });
  }
  update();
});

function remove(tab) { if (sessions.delete(tab)) update(); }
api.tabs.onRemoved.addListener(remove);
api.tabs.onUpdated.addListener((tab, info) => {
  if (info.status === "loading" || (info.url && !eligible(info.url))) remove(tab);
});
