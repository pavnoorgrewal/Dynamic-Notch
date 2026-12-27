/* Shared media-only reader for the extension and Safari. */
(() => {
  const key = Symbol.for("local.cove.notch.media.v1");

  function videoID() {
    if (location.protocol !== "https:" ||
        !["www.youtube.com", "youtube.com", "music.youtube.com"].includes(location.hostname)) return null;
    const url = new URL(location.href);
    let video = url.pathname === "/watch" ? url.searchParams.get("v") :
      url.pathname.match(/^\/(shorts|live|embed)\/([^/]+)/)?.[2];
    if (!video && location.hostname === "music.youtube.com") {
      const link = document.querySelector("ytmusic-player-bar a.title[href], ytmusic-player-bar .title a[href]");
      if (link) {
        const track = new URL(link.href, location.origin);
        if (track.origin === location.origin && track.pathname === "/watch") video = track.searchParams.get("v");
      }
    }
    return /^[A-Za-z0-9_-]{11}$/.test(video || "") ? video : null;
  }

  function sessionID() {
    if (typeof crypto.randomUUID === "function") return crypto.randomUUID();
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    const hex = Array.from(bytes, byte => byte.toString(16).padStart(2, "0")).join("");
    return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join("-");
  }

  function current() {
    const video = videoID();
    if (!video || document.querySelector(".html5-video-player.ad-showing")) return null;
    const previous = globalThis[key];
    const elements = [...document.querySelectorAll("video, audio")].filter(
      item => !item.ended && item.readyState >= 1 &&
        (!item.paused || item.currentTime > 0 || (previous?.video === video && previous.element === item))
    );
    const element = elements.find(item => !item.paused) ?? elements[0];
    if (!element) return null;
    if (globalThis[key]?.video !== video || globalThis[key]?.element !== element) {
      globalThis[key] = { video, element, id: sessionID() };
    }
    return globalThis[key];
  }

  function text(value) {
    return typeof value === "string" ? value.trim().slice(0, 240) : "";
  }

  function thumbnail(video, artwork) {
    const candidates = [document.querySelector('meta[property="og:image"]')?.content,
      ...(artwork ?? []).map(item => item.src).reverse()];
    for (const candidate of candidates) {
      try {
        const url = new URL(candidate);
        if (url.protocol === "https:" && !url.port && !url.username && !url.password &&
            ["i.ytimg.com", "img.youtube.com"].includes(url.hostname) && url.pathname.split("/").includes(video)) {
          return url.origin + url.pathname;
        }
      } catch { /* Artwork is optional. */ }
    }
    return null;
  }

  function read() {
    const session = current();
    if (!session) return null;
    const { video, element, id } = session;
    const metadata = navigator.mediaSession?.metadata;
    const pageTitle = location.hostname === "music.youtube.com"
      ? document.querySelector("ytmusic-player-bar .title")?.textContent
      : document.querySelector("ytd-watch-metadata h1, ytd-reel-video-renderer[is-active] h2")?.textContent;
    const title = text(pageTitle) || text(metadata?.title) || text(document.title.replace(/\s*[-–]\s*YouTube(?: Music)?$/i, ""));
    if (!title || /^YouTube(?: Music)?$/i.test(title)) return null;
    const artist = text(metadata?.artist) || text(document.querySelector(
      "#owner ytd-channel-name a, ytd-watch-metadata #channel-name a, ytmusic-player-bar .byline a"
    )?.textContent);
    const duration = Number.isFinite(element.duration) && element.duration > 0 ? element.duration : null;
    return {
      id, title, artist, album: text(metadata?.album), artwork: thumbnail(video, metadata?.artwork),
      playing: !element.paused, position: element.currentTime, duration, rate: element.playbackRate,
      seek: duration !== null && element.seekable.length > 0
    };
  }

  function command(value) {
    const session = current();
    if (!session || session.id !== value?.id?.toLowerCase()) return false;
    if (value.action === "focus") return true;
    const { element } = session;
    if (value.action === "playpause") {
      if (element.paused) element.play().catch(() => {});
      else element.pause();
      return true;
    }
    if (value.action === "seek" && Number.isFinite(value.position)) {
      for (let index = 0; index < element.seekable.length; index++) {
        if (value.position >= element.seekable.start(index) && value.position <= element.seekable.end(index)) {
          element.currentTime = value.position;
          return true;
        }
      }
    }
    return false;
  }

  function inspect() {
    try {
      if (!videoID()) return { status: "unsupportedPage" };
      const media = read();
      return media ? { status: "ready", media } : { status: "idle" };
    } catch {
      return { status: "pageError" };
    }
  }

  globalThis.DynamicNotchMedia = Object.freeze({ read, command, inspect });
})();
