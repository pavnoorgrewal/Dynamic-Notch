import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

const reader = await readFile(new URL("../../BrowserExtension/media.js", import.meta.url), "utf8");
const worker = await readFile(new URL("../../BrowserExtension/background.js", import.meta.url), "utf8");
const turn = () => new Promise(resolve => setImmediate(resolve));

function player() {
  const documentEvents = new Map();
  const locations = new URL("https://www.youtube.com/watch?v=fixture0001");
  const element = {
    currentTime: 12, currentSrc: "blob:player", duration: 180, playbackRate: 1, readyState: 4,
    ended: false, paused: false, matches: () => true,
    seekable: { length: 1, start: () => 0, end: () => 150 },
    pause() { this.paused = true; },
    play() { return Promise.reject(new Error("Simulated browser autoplay policy")); }
  };
  let title = "First media";
  let skipCount = 0;
  const metadata = { title, artist: "First artist", album: "First album",
    artwork: [{ src: "https://i.ytimg.com/vi/fixture0001/hqdefault.jpg" }] };
  const context = {
    URL, location: locations, crypto: { randomUUID }, navigator: { mediaSession: { metadata } },
    document: {
      title: "YouTube",
      addEventListener: (name, handler) => documentEvents.set(name, handler),
      querySelectorAll: () => [element],
      querySelector(selector) {
        if (selector.includes("ytd-watch-metadata h1")) return { textContent: title };
        if (selector.includes("ytp-next-button")) return {
          getAttribute: () => null, getClientRects: () => [1], click: () => { skipCount++; }
        };
        return null;
      }
    }
  };
  runInNewContext(reader, context);
  return {
    media: context.DynamicNotchMedia, element, metadata, locations,
    get skips() { return skipCount; },
    navigate(newTitle) {
      locations.search = "?v=fixture0002";
      title = newTitle;
    },
    load() { documentEvents.get("loadedmetadata")({ target: element }); }
  };
}

test("track metadata, capabilities, and artwork stay with the verified player", async () => {
  const fixture = player();
  const first = fixture.media.read();
  assert.equal(first.title, "First media");
  assert.equal(first.album, "First album");
  assert.equal(first.artwork, null);
  assert.equal(first.next, true);
  assert.equal(first.previous, false);
  assert.equal(await fixture.media.command({ id: first.id, action: "next" }), true);
  assert.equal(fixture.skips, 1);

  fixture.navigate("Second media");
  assert.equal(fixture.media.read(), null);
  assert.equal(await fixture.media.command({ id: first.id, action: "focus" }), false);
  fixture.load();
  const second = fixture.media.read();
  assert.notEqual(second.id, first.id);
  assert.equal(second.title, "Second media");
  assert.equal(second.album, "");
  assert.equal(second.artist, "");
  Object.assign(fixture.metadata, { title: "Second media", artist: "New artist", album: "New album",
    artwork: [{ src: "data:image/png;base64,AA==" }] });
  const updated = fixture.media.read();
  assert.equal(updated.id, second.id);
  assert.equal(updated.artist, "New artist");
  assert.equal(updated.album, "New album");
  assert.equal(updated.artwork, "data:image/png;base64,AA==");
  fixture.locations.hostname = "example.invalid";
  assert.equal(fixture.media.read(), null);
});

test("browser playback rejection and seek bounds produce truthful results", async () => {
  const { media, element } = player();
  const id = media.read().id;
  assert.equal(await media.command({ id, action: "seek", position: 151 }), false);
  assert.equal(await media.command({ id, action: "seek", position: 35 }), true);
  assert.equal(element.currentTime, 35);
  assert.equal(await media.command({ id, action: "playpause" }), true);
  assert.equal(element.paused, true);
  assert.equal(await media.command({ id, action: "playpause" }), false);
  assert.equal(element.paused, true);
});

