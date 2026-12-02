// CST 1 Pot: Tailscale admin console helper (injected into the in-app web view).
// Text-based matching with fallbacks; never stores or sends anything except to
// the app via the CST channel. The app calls window.__cstTick(cfg) every second.
(function () {
  if (window.__cstInstalled) return;
  window.__cstInstalled = true;
  var KEY_RE = /tskey-auth-[A-Za-z0-9_-]{6,}-[A-Za-z0-9_-]{6,}/;
  var lastAction = {};
  var reportedKey = {};

  function post(obj) {
    try { CST.postMessage(JSON.stringify(obj)); } catch (e) {}
  }
  function norm(s) { return (s || '').replace(/[\u2026]/g, '...').replace(/\s+/g, ' ').trim().toLowerCase(); }
  function visible(el) {
    if (!el || !el.getBoundingClientRect) return false;
    var r = el.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return false;
    var cs = window.getComputedStyle(el);
    return cs.visibility !== 'hidden' && cs.display !== 'none' && cs.opacity !== '0';
  }
  function labelOf(el) {
    return norm((el.innerText || el.textContent || '') + ' ' + (el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '') + ' ' + (el.value && el.tagName === 'INPUT' && el.type === 'submit' ? el.value : ''));
  }
  function clickables(root) {
    return Array.prototype.slice.call((root || document).querySelectorAll('button, [role=button], a, input[type=submit], [role=menuitem], [role=option], li'))
      .filter(visible);
  }
  // patterns: array of RegExp tried in order (first pattern wins over later ones).
  function findButton(patterns, root) {
    var els = clickables(root);
    for (var i = 0; i < patterns.length; i++) {
      for (var j = 0; j < els.length; j++) {
        if (patterns[i].test(labelOf(els[j]))) return els[j];
      }
    }
    // Fallback: any small visible element whose own text matches (div/span with
    // a React click handler). Pick the smallest match; clicks bubble up.
    var all = Array.prototype.slice.call((root || document).querySelectorAll('div, span, p, label'));
    for (var k = 0; k < patterns.length; k++) {
      var best = null, bestLen = 1e9;
      for (var m = 0; m < all.length; m++) {
        var el = all[m];
        var t = norm(el.innerText || el.textContent || '');
        if (!t || t.length > 60 || !patterns[k].test(t) || !visible(el)) continue;
        if (t.length < bestLen) { best = el; bestLen = t.length; }
      }
      if (best) {
        var up = best.closest && best.closest('button, [role=button], a, [role=menuitem]');
        return up || best;
      }
    }
    return null;
  }
  function highlight(el) {
    try {
      el.style.outline = '4px solid #22D3EE';
      el.style.outlineOffset = '2px';
      el.style.boxShadow = '0 0 0 8px rgba(34,211,238,0.35)';
      el.scrollIntoView({ block: 'center', behavior: 'smooth' });
    } catch (e) {}
  }
  function once(tag, ms) {
    var now = Date.now();
    if (lastAction[tag] && now - lastAction[tag] < ms) return false;
    lastAction[tag] = now;
    return true;
  }
  function realClick(el) {
    highlight(el);
    try {
      ['pointerdown', 'mousedown', 'pointerup', 'mouseup'].forEach(function (t) {
        el.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, view: window }));
      });
    } catch (e) {}
    el.click();
  }
  function setInputValue(input, value) {
    var proto = input.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    var setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
    setter.call(input, value);
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.dispatchEvent(new Event('change', { bubbles: true }));
  }
  function findKey() {
    var inputs = document.querySelectorAll('input, textarea');
    for (var i = 0; i < inputs.length; i++) {
      var m = KEY_RE.exec(inputs[i].value || '');
      if (m) return m[0];
    }
    var codes = document.querySelectorAll('code, pre, [data-key], [class*=key], [class*=Key]');
    for (var j = 0; j < codes.length; j++) {
      var m2 = KEY_RE.exec(codes[j].textContent || '');
      if (m2) return m2[0];
    }
    var m3 = KEY_RE.exec(document.body ? document.body.innerText || '' : '');
    return m3 ? m3[0] : null;
  }
  function dialogRoot() {
    var ds = Array.prototype.slice.call(document.querySelectorAll('[role=dialog], [aria-modal=true], dialog[open], .modal, [class*=Dialog], [class*=dialog], [class*=Modal]')).filter(visible);
    return ds.length ? ds[ds.length - 1] : null;
  }
  function pageKind() {
    var mock = document.body && document.body.getAttribute('data-ts-page');
    if (mock) return mock;
    var p = location.pathname || '';
    var h = location.hostname || '';
    if (h.indexOf('tailscale.com') < 0) return 'idp';
    if (/\/admin\/settings\/keys/.test(p)) return 'keys';
    if (/\/admin\/machines/.test(p)) return 'machines';
    if (/\/(login|start|signup|a\/|sso)/.test(p) || /sign in|log in/.test(norm(document.title))) return 'login';
    if (/\/admin\/(welcome|onboarding|setup)/.test(p) || /welcome|get started|add your first device/.test(norm(document.body ? document.body.innerText.slice(0, 600) : ''))) return 'welcome';
    if (/\/admin/.test(p)) return 'admin';
    return 'other';
  }

  function tickKeys(cfg) {
    var key = findKey();
    if (key) {
      if (!reportedKey[key]) {
        reportedKey[key] = true;
        post({ t: 'key', key: key });
      }
      if (cfg.closeAfterKey && once('done', 3000)) {
        var done = findButton([/^done$/, /^close$/, /^ok$/, /^got it$/], dialogRoot() || document);
        if (done) { realClick(done); post({ t: 'step', s: 'closed key dialog' }); }
      }
      return;
    }
    var dlg = dialogRoot();
    var gen = findButton([/^generate key$/, /^generate$/, /generate key/], dlg || document);
    var formOpen = gen && (dlg || /generate auth key/.test(norm(document.body.innerText)));
    if (formOpen && !/auth key\.\.\.|auth key$/.test(labelOf(gen))) {
      if (!once('submit', 6000)) return;
      // Description: first empty text input inside the dialog.
      var inputs = Array.prototype.slice.call((dlg || document).querySelectorAll('input[type=text], input:not([type]), textarea')).filter(visible);
      if (inputs.length && cfg.description) {
        setInputValue(inputs[0], cfg.description);
        post({ t: 'step', s: 'description set' });
      }
      // Leave Reusable / Ephemeral / Tags at their defaults (one-time, not ephemeral).
      setTimeout(function () { realClick(gen); post({ t: 'step', s: 'clicked Generate key' }); }, 700);
      return;
    }
    var open = findButton([/generate auth key/, /generate (a |new )?key/, /create (auth )?key/, /new auth key/]);
    if (open) {
      if (once('open', 6000)) { realClick(open); post({ t: 'step', s: 'clicked Generate auth key' }); }
      return;
    }
    if (once('looking', 8000)) post({ t: 'step', s: 'waiting for keys page buttons' });
  }

  function tickMachines(cfg) {
    var needles = (cfg.needles || []).map(norm).filter(Boolean);
    if (!needles.length) return;
    var rows = Array.prototype.slice.call(document.querySelectorAll('tr, [role=row], li, [class*=row], [class*=Row], [class*=machine], [class*=Machine]')).filter(visible);
    var row = null;
    for (var i = 0; i < rows.length && !row; i++) {
      var tx = norm(rows[i].innerText);
      if (tx.length > 1500) continue;
      for (var n = 0; n < needles.length; n++) if (tx.indexOf(needles[n]) >= 0) { row = rows[i]; break; }
    }
    if (!row) { if (once('norow', 8000)) post({ t: 'step', s: 'grill row not found yet' }); return; }
    highlight(row);
    if (/expiry disabled/.test(norm(row.innerText))) {
      if (once('expdone', 10000)) post({ t: 'expiry', s: 'disabled' });
      return;
    }
    var item = findButton([/disable key expiry/]);
    if (item) {
      if (once('item', 4000)) { realClick(item); post({ t: 'step', s: 'clicked Disable key expiry' }); }
      return;
    }
    if (findButton([/enable key expiry/])) {
      if (once('expdone', 10000)) post({ t: 'expiry', s: 'disabled' });
      return;
    }
    var menu = null;
    var btns = clickables(row);
    for (var b = btns.length - 1; b >= 0 && !menu; b--) {
      var l = labelOf(btns[b]);
      if (/menu|more|actions|options|\.\.\.|\u22ef|\u2026/.test(l) || (btns[b].tagName === 'BUTTON' && l === '')) menu = btns[b];
    }
    if (menu && once('menu', 5000)) { realClick(menu); post({ t: 'step', s: 'opened grill row menu' }); }
  }

  window.__cstCloseKeyDialog = function () {
    var done = findButton([/^done$/, /^close$/, /^ok$/, /^got it$/], dialogRoot() || document);
    if (done) { realClick(done); post({ t: 'step', s: 'closed key dialog (Done)' }); return true; }
    return false;
  };

  window.__cstTick = function (cfg) {
    cfg = cfg || {};
    var kind = pageKind();
    var googleBtn = findButton([/google/]);
    post({ t: 'page', kind: kind, url: location.href, google: !!googleBtn });
    if (kind === 'login' && googleBtn && !googleBtn.__cstMarked) {
      googleBtn.__cstMarked = true;
      try { googleBtn.style.opacity = '0.45'; } catch (e) {}
    }
    if (kind === 'keys' && cfg.mode === 'key') tickKeys(cfg);
    if (kind === 'machines' && cfg.mode === 'expiry') tickMachines(cfg);
  };
  post({ t: 'installed', url: location.href });
})();
