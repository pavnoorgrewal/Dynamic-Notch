/* Shared media-only reader. Each instance lives in the browser's isolated content-script world. */
(() => {
  const hosts = new Set(["www.youtube.com", "youtube.com", "music.youtube.com"]);
  let session;
  let previous;
  const loadGeneration = new WeakMap();

  document.addEventListener("loadedmetadata", ({ target }) => {
    if (target.matches?.("video, audio")) {
      loadGeneration.set(target, (loadGeneration.get(target) ?? 0) + 1);
    }
  }, true);

  function videoID() {
    if (location.protocol !== "https:" || !hosts.has(location.hostname) || location.port) return null;
    const url = new URL(location.href);
    let video = url.pathname === "/watch" ? url.searchParams.get("v") :
      url.pathname.match(/^\/(shorts|live|embed)\/([^/]+)/)?.[2];
    if (location.hostname === "music.youtube.com") {
      const link = document.querySelector("ytmusic-player-bar a.title[href], ytmusic-player-bar .title a[href]");
      if (link) {
        const track = new URL(link.href, location.origin);
        if (track.origin === location.origin && track.pathname === "/watch") video = track.searchParams.get("v") ?? video;
      }
    }
    return /^[A-Za-z0-9_-]{11}$/.test(video || "") ? video : null;
  }

  function text(value) {
    return typeof value === "string" ? value.trim().slice(0, 240) : "";
  }

  function playerTitle() {
    const selector = location.hostname === "music.youtube.com" ? "ytmusic-player-bar .title" :
      "ytd-watch-metadata h1, ytd-reel-video-renderer[is-active] h2";
    return text(document.querySelector(selector)?.textContent);
  }

  function metadataIdentity(value) {
    return JSON.stringify([text(value?.title), text(value?.artist), text(value?.album)]);
  }

  function current() {
    const video = videoID();
    if (!video || document.querySelector(".html5-video-player.ad-showing")) return null;
    const elements = [...document.querySelectorAll("video, audio")].filter(item =>
      !item.ended && item.readyState >= 1 &&
      (!item.paused || item.currentTime > 0 || (session?.video === video && session.element === item))
    );
    const element = elements.find(item => !item.paused) ?? elements[0];
    if (!element) return null;
    const resource = element.currentSrc;
    const load = loadGeneration.get(element) ?? 0;
    const heading = playerTitle();
    if (!session || session.video !== video || session.element !== element ||
        (session.resource && resource && session.resource !== resource)) {
      if (session && session.video !== video && session.element === element &&
          session.resource === resource && session.load === load) return null;
      if (session?.video !== video) previous = session;
      session = { video, element, resource, load, id: crypto.randomUUID(), lastTitle: "", metadata: null };
    }
    if (heading && previous?.video !== video && heading === previous?.lastTitle) {
      const raw = navigator.mediaSession?.metadata;
      if (text(raw?.title) !== heading || metadataIdentity(raw) === previous.metadata) return null;
    }
    session.load = load;
    return session;
  }

  function transportButton(action) {
    const music = location.hostname === "music.youtube.com";
    const button = document.querySelector(music
      ? `ytmusic-player-bar .${action}-button`
      : `.html5-video-player .ytp-${action}-button`);
    return button && !button.disabled && !button.hidden && button.getAttribute("aria-disabled") !== "true" &&
      button.getClientRects().length > 0 ? button : null;
  }

  function artwork(metadata) {
    // Reuse small inline image data only. Do not request browser or native network access for covers.
    return (metadata?.artwork ?? []).map(item => item.src).find(src =>
      typeof src === "string" && src.length <= 8192 &&
      /^data:image\/(?:png|jpeg|webp);base64,[A-Za-z0-9+/]+={0,2}$/.test(src)
    ) ?? null;
  }

  function read() {
    const active = current();
    if (!active) return null;
    const { video, element, id } = active;
    const raw = navigator.mediaSession?.metadata;
    const heading = playerTitle();
    const fallback = text(document.title.replace(/\s*[-–]\s*YouTube(?: Music)?$/i, ""));
    const confirmed = heading || (/^YouTube(?: Music)?$/i.test(fallback) ? "" : fallback);
    // Metadata can lag a single-page navigation, even after the visible title has updated.
    const identity = metadataIdentity(raw);
    const metadata = raw?.title && text(raw.title) === confirmed && identity !== previous?.metadata ? raw : null;
    const title = confirmed || (!previous && text(raw?.title));
    if (!title || title === previous?.lastTitle && !heading) return null;
    active.lastTitle = title;
    active.metadata = identity;
    const artist = text(metadata?.artist) || (!previous ? text(document.querySelector(
      "#owner ytd-channel-name a, ytd-watch-metadata #channel-name a, ytmusic-player-bar .byline a"
    )?.textContent) : "");
    const duration = Number.isFinite(element.duration) && element.duration > 0 ? element.duration : null;
    return {
      id, title, artist, album: text(metadata?.album), artwork: artwork(metadata),
      playing: !element.paused, position: element.currentTime, duration, rate: element.playbackRate,
      seek: duration !== null && element.seekable.length > 0,
      previous: Boolean(transportButton("previous") ?? transportButton("prev")),
      next: Boolean(transportButton("next"))
    };
  }

  async function command(value) {
    const active = current();
    if (!active || active.id !== value?.id?.toLowerCase() || read()?.id !== active.id) return false;
    const { element } = active;
    switch (value.action) {
    case "focus": return true;
    case "playpause":
      try {
        if (element.paused) await element.play();
        else element.pause();
        return current()?.id === active.id;
      } catch { return false; }
    case "seek":
      if (!Number.isFinite(value.position)) return false;
      for (let index = 0; index < element.seekable.length; index++) {
        if (value.position >= element.seekable.start(index) && value.position <= element.seekable.end(index)) {
          element.currentTime = value.position;
          return true;
        }
      }
      return false;
    case "previous":
    case "next": {
      const button = value.action === "previous" ? transportButton("previous") ?? transportButton("prev") :
        transportButton("next");
      if (!button) return false;
      button.click();
      return true;
    }
    default: return false;
    }
  }

  globalThis.DynamicNotchMedia = Object.freeze({ read, command });
})();
