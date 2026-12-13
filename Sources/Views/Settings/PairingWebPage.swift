import Foundation

/// Mobile-friendly offline Chinese pairing web page served directly by Apple TV's
/// embedded PairingHTTPServer. Zero external CDN/font dependencies so it loads
/// instantaneously over local Wi-Fi in iPhone Safari or WeChat built-in browser.
enum PairingWebPage {
    static func html(currentServerURL: String) -> String {
        let escapedURL = htmlEscape(currentServerURL)
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
          <title>Home Assistant · Apple TV 快捷配对</title>
          <style>
            :root {
              --bg: #0b1120;
              --card: #151e32;
              --input: #0e1627;
              --border: rgba(255,255,255,0.12);
              --accent: #18bcf2;
              --accent-dark: #0a73c2;
              --green: #34d399;
              --red: #f87171;
              --text: #f8fafc;
              --muted: #94a3b8;
            }
            * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
            body {
              margin: 0;
              min-height: 100vh;
              font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
              background: radial-gradient(circle at top right, rgba(24,188,242,0.18), transparent 45%), var(--bg);
              color: var(--text);
              padding: 20px 16px 40px;
              display: flex;
              justify-content: center;
            }
            .wrap { width: 100%; max-width: 460px; }
            .header {
              text-align: center;
              margin: 10px 0 22px;
            }
            .badge {
              display: inline-block;
              padding: 5px 12px;
              border-radius: 999px;
              background: rgba(24,188,242,0.16);
              color: var(--accent);
              font-size: 13px;
              font-weight: 600;
              margin-bottom: 10px;
            }
            h1 { margin: 0 0 6px; font-size: 24px; font-weight: 700; }
            .sub { margin: 0; color: var(--muted); font-size: 14px; line-height: 1.5; }
            .tabs {
              display: grid;
              grid-template-columns: 1fr 1fr;
              gap: 8px;
              background: var(--input);
              padding: 6px;
              border-radius: 16px;
              border: 1px solid var(--border);
              margin-bottom: 18px;
            }
            .tab {
              border: none;
              background: transparent;
              color: var(--muted);
              font-size: 15px;
              font-weight: 600;
              padding: 11px 8px;
              border-radius: 12px;
              cursor: pointer;
              transition: all 0.2s;
            }
            .tab.active {
              background: linear-gradient(135deg, var(--accent), var(--accent-dark));
              color: #fff;
              box-shadow: 0 4px 14px rgba(24,188,242,0.28);
            }
            .card {
              background: var(--card);
              border: 1px solid var(--border);
              border-radius: 20px;
              padding: 20px;
              box-shadow: 0 12px 30px rgba(0,0,0,0.35);
            }
            .field { margin-bottom: 16px; }
            label {
              display: block;
              font-size: 13px;
              font-weight: 600;
              color: var(--muted);
              margin-bottom: 7px;
            }
            input, textarea {
              width: 100%;
              background: var(--input);
              border: 1px solid var(--border);
              border-radius: 12px;
              color: var(--text);
              font-size: 16px;
              padding: 13px 14px;
              outline: none;
              font-family: inherit;
            }
            input:focus, textarea:focus {
              border-color: var(--accent);
              box-shadow: 0 0 0 3px rgba(24,188,242,0.18);
            }
            textarea {
              min-height: 112px;
              resize: vertical;
              font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
              font-size: 13px;
              word-break: break-all;
            }
            .btn {
              width: 100%;
              border: none;
              border-radius: 14px;
              padding: 15px;
              font-size: 16px;
              font-weight: 700;
              color: #fff;
              background: linear-gradient(135deg, var(--accent), var(--accent-dark));
              cursor: pointer;
              margin-top: 6px;
              box-shadow: 0 6px 18px rgba(24,188,242,0.3);
            }
            .btn:disabled { opacity: 0.55; cursor: not-allowed; }
            .hint {
              margin-top: 12px;
              font-size: 12.5px;
              color: var(--muted);
              line-height: 1.55;
            }
            .status {
              margin-top: 16px;
              padding: 13px 15px;
              border-radius: 14px;
              font-size: 14px;
              line-height: 1.5;
              display: none;
            }
            .status.ok {
              display: block;
              background: rgba(52,211,153,0.14);
              border: 1px solid rgba(52,211,153,0.45);
              color: #a7f3d0;
            }
            .status.err {
              display: block;
              background: rgba(248,113,113,0.14);
              border: 1px solid rgba(248,113,113,0.45);
              color: #fecaca;
            }
            .hidden { display: none; }
          </style>
        </head>
        <body>
          <div class="wrap">
            <div class="header">
              <div class="badge">Apple TV 局域网配对</div>
              <h1>连接 Home Assistant</h1>
              <p class="sub">在手机上输入账号密码或直接粘贴长令牌，一键同步至客厅 Apple TV</p>
            </div>

            <div class="tabs">
              <button id="tab-pwd" class="tab active" onclick="switchMode('password')">账号密码登录</button>
              <button id="tab-tok" class="tab" onclick="switchMode('token')">粘贴长期令牌</button>
            </div>

            <div class="card">
              <div class="field">
                <label for="ha-url">Home Assistant 地址</label>
                <input id="ha-url" type="url" inputmode="url" autocomplete="off" autocorrect="off" autocapitalize="off"
                       placeholder="http://192.168.x.x:8123" value="\(escapedURL)" />
              </div>

              <!-- Mode 1: Username & Password -->
              <div id="panel-pwd">
                <div class="field">
                  <label for="ha-user">用户名</label>
                  <input id="ha-user" type="text" autocomplete="username" autocorrect="off" autocapitalize="off"
                         placeholder="Home Assistant 登录用户名" />
                </div>
                <div class="field">
                  <label for="ha-pass">密码</label>
                  <input id="ha-pass" type="password" autocomplete="current-password"
                         placeholder="Home Assistant 登录密码" />
                </div>
                <div id="mfa-box" class="field hidden">
                  <label for="ha-mfa">二步验证码（6 位数字）</label>
                  <input id="ha-mfa" type="text" inputmode="numeric" autocomplete="one-time-code"
                         placeholder="请输入认证器 6 位验证码" />
                </div>
                <button id="btn-pwd" class="btn" onclick="submitPassword()">登录并同步到 Apple TV</button>
                <p class="hint">登录成功后会自动向 Home Assistant 申请一个 10 年有效期的长期令牌并保存在 Apple TV 本地，无需手动复制 Token。</p>
              </div>

              <!-- Mode 2: Paste Long-Lived Access Token -->
              <div id="panel-tok" class="hidden">
                <div class="field">
                  <label for="ha-token">长期访问令牌（Long-Lived Access Token）</label>
                  <textarea id="ha-token" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false"
                            placeholder="在这里长按粘贴从 Home Assistant 复制的 eyJ... 令牌"></textarea>
                </div>
                <button id="btn-tok" class="btn" onclick="submitToken()">发送到 Apple TV</button>
                <p class="hint">在 Home Assistant 网页端左下角「个人资料 → 安全 → 长期访问令牌」创建后直接复制粘贴到上方即可。</p>
              </div>

              <div id="status-box" class="status"></div>
            </div>
          </div>

          <script>
            let currentMode = 'password';
            let pendingFlowId = null;
            let pendingClientId = null;

            function switchMode(mode) {
              currentMode = mode;
              document.getElementById('tab-pwd').classList.toggle('active', mode === 'password');
              document.getElementById('tab-tok').classList.toggle('active', mode === 'token');
              document.getElementById('panel-pwd').classList.toggle('hidden', mode !== 'password');
              document.getElementById('panel-tok').classList.toggle('hidden', mode !== 'token');
              hideStatus();
            }

            function showStatus(ok, msg) {
              const box = document.getElementById('status-box');
              box.className = 'status ' + (ok ? 'ok' : 'err');
              box.textContent = msg;
            }

            function hideStatus() {
              const box = document.getElementById('status-box');
              box.className = 'status';
              box.textContent = '';
            }

            async function submitPassword() {
              const url = document.getElementById('ha-url').value.trim();
              const username = document.getElementById('ha-user').value.trim();
              const password = document.getElementById('ha-pass').value;
              const mfaCode = document.getElementById('ha-mfa').value.trim();
              const btn = document.getElementById('btn-pwd');

              if (!url) { showStatus(false, '请填写 Home Assistant 服务器地址'); return; }
              if (!pendingFlowId && (!username || !password)) {
                showStatus(false, '请填写用户名和密码');
                return;
              }
              if (pendingFlowId && !mfaCode) {
                showStatus(false, '请输入二步验证码');
                return;
              }

              btn.disabled = true;
              btn.textContent = '正在验证登录…';
              hideStatus();

              try {
                const body = pendingFlowId
                  ? { mode: 'mfa', url, mfa_code: mfaCode, flow_id: pendingFlowId, client_id: pendingClientId }
                  : { mode: 'password', url, username, password };

                const res = await fetch('/api/pair', {
                  method: 'POST',
                  headers: { 'Content-Type': 'application/json' },
                  body: JSON.stringify(body)
                });
                const data = await res.json();
                if (data.ok) {
                  pendingFlowId = null;
                  pendingClientId = null;
                  showStatus(true, data.message || '登录成功！Apple TV 正在自动进入首页，你可以关闭此网页。');
                } else if (data.mfa_required) {
                  pendingFlowId = data.flow_id;
                  pendingClientId = data.client_id;
                  document.getElementById('mfa-box').classList.remove('hidden');
                  document.getElementById('ha-mfa').focus();
                  showStatus(false, '该账号已开启二步验证，请在上方输入 6 位验证码后再次点击提交。');
                } else {
                  showStatus(false, data.error || '登录失败，请检查地址和账号密码。');
                }
              } catch (e) {
                showStatus(false, '无法连接到 Apple TV 配对服务，请确认手机与 Apple TV 在同一 Wi-Fi 下且电视停留在设置页。');
              } finally {
                btn.disabled = false;
                btn.textContent = pendingFlowId ? '提交二步验证码' : '登录并同步到 Apple TV';
              }
            }

            async function submitToken() {
              const url = document.getElementById('ha-url').value.trim();
              const token = document.getElementById('ha-token').value.trim();
              const btn = document.getElementById('btn-tok');

              if (!url || !token) {
                showStatus(false, '请同时填写服务器地址和长期访问令牌');
                return;
              }

              btn.disabled = true;
              btn.textContent = '正在发送到 Apple TV…';
              hideStatus();

              try {
                const res = await fetch('/api/pair', {
                  method: 'POST',
                  headers: { 'Content-Type': 'application/json' },
                  body: JSON.stringify({ mode: 'token', url, token })
                });
                const data = await res.json();
                if (data.ok) {
                  showStatus(true, data.message || '已发送到 Apple TV！电视正在自动连接，你可以关闭此网页。');
                } else {
                  showStatus(false, data.error || '发送失败，请重试。');
                }
              } catch (e) {
                showStatus(false, '无法连接到 Apple TV 配对服务，请确认手机与 Apple TV 在同一局域网。');
              } finally {
                btn.disabled = false;
                btn.textContent = '发送到 Apple TV';
              }
            }
          </script>
        </body>
        </html>
        """
    }

    private static func htmlEscape(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
