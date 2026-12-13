(() => {
  "use strict";
  const policy = globalThis.MakerDockLinkPolicy;
  const click = HTMLAnchorElement.prototype.click;
  const open = window.open;
  let gesture = null;
  function route(href) {
    if (!/^bambustudio(?:open)?:\/\//i.test(href) || !gesture ||
        performance.now() - gesture.time > 12000 || location.href !== gesture.document) return false;
    const model = policy.parseDownload(href);
    if (!model || !gesture.source) return false;
    const address = policy.handoff(model, gesture.source);
    if (!address) return false;
    gesture = null;
    const a = document.createElement('a');
    a.href = address;
    Reflect.apply(click, a, []);
    return true;
  }
  document.addEventListener('click', event => {
    const anchor = event.composedPath().find(node => node instanceof HTMLAnchorElement);
    if (event.isTrusted) {
      let source = policy.pageContext(location.href);
      const dialog = event.target.closest?.('dialog,[role="dialog"]');
      if (!source && dialog) {
        const links = [...dialog.querySelectorAll('a[href]')].map(a => policy.pageContext(a.href)).filter(Boolean);
        if (new Set(links.map(l => l.pageURL)).size === 1) source = links[0];
      }
      gesture = { time: performance.now(), document: location.href, source };
    }
    if (anchor && route(anchor.href)) {
      event.preventDefault();
      event.stopImmediatePropagation();
    }
  }, true);
  HTMLAnchorElement.prototype.click = function (...args) {
    if (!route(this.href)) return Reflect.apply(click, this, args);
  };
  window.open = function (url, ...args) {
    if (route(String(url))) return null;
    return Reflect.apply(open, this, [url, ...args]);
  };
})();
