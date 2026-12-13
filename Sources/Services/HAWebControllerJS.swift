//
//  HAWebControllerJS.swift
//  HomeAssistantTV
//
//  JavaScript engine (v5) for Home Assistant Lovelace on Apple TV:
//    1. Native HA sidebar/header layout (stops forcing always_hidden overlay).
//    2. Hold-to-adjust sliders (JiaLightsCard 5px .lt-slider, JiaCoverCard #winBox,
//       standard HA sliders): smoothly previews locally during Left/Right hold and
//       commits ONE final service call on release so physical devices never bounce back.
//    3. Full HA 2026 sidebar navigation (ha-md-list-item + inner <a href>.click()).
//    4. Pixel-accurate desktop mouse clicks via normalized (0..1) -> CSS viewport coords.
//    5. Zero background timers or layout thrashing so live WebRTC/HLS cameras stay rock-solid.
//

import Foundation

enum HAWebControllerJS {

    // MARK: - DocumentStart Auto-Auth (Preserves Native Sidebar Layout)

    static func autoAuthScript(baseURL: String, token: String, webTokensJSON: String?) -> String {
        let normalizedURL: String = {
            var s = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            while s.hasSuffix("/") { s.removeLast() }
            return s
        }()

        let tokensPayloadJSON: String
        if let saved = webTokensJSON, !saved.isEmpty {
            tokensPayloadJSON = saved
        } else if !token.isEmpty, !normalizedURL.isEmpty {
            let clientId = normalizedURL + "/"
            let farFutureMs = Int64((Date().timeIntervalSince1970 + 365 * 24 * 3600) * 1000.0)
            let obj: [String: Any] = [
                "hassUrl": normalizedURL,
                "clientId": clientId,
                "expires": farFutureMs,
                "refresh_token": "",
                "access_token": token,
                "token_type": "Bearer"
            ]
            if let data = try? JSONSerialization.data(withJSONObject: obj),
               let str = String(data: data, encoding: .utf8) {
                tokensPayloadJSON = str
            } else {
                tokensPayloadJSON = ""
            }
        } else {
            tokensPayloadJSON = ""
        }

        let escapedJSON = jsStringLiteral(tokensPayloadJSON)
        return """
        (function() {
          try {
            var payload = \(escapedJSON);
            if (payload && payload.length > 10) {
              var existing = window.localStorage.getItem('hassTokens');
              if (!existing || existing.indexOf('access_token') === -1) {
                window.localStorage.setItem('hassTokens', payload);
              }
            }
            // One-time migration (v6): use HA's native collapsed icon-rail ("auto") by default
            // so the sidebar starts collapsed without overlapping top tabs.
            if (!window.localStorage.getItem('__hatv_sidebar_v6')) {
              window.localStorage.setItem('dockedSidebar', '"auto"');
              window.localStorage.setItem('__hatv_sidebar_v6', '1');
            }
          } catch (e) {}
        })();
        """
    }

    // MARK: - Full Shadow-DOM Remote & Desktop Mouse Runtime (v5)

