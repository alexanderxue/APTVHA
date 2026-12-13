//
//  HAWebControllerJS.swift
//  HomeAssistantTV
//
//  Precision JavaScript engine for Home Assistant Lovelace on Apple TV:
//    1. Zero-margin full-bleed viewport (strips tvOS safe-area overscan padding)
//       and defaults sidebar to collapsed ("always_hidden") on the Home dashboard.
//    2. Collapsed-sidebar D-Pad mode:
//         - Up/Down: sequential focus across every interactive button/control & camera card
//         - Left/Right: switch top Lovelace tabs; pressing Left on leftmost tab focuses
//           the "Expand Sidebar" (ha-menu-button) control
//    3. Expanded-sidebar D-Pad mode:
//         - Up/Down/Left/Right: full 2D spatial navigation across every interactive element
//           on screen (sidebar items, top tabs, avatar/profile, settings, collapse button)
//    4. Slider focus takeover:
//         - When focused on any draggable slider/dial, Left/Right drags the slider value;
//           leaving the slider restores Left/Right navigation automatically.
//    5. Camera cards:
//         - All camera cards are focusable; clicking enters true full-screen camera view;
//           Mute/Select toggles video muted state; Menu exits full-screen cleanly.
//    6. Cursor mode (strictly mutually exclusive with D-Pad mode):
//         - Mouse-identical pointer move, hover highlight, edge scroll, click & hold.
//

import Foundation

enum HAWebControllerJS {

