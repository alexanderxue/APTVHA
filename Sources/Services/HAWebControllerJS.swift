//
//  HAWebControllerJS.swift
//  HomeAssistantTV
//
//  Precision JavaScript engine (v4) tailored for Home Assistant Lovelace on Apple TV,
//  including dedicated support for custom cards (jia-lights-card 5px .lt-slider,
//  jia-cover-card #winBox drag, jia-device-card, webrtc-camera, frigate-card,
//  button-card, mushroom cards, and standard HA Tile/Slider components).
//

import Foundation

enum HAWebControllerJS {

    // MARK: - DocumentStart Auto-Auth & Collapsed Sidebar Bootstrap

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
            // Start with sidebar collapsed cleanly (keeping default safe-area framing)
            window.localStorage.setItem('dockedSidebar', '"always_hidden"');
          } catch (e) {}
        })();
        """
    }

    // MARK: - Full Shadow-DOM Remote & Desktop Mouse Runtime (v4)

    static let runtimeScript: String = #"""
    (function() {
      if (window.__HATV__ && window.__HATV__.version === 4) return;

      const INTERACTIVE_TAGS = new Set([
        'BUTTON', 'A', 'INPUT', 'SELECT', 'TEXTAREA',
        'HA-ICON-BUTTON', 'HA-BUTTON', 'HA-SWITCH', 'HA-CONTROL-SWITCH',
        'HA-CONTROL-BUTTON', 'HA-CONTROL-SLIDER', 'HA-SLIDER', 'MD-SLIDER',
        'HA-CONTROL-CIRCULAR-SLIDER', 'HA-TILE-ICON', 'HA-TILE-INFO',
        'HA-CHIP', 'HA-ASSIST-CHIP', 'HA-MENU-BUTTON', 'HA-LIST-ITEM',
        'MD-LIST-ITEM', 'PAPER-ICON-BUTTON', 'PAPER-ITEM', 'PAPER-TAB',
        'SL-TAB', 'HA-TAB', 'HUI-GENERIC-ENTITY-ROW', 'MWC-BUTTON',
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
      let fullScreenCamOverlay = null;
      let fullScreenOrigParent = null;
      let fullScreenOrigNext = null;
      let fullScreenOrigStyle = '';
      let fullScreenStreamEl = null;

      // ---------- Focus Ring (D-Pad Mode ONLY; never shown in Cursor Mode!) ----------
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
                // Give ultra-thin 5px sliders (like .lt-slider) generous vertical highlight padding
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
          if (el.id === '__hatv_focus_ring__' || el.id === '__hatv_cam_fullscreen__') continue;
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
        // Allow thin horizontal range sliders (e.g., JiaLightsCard .lt-slider has height: 5px!)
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

        // Custom Jia cards & generic HA clickable attributes/classes
        if (
          el.hasAttribute('data-toggle') ||
          el.hasAttribute('data-more') ||
          el.hasAttribute('data-sub') ||
          el.hasAttribute('data-scene-idx') ||
          el.hasAttribute('data-entity') ||
          el.hasAttribute('data-pos') ||
          el.hasAttribute('data-act')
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

      // Extract Home Assistant entityId for instant native more-info popup on long-press!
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
        const target = ha || window;
        target.dispatchEvent(new CustomEvent('hass-more-info', {
          bubbles: true,
          composed: true,
          detail: { entityId: entityId }
        }));
        return true;
      }

      // ---------- Structural Finders (Sidebar / Drawer / Menu Button / Dialog / Tabs) ----------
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

      function isSidebarExpanded() {
        const drawer = findDrawer();
        if (drawer) {
          if (drawer.open === true || drawer.hasAttribute('open')) return true;
        }
        let expanded = false;
        walkShadowTree(document.documentElement, function(el) {
          if ((el.tagName || '').toUpperCase() === 'HA-SIDEBAR') {
            const r = el.getBoundingClientRect();
            // Sidebar is genuinely open when its right edge is well inside the viewport
            if (r.width >= 100 && r.right >= 100 && r.left >= -20) {
              expanded = true;
            }
          }
        });
        return expanded;
      }

      function toggleSidebarReliably() {
        const wasOpen = isSidebarExpanded();
        const main = findHomeAssistantMain();
        const drawer = findDrawer();
        const menuBtn = findMenuButton();

        // 1. Click the inner ha-icon-button inside ha-menu-button if present
        if (menuBtn) {
          const innerBtn = menuBtn.shadowRoot && menuBtn.shadowRoot.querySelector('ha-icon-button, button');
          if (innerBtn) {
            dispatchTap(innerBtn);
          }
          menuBtn.dispatchEvent(new CustomEvent('hass-toggle-menu', { bubbles: true, composed: true }));
        }

        // 2. Also fire hass-toggle-menu directly on home-assistant-main
        if (main) {
          main.dispatchEvent(new CustomEvent('hass-toggle-menu', { bubbles: true, composed: true }));
        }

        // 3. Verify after 80ms; if HA's drawer still didn't flip (e.g. narrow/always_hidden quirk),
        //    drive ha-drawer.open & main._drawerOpen directly!
        setTimeout(function() {
          if (isSidebarExpanded() === wasOpen && drawer) {
            try {
              drawer.open = !wasOpen;
              if (!wasOpen) {
                drawer.setAttribute('open', '');
              } else {
                drawer.removeAttribute('open');
              }
            } catch (e) {}
          }
        }, 90);

        return !wasOpen;
      }

      function findMenuButton() {
        let btn = null;
        walkShadowTree(document.documentElement, function(el) {
          if (btn) return;
          if ((el.tagName || '').toUpperCase() === 'HA-MENU-BUTTON' && isVisible(el)) {
            btn = el;
          }
        });
        if (!btn) {
          const huiRoot = findHuiRoot();
          if (huiRoot && huiRoot.shadowRoot) {
            walkShadowTree(huiRoot.shadowRoot, function(el) {
              if (btn) return;
              const tag = (el.tagName || '').toUpperCase();
              if ((tag === 'HA-ICON-BUTTON' || tag === 'BUTTON') && isVisible(el)) {
                const r = el.getBoundingClientRect();
                if (r.left < 110 && r.top < 110) btn = el;
              }
            });
          }
        }
        return btn;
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
          const isTab = (tag === 'PAPER-TAB' || tag === 'SL-TAB' || tag === 'HA-TAB' || role === 'tab');
          if (isTab && isVisible(el) && !seen.has(el)) {
            const r = el.getBoundingClientRect();
            if (r.top < 150 && r.width >= 24 && r.height >= 20) {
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

      // ---------- Deep Scrollable Container Discovery (Fixes Touchpad Scroll!) ----------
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
          const oy = cs.overflowY;
          if (oy === 'auto' || oy === 'scroll' || oy === 'overlay') {
            // Prefer larger visible main/dialog scroll containers
            const area = r.width * r.height;
            if (area > bestScore) {
              bestScore = area;
              best = el;
            }
          }
        });

        if (best) return best;
        return document.scrollingElement || document.documentElement;
      }

      function scrollActiveViewBy(dx, dy) {
        const sc = findBestScrollContainer();
        if (sc) {
          const before = sc.scrollTop;
          sc.scrollTop = before + dy;
          if (dx) sc.scrollLeft = (sc.scrollLeft || 0) + dx;
          // If it didn't move (e.g., nested window scroll), also nudge window
          if (Math.abs(sc.scrollTop - before) < 0.5) {
            window.scrollBy(dx, dy);
          }
        } else {
          window.scrollBy(dx, dy);
        }
        if (currentFocusEl && currentFocusEl.isConnected) {
          syncFocusRing(160);
        }
      }

      // ---------- Target Collection ----------
      function collectTargets(includeAllScreenElements) {
        const dialog = findActiveDialog();
        let scopeRoot;
        if (dialog) {
          scopeRoot = dialog.shadowRoot || dialog;
        } else if (includeAllScreenElements) {
          scopeRoot = document.documentElement;
        } else {
          scopeRoot = findActiveViewContainer();
        }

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
          return tag === 'HA-TABS' || tag === 'SL-TAB-GROUP' || tag === 'PAPER-TABS' || tag === 'HA-SIDEBAR';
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
              // Always keep sliders or camera cards over plain wrappers
              if (isDraggableSlider(el) || (!isDraggableSlider(other) && (!isCameraElement(other) || isCameraElement(el)))) {
                deduped[j] = el;
              }
              replaced = true;
              break;
            }
          }
          if (!replaced) deduped.push(el);
        }

        // Drop outer HA-CARD wrapper if it encloses inner controls (unless it's a camera card!)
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

      // ---------- 2D Spatial Navigation (Sidebar Expanded) ----------
      function moveSpatial(dir) {
        const targets = collectTargets(true);
        if (!targets.length) {
          return JSON.stringify({ ok: false, label: '无可聚焦元素' });
        }
        if (!currentFocusEl || !currentFocusEl.isConnected || targets.indexOf(currentFocusEl) === -1) {
          currentFocusEl = targets[0];
          syncFocusRing(360);
          return JSON.stringify({ ok: true, mode: 'spatial', label: getReadableLabel(currentFocusEl) });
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

          const score = primary + ortho * 2.3;
          if (score < bestScore) { bestScore = score; best = cand; }
        }

        if (best) {
          currentFocusEl = best;
          try { currentFocusEl.scrollIntoView({ behavior: 'smooth', block: 'nearest', inline: 'nearest' }); } catch (e) {}
          syncFocusRing(360);
          return JSON.stringify({ ok: true, mode: 'spatial', label: getReadableLabel(currentFocusEl) });
        }
        return JSON.stringify({ ok: false, mode: 'spatial', label: getReadableLabel(currentFocusEl) });
      }

      // ---------- Specialized Dragging for JiaLightsCard, JiaCoverCard & HA Sliders ----------
      function dragSliderElement(el, delta) {
        // 1. JiaCoverCard #winBox (Custom animated curtain drag!)
        if (isJiaCoverBox(el)) {
          const host = el.getRootNode && el.getRootNode().host;
          const entityId = host && host._config && host._config.entity;
          const hass = host && host._hass;
          const curObj = (hass && entityId) ? hass.states[entityId] : null;
          const curPos = Number(
            host && host._dragPos != null
              ? host._dragPos
              : (curObj && curObj.attributes && curObj.attributes.current_position != null
                  ? curObj.attributes.current_position
                  : (curObj && curObj.state === 'open' ? 100 : 0))
          );
          const nextPos = Math.max(0, Math.min(100, Math.round(curPos + delta * 10)));

          // Simulate exact pointer drag on #winBox so the curtain drape animates immediately
          const rect = el.getBoundingClientRect();
          const mid = rect.left + rect.width * 0.5;
          const clientX = mid + (nextPos / 100.0) * (rect.width * 0.5);
          const clientY = rect.top + rect.height * 0.5;
          try {
            el.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, composed: true, pointerId: 1, clientX: clientX, clientY: clientY }));
            el.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, composed: true, pointerId: 1, clientX: clientX, clientY: clientY }));
          } catch (e) {
            if (hass && entityId) {
              hass.callService('cover', 'set_cover_position', { entity_id: entityId, position: nextPos });
            }
          }
          const title = (host && host._config && host._config.name) || '窗帘';
          return title + ' 开合度 ' + nextPos + '%';
        }

        // 2. Native <input type="range"> (including JiaLightsCard .lt-slider!)
        if (isRangeInput(el)) {
          const min = Number(el.min || 0);
          const max = Number(el.max || 100);
          const cur = Number(el.value || 0);
          const step = Number(el.step) > 1 ? Number(el.step) : Math.max(1, Math.round((max - min) / 10));
          const next = Math.max(min, Math.min(max, cur + delta * step));
          el.value = String(next);
          el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
          el.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
          return getReadableLabel(el);
        }

        // 3. Standard HA / Mushroom / Bubble sliders
        let sliderNode = el;
        if (el.shadowRoot) {
          const inner = el.shadowRoot.querySelector('[role="slider"], input[type="range"], ha-control-slider, ha-slider');
          if (inner) sliderNode = inner;
        }
        const key = delta > 0 ? 'ArrowRight' : 'ArrowLeft';
        const keyCode = delta > 0 ? 39 : 37;
        sliderNode.dispatchEvent(new KeyboardEvent('keydown', { key: key, code: key, keyCode: keyCode, bubbles: true, composed: true }));
        sliderNode.dispatchEvent(new KeyboardEvent('keyup', { key: key, code: key, keyCode: keyCode, bubbles: true, composed: true }));

        const min = Number(sliderNode.getAttribute('aria-valuemin') ?? sliderNode.min ?? 0);
        const max = Number(sliderNode.getAttribute('aria-valuemax') ?? sliderNode.max ?? 100);
        const rawCur = sliderNode.getAttribute('aria-valuenow') ?? sliderNode.value;
        const cur = (rawCur !== null && rawCur !== undefined && !isNaN(Number(rawCur))) ? Number(rawCur) : (min + max) * 0.5;
        const step = Number(sliderNode.step) || Math.max(1, (max - min) * 0.1);
        const nextVal = Math.min(max, Math.max(min, cur + delta * step));
        const ratio = max > min ? (nextVal - min) / (max - min) : 0.5;

        const r = sliderNode.getBoundingClientRect();
        if (r.width > 10 && r.height > 4) {
          const isVert = r.height > r.width * 1.4;
          const tapX = isVert ? (r.left + r.width * 0.5) : (r.left + r.width * ratio);
          const tapY = isVert ? (r.bottom - r.height * ratio) : (r.top + r.height * 0.5);
          dispatchTap(sliderNode, tapX, tapY);
        }
        if (typeof sliderNode.value !== 'undefined') {
          try {
            sliderNode.value = nextVal;
            sliderNode.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
            sliderNode.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
            sliderNode.dispatchEvent(new CustomEvent('value-changed', { detail: { value: nextVal }, bubbles: true, composed: true }));
          } catch (e) {}
        }
        return getReadableLabel(el) + ' · ' + Math.round(ratio * 100) + '%';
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
        // Trigger native HA tap (for picture-entity) OR directly mount stream element full-screen
        dispatchTap(cameraEl);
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
        }, 380);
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

      // ---------- Event Dispatch ----------
      function dispatchTap(target, clientX, clientY) {
        if (!target) return;
        const r = target.getBoundingClientRect();
        const x = (typeof clientX === 'number') ? clientX : (r.left + r.width * 0.5);
        const y = (typeof clientY === 'number') ? clientY : (r.top + r.height * 0.5);

        if (typeof target.focus === 'function') {
          try { target.focus({ preventScroll: true }); } catch (e) {}
        }
        const baseInit = {
          bubbles: true, cancelable: true, composed: true, view: window,
          clientX: x, clientY: y, screenX: x, screenY: y, button: 0, buttons: 1
        };
        try { target.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true }, baseInit))); } catch (e) {}
        target.dispatchEvent(new MouseEvent('mousedown', baseInit));
        try { target.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'mouse', isPrimary: true, buttons: 0 }, baseInit))); } catch (e) {}
        target.dispatchEvent(new MouseEvent('mouseup', Object.assign({}, baseInit, { buttons: 0 })));
        target.dispatchEvent(new MouseEvent('click', Object.assign({}, baseInit, { buttons: 0 })));
      }

      function dispatchHoldOrMoreInfo(target) {
        if (!target) return false;
        // 1. First try direct HA hass-more-info (instant for jia-lights-card, jia-cover-card, jia-device-card!)
        if (fireMoreInfoFor(target)) return true;
        // 2. Otherwise dispatch standard 620ms pointer hold for HA action-handler cards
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

      // ---------- Public Controller API on window.__HATV__ ----------
      window.__HATV__ = {
        version: 4,

        dpad: function(dir) {
          // 1. Slider focus takeover: Left/Right ALWAYS drags the focused slider / curtain box!
          if ((dir === 'left' || dir === 'right') && currentFocusEl && currentFocusEl.isConnected && isDraggableSlider(currentFocusEl)) {
            const label = dragSliderElement(currentFocusEl, dir === 'right' ? 1 : -1);
            syncFocusRing(280);
            return JSON.stringify({ ok: true, action: 'slider', label: label });
          }

          // 2. Sidebar Expanded -> full 2D spatial navigation across ALL screen elements
          if (isSidebarExpanded() && !findActiveDialog()) {
            return moveSpatial(dir);
          }

          // 3. Collapsed Sidebar Mode: Up/Down walks every panel button, slider & camera
          if (dir === 'up' || dir === 'down') {
            const delta = dir === 'down' ? 1 : -1;
            const targets = collectTargets(false);
            if (!targets.length) {
              hideFocusRing();
              currentFocusEl = null;
              return JSON.stringify({ ok: false, label: '当前页面无可交互控件' });
            }
            let idx = currentFocusEl ? targets.indexOf(currentFocusEl) : -1;
            if (idx === -1) idx = delta > 0 ? 0 : targets.length - 1;
            else idx = (idx + delta + targets.length) % targets.length;

            currentFocusEl = targets[idx];
            try { currentFocusEl.scrollIntoView({ behavior: 'smooth', block: 'center', inline: 'nearest' }); } catch (e) {}
            syncFocusRing(460);

            const slider = isDraggableSlider(currentFocusEl);
            const cam = isCameraElement(currentFocusEl);
            let suffix = slider ? ' · 左右键调节' : (cam ? ' · 确认键全屏' : '');
            return JSON.stringify({
              ok: true,
              action: 'focus',
              label: getReadableLabel(currentFocusEl) + ' (' + (idx + 1) + '/' + targets.length + ')' + suffix
            });
          }

          // Left/Right -> Switch top Lovelace tabs; leftmost + Left -> focus "Expand Sidebar" button
          const menuBtn = findMenuButton();
          const tabs = findLovelaceTabs();
          const focusedOnMenuBtn = (currentFocusEl && menuBtn && currentFocusEl === menuBtn);

          if (dir === 'left') {
            if (tabs.length === 0 || getActiveTabIndex(tabs) === 0) {
              if (menuBtn) {
                currentFocusEl = menuBtn;
                syncFocusRing(360);
                return JSON.stringify({ ok: true, action: 'sidebar_btn', label: '展开侧边栏（按确认键展开）' });
              }
              return JSON.stringify({ ok: false, label: '已在最左侧标签页' });
            }
            const prevIdx = getActiveTabIndex(tabs) - 1;
            const prevTab = tabs[prevIdx];
            dispatchTap(prevTab);
            if (typeof prevTab.click === 'function') { try { prevTab.click(); } catch (e) {} }
            currentFocusEl = null;
            hideFocusRing();
            setTimeout(function() { window.__HATV__.dpad('down'); }, 320);
            return JSON.stringify({ ok: true, action: 'tab', label: '标签页：' + (getReadableLabel(prevTab) || ('第 ' + (prevIdx + 1) + ' 页')) });
          }

          if (dir === 'right') {
            if (focusedOnMenuBtn) {
              currentFocusEl = null;
              return window.__HATV__.dpad('down');
            }
            if (tabs.length <= 1) return JSON.stringify({ ok: false, label: '当前仅 1 个标签页' });
            const curIdx = getActiveTabIndex(tabs);
            const nextIdx = Math.min(tabs.length - 1, curIdx + 1);
            if (nextIdx === curIdx) return JSON.stringify({ ok: false, label: '已在最右侧标签页' });
            const nextTab = tabs[nextIdx];
            dispatchTap(nextTab);
            if (typeof nextTab.click === 'function') { try { nextTab.click(); } catch (e) {} }
            currentFocusEl = null;
            hideFocusRing();
            setTimeout(function() { window.__HATV__.dpad('down'); }, 320);
            return JSON.stringify({ ok: true, action: 'tab', label: '标签页：' + (getReadableLabel(nextTab) || ('第 ' + (nextIdx + 1) + ' 页')) });
          }

          return JSON.stringify({ ok: false });
        },

        clickFocused: function() {
          if (fullScreenCamOverlay) return toggleCameraMute();
          if (!currentFocusEl || !currentFocusEl.isConnected) {
            const r = JSON.parse(this.dpad('down'));
            if (!r.ok) return JSON.stringify({ ok: false, isTextInput: false });
          }
          const target = currentFocusEl;
          const menuBtn = findMenuButton();

          // Special reliable sidebar toggle when clicking the Expand/Collapse Sidebar button!
          if ((menuBtn && target === menuBtn) || (target.tagName || '').toUpperCase() === 'HA-MENU-BUTTON') {
            const willOpen = toggleSidebarReliably();
            setTimeout(function() {
              currentFocusEl = null;
              if (willOpen) {
                window.__HATV__.dpad('down');
              } else {
                hideFocusRing();
              }
            }, 260);
            return JSON.stringify({ ok: true, isTextInput: false, label: willOpen ? '已展开侧边栏' : '已收起侧边栏' });
          }

          if (isCameraElement(target)) {
            openCameraFullScreen(target);
            return JSON.stringify({ ok: true, isCameraFullScreen: true, label: getReadableLabel(target) });
          }

          const wasOpen = isSidebarExpanded();
          dispatchTap(target);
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

        // ---------- Zero-Lag Pure Desktop Mouse Mode ----------
        enterCursorMode: function() {
          hideFocusRing();
        },

        exitCursorMode: function() {
          if (currentFocusEl && currentFocusEl.isConnected) {
            syncFocusRing(280);
          }
        },

        // Lightweight desktop pointer move (NO snapping focus box, pure mouse hover + edge scroll!)
        cm: function(x, y) {
          const el = deepElementFromPoint(x, y);
          if (el) {
            const mv = { bubbles: true, composed: true, view: window, clientX: x, clientY: y, buttons: 0 };
            try { el.dispatchEvent(new PointerEvent('pointermove', Object.assign({ pointerId: 1, pointerType: 'mouse' }, mv))); } catch (e) {}
            el.dispatchEvent(new MouseEvent('mousemove', mv));
          }
          const edge = 64;
          if (y < edge) scrollActiveViewBy(0, -20);
          else if (y > window.innerHeight - edge) scrollActiveViewBy(0, 20);
        },

        // Exact desktop mouse click anywhere on screen!
        cursorClick: function(x, y) {
          if (fullScreenCamOverlay) return toggleCameraMute();
          const leaf = deepElementFromPoint(x, y);
          if (!leaf) return JSON.stringify({ ok: false, isTextInput: false });

          // Check if user clicked the sidebar menu button
          let walk = leaf;
          for (let i = 0; i < 6 && walk; i++) {
            if ((walk.tagName || '').toUpperCase() === 'HA-MENU-BUTTON') {
              const willOpen = toggleSidebarReliably();
              return JSON.stringify({ ok: true, isTextInput: false, label: willOpen ? '已展开侧边栏' : '已收起侧边栏' });
            }
            walk = walk.parentElement || (walk.getRootNode && walk.getRootNode().host);
          }

          // Exact click on a range slider (.lt-slider etc.) sets value directly at clicked X!
          if (isRangeInput(leaf)) {
            const r = leaf.getBoundingClientRect();
            const ratio = r.width > 0 ? Math.max(0, Math.min(1, (x - r.left) / r.width)) : 0.5;
            const min = Number(leaf.min || 0);
            const max = Number(leaf.max || 100);
            const val = Math.round(min + ratio * (max - min));
            leaf.value = String(val);
            leaf.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
            leaf.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
            return JSON.stringify({ ok: true, isTextInput: false, label: getReadableLabel(leaf) });
          }

          // Exact click on JiaCoverCard #winBox sets curtain position at clicked X!
          let box = leaf;
          for (let i = 0; i < 4 && box; i++) {
            if (isJiaCoverBox(box)) {
              try {
                box.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, composed: true, pointerId: 1, clientX: x, clientY: y }));
                box.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, composed: true, pointerId: 1, clientX: x, clientY: y }));
              } catch (e) {}
              return JSON.stringify({ ok: true, isTextInput: false, label: getReadableLabel(box) });
            }
            box = box.parentElement;
          }

          // Camera click -> full-screen camera
          let camCheck = leaf;
          for (let i = 0; i < 6 && camCheck; i++) {
            if (isCameraElement(camCheck)) {
              openCameraFullScreen(camCheck);
              return JSON.stringify({ ok: true, isCameraFullScreen: true, label: getReadableLabel(camCheck) });
            }
            camCheck = camCheck.parentElement || (camCheck.getRootNode && camCheck.getRootNode().host);
          }

          // True desktop click right at the exact element under the mouse tip!
          dispatchTap(leaf, x, y);
          if (isTextInput(leaf)) {
            lastInputEl = leaf;
            return JSON.stringify({
              ok: true, isTextInput: true,
              value: leaf.value || '',
              placeholder: leaf.getAttribute('placeholder') || leaf.getAttribute('aria-label') || ''
            });
          }
          return JSON.stringify({ ok: true, isTextInput: false, label: getReadableLabel(leaf) });
        },

        // Long-press Play/Pause in Cursor Mode -> open fine-control more-info dialog at cursor!
        cursorHold: function(x, y) {
          const leaf = deepElementFromPoint(x, y);
          if (!leaf) return JSON.stringify({ ok: false });
          dispatchHoldOrMoreInfo(leaf);
          return JSON.stringify({ ok: true, label: getReadableLabel(leaf) });
        },

        toggleCameraMute: function() {
          return toggleCameraMute();
        },

        scrollBy: function(dx, dy) {
          scrollActiveViewBy(dx, dy);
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
            if (closeBtn) dispatchTap(closeBtn);
            else {
              dlg.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
              window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
            }
            currentFocusEl = null;
            hideFocusRing();
            return 'dialog_closed';
          }
          if (isSidebarExpanded()) {
            toggleSidebarReliably();
            currentFocusEl = null;
            hideFocusRing();
            return 'sidebar_closed';
          }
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