    static let runtimeScript: String = #"""
    (function() {
      if (window.__HATV__ && window.__HATV__.version === 9) return;

      const INTERACTIVE_TAGS = new Set([
        'BUTTON', 'A', 'INPUT', 'SELECT', 'TEXTAREA',
        'HA-ICON-BUTTON', 'HA-BUTTON', 'HA-SWITCH', 'HA-CONTROL-SWITCH',
        'HA-CONTROL-BUTTON', 'HA-CONTROL-SLIDER', 'HA-SLIDER', 'MD-SLIDER',
        'HA-CONTROL-CIRCULAR-SLIDER', 'HA-TILE-ICON', 'HA-TILE-INFO',
        'HA-CHIP', 'HA-ASSIST-CHIP', 'HA-MENU-BUTTON',
        'HA-MD-LIST-ITEM', 'HA-LIST-ITEM', 'HA-LIST-ITEM-BUTTON', 'MD-LIST-ITEM',
        'PAPER-ICON-BUTTON', 'PAPER-ITEM', 'PAPER-TAB',
        'SL-TAB', 'HA-TAB', 'HA-TAB-GROUP-TAB', 'HUI-GENERIC-ENTITY-ROW', 'MWC-BUTTON',
        'MWC-ICON-BUTTON', 'MD-FILLED-BUTTON', 'MD-TEXT-BUTTON', 'SL-BUTTON',
        'MUSHROOM-BUTTON', 'MUSHROOM-SHAPE-ICON', 'HA-CONTROL-NUMBER-BUTTONS',
        'HA-USER-BADGE', 'BUTTON-CARD'
      ]);

      const CAMERA_TAGS = new Set([
        'HUI-PICTURE-ENTITY-CARD', 'HUI-PICTURE-GLANCE-CARD',
        'HA-CAMERA-STREAM', 'HA-HLS-PLAYER', 'HA-WEB-RTC-PLAYER',
        'WEBRTC-CAMERA', 'FRIGATE-CARD', 'ADVANCED-CAMERA-CARD'
      ]);

      const INTERACTIVE_ROLES = new Set([
        'button', 'switch', 'slider', 'checkbox', 'radio', 'option', 'menuitem', 'link', 'tab'
      ]);

      let currentFocusEl = null;
      let lastInputEl = null;
      let syncRafId = 0;
      let syncUntil = 0;

      // DOM-native Mouse Cursor state (exact same CSS pixel space as elementFromPoint -> 0px offset!)
      let cursorActive = false;
      let cursorX = Math.round(window.innerWidth * 0.5);
      let cursorY = Math.round(window.innerHeight * 0.5);
      let cursorHoverTimer = 0;

      // Active slider hold preview state (commits ONLY on key release!)
      let sliderPreviewEl = null;
      let sliderPreviewVal = null;
      let sliderPreviewMin = 0;
      let sliderPreviewMax = 100;

      // Full-screen camera state
      let fullScreenCamOverlay = null;
      let fullScreenOrigParent = null;
      let fullScreenOrigNext = null;
      let fullScreenOrigStyle = '';
      let fullScreenStreamEl = null;

      // ---------- Focus Ring (D-Pad Mode ONLY) ----------
      function ensureFocusRing(borderColor, bgColor, shadowColor) {
        let el = document.getElementById('__hatv_focus_ring__');
        if (!el && document.documentElement) {
          el = document.createElement('div');
          el.id = '__hatv_focus_ring__';
          el.style.cssText = [
            'position: fixed',
            'pointer-events: none',
            'z-index: 2147483646',
            'border-radius: 12px',
            'border: 4px solid ' + borderColor,
            'background: ' + bgColor,
            'box-shadow: 0 0 0 2px rgba(0,0,0,0.45), 0 0 22px ' + shadowColor,
            'transition: left 0.12s cubic-bezier(.2,.8,.2,1), top 0.12s cubic-bezier(.2,.8,.2,1), width 0.12s cubic-bezier(.2,.8,.2,1), height 0.12s cubic-bezier(.2,.8,.2,1), opacity 0.12s ease',
            'opacity: 0',
            'left: 0px',
            'top: 0px',
            'width: 0px',
            'height: 0px',
            'box-sizing: border-box'
          ].join(';');
          document.documentElement.appendChild(el);
        }
        if (el) {
          el.style.borderColor = borderColor;
          el.style.background = bgColor;
          el.style.boxShadow = '0 0 0 2px rgba(0,0,0,0.45), 0 0 22px ' + shadowColor;
        }
        return el;
      }

      function hideFocusRing() {
        const ring = document.getElementById('__hatv_focus_ring__');
        if (ring) ring.style.opacity = '0';
      }

      function syncFocusRing(durationMs) {
        syncUntil = Math.max(syncUntil, performance.now() + (durationMs || 420));
        if (syncRafId) return;
        function tick(now) {
          if (currentFocusEl && currentFocusEl.isConnected) {
            const r = currentFocusEl.getBoundingClientRect();
            if (r.width >= 4 && r.height >= 2) {
              const slider = isDraggableSlider(currentFocusEl);
              const border = slider ? '#FFC247' : '#18BCF2';
              const bg = slider ? 'rgba(255,194,71,0.16)' : 'rgba(24,188,242,0.11)';
              const glow = slider ? 'rgba(255,194,71,0.78)' : 'rgba(24,188,242,0.72)';
              const ring = ensureFocusRing(border, bg, glow);
              if (ring) {
                const padX = 5;
                const padY = r.height < 14 ? 8 : 4;
                ring.style.left = Math.max(0, r.left - padX) + 'px';
                ring.style.top = Math.max(0, r.top - padY) + 'px';
                ring.style.width = (r.width + padX * 2) + 'px';
                ring.style.height = (r.height + padY * 2) + 'px';
                ring.style.opacity = '1';
              }
            }
          }
          if (now < syncUntil) {
            syncRafId = requestAnimationFrame(tick);
          } else {
            syncRafId = 0;
          }
        }
        syncRafId = requestAnimationFrame(tick);
      }

      // ---------- Recursive Shadow DOM Helpers ----------
      function deepElementFromPoint(x, y) {
        let el = document.elementFromPoint(x, y);
        let guard = 0;
        while (el && el.shadowRoot && typeof el.shadowRoot.elementFromPoint === 'function' && guard < 24) {
          guard++;
          const inner = el.shadowRoot.elementFromPoint(x, y);
          if (!inner || inner === el) break;
          el = inner;
        }
        return el;
      }

      function walkShadowTree(root, visitor, skipPredicate) {
        if (!root) return;
        const children = root.children || [];
        for (let i = 0; i < children.length; i++) {
          const el = children[i];
          if (el.id === '__hatv_focus_ring__' || el.id === '__hatv_cam_fullscreen__' || el.id === '__hatv_cursor__' || el.id === '__hatv_cursor_hover__' || el.id === '__hatv_cursor_ripple__') continue;
          if (skipPredicate && skipPredicate(el)) continue;
          visitor(el);
          if (el.shadowRoot) {
            walkShadowTree(el.shadowRoot, visitor, skipPredicate);
          }
          walkShadowTree(el, visitor, skipPredicate);
        }
      }

      function isRangeInput(el) {
        if (!el) return false;
        return (el.tagName || '').toUpperCase() === 'INPUT' && (el.getAttribute('type') || '').toLowerCase() === 'range';
      }

      function isJiaCoverBox(el) {
        if (!el || el.nodeType !== 1) return false;
        return (el.id === 'winBox' || (el.classList && el.classList.contains('window-box')));
      }

      function isDraggableSlider(el) {
        if (!el || el.nodeType !== 1) return false;
        if (isRangeInput(el)) return true;
        if (isJiaCoverBox(el)) return true;
        const tag = (el.tagName || '').toUpperCase();
        const role = (el.getAttribute && el.getAttribute('role') || '').toLowerCase();
        if (role === 'slider') return true;
        if (tag.indexOf('SLIDER') !== -1) return true;
        if (el.classList && (el.classList.contains('lt-slider') || el.classList.contains('slider'))) return true;
        if (el.shadowRoot) {
          const inner = el.shadowRoot.querySelector('[role="slider"], input[type="range"], ha-control-slider, ha-slider');
          if (inner && isVisible(inner)) return true;
        }
        return false;
      }

      function isVisible(el) {
        if (!el || !el.isConnected) return false;
        const r = el.getBoundingClientRect();
        const minH = isRangeInput(el) || (el.classList && el.classList.contains('lt-slider')) ? 2 : 12;
        if (r.width < 12 || r.height < minH) return false;
        if (r.right <= 0 || r.bottom <= 0 || r.left >= window.innerWidth + 20) return false;
        const cs = window.getComputedStyle(el);
        if (!cs || cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity) < 0.05) {
          return false;
        }
        return true;
      }

      function isTextInput(el) {
        if (!el) return false;
        const tag = (el.tagName || '').toUpperCase();
        if (tag === 'TEXTAREA' || el.isContentEditable) return true;
        if (tag === 'INPUT') {
          const t = (el.getAttribute('type') || 'text').toLowerCase();
          return !['button', 'submit', 'checkbox', 'radio', 'range', 'color', 'hidden', 'file'].includes(t);
        }
        return false;
      }

      function isCameraElement(el) {
        if (!el || el.nodeType !== 1) return false;
        const tag = (el.tagName || '').toUpperCase();
        if (CAMERA_TAGS.has(tag) || tag === 'VIDEO') return true;
        if (tag === 'HA-CARD') {
          let hasCam = false;
          walkShadowTree(el.shadowRoot || el, function(child) {
            const ct = (child.tagName || '').toUpperCase();
            if (CAMERA_TAGS.has(ct) || ct === 'VIDEO') hasCam = true;
            if (ct === 'IMG' && (child.src || '').indexOf('camera_proxy') !== -1) hasCam = true;
          });
          if (hasCam) return true;
        }
        return false;
      }

      function isInteractiveElement(el) {
        if (!el || el.nodeType !== 1) return false;
        const tag = (el.tagName || '').toUpperCase();
        if (el.disabled || el.getAttribute('aria-disabled') === 'true') return false;
        if (isDraggableSlider(el)) return true;
        if (isCameraElement(el)) return true;
        if (INTERACTIVE_TAGS.has(tag)) {
          if (tag === 'INPUT' && (el.getAttribute('type') || '').toLowerCase() === 'hidden') return false;
          return true;
        }
        const role = (el.getAttribute('role') || '').toLowerCase();
        if (INTERACTIVE_ROLES.has(role)) return true;
        if (el.hasAttribute('tabindex') && el.getAttribute('tabindex') !== '-1') return true;
        if (
          el.hasAttribute('data-toggle') ||
          el.hasAttribute('data-more') ||
          el.hasAttribute('data-sub') ||
          el.hasAttribute('data-scene-idx') ||
          el.hasAttribute('data-entity') ||
          el.hasAttribute('data-pos') ||
          el.hasAttribute('data-act') ||
          el.hasAttribute('href')
        ) {
          return true;
        }
        if (el.classList && (
          el.classList.contains('clickable') ||
          el.classList.contains('sub-toggle') ||
          el.classList.contains('tile') ||
          el.classList.contains('scene-btn') ||
          el.classList.contains('sub-pill') ||
          el.classList.contains('lt-more') ||
          el.classList.contains('c-btn')
        )) {
          return true;
        }
        if (tag === 'HA-CARD') {
          const cs = window.getComputedStyle(el);
          if (cs && cs.cursor === 'pointer') return true;
        }
        return false;
      }

      function findNearestClickable(el) {
        let cur = el;
        let steps = 0;
        while (cur && steps < 14) {
          steps++;
          if (isInteractiveElement(cur)) return cur;
          cur = cur.parentElement || (cur.getRootNode && cur.getRootNode().host);
        }
        return el;
      }

      function getReadableLabel(el) {
        if (!el) return '';
        if (isJiaCoverBox(el)) {
          const host = el.getRootNode && el.getRootNode().host;
          const title = host && host._config && host._config.name ? host._config.name : '窗帘开合';
          const lbl = el.querySelector('#posLbl');
          return title + (lbl ? (' ' + lbl.textContent.trim()) : '');
        }
        if (isRangeInput(el) && el.dataset && el.dataset.entity) {
          const tile = el.closest && el.closest('.lt-tile');
          const nameEl = tile && tile.querySelector('.lt-name');
          const name = nameEl ? nameEl.textContent.trim() : el.dataset.entity;
          return name + ' 亮度 ' + el.value + '%';
        }
        if (isCameraElement(el)) {
          const name = (el.innerText || '').replace(/\s+/g, ' ').trim();
          return name ? ('摄像头：' + name.slice(0, 30)) : '摄像头画面';
        }
        const candidates = [
          el.getAttribute && el.getAttribute('aria-label'),
          el.getAttribute && el.getAttribute('title'),
          el.getAttribute && el.getAttribute('label'),
          el.innerText
        ];
        for (let i = 0; i < candidates.length; i++) {
          const s = (candidates[i] || '').replace(/\s+/g, ' ').trim();
          if (s.length > 0) return s.slice(0, 42);
        }
        let p = el;
        let steps = 0;
        while (p && steps < 5) {
          steps++;
          const txt = (p.innerText || '').replace(/\s+/g, ' ').trim();
          if (txt.length > 0 && txt.length < 60) return txt.slice(0, 42);
          p = p.parentElement || (p.getRootNode && p.getRootNode().host);
        }
        return (el.tagName || '控件').toLowerCase();
      }

      function extractEntityId(el) {
        let cur = el;
        let steps = 0;
        while (cur && steps < 10) {
          steps++;
          if (cur.dataset) {
            const id = cur.dataset.more || cur.dataset.entity || cur.dataset.toggle || cur.dataset.sub;
            if (id && id.indexOf('.') !== -1) return id;
          }
          if (cur._config && typeof cur._config.entity === 'string' && cur._config.entity.indexOf('.') !== -1) {
            return cur._config.entity;
          }
          if (cur.config && typeof cur.config.entity === 'string' && cur.config.entity.indexOf('.') !== -1) {
            return cur.config.entity;
          }
          cur = cur.parentElement || (cur.getRootNode && cur.getRootNode().host);
        }
        return null;
      }

      function fireMoreInfoFor(el) {
        const entityId = extractEntityId(el);
        if (!entityId) return false;
        const ha = document.querySelector('home-assistant');
        (ha || window).dispatchEvent(new CustomEvent('hass-more-info', {
          bubbles: true, composed: true, detail: { entityId: entityId }
        }));
        return true;
      }

      // ---------- Structural Finders ----------
      function findHomeAssistantMain() {
        const ha = document.querySelector('home-assistant');
        return ha && ha.shadowRoot ? ha.shadowRoot.querySelector('home-assistant-main') : null;
      }

      function findDrawer() {
        const main = findHomeAssistantMain();
        if (main && main.shadowRoot) {
          const d = main.shadowRoot.querySelector('ha-drawer');
          if (d) return d;
        }
        let found = null;
        walkShadowTree(document.documentElement, function(el) {
          if (!found && (el.tagName || '').toUpperCase() === 'HA-DRAWER') found = el;
        });
        return found;
      }

      function findSidebar() {
        const main = findHomeAssistantMain();
        if (main && main.shadowRoot) {
          const s = main.shadowRoot.querySelector('ha-sidebar');
          if (s) return s;
        }
        let found = null;
        walkShadowTree(document.documentElement, function(el) {
          if (!found && (el.tagName || '').toUpperCase() === 'HA-SIDEBAR') found = el;
        });
        return found;
      }

      function isSidebarExpanded() {
        const drawer = findDrawer();
        if (drawer && (drawer.open === true || drawer.hasAttribute('open'))) {
          return true;
        }
        const sidebar = findSidebar();
        if (sidebar) {
          if (sidebar.alwaysExpand === true) return true;
          const r = sidebar.getBoundingClientRect();
          // Native HA collapsed icon rail is ~55px; expanded docked sidebar is ~255px
          if (r.width >= 120 && r.right >= 120 && r.left >= -20) {
            return true;
          }
        }
        return false;
      }

      function findMenuButton() {
        // 1. Narrow/modal mode: <ha-menu-button> in header
        let btn = null;
        walkShadowTree(document.documentElement, function(el) {
          if (btn) return;
          if ((el.tagName || '').toUpperCase() === 'HA-MENU-BUTTON' && isVisible(el)) btn = el;
        });
        if (btn) return btn;

        // 2. Desktop mode (HA 2026): top-left <ha-icon-button> inside <ha-sidebar> ("侧边栏切换")
        const sidebar = findSidebar();
        if (sidebar && sidebar.shadowRoot) {
          walkShadowTree(sidebar.shadowRoot, function(el) {
            if (btn) return;
            const tag = (el.tagName || '').toUpperCase();
            if (tag === 'HA-ICON-BUTTON' && isVisible(el)) {
              const r = el.getBoundingClientRect();
              if (r.left < 64 && r.top < 64) btn = el;
            }
          });
          if (btn) return btn;
          walkShadowTree(sidebar.shadowRoot, function(el) {
            if (btn) return;
            const tag = (el.tagName || '').toUpperCase();
            if (tag === 'BUTTON' && isVisible(el)) {
              const r = el.getBoundingClientRect();
              if (r.left < 64 && r.top < 64) btn = el;
            }
          });
        }
        return btn;
      }

      function isSidebarToggleEl(el) {
        if (!el) return false;
        const tag = (el.tagName || '').toUpperCase();
        if (tag === 'HA-MENU-BUTTON') return true;
        const r = el.getBoundingClientRect ? el.getBoundingClientRect() : null;
        if (!r || r.top > 60 || r.left > 60) return false;
        const label = ((el.getAttribute && (el.getAttribute('aria-label') || el.getAttribute('title'))) || '').toLowerCase();
        return label.indexOf('侧边栏') !== -1 || label.indexOf('sidebar') !== -1 || label.indexOf('toggle menu') !== -1;
      }

      function toggleSidebarReliably() {
        const wasOpen = isSidebarExpanded();
        const main = findHomeAssistantMain();
        const drawer = findDrawer();
        const menuBtn = findMenuButton();

        if (menuBtn) {
          performNativeClick(menuBtn);
        } else if (main) {
          main.dispatchEvent(new CustomEvent('hass-toggle-menu', { bubbles: true, composed: true }));
        }

        setTimeout(function() {
          if (isSidebarExpanded() === wasOpen) {
            if (main) {
              try {
                main.dispatchEvent(new CustomEvent('hass-dock-sidebar', {
                  bubbles: true,
                  composed: true,
                  detail: { dock: wasOpen ? 'auto' : 'docked' }
                }));
              } catch (e) {}
            }
            if (drawer && drawer.type === 'modal') {
              try {
                drawer.open = !wasOpen;
                if (!wasOpen) drawer.setAttribute('open', '');
                else drawer.removeAttribute('open');
              } catch (e) {}
            }
          }
        }, 120);
        return !wasOpen;
      }

      function findActiveDialog() {
        let found = null;
        walkShadowTree(document.documentElement, function(el) {
          const tag = (el.tagName || '').toUpperCase();
          const isDlg = (
            tag === 'HA-MORE-INFO-DIALOG' ||
            tag === 'HA-DIALOG' ||
            tag === 'WA-DIALOG' ||
            tag === 'MWC-DIALOG' ||
            tag === 'DIALOG' ||
            (el.getAttribute && el.getAttribute('role') === 'dialog')
          );
          if (isDlg && isVisible(el)) {
            const r = el.getBoundingClientRect();
            if (r.width > 120 && r.height > 120) found = el;
          }
        });
        return found;
      }

      function findHuiRoot() {
        let found = null;
        walkShadowTree(document.documentElement, function(el) {
          if (!found && (el.tagName || '').toUpperCase() === 'HUI-ROOT') found = el;
        });
        return found;
      }

      function findActiveViewContainer() {
        const huiRoot = findHuiRoot();
        if (huiRoot && huiRoot.shadowRoot) {
          const viewEl = huiRoot.shadowRoot.querySelector('#view, hui-view, hui-sections-view, hui-masonry-view, hui-panel-view');
          if (viewEl && isVisible(viewEl)) return viewEl;
          return huiRoot.shadowRoot;
        }
        return document.body;
      }

      function findLovelaceTabs() {
        const huiRoot = findHuiRoot();
        const searchRoot = (huiRoot && huiRoot.shadowRoot) ? huiRoot.shadowRoot : document.documentElement;
        const tabs = [];
        const seen = new Set();
        walkShadowTree(searchRoot, function(el) {
          const tag = (el.tagName || '').toUpperCase();
          const role = (el.getAttribute && el.getAttribute('role') || '').toLowerCase();
          const isTab = (tag === 'PAPER-TAB' || tag === 'SL-TAB' || tag === 'HA-TAB' || tag === 'HA-TAB-GROUP-TAB' || role === 'tab');
          if (isTab && isVisible(el) && !seen.has(el)) {
            const r = el.getBoundingClientRect();
            if (r.top < 160 && r.width >= 24 && r.height >= 20) {
              seen.add(el);
              tabs.push(el);
            }
          }
        });
        tabs.sort((a, b) => a.getBoundingClientRect().left - b.getBoundingClientRect().left);
        return tabs;
      }

      function getActiveTabIndex(tabs) {
        for (let i = 0; i < tabs.length; i++) {
          const t = tabs[i];
          if (
            t.getAttribute('aria-selected') === 'true' ||
            t.hasAttribute('active') ||
            t.classList.contains('iron-selected') ||
            t.classList.contains('active')
          ) {
            return i;
          }
        }
        return 0;
      }

      function findBestScrollContainer() {
        const dlg = findActiveDialog();
        const root = dlg ? (dlg.shadowRoot || dlg) : document.documentElement;
        let best = null;
        let bestScore = 0;
        walkShadowTree(root, function(el) {
          const sh = el.scrollHeight || 0;
          const ch = el.clientHeight || 0;
          if (sh <= ch + 16) return;
          const r = el.getBoundingClientRect();
          if (r.width < 200 || r.height < 180) return;
          const cs = window.getComputedStyle(el);
          if (!cs) return;
          if (cs.overflowY === 'auto' || cs.overflowY === 'scroll' || cs.overflowY === 'overlay') {
            const area = r.width * r.height;
            if (area > bestScore) { bestScore = area; best = el; }
          }
        });
        return best || document.scrollingElement || document.documentElement;
      }

      // ---------- Reliable Native Single Click (Fixes Sidebar ha-md-list-item & Cursor Click!) ----------
      function performNativeClick(target, clientX, clientY) {
        if (!target) return;

        // For HA Material 3 / Polymer wrapper elements (e.g. ha-md-list-item, ha-icon-button, paper-tab),
        // locate the inner real <a href> or <button> so native router navigation always fires!
        let actionEl = target;
        const tag = (target.tagName || '').toUpperCase();
        if (
          tag === 'HA-MD-LIST-ITEM' ||
          tag === 'HA-LIST-ITEM' ||
          tag === 'MD-LIST-ITEM' ||
          tag === 'HA-ICON-BUTTON' ||
          tag === 'HA-MENU-BUTTON' ||
          tag === 'HA-BUTTON'
        ) {
          if (target.shadowRoot) {
            const inner = target.shadowRoot.querySelector('a[href], button, [role="button"], ha-icon-button');
            if (inner) actionEl = inner;
          }
        }

        const r = actionEl.getBoundingClientRect();
        const x = (typeof clientX === 'number') ? clientX : (r.left + r.width * 0.5);
        const y = (typeof clientY === 'number') ? clientY : (r.top + r.height * 0.5);

        if (typeof actionEl.focus === 'function') {
          try { actionEl.focus({ preventScroll: true }); } catch (e) {}
        }

        const ptrInit = {
          bubbles: true, cancelable: true, composed: true, view: window,
          clientX: x, clientY: y, screenX: x, screenY: y, button: 0, buttons: 1
        };
        try { actionEl.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true }, ptrInit))); } catch (e) {}
        actionEl.dispatchEvent(new MouseEvent('mousedown', ptrInit));
        try { actionEl.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true, buttons: 0 }, ptrInit))); } catch (e) {}
        actionEl.dispatchEvent(new MouseEvent('mouseup', Object.assign({}, ptrInit, { buttons: 0 })));

        // Fire EXACTLY ONE native click (triggers <a href>, <button>, <ha-switch>, Lit @click without double-firing!)
        if (typeof actionEl.click === 'function') {
          actionEl.click();
        } else {
          actionEl.dispatchEvent(new MouseEvent('click', Object.assign({}, ptrInit, { buttons: 0 })));
        }
      }

      // ---------- Hold-to-Adjust Slider Preview & Release Commit ----------
      function readSliderState(el) {
        if (isJiaCoverBox(el)) {
          const host = el.getRootNode && el.getRootNode().host;
          const entityId = host && host._config && host._config.entity;
          const hass = host && host._hass;
          const curObj = (hass && entityId) ? hass.states[entityId] : null;
          const pos = Number(
            host && host._dragPos != null
              ? host._dragPos
              : (curObj && curObj.attributes && curObj.attributes.current_position != null
                  ? curObj.attributes.current_position
                  : (curObj && curObj.state === 'open' ? 100 : 0))
          );
          return { min: 0, max: 100, cur: isNaN(pos) ? 0 : pos };
        }
        if (isRangeInput(el)) {
          return {
            min: Number(el.min || 0),
            max: Number(el.max || 100),
            cur: Number(el.value || 0)
          };
        }
        let s = el;
        if (el.shadowRoot) {
          const inner = el.shadowRoot.querySelector('[role="slider"], input[type="range"], ha-control-slider, ha-slider');
          if (inner) s = inner;
        }
        const min = Number(s.getAttribute('aria-valuemin') ?? s.min ?? 0);
        const max = Number(s.getAttribute('aria-valuemax') ?? s.max ?? 100);
        const raw = s.getAttribute('aria-valuenow') ?? s.value;
        const cur = (raw !== null && raw !== undefined && !isNaN(Number(raw))) ? Number(raw) : (min + max) * 0.5;
        return { min: min, max: max, cur: cur };
      }

      function applySliderVisualPreview(el, val, min, max) {
        if (isJiaCoverBox(el)) {
          const host = el.getRootNode && el.getRootNode().host;
          const pos = Math.round(val);
          if (host) {
            host._dragPos = pos; // Locks out HA state_changed overwrite while holding!
            const closedRatio = Math.max(0.08, Math.min(0.48, ((100 - pos) / 100) * 0.48));
            const dL = host.shadowRoot && host.shadowRoot.getElementById('dLeft');
            const dR = host.shadowRoot && host.shadowRoot.getElementById('dRight');
            const lbl = host.shadowRoot && host.shadowRoot.getElementById('posLbl');
            if (dL) dL.style.width = 'calc(' + (closedRatio * 100).toFixed(1) + '% - 6px)';
            if (dR) dR.style.width = 'calc(' + (closedRatio * 100).toFixed(1) + '% - 6px)';
            if (lbl) lbl.textContent = pos + '%';
          }
          const title = (host && host._config && host._config.name) || '窗帘';
          return title + ' 目标开合：' + pos + '%（松开确认）';
        }
        if (isRangeInput(el)) {
          el.value = String(Math.round(val));
          // Fire input ONLY (visual preview; JiaLightsCard commits on 'change'!)
          el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
          return getReadableLabel(el) + '（松开确认）';
        }
        const pct = max > min ? Math.round(((val - min) / (max - min)) * 100) : Math.round(val);
        return getReadableLabel(el) + ' → ' + pct + '%（松开确认）';
      }

      function commitSliderFinalValue(el, val, min, max) {
        if (isJiaCoverBox(el)) {
          const host = el.getRootNode && el.getRootNode().host;
          const entityId = host && host._config && host._config.entity;
          const hass = host && host._hass;
          const finalPos = Math.max(0, Math.min(100, Math.round(val)));
          if (host) host._dragPos = finalPos;
          if (hass && entityId) {
            hass.callService('cover', 'set_cover_position', {
              entity_id: entityId,
              position: finalPos
            });
          }
          // Hold preview for 1.8s so physical curtain starts moving without bouncing back
          setTimeout(function() {
            if (host) {
              host._dragPos = null;
              if (typeof host._render === 'function') host._render();
            }
          }, 1800);
          const title = (host && host._config && host._config.name) || '窗帘';
          return title + ' 已设定为 ' + finalPos + '%';
        }

        if (isRangeInput(el)) {
          const finalVal = Math.max(min, Math.min(max, Math.round(val)));
          el.value = String(finalVal);
          el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
          el.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
          return getReadableLabel(el) + '（已生效）';
        }

        // Standard HA / Tile / Mushroom slider
        let sliderNode = el;
        if (el.shadowRoot) {
          const inner = el.shadowRoot.querySelector('[role="slider"], input[type="range"], ha-control-slider, ha-slider');
          if (inner) sliderNode = inner;
        }
        const ratio = max > min ? Math.max(0, Math.min(1, (val - min) / (max - min))) : 0.5;
        const r = sliderNode.getBoundingClientRect();
        if (r.width > 10 && r.height > 4) {
          const isVert = r.height > r.width * 1.4;
          const tapX = isVert ? (r.left + r.width * 0.5) : (r.left + r.width * ratio);
          const tapY = isVert ? (r.bottom - r.height * ratio) : (r.top + r.height * 0.5);
          performNativeClick(sliderNode, tapX, tapY);
        }
        if (typeof sliderNode.value !== 'undefined') {
          try {
            sliderNode.value = val;
            sliderNode.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
            sliderNode.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
            sliderNode.dispatchEvent(new CustomEvent('value-changed', { detail: { value: val }, bubbles: true, composed: true }));
          } catch (e) {}
        }
        return getReadableLabel(el) + ' 已设定为 ' + Math.round(ratio * 100) + '%';
      }

      // ---------- Target Collection & 2D Spatial Navigation ----------
      function collectTargets(includeAllScreenElements) {
        const dialog = findActiveDialog();
        let scopeRoot;
        if (dialog) scopeRoot = dialog.shadowRoot || dialog;
        else if (includeAllScreenElements) scopeRoot = document.documentElement;
        else scopeRoot = findActiveViewContainer();

        const raw = [];
        walkShadowTree(scopeRoot, function(el) {
          if (!isInteractiveElement(el)) return;
          if (!isVisible(el)) return;
          const r = el.getBoundingClientRect();
          if (r.width > window.innerWidth * 0.92 && r.height > window.innerHeight * 0.85) return;
          if (!dialog && !includeAllScreenElements && r.top < 58 && r.height < 64) return;
          raw.push(el);
        }, function(el) {
          if (includeAllScreenElements || dialog) return false;
          const tag = (el.tagName || '').toUpperCase();
          return tag === 'HA-TABS' || tag === 'SL-TAB-GROUP' || tag === 'HA-TAB-GROUP' || tag === 'PAPER-TABS' || tag === 'HA-SIDEBAR';
        });

        const deduped = [];
        for (let i = 0; i < raw.length; i++) {
          const el = raw[i];
          const r = el.getBoundingClientRect();
          let replaced = false;
          for (let j = 0; j < deduped.length; j++) {
            const other = deduped[j];
            const or = other.getBoundingClientRect();
            const sameBox = (
              Math.abs(r.left - or.left) <= 10 &&
              Math.abs(r.top - or.top) <= 10 &&
              Math.abs(r.width - or.width) <= 14 &&
              Math.abs(r.height - or.height) <= 14
            );
            if (sameBox) {
              // Prefer ha-md-list-item / sliders / cameras over inner decorative spans
              const tag = (el.tagName || '').toUpperCase();
              const oTag = (other.tagName || '').toUpperCase();
              if (oTag === 'HA-MD-LIST-ITEM' || oTag === 'HA-LIST-ITEM') {
                // Keep the HA list item wrapper (performNativeClick pierces to inner <a>)
              } else if (isDraggableSlider(el) || (!isDraggableSlider(other) && (!isCameraElement(other) || isCameraElement(el)))) {
                deduped[j] = el;
              }
              replaced = true;
              break;
            }
          }
          if (!replaced) deduped.push(el);
        }

        const filtered = deduped.filter(function(el) {
          const tag = (el.tagName || '').toUpperCase();
          if (tag !== 'HA-CARD' || isCameraElement(el)) return true;
          const cr = el.getBoundingClientRect();
          for (let k = 0; k < deduped.length; k++) {
            const o = deduped[k];
            if (o === el) continue;
            const r = o.getBoundingClientRect();
            if (r.left >= cr.left - 2 && r.right <= cr.right + 2 && r.top >= cr.top - 2 && r.bottom <= cr.bottom + 2) {
              return false;
            }
          }
          return true;
        });

        const sc = findBestScrollContainer();
        const scrollY = (sc && typeof sc.scrollTop === 'number') ? sc.scrollTop : window.scrollY;
        filtered.sort(function(a, b) {
          const ra = a.getBoundingClientRect();
          const rb = b.getBoundingClientRect();
          const ya = Math.round((ra.top + scrollY) / 26);
          const yb = Math.round((rb.top + scrollY) / 26);
          if (ya !== yb) return ya - yb;
          return ra.left - rb.left;
        });

        return filtered;
      }

      function moveSpatial(dir) {
        const targets = collectTargets(true);
        if (!targets.length) {
          return JSON.stringify({ ok: false, isSlider: false, label: '无可聚焦元素' });
        }
        if (!currentFocusEl || !currentFocusEl.isConnected || targets.indexOf(currentFocusEl) === -1) {
          currentFocusEl = targets[0];
          syncFocusRing(360);
          return JSON.stringify({ ok: true, mode: 'spatial', isSlider: isDraggableSlider(currentFocusEl), label: getReadableLabel(currentFocusEl) });
        }

        const curRect = currentFocusEl.getBoundingClientRect();
        const cx = curRect.left + curRect.width * 0.5;
        const cy = curRect.top + curRect.height * 0.5;
        let best = null;
        let bestScore = Infinity;

        for (let i = 0; i < targets.length; i++) {
          const cand = targets[i];
          if (cand === currentFocusEl) continue;
          const r = cand.getBoundingClientRect();
          const dx = (r.left + r.width * 0.5) - cx;
          const dy = (r.top + r.height * 0.5) - cy;
          let primary = 0, ortho = 0;
          if (dir === 'left') { if (dx >= -6) continue; primary = -dx; ortho = Math.abs(dy); }
          else if (dir === 'right') { if (dx <= 6) continue; primary = dx; ortho = Math.abs(dy); }
          else if (dir === 'up') { if (dy >= -6) continue; primary = -dy; ortho = Math.abs(dx); }
          else if (dir === 'down') { if (dy <= 6) continue; primary = dy; ortho = Math.abs(dx); }

          const score = primary + ortho * 2.2;
          if (score < bestScore) { bestScore = score; best = cand; }
        }

        if (best) {
          currentFocusEl = best;
          try { currentFocusEl.scrollIntoView({ behavior: 'smooth', block: 'nearest', inline: 'nearest' }); } catch (e) {}
          syncFocusRing(360);
          return JSON.stringify({ ok: true, mode: 'spatial', isSlider: isDraggableSlider(currentFocusEl), label: getReadableLabel(currentFocusEl) });
        }
        return JSON.stringify({ ok: false, mode: 'spatial', isSlider: isDraggableSlider(currentFocusEl), label: getReadableLabel(currentFocusEl) });
      }

      // ---------- Full-Screen Camera Viewer & Mute Toggle ----------
      function findDeepVideoIn(root) {
        let vid = null;
        if (!root) return null;
        if ((root.tagName || '').toUpperCase() === 'VIDEO') return root;
        walkShadowTree(root.shadowRoot || root, function(el) {
          if (!vid && (el.tagName || '').toUpperCase() === 'VIDEO') vid = el;
        });
        return vid;
      }

      function openCameraFullScreen(cameraEl) {
        performNativeClick(cameraEl);
        setTimeout(function() {
          const dlg = findActiveDialog();
          let streamHost = null;
          if (dlg) {
            walkShadowTree(dlg.shadowRoot || dlg, function(el) {
              const t = (el.tagName || '').toUpperCase();
              if (!streamHost && (CAMERA_TAGS.has(t) || t === 'VIDEO')) streamHost = el;
            });
          }
          if (!streamHost) {
            if (CAMERA_TAGS.has((cameraEl.tagName || '').toUpperCase()) || (cameraEl.tagName || '').toUpperCase() === 'VIDEO') {
              streamHost = cameraEl;
            } else {
              walkShadowTree(cameraEl.shadowRoot || cameraEl, function(el) {
                const t = (el.tagName || '').toUpperCase();
                if (!streamHost && (CAMERA_TAGS.has(t) || t === 'VIDEO' || t === 'IMG')) streamHost = el;
              });
            }
          }
          if (!streamHost) return;
          if (fullScreenCamOverlay) closeCameraFullScreen();

          const overlay = document.createElement('div');
          overlay.id = '__hatv_cam_fullscreen__';
          overlay.style.cssText = 'position:fixed;inset:0;width:100vw;height:100vh;background:#000;z-index:2147483640;display:flex;align-items:center;justify-content:center;';
          fullScreenOrigParent = streamHost.parentNode;
          fullScreenOrigNext = streamHost.nextSibling;
          fullScreenOrigStyle = streamHost.style.cssText || '';
          fullScreenStreamEl = streamHost;

          streamHost.style.cssText = 'width:100vw !important;height:100vh !important;max-width:100vw !important;max-height:100vh !important;object-fit:contain !important;display:block !important;';
          overlay.appendChild(streamHost);
          document.documentElement.appendChild(overlay);
          fullScreenCamOverlay = overlay;
          hideFocusRing();

          const vid = findDeepVideoIn(streamHost);
          if (vid) {
            vid.style.cssText = 'width:100vw !important;height:100vh !important;object-fit:contain !important;background:#000 !important;';
            try { vid.play(); } catch (e) {}
          }
        }, 420);
      }

      function closeCameraFullScreen() {
        if (!fullScreenCamOverlay) return false;
        try {
          if (fullScreenStreamEl && fullScreenOrigParent) {
            fullScreenStreamEl.style.cssText = fullScreenOrigStyle;
            if (fullScreenOrigNext && fullScreenOrigNext.parentNode === fullScreenOrigParent) {
              fullScreenOrigParent.insertBefore(fullScreenStreamEl, fullScreenOrigNext);
            } else {
              fullScreenOrigParent.appendChild(fullScreenStreamEl);
            }
          }
        } catch (e) {}
        try { fullScreenCamOverlay.remove(); } catch (e) {}
        fullScreenCamOverlay = null;
        fullScreenStreamEl = null;
        fullScreenOrigParent = null;
        fullScreenOrigNext = null;
        return true;
      }

      function toggleCameraMute() {
        let vid = fullScreenStreamEl ? findDeepVideoIn(fullScreenStreamEl) : null;
        if (!vid) {
          const dlg = findActiveDialog();
          if (dlg) vid = findDeepVideoIn(dlg);
        }
        if (!vid) {
          walkShadowTree(document.documentElement, function(el) {
            if (!vid && (el.tagName || '').toUpperCase() === 'VIDEO' && isVisible(el)) vid = el;
          });
        }
        if (!vid) return JSON.stringify({ ok: false, muted: true, message: '当前画面无音频轨道' });
        vid.muted = !vid.muted;
        if (!vid.muted) {
          vid.volume = 1.0;
          try { vid.play(); } catch (e) {}
        }
        return JSON.stringify({ ok: true, muted: vid.muted, message: vid.muted ? '监控画面已静音' : '监控声音已开启' });
      }

      function dispatchHoldOrMoreInfo(target) {
        if (!target) return false;
        if (fireMoreInfoFor(target)) return true;
        const r = target.getBoundingClientRect();
        const x = r.left + r.width * 0.5;
        const y = r.top + r.height * 0.5;
        const baseInit = { bubbles: true, cancelable: true, composed: true, view: window, clientX: x, clientY: y, button: 0, buttons: 1 };
        try { target.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true }, baseInit))); } catch (e) {}
        target.dispatchEvent(new MouseEvent('mousedown', baseInit));
        setTimeout(function() {
          try { target.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true, buttons: 0 }, baseInit))); } catch (e) {}
          target.dispatchEvent(new MouseEvent('mouseup', Object.assign({}, baseInit, { buttons: 0 })));
        }, 620);
        return true;
      }

      // ---------- DOM-Native Desktop Mouse Cursor (Exact 0px Offset!) ----------
      function ensureDomCursor() {
        let el = document.getElementById('__hatv_cursor__');
        if (!el && document.documentElement) {
          el = document.createElement('div');
          el.id = '__hatv_cursor__';
          el.style.cssText = [
            'position: fixed',
            'left: 0px',
            'top: 0px',
            'width: 30px',
            'height: 38px',
            'pointer-events: none',
            'z-index: 2147483647',
            'display: none',
            'will-change: transform',
            'filter: drop-shadow(0 2px 4px rgba(0,0,0,0.65))'
          ].join(';');
          // Crisp macOS-style arrow whose exact tip sits at (0, 0)
          el.innerHTML = '<svg width="30" height="38" viewBox="0 0 30 38" xmlns="http://www.w3.org/2000/svg"><path d="M1 1 L1 30 L9 23 L15 35 L20 32 L14 20 L25 19 Z" fill="#111111" stroke="#FFFFFF" stroke-width="2.2" stroke-linejoin="round"/></svg>';
          document.documentElement.appendChild(el);
        }
        return el;
      }

      function ensureCursorHoverBox() {
        let el = document.getElementById('__hatv_cursor_hover__');
        if (!el && document.documentElement) {
          el = document.createElement('div');
          el.id = '__hatv_cursor_hover__';
          el.style.cssText = [
            'position: fixed',
            'pointer-events: none',
            'z-index: 2147483645',
            'border-radius: 10px',
            'border: 2.5px solid rgba(24, 188, 242, 0.85)',
            'background: rgba(24, 188, 242, 0.10)',
            'box-sizing: border-box',
            'display: none',
            'transition: left 0.06s linear, top 0.06s linear, width 0.06s linear, height 0.06s linear'
          ].join(';');
          document.documentElement.appendChild(el);
        }
        return el;
      }

      function flashDomCursorRipple(x, y) {
        if (!document.documentElement) return;
        let rp = document.getElementById('__hatv_cursor_ripple__');
        if (!rp) {
          rp = document.createElement('div');
          rp.id = '__hatv_cursor_ripple__';
          rp.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483646;width:28px;height:28px;margin-left:-14px;margin-top:-14px;border-radius:50%;border:3px solid #18BCF2;background:rgba(24,188,242,0.25);transition:transform 0.22s ease-out,opacity 0.22s ease-out;';
          document.documentElement.appendChild(rp);
        }
        rp.style.transition = 'none';
        rp.style.left = x + 'px';
        rp.style.top = y + 'px';
        rp.style.transform = 'scale(0.45)';
        rp.style.opacity = '1';
        void rp.offsetWidth;
        rp.style.transition = 'transform 0.22s ease-out,opacity 0.22s ease-out';
        rp.style.transform = 'scale(1.55)';
        rp.style.opacity = '0';
      }

      function resolveClickTargetAt(x, y) {
        const leaf = deepElementFromPoint(x, y);
        if (!leaf) return { leaf: null, target: null };
        const NATIVE_CLICK_TAGS = new Set([
          'A', 'BUTTON', 'INPUT', 'SELECT', 'TEXTAREA',
          'HA-ICON-BUTTON', 'HA-BUTTON', 'HA-SWITCH', 'HA-CONTROL-SWITCH',
          'HA-MD-LIST-ITEM', 'HA-LIST-ITEM', 'HA-LIST-ITEM-BUTTON', 'MD-LIST-ITEM',
          'HA-TAB-GROUP-TAB', 'PAPER-TAB', 'SL-TAB', 'HA-TAB',
          'HA-CONTROL-BUTTON', 'HA-CHIP'
        ]);
        let nativeTarget = null;
        let probe = leaf;
        for (let i = 0; i < 6 && probe; i++) {
          const pt = (probe.tagName || '').toUpperCase();
          const pr = (probe.getAttribute && probe.getAttribute('role') || '').toLowerCase();
          if (NATIVE_CLICK_TAGS.has(pt) || pr === 'button' || pr === 'tab' || pr === 'link' || pr === 'switch' || isDraggableSlider(probe) || isCameraElement(probe) || isSidebarToggleEl(probe)) {
            nativeTarget = probe;
            break;
          }
          probe = probe.parentElement || (probe.getRootNode && probe.getRootNode().host);
        }
        if (nativeTarget) return { leaf: leaf, target: nativeTarget };
        const nearest = findNearestClickable(leaf);
        if (nearest && nearest !== leaf && isInteractiveElement(nearest)) {
          return { leaf: leaf, target: nearest };
        }
        let htmlProbe = leaf;
        let guard = 0;
        while (htmlProbe && typeof htmlProbe.click !== 'function' && guard < 8) {
          guard++;
          htmlProbe = htmlProbe.parentElement || (htmlProbe.getRootNode && htmlProbe.getRootNode().host);
        }
        return { leaf: leaf, target: htmlProbe || leaf };
      }

      function updateCursorHoverHighlight() {
        const box = ensureCursorHoverBox();
        if (!box || !cursorActive) return;
        const resolved = resolveClickTargetAt(cursorX, cursorY);
        const t = resolved.target;
        if (t && isInteractiveElement(t)) {
          const r = t.getBoundingClientRect();
          if (r.width >= 8 && r.height >= 4 && r.width < window.innerWidth * 0.88 && r.height < window.innerHeight * 0.85) {
            box.style.left = Math.max(0, r.left - 3) + 'px';
            box.style.top = Math.max(0, r.top - 3) + 'px';
            box.style.width = (r.width + 6) + 'px';
            box.style.height = (r.height + 6) + 'px';
            box.style.display = 'block';
            return;
          }
        }
        box.style.display = 'none';
      }

      // ---------- Non-WebRTC Camera Fallback (Fixes blank MJPEG / frigate-card on tvOS WKWebView) ----------
      function getHassObject() {
        const ha = document.querySelector('home-assistant');
        return ha && ha.hass ? ha.hass : null;
      }

      function extractCameraEntityFromCard(card) {
        if (!card) return null;
        const cfg = card._config || card.config;
        if (cfg) {
          if (typeof cfg.entity === 'string' && cfg.entity.indexOf('camera.') === 0) return cfg.entity;
          if (typeof cfg.camera_image === 'string' && cfg.camera_image.indexOf('camera.') === 0) return cfg.camera_image;
          if (Array.isArray(cfg.cameras) && cfg.cameras.length > 0 && cfg.cameras[0] && cfg.cameras[0].camera_entity) {
            return cfg.cameras[0].camera_entity;
          }
        }
        return null;
      }

      function repairBlankCameras() {
        const hass = getHassObject();
        if (!hass || !hass.states) return;
        const ts = Date.now();

        walkShadowTree(document.documentElement, function(el) {
          const tag = (el.tagName || '').toUpperCase();

          // 1. Replace stuck/blank MJPEG <img src="/api/camera_proxy_stream/..."> with live JPEG snapshot
          if (tag === 'IMG' && el.src && el.src.indexOf('/api/camera_proxy_stream/') !== -1) {
            if (!el.complete || el.naturalWidth === 0 || el.dataset.hatvMjpegFallback === '1') {
              const base = el.src.replace('/api/camera_proxy_stream/', '/api/camera_proxy/').replace(/&_hatv=\d+/, '');
              el.dataset.hatvMjpegFallback = '1';
              el.src = base + (base.indexOf('?') === -1 ? '?' : '&') + '_hatv=' + ts;
            }
            return;
          }

          // 2. For frigate-card / picture-entity-card / picture-glance-card with no active video or loaded img:
          //    inject a clean auto-refreshing JPEG snapshot (never touches working WebRTC <video>!)
          if (tag === 'FRIGATE-CARD' || tag === 'ADVANCED-CAMERA-CARD' || tag === 'HUI-PICTURE-ENTITY-CARD' || tag === 'HUI-PICTURE-GLANCE-CARD') {
            const entityId = extractCameraEntityFromCard(el);
            if (!entityId) return;
            const st = hass.states[entityId];
            const pic = st && st.attributes && st.attributes.entity_picture;
            if (!pic) return;

            let hasLiveVideo = false;
            let hasLoadedNativeImg = false;
            walkShadowTree(el.shadowRoot || el, function(child) {
              const ct = (child.tagName || '').toUpperCase();
              if (ct === 'VIDEO' && child.videoWidth > 0 && child.readyState >= 2) hasLiveVideo = true;
              if (ct === 'IMG' && !child.dataset.hatvCamFallback && child.complete && child.naturalWidth > 40) {
                const src = child.src || '';
                if (src.indexOf('camera_proxy') !== -1 && src.indexOf('camera_proxy_stream') === -1) {
                  hasLoadedNativeImg = true;
                }
              }
            });

            const hostRoot = el.shadowRoot || el;
            const existing = hostRoot.querySelector('img[data-hatv-cam-fallback="1"]');
            if (hasLiveVideo || hasLoadedNativeImg) {
              if (existing) existing.remove();
              return;
            }

            const snapUrl = pic + (pic.indexOf('?') === -1 ? '?' : '&') + '_hatv=' + ts;
            if (existing) {
              existing.src = snapUrl;
            } else {
              const img = document.createElement('img');
              img.setAttribute('data-hatv-cam-fallback', '1');
              img.src = snapUrl;
              img.style.cssText = 'display:block;width:100%;aspect-ratio:16/9;object-fit:cover;border-radius:12px;background:#0a0e18;cursor:pointer;';
              hostRoot.appendChild(img);
            }
          }
        });
      }

      if (!window.__HATV_CAM_TIMER__) {
        window.__HATV_CAM_TIMER__ = setInterval(function() {
          try { repairBlankCameras(); } catch (e) {}
        }, 1500);
        setTimeout(function() { try { repairBlankCameras(); } catch (e) {} }, 900);
      }

      // ---------- Public Controller API on window.__HATV__ (v9) ----------
      window.__HATV__ = {
        version: 9,

        // Hold-to-adjust slider preview step (delta: -1 left, +1 right; stepPct: e.g. 5)
        sliderPreviewStep: function(delta, stepPct) {
          if (!currentFocusEl || !currentFocusEl.isConnected || !isDraggableSlider(currentFocusEl)) {
            return JSON.stringify({ ok: false });
          }
          if (sliderPreviewEl !== currentFocusEl || sliderPreviewVal === null) {
            const st = readSliderState(currentFocusEl);
            sliderPreviewEl = currentFocusEl;
            sliderPreviewMin = st.min;
            sliderPreviewMax = st.max;
            sliderPreviewVal = st.cur;
          }
          const span = Math.max(1, sliderPreviewMax - sliderPreviewMin);
          const step = Math.max(1, span * ((stepPct || 5) / 100.0));
          sliderPreviewVal = Math.max(sliderPreviewMin, Math.min(sliderPreviewMax, sliderPreviewVal + delta * step));
          const label = applySliderVisualPreview(sliderPreviewEl, sliderPreviewVal, sliderPreviewMin, sliderPreviewMax);
          syncFocusRing(200);
          return JSON.stringify({ ok: true, label: label });
        },

        // Commit final previewed value ONCE on Left/Right button release!
        sliderCommit: function() {
          if (!sliderPreviewEl || sliderPreviewVal === null) {
            return JSON.stringify({ ok: false });
          }
          const el = sliderPreviewEl;
          const val = sliderPreviewVal;
          const min = sliderPreviewMin;
          const max = sliderPreviewMax;
          sliderPreviewEl = null;
          sliderPreviewVal = null;
          const label = commitSliderFinalValue(el, val, min, max);
          syncFocusRing(300);
          return JSON.stringify({ ok: true, label: label });
        },

        dpad: function(dir) {
          const hasDlg = !!findActiveDialog();

          if (dir === 'up' || dir === 'down') {
            const delta = dir === 'down' ? 1 : -1;
            const targets = collectTargets(false);
            if (!targets.length) {
              hideFocusRing();
              currentFocusEl = null;
              return JSON.stringify({ ok: false, isSlider: false, hasDialog: hasDlg, label: '当前页面无可交互控件' });
            }
            let idx = currentFocusEl ? targets.indexOf(currentFocusEl) : -1;
            if (idx === -1) idx = delta > 0 ? 0 : targets.length - 1;
            else idx = (idx + delta + targets.length) % targets.length;

            currentFocusEl = targets[idx];
            sliderPreviewEl = null;
            sliderPreviewVal = null;
            try { currentFocusEl.scrollIntoView({ behavior: 'smooth', block: 'center', inline: 'nearest' }); } catch (e) {}
            syncFocusRing(460);

            const slider = isDraggableSlider(currentFocusEl);
            const cam = isCameraElement(currentFocusEl);
            const suffix = slider ? ' · 按住左右键连续调节' : (cam ? ' · 确认键全屏' : '');
            return JSON.stringify({
              ok: true,
              action: 'focus',
              isSlider: slider,
              hasDialog: hasDlg,
              label: getReadableLabel(currentFocusEl) + ' (' + (idx + 1) + '/' + targets.length + ')' + suffix
            });
          }

          // Left / Right in D-Pad Mode ALWAYS switches top Lovelace tabs (never enters sidebar or header!)
          if (hasDlg) {
            return JSON.stringify({ ok: false, isSlider: false, hasDialog: true, label: '弹窗内请使用上下键选择' });
          }

          const tabs = findLovelaceTabs();
          if (tabs.length <= 1) {
            return JSON.stringify({ ok: false, isSlider: false, hasDialog: false, label: '当前仅 1 个标签页' });
          }

          const curIdx = getActiveTabIndex(tabs);
          if (dir === 'left') {
            if (curIdx <= 0) {
              return JSON.stringify({ ok: false, isSlider: false, hasDialog: false, label: '已在最左侧标签页' });
            }
            const prevIdx = curIdx - 1;
            const prevTab = tabs[prevIdx];
            performNativeClick(prevTab);
            currentFocusEl = null;
            hideFocusRing();
            setTimeout(function() { window.__HATV__.dpad('down'); }, 320);
            return JSON.stringify({ ok: true, action: 'tab', isSlider: false, hasDialog: false, label: '标签页：' + (getReadableLabel(prevTab) || ('第 ' + (prevIdx + 1) + ' 页')) });
          }

          if (dir === 'right') {
            if (curIdx >= tabs.length - 1) {
              return JSON.stringify({ ok: false, isSlider: false, hasDialog: false, label: '已在最右侧标签页' });
            }
            const nextIdx = curIdx + 1;
            const nextTab = tabs[nextIdx];
            performNativeClick(nextTab);
            currentFocusEl = null;
            hideFocusRing();
            setTimeout(function() { window.__HATV__.dpad('down'); }, 320);
            return JSON.stringify({ ok: true, action: 'tab', isSlider: false, hasDialog: false, label: '标签页：' + (getReadableLabel(nextTab) || ('第 ' + (nextIdx + 1) + ' 页')) });
          }

          return JSON.stringify({ ok: false, isSlider: false, hasDialog: hasDlg });
        },

        clickFocused: function() {
          if (fullScreenCamOverlay) return toggleCameraMute();
          if (!currentFocusEl || !currentFocusEl.isConnected) {
            const r = JSON.parse(this.dpad('down'));
            if (!r.ok) return JSON.stringify({ ok: false, isTextInput: false });
          }
          const target = currentFocusEl;
          const menuBtn = findMenuButton();

          if (isSidebarToggleEl(target)) {
            const willOpen = toggleSidebarReliably();
            setTimeout(function() {
              currentFocusEl = null;
              if (willOpen) window.__HATV__.dpad('down');
              else hideFocusRing();
            }, 260);
            return JSON.stringify({ ok: true, isTextInput: false, label: willOpen ? '已展开侧边栏' : '已收起侧边栏' });
          }

          if (isCameraElement(target)) {
            openCameraFullScreen(target);
            return JSON.stringify({ ok: true, isCameraFullScreen: true, label: getReadableLabel(target) });
          }

          const wasOpen = isSidebarExpanded();
          performNativeClick(target);
          setTimeout(function() {
            const nowOpen = isSidebarExpanded();
            if (wasOpen && !nowOpen) {
              currentFocusEl = null;
              hideFocusRing();
            } else {
              syncFocusRing(320);
            }
          }, 260);

          if (isTextInput(target)) {
            lastInputEl = target;
            return JSON.stringify({
              ok: true, isTextInput: true,
              value: target.value || '',
              placeholder: target.getAttribute('placeholder') || target.getAttribute('aria-label') || ''
            });
          }
          return JSON.stringify({ ok: true, isTextInput: false, label: getReadableLabel(target) });
        },

        holdFocused: function() {
          if (fullScreenCamOverlay) return JSON.stringify({ ok: false });
          if (!currentFocusEl || !currentFocusEl.isConnected) return JSON.stringify({ ok: false });
          dispatchHoldOrMoreInfo(currentFocusEl);
          setTimeout(function() {
            if (findActiveDialog()) {
              currentFocusEl = null;
              window.__HATV__.dpad('down');
            }
          }, 420);
          return JSON.stringify({ ok: true, label: getReadableLabel(currentFocusEl) });
        },

        // ---------- DOM-Native Desktop Mouse Cursor (Exact 0px Offset!) ----------
        enterCursorMode: function() {
          cursorActive = true;
          hideFocusRing();
          cursorX = Math.max(16, Math.min(window.innerWidth - 16, cursorX || Math.round(window.innerWidth * 0.5)));
          cursorY = Math.max(16, Math.min(window.innerHeight - 16, cursorY || Math.round(window.innerHeight * 0.5)));
          const cur = ensureDomCursor();
          if (cur) {
            cur.style.display = 'block';
            cur.style.transform = 'translate3d(' + cursorX + 'px,' + cursorY + 'px,0)';
          }
          updateCursorHoverHighlight();
        },

        exitCursorMode: function() {
          cursorActive = false;
          const cur = document.getElementById('__hatv_cursor__');
          if (cur) cur.style.display = 'none';
          const box = document.getElementById('__hatv_cursor_hover__');
          if (box) box.style.display = 'none';
          if (currentFocusEl && currentFocusEl.isConnected) {
            syncFocusRing(280);
          }
        },

        // Move DOM cursor by relative delta (dx, dy) in CSS pixels
        cmDelta: function(dx, dy) {
          if (!cursorActive) this.enterCursorMode();
          const maxW = Math.max(100, window.innerWidth - 2);
          const maxH = Math.max(100, window.innerHeight - 2);
          cursorX = Math.max(1, Math.min(maxW, cursorX + dx));
          cursorY = Math.max(1, Math.min(maxH, cursorY + dy));

          const cur = ensureDomCursor();
          if (cur) {
            cur.style.display = 'block';
            cur.style.transform = 'translate3d(' + cursorX.toFixed(1) + 'px,' + cursorY.toFixed(1) + 'px,0)';
          }

          const el = deepElementFromPoint(cursorX, cursorY);
          if (el) {
            const mv = { bubbles: true, composed: true, view: window, clientX: cursorX, clientY: cursorY, buttons: 0 };
            try { el.dispatchEvent(new PointerEvent('pointermove', Object.assign({ pointerId: 1, pointerType: 'mouse' }, mv))); } catch (e) {}
            el.dispatchEvent(new MouseEvent('mousemove', mv));
          }

          if (!cursorHoverTimer) {
            cursorHoverTimer = requestAnimationFrame(function() {
              cursorHoverTimer = 0;
              updateCursorHoverHighlight();
            });
          }

          const edge = 56;
          if (cursorY < edge) {
            const sc = findBestScrollContainer();
            if (sc) sc.scrollTop -= 24;
          } else if (cursorY > window.innerHeight - edge) {
            const sc = findBestScrollContainer();
            if (sc) sc.scrollTop += 24;
          }
        },

        // Click at the EXACT DOM cursor tip (cursorX, cursorY)
        cursorClick: function() {
          if (fullScreenCamOverlay) return toggleCameraMute();
          const x = cursorX;
          const y = cursorY;
          flashDomCursorRipple(x, y);

          const resolved = resolveClickTargetAt(x, y);
          const leaf = resolved.leaf;
          const target = resolved.target;
          if (!leaf || !target) {
            return JSON.stringify({ ok: false, isTextInput: false, hasDialog: !!findActiveDialog(), label: '未命中元素' });
          }

          // 1. Exact click on <input type="range"> (.lt-slider etc.)
          if (isRangeInput(leaf) || isRangeInput(target)) {
            const inp = isRangeInput(leaf) ? leaf : target;
            const r = inp.getBoundingClientRect();
            const ratio = r.width > 0 ? Math.max(0, Math.min(1, (x - r.left) / r.width)) : 0.5;
            const min = Number(inp.min || 0);
            const max = Number(inp.max || 100);
            const val = Math.round(min + ratio * (max - min));
            inp.value = String(val);
            inp.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
            inp.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
            return JSON.stringify({ ok: true, isTextInput: false, hasDialog: !!findActiveDialog(), label: getReadableLabel(inp) });
          }

          // 3. Exact click on JiaCoverCard #winBox
          if (isJiaCoverBox(target) || isJiaCoverBox(leaf)) {
            const box = isJiaCoverBox(target) ? target : leaf;
            try {
              box.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, composed: true, pointerId: 1, clientX: x, clientY: y }));
              box.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, composed: true, pointerId: 1, clientX: x, clientY: y }));
            } catch (e) {}
            return JSON.stringify({ ok: true, isTextInput: false, hasDialog: !!findActiveDialog(), label: getReadableLabel(box) });
          }

          // 4. Camera card click -> full-screen camera
          if (isCameraElement(target)) {
            openCameraFullScreen(target);
            return JSON.stringify({ ok: true, isCameraFullScreen: true, hasDialog: !!findActiveDialog(), label: getReadableLabel(target) });
          }

          // 5. True native click on the exact resolved element under the arrow tip!
          performNativeClick(target, x, y);
          setTimeout(updateCursorHoverHighlight, 220);

          if (isTextInput(target)) {
            lastInputEl = target;
            return JSON.stringify({
              ok: true, isTextInput: true, hasDialog: !!findActiveDialog(),
              value: target.value || '',
              placeholder: target.getAttribute('placeholder') || target.getAttribute('aria-label') || ''
            });
          }
          return JSON.stringify({ ok: true, isTextInput: false, hasDialog: !!findActiveDialog(), label: '点击：' + getReadableLabel(target) });
        },

        cursorHold: function() {
          const x = cursorX;
          const y = cursorY;
          flashDomCursorRipple(x, y);
          const resolved = resolveClickTargetAt(x, y);
          const target = resolved.target || resolved.leaf;
          if (!target) return JSON.stringify({ ok: false, hasDialog: !!findActiveDialog() });
          dispatchHoldOrMoreInfo(target);
          return JSON.stringify({ ok: true, hasDialog: true, label: getReadableLabel(target) });
        },

        toggleCameraMute: function() {
          return toggleCameraMute();
        },

        closeTopDialogOrBack: function() {
          if (closeCameraFullScreen()) {
            const dlg = findActiveDialog();
            if (dlg) {
              dlg.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
              window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
            }
            return 'camera_closed';
          }
          const dlg = findActiveDialog();
          if (dlg) {
            let closeBtn = null;
            walkShadowTree(dlg.shadowRoot || dlg, function(el) {
              if (closeBtn) return;
              const label = ((el.getAttribute && (el.getAttribute('aria-label') || el.getAttribute('title'))) || '').toLowerCase();
              const attr = el.hasAttribute && (el.hasAttribute('dialogAction') || el.getAttribute('data-dialog') === 'close');
              if (attr || label.indexOf('close') !== -1 || label.indexOf('关闭') !== -1) {
                if (isVisible(el)) closeBtn = el;
              }
            });
            if (closeBtn) performNativeClick(closeBtn);
            else {
              dlg.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
              window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
            }
            currentFocusEl = null;
            hideFocusRing();
            return 'dialog_closed';
          }
          // Menu/Exit is NO LONGER tied to the sidebar — only closes camera or open HA dialog.
          return 'none';
        },

        toggleSidebar: function() {
          const willOpen = toggleSidebarReliably();
          return willOpen ? 'opened' : 'closed';
        },

        setZoom: function(scale) {
          if (document.documentElement) {
            document.documentElement.style.zoom = String(scale);
          }
          syncFocusRing(200);
        },

        setTextInputValue: function(value) {
          const el = lastInputEl || document.activeElement;
          if (!el) return;
          try {
            const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
            const setter = Object.getOwnPropertyDescriptor(proto, 'value');
            if (setter && setter.set) setter.set.call(el, value);
            else el.value = value;
            el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
            el.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
          } catch (e) {}
        }
      };
    })();
    """#

    static func jsStringLiteral(_ raw: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [raw]),
           let arr = String(data: data, encoding: .utf8),
           arr.count >= 2 {
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }
}