    // MARK: - DocumentStart Auto-Auth, Collapsed Sidebar & Zero-Margin Bootstrap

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
            // Start with sidebar collapsed so the Home ("家") dashboard sits edge-to-edge
            window.localStorage.setItem('dockedSidebar', '"always_hidden"');
          } catch (e) {}

          function applyZeroMargin() {
            try {
              if (document.head) {
                var vp = document.querySelector('meta[name="viewport"]');
                if (vp) {
                  vp.setAttribute('content', 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover');
                }
                if (!document.getElementById('__hatv_zero_margin_css__')) {
                  var st = document.createElement('style');
                  st.id = '__hatv_zero_margin_css__';
                  st.textContent = [
                    ':root, html, body, home-assistant {',
                    '  margin: 0 !important;',
                    '  padding: 0 !important;',
                    '  --safe-area-inset-top: 0px !important;',
                    '  --safe-area-inset-bottom: 0px !important;',
                    '  --safe-area-inset-left: 0px !important;',
                    '  --safe-area-inset-right: 0px !important;',
                    '  --app-drawer-width: 256px;',
                    '}',
                    'html, body { width: 100vw !important; height: 100vh !important; overflow: hidden !important; }'
                  ].join('\\n');
                  document.head.appendChild(st);
                }
              }
            } catch (e) {}
          }

          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', applyZeroMargin);
          } else {
            applyZeroMargin();
          }
        })();
        """
    }

    // MARK: - Full Shadow-DOM Remote & Cursor Runtime (v3)

    static let runtimeScript: String = #"""
    (function() {
      if (window.__HATV__ && window.__HATV__.version === 3) return;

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
        'HA-USER-BADGE'
      ]);

      const CAMERA_TAGS = new Set([
        'HUI-PICTURE-ENTITY-CARD', 'HUI-PICTURE-GLANCE-CARD',
        'HA-CAMERA-STREAM', 'HA-HLS-PLAYER', 'HA-WEB-RTC-PLAYER'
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

      // ---------- Zero-Margin Shadow DOM CSS Injector ----------
      function injectShadowZeroMargin() {
        const cssText = [
          ':host {',
          '  --safe-area-inset-top: 0px !important;',
          '  --safe-area-inset-bottom: 0px !important;',
          '  --safe-area-inset-left: 0px !important;',
          '  --safe-area-inset-right: 0px !important;',
          '}',
          '.header, app-header, .toolbar, .mdc-drawer, aside, ha-sidebar, #view {',
          '  padding-top: 0px !important;',
          '  padding-left: 0px !important;',
          '}'
        ].join('\n');

        walkShadowTree(document.documentElement, function(el) {
          if (!el.shadowRoot) return;
          const tag = (el.tagName || '').toUpperCase();
          if (tag === 'HOME-ASSISTANT' || tag === 'HOME-ASSISTANT-MAIN' || tag === 'HUI-ROOT' || tag === 'HA-DRAWER' || tag === 'HA-SIDEBAR') {
            if (!el.shadowRoot.getElementById('__hatv_shadow_zm__')) {
              const st = document.createElement('style');
              st.id = '__hatv_shadow_zm__';
              st.textContent = cssText;
              el.shadowRoot.appendChild(st);
            }
          }
        });
      }

      // ---------- Overlay Highlight Rings ----------
      function ensureRing(id, borderColor, bgColor, shadowColor) {
        let el = document.getElementById(id);
        if (!el && document.documentElement) {
          el = document.createElement('div');
          el.id = id;
          el.style.cssText = [
            'position: fixed',
            'pointer-events: none',
            'z-index: 2147483646',
            'border-radius: 14px',
            'border: 4px solid ' + borderColor,
            'background: ' + bgColor,
            'box-shadow: 0 0 0 2px rgba(0,0,0,0.45), 0 0 24px ' + shadowColor,
            'transition: left 0.13s cubic-bezier(.2,.8,.2,1), top 0.13s cubic-bezier(.2,.8,.2,1), width 0.13s cubic-bezier(.2,.8,.2,1), height 0.13s cubic-bezier(.2,.8,.2,1), opacity 0.14s ease',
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
          el.style.boxShadow = '0 0 0 2px rgba(0,0,0,0.45), 0 0 24px ' + shadowColor;
        }
        return el;
      }

      function showRing(id, rect, borderColor, bgColor, shadowColor) {
        const ring = ensureRing(id, borderColor, bgColor, shadowColor);
        if (!ring || !rect || rect.width < 4 || rect.height < 4) return;
        const pad = 4;
        ring.style.left = Math.max(0, rect.left - pad) + 'px';
        ring.style.top = Math.max(0, rect.top - pad) + 'px';
        ring.style.width = (rect.width + pad * 2) + 'px';
        ring.style.height = (rect.height + pad * 2) + 'px';
        ring.style.opacity = '1';
      }

      function hideRing(id) {
        const ring = document.getElementById(id);
        if (ring) ring.style.opacity = '0';
      }

      function syncFocusRing(durationMs) {
        syncUntil = Math.max(syncUntil, performance.now() + (durationMs || 420));
        if (syncRafId) return;
        function tick(now) {
          if (currentFocusEl && currentFocusEl.isConnected) {
            const r = currentFocusEl.getBoundingClientRect();
            if (r.width >= 6 && r.height >= 6) {
              const slider = isSlider(currentFocusEl);
              const border = slider ? '#FFC247' : '#18BCF2';
              const bg = slider ? 'rgba(255,194,71,0.14)' : 'rgba(24,188,242,0.11)';
              const glow = slider ? 'rgba(255,194,71,0.75)' : 'rgba(24,188,242,0.72)';
              showRing('__hatv_focus_ring__', r, border, bg, glow);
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
          if (el.id === '__hatv_focus_ring__' || el.id === '__hatv_hover_ring__' || el.id === '__hatv_cam_fullscreen__') continue;
          if (skipPredicate && skipPredicate(el)) continue;
          visitor(el);
          if (el.shadowRoot) {
            walkShadowTree(el.shadowRoot, visitor, skipPredicate);
          }
          walkShadowTree(el, visitor, skipPredicate);
        }
      }

      function isVisible(el) {
        if (!el || !el.isConnected) return false;
        const r = el.getBoundingClientRect();
        if (r.width < 12 || r.height < 12) return false;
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

      function isSlider(el) {
        if (!el) return false;
        const tag = (el.tagName || '').toUpperCase();
        const role = (el.getAttribute && el.getAttribute('role') || '').toLowerCase();
        if (role === 'slider') return true;
        if (tag === 'INPUT' && (el.getAttribute('type') || '').toLowerCase() === 'range') return true;
        if (tag.indexOf('SLIDER') !== -1) return true;
        // Check if immediate shadow child is a slider
        if (el.shadowRoot) {
          const inner = el.shadowRoot.querySelector('[role="slider"], input[type="range"], ha-control-slider, ha-slider');
          if (inner && isVisible(inner)) return true;
        }
        return false;
      }

      function isCameraElement(el) {
        if (!el || el.nodeType !== 1) return false;
        const tag = (el.tagName || '').toUpperCase();
        if (CAMERA_TAGS.has(tag)) return true;
        if (tag === 'VIDEO') return true;
        if (tag === 'HA-CARD') {
          let hasCam = false;
          walkShadowTree(el.shadowRoot || el, function(child) {
            const ct = (child.tagName || '').toUpperCase();
            if (ct === 'HA-CAMERA-STREAM' || ct === 'HA-HLS-PLAYER' || ct === 'HA-WEB-RTC-PLAYER' || ct === 'VIDEO') {
              hasCam = true;
            }
            if (ct === 'IMG' && (child.src || '').indexOf('camera_proxy') !== -1) {
              hasCam = true;
            }
          });
          if (hasCam) return true;
        }
        return false;
      }

      function getReadableLabel(el) {
        if (!el) return '';
        if (isCameraElement(el)) {
          const name = (el.innerText || '').replace(/\s+/g, ' ').trim();
          return name ? ('摄像头：' + name.slice(0, 32)) : '摄像头画面';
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
        while (p && steps < 6) {
          steps++;
          const txt = (p.innerText || '').replace(/\s+/g, ' ').trim();
          if (txt.length > 0 && txt.length < 60) return txt.slice(0, 42);
          p = p.parentElement || (p.getRootNode && p.getRootNode().host);
        }
        return (el.tagName || '控件').toLowerCase();
      }

      function isInteractiveElement(el) {
        if (!el || el.nodeType !== 1) return false;
        const tag = (el.tagName || '').toUpperCase();
        if (el.disabled || el.getAttribute('aria-disabled') === 'true') return false;
        if (isCameraElement(el)) return true;
        if (INTERACTIVE_TAGS.has(tag)) {
          if (tag === 'INPUT' && (el.getAttribute('type') || '').toLowerCase() === 'hidden') return false;
          return true;
        }
        const role = (el.getAttribute('role') || '').toLowerCase();
        if (INTERACTIVE_ROLES.has(role)) return true;
        if (el.hasAttribute('tabindex') && el.getAttribute('tabindex') !== '-1') return true;
        if (tag === 'HA-CARD') {
          const cs = window.getComputedStyle(el);
          if (cs && cs.cursor === 'pointer') return true;
        }
        if (el.classList && (
          el.classList.contains('clickable') ||
          el.classList.contains('tile') ||
          (el.classList.contains('container') && window.getComputedStyle(el).cursor === 'pointer')
        )) {
          return true;
        }
        return false;
      }

      function findNearestInteractive(el) {
        let cur = el;
        let steps = 0;
        while (cur && steps < 12) {
          steps++;
          if (isInteractiveElement(cur)) return cur;
          cur = cur.parentElement || (cur.getRootNode && cur.getRootNode().host);
        }
        return el;
      }

      // ---------- HA Structural Elements (Dialog / Sidebar / Menu Button / Tabs) ----------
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
            if (r.width > 120 && r.height > 120) {
              found = el;
            }
          }
        });
        return found;
      }

      function isSidebarExpanded() {
        let expanded = false;
        walkShadowTree(document.documentElement, function(el) {
          const tag = (el.tagName || '').toUpperCase();
          if (tag === 'HA-DRAWER') {
            if (el.open === true || el.hasAttribute('open')) {
              expanded = true;
            }
          } else if (tag === 'HA-SIDEBAR') {
            if (isVisible(el)) {
              const r = el.getBoundingClientRect();
              if (r.width >= 100 && r.right >= 80 && r.left >= -20) {
                expanded = true;
              }
            }
          }
        });
        return expanded;
      }

      function findMenuButton() {
        let btn = null;
        walkShadowTree(document.documentElement, function(el) {
          if (btn) return;
          const tag = (el.tagName || '').toUpperCase();
          if (tag === 'HA-MENU-BUTTON' && isVisible(el)) {
            btn = el;
          }
        });
        if (!btn) {
          // Fallback: top-left icon button inside hui-root header
          const huiRoot = findHuiRoot();
          if (huiRoot && huiRoot.shadowRoot) {
            walkShadowTree(huiRoot.shadowRoot, function(el) {
              if (btn) return;
              const tag = (el.tagName || '').toUpperCase();
              if ((tag === 'HA-ICON-BUTTON' || tag === 'BUTTON') && isVisible(el)) {
                const r = el.getBoundingClientRect();
                if (r.left < 90 && r.top < 90) btn = el;
              }
            });
          }
        }
        return btn;
      }

      function findHuiRoot() {
        let found = null;
        walkShadowTree(document.documentElement, function(el) {
          if (!found && (el.tagName || '').toUpperCase() === 'HUI-ROOT') {
            found = el;
          }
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
            if (r.top < 120 && r.width >= 24 && r.height >= 20) {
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

      // ---------- Target Collection (Panel-only vs Full-Screen 2D Sidebar Mode) ----------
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

        // Deduplicate nearly identical overlapping rects (prefer deeper clickable or camera card)
        const deduped = [];
        for (let i = 0; i < raw.length; i++) {
          const el = raw[i];
          const r = el.getBoundingClientRect();
          let replaced = false;
          for (let j = 0; j < deduped.length; j++) {
            const other = deduped[j];
            const or = other.getBoundingClientRect();
            const sameBox = (
              Math.abs(r.left - or.left) <= 12 &&
              Math.abs(r.top - or.top) <= 12 &&
              Math.abs(r.width - or.width) <= 16 &&
              Math.abs(r.height - or.height) <= 16
            );
            if (sameBox) {
              // Prefer camera wrapper or deeper control
              if (!isCameraElement(other) || isCameraElement(el)) {
                deduped[j] = el;
              }
              replaced = true;
              break;
            }
          }
          if (!replaced) deduped.push(el);
        }

        // Drop outer HA-CARD wrapper if it contains smaller non-camera buttons (unless it's a camera card!)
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

        const scrollY = getActiveScrollTop();
        filtered.sort(function(a, b) {
          const ra = a.getBoundingClientRect();
          const rb = b.getBoundingClientRect();
          const ya = Math.round((ra.top + scrollY) / 28);
          const yb = Math.round((rb.top + scrollY) / 28);
          if (ya !== yb) return ya - yb;
          return ra.left - rb.left;
        });

        return filtered;
      }

      // ---------- 2D Spatial Focus Navigation (Used When Sidebar Is Expanded) ----------
      function moveSpatial(dir) {
        const targets = collectTargets(true);
        if (!targets.length) {
          return JSON.stringify({ ok: false, label: '无可聚焦元素' });
        }

        if (!currentFocusEl || !currentFocusEl.isConnected || targets.indexOf(currentFocusEl) === -1) {
          currentFocusEl = targets[0];
          syncFocusRing(360);
          return JSON.stringify({
            ok: true,
            mode: 'spatial',
            label: getReadableLabel(currentFocusEl),
            isSlider: isSlider(currentFocusEl)
          });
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
          const tx = r.left + r.width * 0.5;
          const ty = r.top + r.height * 0.5;
          const dx = tx - cx;
          const dy = ty - cy;

          let primary = 0;
          let ortho = 0;
          if (dir === 'left') {
            if (dx >= -6) continue;
            primary = -dx;
            ortho = Math.abs(dy);
          } else if (dir === 'right') {
            if (dx <= 6) continue;
            primary = dx;
            ortho = Math.abs(dy);
          } else if (dir === 'up') {
            if (dy >= -6) continue;
            primary = -dy;
            ortho = Math.abs(dx);
          } else if (dir === 'down') {
            if (dy <= 6) continue;
            primary = dy;
            ortho = Math.abs(dx);
          }

          // Strongly favor aligned neighbors along the movement axis
          const score = primary + ortho * 2.4;
          if (score < bestScore) {
            bestScore = score;
            best = cand;
          }
        }

        if (best) {
          currentFocusEl = best;
          try {
            currentFocusEl.scrollIntoView({ behavior: 'smooth', block: 'nearest', inline: 'nearest' });
          } catch (e) {}
          syncFocusRing(360);
          return JSON.stringify({
            ok: true,
            mode: 'spatial',
            label: getReadableLabel(currentFocusEl),
            isSlider: isSlider(currentFocusEl)
          });
        }
        return JSON.stringify({ ok: false, mode: 'spatial', label: getReadableLabel(currentFocusEl) });
      }

      // ---------- Scroll Helpers ----------
      function getScrollContainer() {
        const dialog = findActiveDialog();
        if (dialog) {
          let scroller = null;
          walkShadowTree(dialog.shadowRoot || dialog, function(el) {
            if (!scroller && el.scrollHeight > el.clientHeight + 20) {
              const cs = window.getComputedStyle(el);
              if (cs && (cs.overflowY === 'auto' || cs.overflowY === 'scroll')) scroller = el;
            }
          });
          if (scroller) return scroller;
        }
        const view = findActiveViewContainer();
        if (view && view.scrollHeight > view.clientHeight + 20) return view;
        return document.scrollingElement || document.documentElement;
      }

      function getActiveScrollTop() {
        const sc = getScrollContainer();
        return (sc && typeof sc.scrollTop === 'number') ? sc.scrollTop : window.scrollY;
      }

      // ---------- Full-Screen Camera Viewer & Mute Toggle ----------
      function findDeepVideoIn(root) {
        let vid = null;
        if (!root) return null;
        if ((root.tagName || '').toUpperCase() === 'VIDEO') return root;
        walkShadowTree(root.shadowRoot || root, function(el) {
          if (!vid && (el.tagName || '').toUpperCase() === 'VIDEO') {
            vid = el;
          }
        });
        return vid;
      }

      function openCameraFullScreen(cameraCard) {
        // First trigger HA's native tap so the live camera stream starts / dialog opens
        dispatchTap(cameraCard);

        // Wait briefly for HA's more-info live camera stream (or use the card's own stream)
        setTimeout(function() {
          const dlg = findActiveDialog();
          let streamHost = null;
          if (dlg) {
            walkShadowTree(dlg.shadowRoot || dlg, function(el) {
              const t = (el.tagName || '').toUpperCase();
              if (!streamHost && (t === 'HA-CAMERA-STREAM' || t === 'HA-HLS-PLAYER' || t === 'HA-WEB-RTC-PLAYER' || t === 'VIDEO')) {
                streamHost = el;
              }
            });
          }
          if (!streamHost) {
            walkShadowTree(cameraCard.shadowRoot || cameraCard, function(el) {
              const t = (el.tagName || '').toUpperCase();
              if (!streamHost && (t === 'HA-CAMERA-STREAM' || t === 'HA-HLS-PLAYER' || t === 'HA-WEB-RTC-PLAYER' || t === 'VIDEO' || t === 'IMG')) {
                streamHost = el;
              }
            });
          }
          if (!streamHost) return;

          // Build a true 100vw x 100vh cinema overlay over the HA dialog/stream
          if (fullScreenCamOverlay) closeCameraFullScreen();

          const overlay = document.createElement('div');
          overlay.id = '__hatv_cam_fullscreen__';
          overlay.style.cssText = [
            'position: fixed',
            'inset: 0',
            'width: 100vw',
            'height: 100vh',
            'background: #000',
            'z-index: 2147483640',
            'display: flex',
            'align-items: center',
            'justify-content: center'
          ].join(';');

          fullScreenOrigParent = streamHost.parentNode;
          fullScreenOrigNext = streamHost.nextSibling;
          fullScreenOrigStyle = streamHost.style.cssText || '';
          fullScreenStreamEl = streamHost;

          streamHost.style.cssText = 'width: 100vw !important; height: 100vh !important; max-width: 100vw !important; max-height: 100vh !important; object-fit: contain !important; display: block !important;';
          overlay.appendChild(streamHost);
          document.documentElement.appendChild(overlay);
          fullScreenCamOverlay = overlay;
          hideRing('__hatv_focus_ring__');
          hideRing('__hatv_hover_ring__');

          // Ensure video inside plays cleanly
          const vid = findDeepVideoIn(streamHost);
          if (vid) {
            vid.style.cssText = 'width: 100vw !important; height: 100vh !important; object-fit: contain !important; background: #000 !important;';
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
          // Search entire document for any playing video
          walkShadowTree(document.documentElement, function(el) {
            if (!vid && (el.tagName || '').toUpperCase() === 'VIDEO' && isVisible(el)) {
              vid = el;
            }
          });
        }
        if (!vid) {
          return JSON.stringify({ ok: false, muted: true, message: '当前画面无音频轨道' });
        }
        vid.muted = !vid.muted;
        if (!vid.muted) {
          vid.volume = 1.0;
          try { vid.play(); } catch (e) {}
        }
        return JSON.stringify({
          ok: true,
          muted: vid.muted,
          message: vid.muted ? '监控画面已静音' : '监控声音已开启'
        });
      }

      // ---------- Event Dispatch & Slider Dragging ----------
      function dispatchTap(target, clientX, clientY) {
        if (!target) return;
        const r = target.getBoundingClientRect();
        const x = (typeof clientX === 'number') ? clientX : (r.left + r.width * 0.5);
        const y = (typeof clientY === 'number') ? clientY : (r.top + r.height * 0.5);

        if (typeof target.focus === 'function') {
          try { target.focus({ preventScroll: true }); } catch (e) {}
        }

        const baseInit = {
          bubbles: true,
          cancelable: true,
          composed: true,
          view: window,
          clientX: x,
          clientY: y,
          screenX: x,
          screenY: y,
          button: 0,
          buttons: 1
        };

        try { target.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true }, baseInit))); } catch (e) {}
        target.dispatchEvent(new MouseEvent('mousedown', baseInit));
        try { target.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true, buttons: 0 }, baseInit))); } catch (e) {}
        target.dispatchEvent(new MouseEvent('mouseup', Object.assign({}, baseInit, { buttons: 0 })));
        target.dispatchEvent(new MouseEvent('click', Object.assign({}, baseInit, { buttons: 0 })));
      }

      function dispatchHold(target) {
        if (!target) return;
        const r = target.getBoundingClientRect();
        const x = r.left + r.width * 0.5;
        const y = r.top + r.height * 0.5;
        const baseInit = {
          bubbles: true,
          cancelable: true,
          composed: true,
          view: window,
          clientX: x,
          clientY: y,
          button: 0,
          buttons: 1
        };
        try { target.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true }, baseInit))); } catch (e) {}
        target.dispatchEvent(new MouseEvent('mousedown', baseInit));
        setTimeout(function() {
          try { target.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true, buttons: 0 }, baseInit))); } catch (e) {}
          target.dispatchEvent(new MouseEvent('mouseup', Object.assign({}, baseInit, { buttons: 0 })));
        }, 620);
      }

      function dragSlider(el, delta) {
        // Locate inner real slider node if wrapped
        let sliderNode = el;
        if (el.shadowRoot) {
          const inner = el.shadowRoot.querySelector('[role="slider"], input[type="range"], ha-control-slider, ha-slider');
          if (inner) sliderNode = inner;
        }

        const key = delta > 0 ? 'ArrowRight' : 'ArrowLeft';
        const keyCode = delta > 0 ? 39 : 37;
        sliderNode.dispatchEvent(new KeyboardEvent('keydown', { key: key, code: key, keyCode: keyCode, bubbles: true, composed: true }));
        sliderNode.dispatchEvent(new KeyboardEvent('keyup', { key: key, code: key, keyCode: keyCode, bubbles: true, composed: true }));

        // Also compute ratio and fire direct pointer tap along track for HA custom sliders
        const min = Number(sliderNode.getAttribute('aria-valuemin') ?? sliderNode.min ?? 0);
        const max = Number(sliderNode.getAttribute('aria-valuemax') ?? sliderNode.max ?? 100);
        const rawCur = sliderNode.getAttribute('aria-valuenow') ?? sliderNode.value;
        const cur = (rawCur !== null && rawCur !== undefined && !isNaN(Number(rawCur))) ? Number(rawCur) : (min + max) * 0.5;
        const step = Number(sliderNode.step) || Math.max(1, (max - min) * 0.1);
        const nextVal = Math.min(max, Math.max(min, cur + delta * step));
        const ratio = max > min ? (nextVal - min) / (max - min) : 0.5;

        const r = sliderNode.getBoundingClientRect();
        if (r.width > 10 && r.height > 10) {
          const isVertical = r.height > r.width * 1.4;
          const tapX = isVertical ? (r.left + r.width * 0.5) : (r.left + r.width * ratio);
          const tapY = isVertical ? (r.bottom - r.height * ratio) : (r.top + r.height * 0.5);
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

        return Math.round(ratio * 100);
      }

      // ---------- Public Controller API on window.__HATV__ ----------
      window.__HATV__ = {
        version: 3,

        enforceLayout: function() {
          injectShadowZeroMargin();
        },

        isCameraFullScreen: function() {
          return fullScreenCamOverlay !== null ? 'yes' : 'no';
        },

        // Unified D-Pad entry point: direction = 'up' | 'down' | 'left' | 'right'
        dpad: function(dir) {
          injectShadowZeroMargin();
          hideRing('__hatv_hover_ring__');

          // 1. Slider focus takeover: Left/Right ALWAYS drags the focused slider!
          if ((dir === 'left' || dir === 'right') && currentFocusEl && currentFocusEl.isConnected && isSlider(currentFocusEl)) {
            const pct = dragSlider(currentFocusEl, dir === 'right' ? 1 : -1);
            syncFocusRing(280);
            return JSON.stringify({
              ok: true,
              action: 'slider',
              label: getReadableLabel(currentFocusEl) + ' · ' + pct + '%'
            });
          }

          // 2. If Sidebar is Expanded -> full 2D spatial navigation across ALL screen elements!
          if (isSidebarExpanded() && !findActiveDialog()) {
            return moveSpatial(dir);
          }

          // 3. Collapsed Sidebar Mode:
          if (dir === 'up' || dir === 'down') {
            const delta = dir === 'down' ? 1 : -1;
            const targets = collectTargets(false);
            if (!targets.length) {
              hideRing('__hatv_focus_ring__');
              currentFocusEl = null;
              return JSON.stringify({ ok: false, label: '当前页面无可交互控件' });
            }

            let idx = currentFocusEl ? targets.indexOf(currentFocusEl) : -1;
            if (idx === -1) {
              idx = delta > 0 ? 0 : targets.length - 1;
            } else {
              idx = (idx + delta + targets.length) % targets.length;
            }

            currentFocusEl = targets[idx];
            try {
              currentFocusEl.scrollIntoView({ behavior: 'smooth', block: 'center', inline: 'nearest' });
            } catch (e) {}
            syncFocusRing(460);

            const slider = isSlider(currentFocusEl);
            const cam = isCameraElement(currentFocusEl);
            let suffix = '';
            if (slider) suffix = ' · 左右键拖动';
            else if (cam) suffix = ' · 确认键全屏监控';
            return JSON.stringify({
              ok: true,
              action: 'focus',
              label: getReadableLabel(currentFocusEl) + ' (' + (idx + 1) + '/' + targets.length + ')' + suffix,
              isSlider: slider
            });
          }

          // Left / Right in Collapsed Sidebar Mode -> Lovelace Tabs + Leftmost -> Expand Sidebar Button!
          const menuBtn = findMenuButton();
          const tabs = findLovelaceTabs();
          const focusedOnMenuBtn = (currentFocusEl && menuBtn && currentFocusEl === menuBtn);

          if (dir === 'left') {
            // If no tabs or already at leftmost tab (index 0), move focus to "Expand Sidebar" button!
            if (tabs.length === 0 || getActiveTabIndex(tabs) === 0) {
              if (menuBtn) {
                currentFocusEl = menuBtn;
                syncFocusRing(360);
                return JSON.stringify({
                  ok: true,
                  action: 'sidebar_btn',
                  label: '展开侧边栏（按确认键展开）'
                });
              }
              return JSON.stringify({ ok: false, label: '已在最左侧标签页' });
            }
            // Otherwise switch to previous tab on the left
            const prevIdx = getActiveTabIndex(tabs) - 1;
            const prevTab = tabs[prevIdx];
            dispatchTap(prevTab);
            if (typeof prevTab.click === 'function') { try { prevTab.click(); } catch (e) {} }
            currentFocusEl = null;
            hideRing('__hatv_focus_ring__');
            setTimeout(function() { window.__HATV__.dpad('down'); }, 300);
            return JSON.stringify({
              ok: true,
              action: 'tab',
              label: '标签页：' + (getReadableLabel(prevTab) || ('第 ' + (prevIdx + 1) + ' 页'))
            });
          }

          if (dir === 'right') {
            // If currently focused on "Expand Sidebar" button, Right jumps back into leftmost tab & panel
            if (focusedOnMenuBtn) {
              currentFocusEl = null;
              return window.__HATV__.dpad('down');
            }
            if (tabs.length <= 1) {
              return JSON.stringify({ ok: false, label: '当前仅 1 个标签页' });
            }
            const curIdx = getActiveTabIndex(tabs);
            const nextIdx = Math.min(tabs.length - 1, curIdx + 1);
            if (nextIdx === curIdx) {
              return JSON.stringify({ ok: false, label: '已在最右侧标签页' });
            }
            const nextTab = tabs[nextIdx];
            dispatchTap(nextTab);
            if (typeof nextTab.click === 'function') { try { nextTab.click(); } catch (e) {} }
            currentFocusEl = null;
            hideRing('__hatv_focus_ring__');
            setTimeout(function() { window.__HATV__.dpad('down'); }, 300);
            return JSON.stringify({
              ok: true,
              action: 'tab',
              label: '标签页：' + (getReadableLabel(nextTab) || ('第 ' + (nextIdx + 1) + ' 页'))
            });
          }

          return JSON.stringify({ ok: false });
        },

        clickFocused: function() {
          if (fullScreenCamOverlay) {
            return toggleCameraMute();
          }
          if (!currentFocusEl || !currentFocusEl.isConnected) {
            const r = JSON.parse(this.dpad('down'));
            if (!r.ok) return JSON.stringify({ ok: false, isTextInput: false });
          }

          const target = currentFocusEl;
          const wasSidebarOpen = isSidebarExpanded();

          // Camera card -> click opens true full-screen camera view!
          if (isCameraElement(target)) {
            openCameraFullScreen(target);
            return JSON.stringify({ ok: true, isCameraFullScreen: true, label: getReadableLabel(target) });
          }

          dispatchTap(target);
          if (typeof target.click === 'function' && (target.tagName || '').toUpperCase() === 'HA-MENU-BUTTON') {
            try { target.click(); } catch (e) {}
          }

          // After clicking menu button or sidebar item, re-sync focus cleanly
          setTimeout(function() {
            const nowOpen = isSidebarExpanded();
            if (!wasSidebarOpen && nowOpen) {
              currentFocusEl = null;
              window.__HATV__.dpad('down');
            } else if (wasSidebarOpen && !nowOpen) {
              currentFocusEl = null;
              hideRing('__hatv_focus_ring__');
            } else {
              syncFocusRing(360);
            }
          }, 280);

          if (isTextInput(target)) {
            lastInputEl = target;
            return JSON.stringify({
              ok: true,
              isTextInput: true,
              value: target.value || '',
              placeholder: target.getAttribute('placeholder') || target.getAttribute('aria-label') || ''
            });
          }
          return JSON.stringify({ ok: true, isTextInput: false, label: getReadableLabel(target) });
        },

        holdFocused: function() {
          if (fullScreenCamOverlay) return JSON.stringify({ ok: false });
          if (!currentFocusEl || !currentFocusEl.isConnected) return JSON.stringify({ ok: false });
          dispatchHold(currentFocusEl);
          setTimeout(function() {
            if (findActiveDialog()) {
              currentFocusEl = null;
              window.__HATV__.dpad('down');
            }
          }, 760);
          return JSON.stringify({ ok: true, label: getReadableLabel(currentFocusEl) });
        },

        // ---------- Cursor Mode (Mouse-Identical) ----------
        enterCursorMode: function() {
          hideRing('__hatv_focus_ring__');
        },

        exitCursorMode: function() {
          hideRing('__hatv_hover_ring__');
          if (currentFocusEl && currentFocusEl.isConnected) {
            syncFocusRing(300);
          }
        },

        cursorMove: function(x, y) {
          hideRing('__hatv_focus_ring__');
          const el = deepElementFromPoint(x, y);
          if (el) {
            const interactive = findNearestInteractive(el);
            if (interactive && isInteractiveElement(interactive) && isVisible(interactive)) {
              showRing('__hatv_hover_ring__', interactive.getBoundingClientRect(), 'rgba(24,188,242,0.85)', 'rgba(24,188,242,0.08)', 'rgba(24,188,242,0.38)');
            } else {
              hideRing('__hatv_hover_ring__');
            }
            const mv = { bubbles: true, composed: true, view: window, clientX: x, clientY: y, buttons: 0 };
            try { el.dispatchEvent(new PointerEvent('pointermove', Object.assign({ pointerId: 1, pointerType: 'mouse' }, mv))); } catch (e) {}
            el.dispatchEvent(new MouseEvent('mousemove', mv));
          } else {
            hideRing('__hatv_hover_ring__');
          }

          // Smooth edge auto-scroll in cursor mode
          const edge = 72;
          if (y < edge) {
            const sc = getScrollContainer();
            if (sc) sc.scrollBy(0, -18);
          } else if (y > window.innerHeight - edge) {
            const sc = getScrollContainer();
            if (sc) sc.scrollBy(0, 18);
          }
        },

        cursorClick: function(x, y) {
          if (fullScreenCamOverlay) {
            return toggleCameraMute();
          }
          const leaf = deepElementFromPoint(x, y);
          if (!leaf) return JSON.stringify({ ok: false, isTextInput: false });
          const target = isTextInput(leaf) ? leaf : (isSlider(leaf) ? leaf : findNearestInteractive(leaf));
          if (isCameraElement(target)) {
            openCameraFullScreen(target);
            return JSON.stringify({ ok: true, isCameraFullScreen: true, label: getReadableLabel(target) });
          }
          dispatchTap(target, x, y);
          if (isTextInput(target)) {
            lastInputEl = target;
            return JSON.stringify({
              ok: true,
              isTextInput: true,
              value: target.value || '',
              placeholder: target.getAttribute('placeholder') || target.getAttribute('aria-label') || ''
            });
          }
          return JSON.stringify({ ok: true, isTextInput: false, label: getReadableLabel(target) });
        },

        cursorHold: function(x, y) {
          const leaf = deepElementFromPoint(x, y);
          if (!leaf) return JSON.stringify({ ok: false });
          const target = findNearestInteractive(leaf);
          dispatchHold(target);
          return JSON.stringify({ ok: true, label: getReadableLabel(target) });
        },

        toggleCameraMute: function() {
          return toggleCameraMute();
        },

        scrollBy: function(dx, dy) {
          const sc = getScrollContainer();
          if (sc && typeof sc.scrollBy === 'function') {
            sc.scrollBy(dx, dy);
          } else {
            window.scrollBy(dx, dy);
          }
          if (currentFocusEl && currentFocusEl.isConnected) {
            syncFocusRing(200);
          }
        },

        closeTopDialogOrBack: function() {
          // 1. Close full-screen camera overlay first
          if (closeCameraFullScreen()) {
            // Also dismiss underlying HA more-info dialog if open
            const dlg = findActiveDialog();
            if (dlg) {
              dlg.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
              window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
            }
            return 'camera_closed';
          }

          // 2. Close open HA dialog (more-info, etc.)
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
            if (closeBtn) {
              dispatchTap(closeBtn);
            } else {
              dlg.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
              window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, composed: true }));
            }
            currentFocusEl = null;
            hideRing('__hatv_focus_ring__');
            return 'dialog_closed';
          }

          // 3. Collapse sidebar if open
          if (isSidebarExpanded()) {
            this.toggleSidebar();
            currentFocusEl = null;
            hideRing('__hatv_focus_ring__');
            return 'sidebar_closed';
          }

          return 'none';
        },

        toggleSidebar: function() {
          const ha = document.querySelector('home-assistant');
          const main = ha && ha.shadowRoot && ha.shadowRoot.querySelector('home-assistant-main');
          if (main) {
            main.dispatchEvent(new CustomEvent('hass-toggle-menu', { bubbles: true, composed: true }));
            return 'toggled';
          }
          window.dispatchEvent(new CustomEvent('hass-toggle-menu', { bubbles: true, composed: true }));
          return 'toggled';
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
            if (setter && setter.set) {
              setter.set.call(el, value);
            } else {
              el.value = value;
            }
            el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
            el.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
          } catch (e) {}
        }
      };

      // Immediately enforce zero-margin layout once HA shadow DOM renders
      injectShadowZeroMargin();
      setTimeout(injectShadowZeroMargin, 600);
      setTimeout(injectShadowZeroMargin, 1800);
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
