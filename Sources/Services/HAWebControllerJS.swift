//
//  HAWebControllerJS.swift
//  HomeAssistantTV
//
//  JavaScript engine injected into the embedded tvOS WKWebView to give Home
//  Assistant's real Lovelace Web Dashboard first-class Siri Remote support:
//    - Auto-authentication via localStorage.hassTokens
//    - Recursive Shadow DOM traversal (piercing 10+ HA/Lit Shadow Roots)
//    - Left/Right D-Pad: switch Lovelace dashboard views/tabs (or adjust focused slider)
//    - Up/Down D-Pad: step focus across every clickable button/control inside cards & dialogs
//    - Select: tap focused element; Long-press Select: HA hold_action (more-info)
//    - Touchpad Cursor: 60fps virtual pointer hover, edge auto-scroll, exact click & drag
//

import Foundation

enum HAWebControllerJS {

    // MARK: - DocumentStart Auto-Auth Script

    /// Injects Home Assistant `hassTokens` into localStorage before HA boots
    /// so the real web dashboard opens directly into the user's home view.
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
          } catch (e) {}
        })();
        """
    }

    // MARK: - Full Shadow-DOM Remote & Cursor Runtime

    /// Mounted once on `window.__HATV__` (idempotent; safe to re-run anytime).
    static let runtimeScript: String = #"""
    (function() {
      if (window.__HATV__ && window.__HATV__.version === 2) return;

      const INTERACTIVE_TAGS = new Set([
        'BUTTON', 'A', 'INPUT', 'SELECT', 'TEXTAREA',
        'HA-ICON-BUTTON', 'HA-BUTTON', 'HA-SWITCH', 'HA-CONTROL-SWITCH',
        'HA-CONTROL-BUTTON', 'HA-CONTROL-SLIDER', 'HA-SLIDER',
        'HA-TILE-ICON', 'HA-TILE-INFO', 'HA-CHIP', 'HA-ASSIST-CHIP',
        'HUI-GENERIC-ENTITY-ROW', 'MWC-BUTTON', 'MWC-ICON-BUTTON',
        'MD-FILLED-BUTTON', 'MD-TEXT-BUTTON', 'SL-BUTTON',
        'MUSHROOM-BUTTON', 'MUSHROOM-SHAPE-ICON', 'HA-CONTROL-NUMBER-BUTTONS'
      ]);

      const INTERACTIVE_ROLES = new Set([
        'button', 'switch', 'slider', 'checkbox', 'radio', 'option', 'menuitem', 'link'
      ]);

      const TAB_SELECTORS = [
        'ha-tab', 'paper-tab', 'sl-tab', '[role="tab"]',
        'ha-tab-group a', '.tabs a', 'ha-tabs > *'
      ];

      let currentFocusEl = null;
      let focusIndex = -1;
      let lastInputEl = null;
      let syncRafId = 0;
      let syncUntil = 0;
      let dragTargetEl = null;

      // ---------- Overlay Highlight Rings (Pierce All Shadow DOM) ----------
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
            'border: 3.5px solid ' + borderColor,
            'background: ' + bgColor,
            'box-shadow: 0 0 0 2px rgba(0,0,0,0.45), 0 0 22px ' + shadowColor,
            'transition: left 0.14s cubic-bezier(.2,.8,.2,1), top 0.14s cubic-bezier(.2,.8,.2,1), width 0.14s cubic-bezier(.2,.8,.2,1), height 0.14s cubic-bezier(.2,.8,.2,1), opacity 0.16s ease',
            'opacity: 0',
            'left: 0px',
            'top: 0px',
            'width: 0px',
            'height: 0px',
            'box-sizing: border-box'
          ].join(';');
          document.documentElement.appendChild(el);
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
              showRing('__hatv_focus_ring__', r, '#18BCF2', 'rgba(24,188,242,0.10)', 'rgba(24,188,242,0.68)');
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
        let root = document;
        let el = root.elementFromPoint(x, y);
        let guard = 0;
        while (el && el.shadowRoot && typeof el.shadowRoot.elementFromPoint === 'function' && guard < 20) {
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
          if (el.id === '__hatv_focus_ring__' || el.id === '__hatv_hover_ring__') continue;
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
        if (r.width < 14 || r.height < 14) return false;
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
        return false;
      }

      function getReadableLabel(el) {
        if (!el) return '';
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
        // Climb up to nearest card/row for friendly label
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

      function findNearestInteractive(el) {
        let cur = el;
        let steps = 0;
        while (cur && steps < 10) {
          steps++;
          if (isInteractiveElement(cur)) return cur;
          cur = cur.parentElement || (cur.getRootNode && cur.getRootNode().host);
        }
        return el;
      }

      function isInteractiveElement(el) {
        if (!el || el.nodeType !== 1) return false;
        const tag = (el.tagName || '').toUpperCase();
        if (el.disabled || el.getAttribute('aria-disabled') === 'true') return false;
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
          el.classList.contains('container') && window.getComputedStyle(el).cursor === 'pointer'
        )) {
          return true;
        }
        return false;
      }

      // ---------- Find Open Dialog / Active Lovelace View / Tabs ----------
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
          const isTab = (
            tag === 'PAPER-TAB' ||
            tag === 'SL-TAB' ||
            tag === 'HA-TAB' ||
            role === 'tab'
          );
          if (isTab && isVisible(el) && !seen.has(el)) {
            const r = el.getBoundingClientRect();
            // Tabs live in the top header area
            if (r.top < 140 && r.width >= 24 && r.height >= 20) {
              seen.add(el);
              tabs.push(el);
            }
          }
        });
        // Sort left to right
        tabs.sort((a, b) => a.getBoundingClientRect().left - b.getBoundingClientRect().left);
        return tabs;
      }

      // ---------- Collect Focusable Buttons Inside Cards / Dialog ----------
      function collectTargets() {
        const dialog = findActiveDialog();
        const scopeRoot = dialog ? (dialog.shadowRoot || dialog) : findActiveViewContainer();
        const raw = [];

        walkShadowTree(scopeRoot, function(el) {
          if (!isInteractiveElement(el)) return;
          if (!isVisible(el)) return;
          const r = el.getBoundingClientRect();
          // Skip giant full-screen wrappers
          if (r.width > window.innerWidth * 0.92 && r.height > window.innerHeight * 0.85) return;
          // Skip top header tabs when navigating view content (Left/Right handles tabs!)
          if (!dialog && r.top < 62 && r.height < 64) return;
          raw.push(el);
        }, function(el) {
          const tag = (el.tagName || '').toUpperCase();
          return tag === 'HA-TABS' || tag === 'SL-TAB-GROUP' || tag === 'PAPER-TABS';
        });

        // Deduplicate nearly identical overlapping rects (prefer deeper/leaf control)
        const deduped = [];
        for (let i = 0; i < raw.length; i++) {
          const el = raw[i];
          const r = el.getBoundingClientRect();
          let replaced = false;
          let duplicate = false;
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
              // Keep the deeper element (comes later in pre-order walk)
              deduped[j] = el;
              replaced = true;
              break;
            }
          }
          if (!replaced && !duplicate) {
            deduped.push(el);
          }
        }

        // If an HA-CARD wrapper strictly encloses >=2 distinct inner buttons, drop the outer
        // card wrapper so Up/Down focuses each button cleanly without redundant outer stop.
        const filtered = deduped.filter(function(el) {
          if ((el.tagName || '').toUpperCase() !== 'HA-CARD') return true;
          const cr = el.getBoundingClientRect();
          let innerCount = 0;
          for (let k = 0; k < deduped.length; k++) {
            const o = deduped[k];
            if (o === el) continue;
            const r = o.getBoundingClientRect();
            if (r.left >= cr.left - 2 && r.right <= cr.right + 2 && r.top >= cr.top - 2 && r.bottom <= cr.bottom + 2) {
              innerCount++;
              if (innerCount >= 1) return false;
            }
          }
          return true;
        });

        // Sort in natural visual reading order (top-to-bottom bands of 28px, left-to-right)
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

      function getScrollContainer() {
        const dialog = findActiveDialog();
        if (dialog) {
          let scroller = null;
          walkShadowTree(dialog.shadowRoot || dialog, function(el) {
            if (!scroller && el.scrollHeight > el.clientHeight + 20) {
              const cs = window.getComputedStyle(el);
              if (cs && (cs.overflowY === 'auto' || cs.overflowY === 'scroll')) {
                scroller = el;
              }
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

      // ---------- Dispatch Full Composed Pointer + Mouse Events ----------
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

        try {
          target.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true }, baseInit)));
        } catch (e) {}
        target.dispatchEvent(new MouseEvent('mousedown', baseInit));
        try {
          target.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true, buttons: 0 }, baseInit)));
        } catch (e) {}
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
        try {
          target.dispatchEvent(new PointerEvent('pointerdown', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true }, baseInit)));
        } catch (e) {}
        target.dispatchEvent(new MouseEvent('mousedown', baseInit));
        setTimeout(function() {
          try {
            target.dispatchEvent(new PointerEvent('pointerup', Object.assign({ pointerId: 1, pointerType: 'touch', isPrimary: true, buttons: 0 }, baseInit)));
          } catch (e) {}
          target.dispatchEvent(new MouseEvent('mouseup', Object.assign({}, baseInit, { buttons: 0 })));
        }, 620);
      }

      function nudgeSlider(el, delta) {
        const key = delta > 0 ? 'ArrowRight' : 'ArrowLeft';
        const keyCode = delta > 0 ? 39 : 37;
        el.dispatchEvent(new KeyboardEvent('keydown', { key: key, code: key, keyCode: keyCode, bubbles: true, composed: true }));
        el.dispatchEvent(new KeyboardEvent('keyup', { key: key, code: key, keyCode: keyCode, bubbles: true, composed: true }));
        // Also handle native range inputs or HA sliders exposing value/min/max
        if (typeof el.value !== 'undefined' && !isNaN(Number(el.value))) {
          const min = Number(el.min || 0);
          const max = Number(el.max || 100);
          const step = Number(el.step) || Math.max(1, Math.round((max - min) / 10));
          const next = Math.min(max, Math.max(min, Number(el.value) + delta * step));
          el.value = next;
          el.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
          el.dispatchEvent(new Event('change', { bubbles: true, composed: true }));
          el.dispatchEvent(new CustomEvent('value-changed', { detail: { value: next }, bubbles: true, composed: true }));
        }
      }

      // ---------- Public API on window.__HATV__ ----------
      window.__HATV__ = {
        version: 2,

        moveFocus: function(delta) {
          hideRing('__hatv_hover_ring__');
          const targets = collectTargets();
          if (!targets.length) {
            hideRing('__hatv_focus_ring__');
            currentFocusEl = null;
            focusIndex = -1;
            return JSON.stringify({ ok: false, label: '当前页面无可聚焦控件', index: 0, total: 0 });
          }

          let idx = currentFocusEl ? targets.indexOf(currentFocusEl) : -1;
          if (idx === -1) {
            idx = delta >= 0 ? 0 : targets.length - 1;
          } else {
            idx = (idx + delta + targets.length) % targets.length;
          }

          focusIndex = idx;
          currentFocusEl = targets[idx];
          try {
            currentFocusEl.scrollIntoView({ behavior: 'smooth', block: 'center', inline: 'nearest' });
          } catch (e) {}
          syncFocusRing(460);
          return JSON.stringify({
            ok: true,
            label: getReadableLabel(currentFocusEl),
            index: idx + 1,
            total: targets.length,
            isSlider: isSlider(currentFocusEl)
          });
        },

        switchTab: function(delta) {
          hideRing('__hatv_hover_ring__');
          // If focused on a slider, Left/Right finely adjusts the slider instead!
          if (currentFocusEl && currentFocusEl.isConnected && isSlider(currentFocusEl)) {
            nudgeSlider(currentFocusEl, delta);
            syncFocusRing(260);
            return JSON.stringify({ ok: true, action: 'slider', label: getReadableLabel(currentFocusEl) });
          }

          const tabs = findLovelaceTabs();
          if (tabs.length <= 1) {
            return JSON.stringify({ ok: false, action: 'tab', label: '当前仪表盘仅 1 个标签页' });
          }

          let activeIdx = -1;
          for (let i = 0; i < tabs.length; i++) {
            const t = tabs[i];
            if (
              t.getAttribute('aria-selected') === 'true' ||
              t.hasAttribute('active') ||
              t.classList.contains('iron-selected') ||
              t.classList.contains('active')
            ) {
              activeIdx = i;
              break;
            }
          }
          if (activeIdx === -1) activeIdx = 0;

          const nextIdx = (activeIdx + delta + tabs.length) % tabs.length;
          const nextTab = tabs[nextIdx];
          dispatchTap(nextTab);
          if (typeof nextTab.click === 'function') {
            try { nextTab.click(); } catch (e) {}
          }

          currentFocusEl = null;
          focusIndex = -1;
          hideRing('__hatv_focus_ring__');
          setTimeout(function() {
            window.__HATV__.moveFocus(1);
          }, 320);

          return JSON.stringify({
            ok: true,
            action: 'tab',
            label: getReadableLabel(nextTab) || ('标签页 ' + (nextIdx + 1)),
            index: nextIdx + 1,
            total: tabs.length
          });
        },

        clickFocused: function() {
          if (!currentFocusEl || !currentFocusEl.isConnected) {
            const res = JSON.parse(this.moveFocus(1));
            if (!res.ok) return JSON.stringify({ ok: false, isTextInput: false });
          }
          const target = currentFocusEl;
          dispatchTap(target);
          syncFocusRing(360);
          const inputEl = isTextInput(target) ? target : null;
          if (inputEl) {
            lastInputEl = inputEl;
            return JSON.stringify({
              ok: true,
              isTextInput: true,
              value: inputEl.value || '',
              placeholder: inputEl.getAttribute('placeholder') || inputEl.getAttribute('aria-label') || ''
            });
          }
          return JSON.stringify({ ok: true, isTextInput: false, label: getReadableLabel(target) });
        },

        holdFocused: function() {
          if (!currentFocusEl || !currentFocusEl.isConnected) {
            return JSON.stringify({ ok: false });
          }
          dispatchHold(currentFocusEl);
          setTimeout(function() {
            // If hold opened a more-info dialog, automatically jump focus inside it!
            if (findActiveDialog()) {
              currentFocusEl = null;
              window.__HATV__.moveFocus(1);
            }
          }, 760);
          return JSON.stringify({ ok: true, label: getReadableLabel(currentFocusEl) });
        },

        cursorMove: function(x, y) {
          hideRing('__hatv_focus_ring__');
          const el = deepElementFromPoint(x, y);
          if (el) {
            const interactive = findNearestInteractive(el);
            if (interactive && isInteractiveElement(interactive) && isVisible(interactive)) {
              showRing('__hatv_hover_ring__', interactive.getBoundingClientRect(), 'rgba(24,188,242,0.82)', 'rgba(24,188,242,0.08)', 'rgba(24,188,242,0.35)');
            } else {
              hideRing('__hatv_hover_ring__');
            }
            const mv = { bubbles: true, composed: true, view: window, clientX: x, clientY: y, buttons: dragTargetEl ? 1 : 0 };
            try { el.dispatchEvent(new PointerEvent('pointermove', Object.assign({ pointerId: 1, pointerType: 'mouse' }, mv))); } catch (e) {}
            el.dispatchEvent(new MouseEvent('mousemove', mv));
          } else {
            hideRing('__hatv_hover_ring__');
          }

          // Gentle edge auto-scroll when cursor approaches top or bottom of screen
          const edge = 76;
          if (y < edge) {
            const sc = getScrollContainer();
            if (sc) sc.scrollBy(0, -18);
          } else if (y > window.innerHeight - edge) {
            const sc = getScrollContainer();
            if (sc) sc.scrollBy(0, 18);
          }
        },

        cursorClick: function(x, y) {
          const leaf = deepElementFromPoint(x, y);
          if (!leaf) return JSON.stringify({ ok: false, isTextInput: false });
          const target = isTextInput(leaf) ? leaf : (isSlider(leaf) ? leaf : findNearestInteractive(leaf));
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

        scrollBy: function(dx, dy) {
          const sc = getScrollContainer();
          if (sc && typeof sc.scrollBy === 'function') {
            sc.scrollBy(dx, dy);
          } else {
            window.scrollBy(dx, dy);
          }
        },

        closeTopDialogOrBack: function() {
          const dlg = findActiveDialog();
          if (dlg) {
            // Try clicking dialog close icon or dispatching Escape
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
            return 'closed';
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
        },

        hideRings: function() {
          hideRing('__hatv_focus_ring__');
          hideRing('__hatv_hover_ring__');
        }
      };
    })();
    """#

    static func jsStringLiteral(_ raw: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [raw]),
           let arr = String(data: data, encoding: .utf8),
           arr.count >= 2 {
            // Strip outer [ and ] to yield a 100% valid JS string literal
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }
}
