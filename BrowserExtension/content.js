(() => {
  const api = globalThis.browser ?? globalThis.chrome;
  let last = "";
  let timestamp = 0;
  let heartbeat;

  function report(force = false) {
    const media = globalThis.DynamicNotchMedia.read();
    if (media && heartbeat === undefined) {
      heartbeat = setInterval(() => report(), 1800);
    } else if (!media && heartbeat !== undefined) {
      clearInterval(heartbeat);
      heartbeat = undefined;
    }
    const state = media ? [media.id, media.title, media.artist, media.artwork, media.playing].join("|") : "";
    if (!force && state === last && (!media || Date.now() - timestamp < 1400)) return;
    last = state;
    timestamp = Date.now();
    api.runtime.sendMessage({ type: "report", media }).catch(() => {});
  }

  for (const event of ["play", "pause", "ended", "loadedmetadata", "durationchange", "ratechange", "seeked", "emptied"]) {
    document.addEventListener(event, () => report(true), true);
  }
  document.addEventListener("timeupdate", () => report(), true);
  document.addEventListener("yt-navigate-finish", () => report(true));
  window.addEventListener("pageshow", () => report(true));
  window.addEventListener("pagehide", () => {
    clearInterval(heartbeat);
    heartbeat = undefined;
    last = "";
    api.runtime.sendMessage({ type: "report", media: null }).catch(() => {});
  });
  api.runtime.onMessage.addListener((message, sender, respond) => {
    if (message?.type === "command") {
      const applied = globalThis.DynamicNotchMedia.command(message.command);
      respond(applied);
      report(true);
    }
  });
  report(true);
})();
