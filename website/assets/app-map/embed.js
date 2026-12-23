/* <apksim-map src="https://example.com/map/"></apksim-map>: an app map (apksim, docs/app-map.md) in any page.
   Attributes: src (the map's folder or page; default: where this file is), view ("changes" or "all"), screen (an id),
   layout ("galaxy", "flow" or "sheet"), height (a CSS length, default 640px), theme ("light" or "dark"; default: the reader's). */
(() => {
  const home = new URL('.', document.currentScript.src).href;
  class ApksimMap extends HTMLElement {
    static observedAttributes = ['src', 'view', 'layout', 'screen', 'theme', 'height'];
    connectedCallback() { this.show(); }
    attributeChangedCallback(name) { if (this.isConnected) this.show(name !== 'height'); }
    show(asked) {
      const u = new URL(this.getAttribute('src') || home, document.baseURI);
      if (u.protocol === 'file:' && u.pathname.endsWith('/')) u.pathname += 'index.html';   // no server to find it
      const h = new URLSearchParams();
      for (const k of ['view', 'layout', 'screen', 'theme']) if (this.getAttribute(k)) h.set(k, this.getAttribute(k));
      h.set('embed', '1');
      u.hash = h;
      let f = this.firstElementChild;
      if (!f || f.tagName !== 'IFRAME') {
        f = document.createElement('iframe');
        f.title = 'App map';
        f.allow = 'fullscreen; clipboard-write';
        f.loading = 'lazy';
        this.replaceChildren(f);
      }
      this.style.display = 'block';
      f.style.cssText = 'display:block;width:100%;border:0;border-radius:inherit;height:' + (this.getAttribute('height') || '640px');
      if (asked || f.src !== u.href) f.src = u.href;   // asked again: the reader may have left that screen since
    }
  }
  if (!customElements.get('apksim-map')) customElements.define('apksim-map', ApksimMap);
})();
