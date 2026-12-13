/* Shared pure policy. Native MakerDock independently validates every field again. */
(function (root) {
  "use strict";
  const exactHosts = new Set(["makerworld.com", "www.makerworld.com", "public-cdn.bblmw.com", "makerworld.bblmw.com", "or-cloud-makerworld-prod.s3.dualstack.us-west-2.amazonaws.com"]);
  function remoteURL(raw) {
    if (typeof raw !== "string" || raw.length > 20000 || /%(?![0-9a-f]{2})/i.test(raw)) return null;
    try {
      const u = new URL(raw);
      if (u.protocol !== "https:" || u.username || u.password || u.hash || (u.port && u.port !== "443") || u.hostname.endsWith(".")) return null;
      if (!exactHosts.has(u.hostname)) return null;
      return u.href;
    } catch { return null; }
  }
  function safeName(raw) {
    if (typeof raw !== "string") return null;
    const name = raw.trim();
    return name.length && new TextEncoder().encode(name).length <= 240 && !/[\x00-\x1f\x7f/\\:]/.test(name) && /^.+\.3mf$/i.test(name) ? name : null;
  }
  function parseDownload(raw, suggestedName) {
    if (typeof raw !== "string" || raw.length > 30000) return null;
    try {
      let url, name = suggestedName;
      if (/^bambustudioopen:\/\//i.test(raw)) {
        const payload = raw.slice(raw.indexOf("://") + 3);
        const outerName = payload.indexOf("&name=");
        let decoded;
        if (outerName >= 0) { decoded = decodeURIComponent(payload.slice(0, outerName)); name = decodeURIComponent(payload.slice(outerName + 6)); }
        else {
          decoded = decodeURIComponent(payload);
          const trailer = decoded.indexOf("&name=");
          if (trailer >= 0) { name = decoded.slice(trailer + 6); decoded = decoded.slice(0, trailer); }
        }
        url = remoteURL(decoded);
      } else if (/^bambustudio:\/\//i.test(raw)) {
        const u = new URL(raw);
        if (u.hostname !== "open" || u.searchParams.getAll("file").length !== 1) return null;
        let decoded = u.searchParams.get("file");
        const trailer = decoded.indexOf("&name=");
        if (trailer >= 0) { name = decoded.slice(trailer + 6); decoded = decoded.slice(0, trailer); }
        name = u.searchParams.get("name") || name;
        url = remoteURL(decoded);
      } else {
        url = remoteURL(raw);
        if (!url) return null;
        const path = new URL(url).pathname;
        if (!name && /\.3mf$/i.test(path)) name = decodeURIComponent(path.split("/").pop());
        // Plain web links must genuinely identify a 3MF, never an API/search/image URL.
        if (!safeName(name)) return null;
      }
      if (!url) return null;
      name = name || decodeURIComponent(new URL(url).pathname.split("/").pop());
      if (!safeName(name)) return null;
      return { url, name, action: /^bambustudio(?:open)?:/i.test(raw) ? 'open' : 'import' };
    } catch { return null; }
  }
  function pageContext(raw, explicitProfileID) {
    try {
      const u = new URL(raw);
      if (u.protocol !== "https:" || !["makerworld.com", "www.makerworld.com"].includes(u.hostname) || u.username || u.password || u.port) return null;
      if (!/^\/(?:[a-z]{2}(?:-[A-Za-z]{2})?\/)?models\/[1-9][0-9]*(?:-[^/]+)?\/?$/.test(u.pathname)) return null;
      const fromHash = /^#profileId-([1-9][0-9]*)$/.exec(u.hash)?.[1];
      const fromQuery = u.searchParams.get("printProfileId") || u.searchParams.get("profileId");
      const profileID = explicitProfileID || fromHash || fromQuery;
      if (profileID && !/^[1-9][0-9]*$/.test(profileID)) return null;
      u.hostname = "makerworld.com"; u.search = ""; u.hash = "";
      return { pageURL: u.href, profileURL: profileID ? u.href + "#profileId-" + profileID : null, profileID: profileID || null, visibleProfileID: fromHash || fromQuery || null };
    } catch { return null; }
  }
  function handoff(download, source) {
    const checked = parseDownload(download.url, download.name);
    const context = pageContext(source?.pageURL);
    if (!checked || !context) return null;
    const u = new URL("makerdock://chrome");
    u.searchParams.set("action", download.action === 'open' ? 'open' : 'import');
    u.searchParams.set("url", checked.url); u.searchParams.set("name", checked.name); u.searchParams.set("source", context.pageURL);
    if (source.profileURL) {
      const profile = pageContext(source.profileURL);
      if (!profile?.profileURL || profile.pageURL !== context.pageURL) return null;
      u.searchParams.set("profile", profile.profileURL);
    }
    return u.href.length <= 65000 ? u.href : null;
  }
  const api = Object.freeze({ remoteURL, safeName, parseDownload, pageContext, handoff });
  root.MakerDockLinkPolicy = api;
  if (typeof module !== "undefined") module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