function browserWorker(safari = true) {
  function event() {
    const listeners = new Set();
    return {
      addListener: callback => listeners.add(callback),
      removeListener: callback => listeners.delete(callback),
      callback(...args) {
        for (const listener of [...listeners]) listener(...args);
      }
    };
  }
  const reports = [];
  const nativeReplies = [];
  const operations = [];
  const runtime = {
    id: "fixture-extension",
    getManifest: () => ({ background: safari ? { page: "safari-background.html" } : { service_worker: "background.js" } }),
    onMessage: event(),
    async sendNativeMessage(_, report) {
      assert.equal(safari, true);
      reports.push(JSON.parse(report));
      return JSON.stringify(nativeReplies.shift() ?? {});
    },
    connectNative(name) {
      assert.equal(name, "local.cove.notch.media");
      assert.equal(safari, false);
      const port = {
        onMessage: event(), onDisconnect: event(),
        postMessage(report) {
          reports.push(JSON.parse(JSON.stringify(report)));
          queueMicrotask(() => port.onMessage.callback(nativeReplies.shift() ?? {}));
        },
        disconnect() { port.onDisconnect.callback(); }
      };
      return port;
    }
  };
  const allowed = new Set(["https://www.youtube.com/*", "https://music.youtube.com/*"]);
  const permissions = { contains: async ({ origins }) => origins.every(origin => allowed.has(origin)), onRemoved: event() };
  const tabs = {
    onRemoved: event(), onUpdated: event(),
    async sendMessage(tab, message) { operations.push([message.type, tab]); return tab !== 5; },
    async update(tab) { operations.push(["activate", tab]); return { windowId: tab * 2 }; }
  };
  const context = {
    browser: { runtime, tabs, permissions, windows: { async update(window) { operations.push(["window", window]); } } },
    URL, crypto: { randomUUID }, setTimeout, clearTimeout, setInterval: () => 1, clearInterval() {}
  };
  runInNewContext(worker, context);
  return {
    reports, nativeReplies, operations, allowed, permissions,
    report(tab, media, { incognito = false, url = "https://www.youtube.com/watch?v=fixture0001", id = runtime.id } = {}) {
      runtime.onMessage.callback({ type: "report", media }, { id, url, frameId: 0, tab: { id: tab, incognito } });
    }
  };
}

test("Safari worker scopes reports, acknowledges exact-tab commands, and clears revoked access", async () => {
  const mock = browserWorker();
  const id = randomUUID();
  const media = { id, playing: true };
  mock.report(1, media, { incognito: true });
  mock.report(2, media, { url: "https://example.invalid/" });
  mock.report(3, media, { id: "different-extension" });
  await turn();
  assert.equal(mock.reports.length, 0);

  const request = randomUUID();
  mock.nativeReplies.push({ command: { id, request, action: "focus" } });
  mock.report(4, media);
  await turn();
  assert.equal(mock.reports[0].media.id, id);
  assert.deepEqual(mock.operations, [["command", 4], ["activate", 4], ["window", 8]]);
  assert.deepEqual(mock.reports[1].receipt, { request, id, applied: true });
  assert.ok(mock.reports[1].sequence > mock.reports[0].sequence);

  mock.allowed.clear();
  mock.permissions.onRemoved.callback();
  await turn();
  assert.equal(mock.reports.at(-1).media, null);
});


test("Chromium native port reports denial and never activates a stale tab", async () => {
  const mock = browserWorker(false);
  const id = randomUUID();
  const denied = randomUUID();
  mock.nativeReplies.push({ command: { id, request: denied, action: "focus" } });
  mock.report(5, { id, playing: true });
  await turn();
  assert.deepEqual(mock.operations, [["command", 5]]);
  assert.deepEqual(mock.reports[1].receipt, { request: denied, id, applied: false });

  mock.nativeReplies.push({ command: { id, request: randomUUID(), action: "focus" } });
  mock.report(5, { id: randomUUID(), playing: true });
  await turn();
  assert.deepEqual(mock.operations, [["command", 5]]);
  assert.equal(mock.reports.at(-1).receipt.applied, false);
});
