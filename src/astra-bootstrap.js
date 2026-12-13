(() => {
  const VER = 15;
  if (window.__astraBootstrapVersion === VER) return;

  // Rescue existing blob URLs from previous version before upgrading in-place
  const rescuedBlobs = Object.create(null);
  try {
    if (window.__astraState && window.__astraState.blobCache) {
      Object.assign(rescuedBlobs, window.__astraState.blobCache);
    }
    const oldV = document.getElementById('astra-bg-video');
    if (oldV && oldV.src && oldV.src.startsWith('blob:')) {
      const t = document.documentElement?.getAttribute('data-astra-theme') || 'night';
      if (!rescuedBlobs[t]) rescuedBlobs[t] = oldV.src;
    }
  } catch (_) {}
  try { if (typeof window.__astraStopPrev === 'function') window.__astraStopPrev(); } catch (_) {}

  window.__astraBootstrapVersion = VER;
  window.__astraBootstrapInstalled = true;

  const STYLE_ID = 'astra-glass-style';
  const BG_ID = 'astra-main-bg';
  const VIDEO_ID = 'astra-bg-video';
  const VEIL_ID = 'astra-main-veil';

  const prevState = window.__astraState || {};
  const state = window.__astraState = {
    css: prevState.css || '',
    cfg: Object.assign(
      { theme: 'night', enabled: true, surfaceAlpha: 0.04, dayBrightness: 1.02, dayFeatherStyle: 'whisper', sidebarAlpha: 0.48, glassBlurPx: 0.0, videoOpacity: 1 },
      prevState.cfg || {}
    ),
    blobCache: Object.assign(Object.create(null), prevState.blobCache || {}, rescuedBlobs),
    chunks: Object.create(null),
    activeTheme: prevState.activeTheme || '',
    origCaptured: Boolean(prevState.origCaptured),
    origDataTheme: prevState.origDataTheme ?? null,
    origElectronDark: Boolean(prevState.origElectronDark),
    origElectronLight: Boolean(prevState.origElectronLight),
    origDarkClass: Boolean(prevState.origDarkClass),
    origLightClass: Boolean(prevState.origLightClass),
    origColorScheme: prevState.origColorScheme || '',
    lastMain: null,
    lastLeft: -1,
    lastTop: -1,
    lastWidth: -1,
    cachedBackdrops: []
  };

  function isMainWorkspaceWindow() {
    return window.innerWidth >= 600 && window.innerHeight >= 420;
  }

  function captureOriginalTheme(root) {
    if (state.origCaptured || !root) return;
    state.origCaptured = true;
    state.origDataTheme = root.getAttribute('data-theme');
    state.origElectronDark = root.classList.contains('electron-dark');
    state.origElectronLight = root.classList.contains('electron-light');
    state.origDarkClass = root.classList.contains('dark');
    state.origLightClass = root.classList.contains('light');
    state.origColorScheme = root.style.colorScheme || '';
  }

  function syncNativeColorScheme(root, mode) {
    if (!root) return;
    captureOriginalTheme(root);
    if (mode === 'restore') {
      if (state.origDataTheme === null) root.removeAttribute('data-theme');
      else root.setAttribute('data-theme', state.origDataTheme);
      root.classList.toggle('electron-dark', state.origElectronDark);
      root.classList.toggle('electron-light', state.origElectronLight);
      root.classList.toggle('dark', state.origDarkClass);
      root.classList.toggle('light', state.origLightClass);
      root.style.colorScheme = state.origColorScheme;
      return;
    }
    const isDark = (mode === 'night');
    if (root.getAttribute('data-theme') !== (isDark ? 'dark' : 'light')) {
      root.setAttribute('data-theme', isDark ? 'dark' : 'light');
    }
    if (root.classList.contains('electron-dark') !== isDark) root.classList.toggle('electron-dark', isDark);
    if (root.classList.contains('electron-light') !== !isDark) root.classList.toggle('electron-light', !isDark);
    if (root.classList.contains('dark') !== isDark) root.classList.toggle('dark', isDark);
    if (root.classList.contains('light') !== !isDark) root.classList.toggle('light', !isDark);
    const scheme = isDark ? 'dark' : 'light';
    if (root.style.colorScheme !== scheme) root.style.colorScheme = scheme;
  }

  function ensureStyle() {
    const parent = document.head || document.documentElement;
    if (!parent) return;
    let el = document.getElementById(STYLE_ID);
    if (!el) {
      el = document.createElement('style');
      el.id = STYLE_ID;
      parent.appendChild(el);
    }
    if (state.css && el.textContent !== state.css) el.textContent = state.css;
  }

  function isElementVisible(el) {
    if (!el || !el.isConnected) return false;
    if (el.closest('[data-app-shell-active-page="false"], [hidden], [aria-hidden="true"]')) return false;
    const r = el.getBoundingClientRect();
    if (r.width < 200 || r.height < 180) return false;
    const cs = getComputedStyle(el);
    return cs.display !== 'none' && cs.visibility !== 'hidden' && cs.opacity !== '0';
  }

  function findVisibleMainPane() {
    const mains = document.querySelectorAll('#root main, main');
    let best = null;
    let bestArea = 0;
    for (let i = 0; i < mains.length; i++) {
      const m = mains[i];
      if (!isElementVisible(m)) continue;
      const r = m.getBoundingClientRect();
      const area = r.width * r.height;
      if (area > bestArea) {
        bestArea = area;
        best = m;
      }
    }
    if (best) return best;
    const alts = document.querySelectorAll('[data-app-shell-main-surface], [class*="MainContentSurface"], [role="main"]');
    for (let i = 0; i < alts.length; i++) {
      const a = alts[i];
      if (!isElementVisible(a)) continue;
      const r = a.getBoundingClientRect();
      const area = r.width * r.height;
      if (area > bestArea) {
        bestArea = area;
        best = a;
      }
    }
    return best;
  }

  function isSettingsRoute() {
    try {
      const url = (location.pathname + ' ' + location.hash).toLowerCase();
      if (url.includes('settings')) return true;
      const headings = document.querySelectorAll('#root h1, #root h2, #root [role="heading"]');
      for (let i = 0; i < headings.length; i++) {
        const h = headings[i];
        const txt = (h.textContent || '').trim();
        if (txt !== '设置' && txt.toLowerCase() !== 'settings') continue;
        const r = h.getBoundingClientRect();
        if (r.width > 0 && r.height > 0 && r.left < 420 && r.top < 120) return true;
      }
    } catch (_) {}
    return false;
  }

  function syncVideoPlayback() {
    const v = document.getElementById(VIDEO_ID);
    if (!v) return;
    const onSettings = document.documentElement?.getAttribute('data-astra-route') === 'settings';
    const shouldPlay = (
      state.cfg.enabled !== false &&
      isMainWorkspaceWindow() &&
      !document.hidden &&
      !onSettings &&
      Boolean(v.src)
    );
    if (shouldPlay) {
      if (v.paused) v.play().catch(() => {});
    } else {
      if (!v.paused) { try { v.pause(); } catch (_) {} }
    }
  }

  function syncMainColumnGeometry(forceRescan) {
    const root = document.documentElement;
    if (!root || !isMainWorkspaceWindow()) return null;

    if (isSettingsRoute()) {
      if (root.getAttribute('data-astra-route') !== 'settings') {
        root.setAttribute('data-astra-route', 'settings');
      }
      syncVideoPlayback();
      return null;
    } else if (root.hasAttribute('data-astra-route')) {
      root.removeAttribute('data-astra-route');
      forceRescan = true;
    }

    const main = findVisibleMainPane();
    if (!main) return null;
    const mRect = main.getBoundingClientRect();

    // Fast O(1) short-circuit if layout & cached backdrop are unchanged
    const backdropsAlive = state.cachedBackdrops.length > 0 && state.cachedBackdrops.every(el => el && el.isConnected);
    if (!forceRescan && main === state.lastMain && backdropsAlive) {
      const l = Math.round(mRect.left);
      const t = Math.round(mRect.top);
      const w = Math.round(mRect.width);
      if (Math.abs(l - state.lastLeft) <= 2 && Math.abs(t - state.lastTop) <= 2 && Math.abs(w - state.lastWidth) <= 4) {
        syncVideoPlayback();
        return main;
      }
    }

    const newCols = new Set();
    let host = main;
    let cur = main;
    for (let depth = 0; depth < 5 && cur && cur.id !== 'root'; depth++) {
      const r = cur.getBoundingClientRect();
      if (r.width > 180 && r.left >= mRect.left - 8 && r.right <= mRect.right + 8) {
        newCols.add(cur);
        host = cur;
      } else {
        break;
      }
      cur = cur.parentElement;
    }

    document.querySelectorAll('[data-astra-main-col="1"]').forEach(el => {
      if (!newCols.has(el)) el.removeAttribute('data-astra-main-col');
    });
    document.querySelectorAll('[data-astra-main-host="1"]').forEach(el => {
      if (el !== host) el.removeAttribute('data-astra-main-host');
    });
    newCols.forEach(el => {
      if (el.getAttribute('data-astra-main-col') !== '1') el.setAttribute('data-astra-main-col', '1');
    });
    if (host.getAttribute('data-astra-main-host') !== '1') host.setAttribute('data-astra-main-host', '1');

    const hRect = host.getBoundingClientRect();
    const newLeft = Math.round(hRect.left);
    const newTop = Math.round(hRect.top);
    const newWidth = Math.round(hRect.width);
    if (newLeft !== state.lastLeft) root.style.setProperty('--astra-main-left', newLeft + 'px');
    if (newTop !== state.lastTop) root.style.setProperty('--astra-main-top', newTop + 'px');
    state.lastMain = main;
    state.lastLeft = newLeft;
    state.lastTop = newTop;
    state.lastWidth = newWidth;

    // Fast pre-filtered structural discovery of Codex's empty pointer-events:none right-pane backdrop
    try {
      const rootEl = document.getElementById('root');
      const matches = [];
      if (rootEl) {
        const candidates = rootEl.querySelectorAll('div.pointer-events-none, div.absolute');
        for (let i = 0; i < candidates.length && i < 200; i++) {
          const el = candidates[i];
          if (el.childElementCount > 0) continue;
          if (el.id === BG_ID || el.closest('#' + BG_ID)) continue;
          if (el.closest('aside, form, [role="dialog"], [role="menu"], [role="listbox"]')) continue;
          const er = el.getBoundingClientRect();
          if (er.width < hRect.width * 0.90 || er.height < hRect.height * 0.88) continue;
          if (Math.abs(er.left - hRect.left) > 16) continue;
          const cs = getComputedStyle(el);
          if (cs.pointerEvents === 'none' && cs.position === 'absolute') {
            matches.push(el);
          }
        }
      }
      document.querySelectorAll('[data-astra-backdrop="1"]').forEach(el => {
        if (!matches.includes(el)) el.removeAttribute('data-astra-backdrop');
      });
      if (matches.length >= 1 && matches.length <= 2) {
        matches.forEach(el => {
          if (el.getAttribute('data-astra-backdrop') !== '1') el.setAttribute('data-astra-backdrop', '1');
        });
        state.cachedBackdrops = matches;
      } else {
        state.cachedBackdrops = [];
      }
    } catch (_) {}

    syncVideoPlayback();
    return host;
  }

  function ensureRootBg() {
    if (!isMainWorkspaceWindow()) return null;
    const rootEl = document.getElementById('root') || document.body;
    if (!rootEl) return null;
    // Wait until Codex React workspace (<main> or Settings) has hydrated — NEVER mutate #root during splash!
    const onSettings = isSettingsRoute();
    const main = onSettings ? null : findVisibleMainPane();
    if (!onSettings && !main) return null;
    syncMainColumnGeometry(false);

    let wrap = document.getElementById(BG_ID);
    if (wrap && wrap.parentElement !== rootEl) {
      rootEl.prepend(wrap);
    }
    if (!wrap) {
      wrap = document.createElement('div');
      wrap.id = BG_ID;
      wrap.setAttribute('aria-hidden', 'true');
      const v = document.createElement('video');
      v.id = VIDEO_ID;
      v.autoplay = true;
      v.loop = true;
      v.muted = true;
      v.playsInline = true;
      v.disablePictureInPicture = true;
      v.setAttribute('aria-hidden', 'true');
      v.setAttribute('tabindex', '-1');
      const veil = document.createElement('div');
      veil.id = VEIL_ID;
      veil.setAttribute('aria-hidden', 'true');
      wrap.appendChild(v);
      wrap.appendChild(veil);
      rootEl.prepend(wrap);
    }
    return document.getElementById(VIDEO_ID);
  }

  function sampleShellBgColor(root, theme) {
    try {
      const bg = getComputedStyle(root).backgroundColor;
      if (bg && bg !== 'transparent' && bg !== 'rgba(0, 0, 0, 0)' && !bg.includes('/ 0)')) {
        return bg;
      }
    } catch (_) {}
    return theme === 'night' ? '#131820' : '#ffffff';
  }

  function applyDomState() {
    const root = document.documentElement;
    if (!root) return;
    if (!isMainWorkspaceWindow()) {
      const existing = document.getElementById(BG_ID);
      if (existing) existing.remove();
      return;
    }

    const cfg = state.cfg || {};
    const theme = (cfg.theme === 'night') ? 'night' : 'day';
    const dayFeather = String(cfg.dayFeatherStyle || 'whisper');
    const blurPx = Math.max(0, Number(cfg.glassBlurPx ?? 0));
    root.style.setProperty('--astra-veil-alpha', String(cfg.surfaceAlpha ?? 0.04));
    root.style.setProperty('--astra-day-brightness', String(cfg.dayBrightness ?? 1.02));
    root.style.setProperty('--astra-video-blur', blurPx + 'px');
    root.style.setProperty('--astra-video-opacity', String(cfg.videoOpacity ?? 1));

    if (cfg.enabled === false) {
      root.setAttribute('data-astra-glass', 'paused');
      root.removeAttribute('data-astra-theme');
      root.removeAttribute('data-astra-day-feather');
      syncNativeColorScheme(root, 'restore');
      syncVideoPlayback();
      return;
    }

    root.setAttribute('data-astra-glass', 'active');
    root.setAttribute('data-astra-theme', theme);
    root.setAttribute('data-astra-day-feather', dayFeather);
    syncNativeColorScheme(root, theme);
    root.style.setProperty('--astra-shell-bg', sampleShellBgColor(root, theme));
    ensureStyle();
    const v = ensureRootBg();
    const url = state.blobCache[theme];
    if (v && url) {
      if (v.src !== url) {
        v.src = url;
        v.load();
      }
      state.activeTheme = theme;
    }
    syncVideoPlayback();
  }

  window.__astraSetCss = function(cssText) {
    state.css = cssText || '';
    ensureStyle();
    applyDomState();
  };

  window.__astraApplyConfig = function(cfg) {
    if (cfg && typeof cfg === 'object') {
      state.cfg = Object.assign({}, state.cfg, cfg);
    }
    applyDomState();
    return {
      installed: true,
      version: VER,
      isMainWindow: isMainWorkspaceWindow(),
      hasThemeBlob: Boolean(state.blobCache[state.cfg.theme]),
      activeTheme: state.activeTheme,
      desiredTheme: state.cfg.theme,
      enabled: state.cfg.enabled !== false
    };
  };

  window.__astraBeginVideo = function(themeId) {
    if (!isMainWorkspaceWindow()) return;
    state.chunks[themeId] = [];
  };

  window.__astraPushVideoChunk = function(themeId, b64) {
    if (!isMainWorkspaceWindow()) return;
    if (!state.chunks[themeId]) state.chunks[themeId] = [];
    state.chunks[themeId].push(b64);
  };

  window.__astraCommitVideo = function(themeId) {
    if (!isMainWorkspaceWindow()) return false;
    const arr = state.chunks[themeId];
    if (!arr || !arr.length) return false;
    const parts = new Array(arr.length);
    for (let i = 0; i < arr.length; i++) {
      const bin = atob(arr[i]);
      const u8 = new Uint8Array(bin.length);
      for (let j = 0; j < bin.length; j++) u8[j] = bin.charCodeAt(j);
      parts[i] = u8;
    }
    delete state.chunks[themeId];
    const prev = state.blobCache[themeId];
    const blob = new Blob(parts, { type: 'video/mp4' });
    const url = URL.createObjectURL(blob);
    state.blobCache[themeId] = url;
    if (prev && prev !== url) { try { URL.revokeObjectURL(prev); } catch (_) {} }
    applyDomState();
    return true;
  };

  window.__astraGetStatus = function() {
    const v = document.getElementById(VIDEO_ID);
    const cs = getComputedStyle(document.documentElement);
    return {
      installed: true,
      version: VER,
      isMainWindow: isMainWorkspaceWindow(),
      winSize: window.innerWidth + 'x' + window.innerHeight,
      attr: document.documentElement?.getAttribute('data-astra-glass') || '',
      themeAttr: document.documentElement?.getAttribute('data-astra-theme') || '',
      routeAttr: document.documentElement?.getAttribute('data-astra-route') || '',
      dataTheme: document.documentElement?.getAttribute('data-theme') || '',
      mainLeft: cs.getPropertyValue('--astra-main-left').trim(),
      activeTheme: state.activeTheme,
      backdropCount: document.querySelectorAll('[data-astra-backdrop="1"]').length,
      videoReady: Boolean(v && v.readyState >= 2 && v.videoWidth > 0),
      videoPaused: Boolean(!v || v.paused),
      videoSize: v ? (v.videoWidth + 'x' + v.videoHeight) : 'none'
    };
  };

  let repairTimer = null;
  let syncTimer = null;
  function scheduleRepair() {
    if (repairTimer) return;
    repairTimer = setTimeout(() => {
      repairTimer = null;
      if (state.cfg.enabled !== false) applyDomState();
    }, 140);
  }
  function scheduleSync(forceRescan) {
    if (syncTimer) return;
    syncTimer = setTimeout(() => {
      syncTimer = null;
      if (state.cfg.enabled !== false) syncMainColumnGeometry(Boolean(forceRescan));
    }, 180);
  }

  let themeObs = null;
  let domObs = null;
  let heartbeat = null;

  function onVisChange() {
    if (state.cfg.enabled !== false) {
      if (!document.hidden) scheduleSync(false);
      syncVideoPlayback();
    }
  }
  function onResize() {
    if (state.cfg.enabled !== false) {
      scheduleSync(true);
    }
  }

  window.__astraStopPrev = function() {
    try { if (themeObs) themeObs.disconnect(); } catch (_) {}
    try { if (domObs) domObs.disconnect(); } catch (_) {}
    try { if (heartbeat) clearInterval(heartbeat); } catch (_) {}
    try { if (repairTimer) clearTimeout(repairTimer); } catch (_) {}
    try { if (syncTimer) clearTimeout(syncTimer); } catch (_) {}
    try { document.removeEventListener('visibilitychange', onVisChange); } catch (_) {}
    try { window.removeEventListener('resize', onResize); } catch (_) {}
  };

  function startWatchers() {
    applyDomState();
    if (!isMainWorkspaceWindow()) return;

    // Observer 1: Root html theme-drift ONLY (NO subtree -> ~0 CPU!)
    themeObs = new MutationObserver(() => {
      if (state.cfg.enabled === false) return;
      const root = document.documentElement;
      const wantDark = (state.cfg.theme === 'night');
      if (root && (
        root.getAttribute('data-theme') !== (wantDark ? 'dark' : 'light') ||
        root.classList.contains('electron-dark') !== wantDark
      )) {
        scheduleRepair();
      }
    });
    if (document.documentElement) {
      themeObs.observe(document.documentElement, {
        attributes: true,
        attributeFilter: ['class', 'data-theme']
      });
    }

    // Observer 2: #root childList ONLY (NO attributes!), debounced 180ms macrotask
    const rootEl = document.getElementById('root');
    if (rootEl) {
      domObs = new MutationObserver(() => {
        if (state.cfg.enabled === false) return;
        const wrap = document.getElementById(BG_ID);
        if (!document.getElementById(STYLE_ID) || !wrap || wrap.parentElement !== rootEl) {
          scheduleRepair();
        } else {
          scheduleSync(false);
        }
      });
      domObs.observe(rootEl, { childList: true, subtree: true });
    }

    // Lightweight 1.5s self-heal heartbeat
    heartbeat = setInterval(() => {
      if (state.cfg.enabled === false || document.hidden || !isMainWorkspaceWindow()) return;
      const rEl = document.getElementById('root');
      const wrap = document.getElementById(BG_ID);
      if (!document.getElementById(STYLE_ID) || (rEl && (!wrap || wrap.parentElement !== rEl))) {
        applyDomState();
      } else {
        syncMainColumnGeometry(false);
      }
    }, 1500);

    document.addEventListener('visibilitychange', onVisChange);
    window.addEventListener('resize', onResize);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', startWatchers, { once: true });
  } else {
    startWatchers();
  }
})();
