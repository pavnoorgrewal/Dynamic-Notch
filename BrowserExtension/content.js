(() => {
  const api = globalThis.browser ?? globalThis.chrome;
  if (api.extension?.inIncognitoContext) return;
  let last = "";
  let timestamp = 0;
  let heartbeat;

  function report(force = false) {
    const media = globalThis.DynamicNotchMedia.read();
    if (media && heartbeat === undefined) {
      heartbeat = setInterval(() => report(), 1400);
    } else if (!media && heartbeat !== undefined) {
      clearInterval(heartbeat);
      heartbeat = undefined;
    }
    const state = media ? [media.id, media.title, media.artist, media.album, media.artwork, media.playing,
      media.duration, media.rate, media.seek, media.previous, media.next].join("|") : "";
    if (!force && state === last && (!media || Date.now() - timestamp < 1300)) return;
    last = state;
    timestamp = Date.now();
    api.runtime.sendMessage({ type: "report", media }).catch(() => {});
  }

  for (const event of ["play", "pause", "ended", "loadedmetadata", "durationchange", "ratechange", "seeked", "emptied"]) {
    document.addEventListener(event, () => report(true), true);
  }
  document.addEventListener("timeupdate", () => report(), true);
  document.addEventListener("visibilitychange", () => report(true));
  document.addEventListener("yt-navigate-finish", () => report(true));
  window.addEventListener("pageshow", () => report(true));
  window.addEventListener("pagehide", () => {
    clearInterval(heartbeat);
    heartbeat = undefined;
    last = "";
    api.runtime.sendMessage({ type: "report", media: null }).catch(() => {});
  });

  api.runtime.onMessage.addListener((message, sender, respond) => {
    if (sender.id !== api.runtime.id) return;
    if (message?.type === "sample") {
      respond(globalThis.DynamicNotchMedia.read());
    } else if (message?.type === "command") {
      globalThis.DynamicNotchMedia.command(message.command).then(applied => {
        respond(applied);
        report(true);
      }).catch(() => respond(false));
      return true;
    }
  });
  report(true);
})();
