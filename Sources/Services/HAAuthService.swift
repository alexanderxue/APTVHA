//
//  HAAuthService.swift
//  HomeAssistantTV
//
//  Native Home Assistant username/password authentication via /auth/login_flow
//  and /auth/token, followed by automatic minting of a 10-year Long-Lived
//  Access Token over WebSocket so users never have to hand-type tokens on tvOS.
//

import Foundation

enum HAAuthResult {
    case success(longLivedToken: String)
    case mfaRequired(flowId: String, clientId: String, baseURL: URL)
}

enum HAAuthError: LocalizedError {
    case invalidURL
    case invalidCredentials(String)
    case network(String)
    case serverError(String)
    case tokenExchangeFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务器地址格式无效，请检查是否包含 http:// 或 https://"
        case .invalidCredentials(let msg):
            return msg
        case .network(let msg):
            return "无法连接到服务器：\(msg)"
        case .serverError(let msg):
            return "Home Assistant 登录异常：\(msg)"
        case .tokenExchangeFailed(let msg):
            return "令牌换取失败：\(msg)"
        }
    }
}

struct HAAuthService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Public Auth Flow

    /// Authenticate with Home Assistant username & password.
    /// Automatically exchanges the authorization code for an access token and
    /// mints a 10-year Long-Lived Access Token over WebSocket.
    func login(baseURLString: String, username: String, password: String) async throws -> HAAuthResult {
        guard let base = ServerConfig(baseURLString: baseURLString).baseURL else {
            throw HAAuthError.invalidURL
        }
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, !password.isEmpty else {
            throw HAAuthError.invalidCredentials("请输入用户名和密码")
        }

        let clientId = canonicalClientId(from: base)
        let redirectURI = clientId + "?auth_callback=1"

        // Step 1: Initiate login_flow
        let initBody: [String: Any] = [
            "client_id": clientId,
            "handler": ["homeassistant", NSNull()],
            "redirect_uri": redirectURI
        ]
        let initJSON = try await postJSON(baseURL: base, path: "/auth/login_flow", body: initBody)
        guard let flowId = initJSON["flow_id"] as? String, !flowId.isEmpty else {
            throw HAAuthError.serverError("未返回有效 flow_id")
        }

        // Step 2: Submit credentials
        let credBody: [String: Any] = [
            "client_id": clientId,
            "username": trimmedUser,
            "password": password
        ]
        let stepJSON = try await postJSON(baseURL: base, path: "/auth/login_flow/\(flowId)", body: credBody)
        return try await handleFlowStepResponse(stepJSON, baseURL: base, flowId: flowId, clientId: clientId)
    }

    /// Complete second step when Home Assistant asks for a 2FA/MFA code.
    func submitMFA(baseURL: URL, flowId: String, clientId: String, code: String) async throws -> String {
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCode.isEmpty else {
            throw HAAuthError.invalidCredentials("请输入二步验证码")
        }

        let mfaBody: [String: Any] = [
            "client_id": clientId,
            "code": trimmedCode
        ]
        let stepJSON = try await postJSON(baseURL: baseURL, path: "/auth/login_flow/\(flowId)", body: mfaBody)
        let result = try await handleFlowStepResponse(stepJSON, baseURL: baseURL, flowId: flowId, clientId: clientId)
        switch result {
        case .success(let token):
            return token
        case .mfaRequired:
            throw HAAuthError.invalidCredentials("二步验证码校验未通过，请重试")
        }
    }

    // MARK: - Flow Response Handling

    private func handleFlowStepResponse(
        _ json: [String: Any],
        baseURL: URL,
        flowId: String,
        clientId: String
    ) async throws -> HAAuthResult {
        if let errors = json["errors"] as? [String: Any], !errors.isEmpty {
            let rawErr = errors.values.compactMap { $0 as? String }.first ?? "invalid_auth"
            if rawErr.contains("invalid_auth") {
                throw HAAuthError.invalidCredentials("用户名或密码错误")
            } else if rawErr.contains("invalid_code") {
                throw HAAuthError.invalidCredentials("二步验证码错误")
            }
            throw HAAuthError.invalidCredentials("认证失败：\(rawErr)")
        }

        let type = json["type"] as? String ?? ""
        if type == "form" {
            let stepId = json["step_id"] as? String ?? ""
            if stepId == "mfa" {
                return .mfaRequired(flowId: flowId, clientId: clientId, baseURL: baseURL)
            }
            throw HAAuthError.serverError("需要额外验证步骤（\(stepId)），建议改用手机扫码粘贴长期令牌")
        }

        if type == "create_entry", let authCode = json["result"] as? String, !authCode.isEmpty {
            let token = try await exchangeCodeForLongLivedToken(
                baseURL: baseURL,
                clientId: clientId,
                code: authCode
            )
            return .success(longLivedToken: token)
        }

        if type == "abort" {
            let reason = json["reason"] as? String ?? "aborted"
            throw HAAuthError.serverError("登录流程被中止（\(reason)）")
        }

        throw HAAuthError.serverError("无法识别的登录响应类型：\(type)")
    }

    // MARK: - Token Exchange & Long-Lived Token Minting

    private func exchangeCodeForLongLivedToken(
        baseURL: URL,
        clientId: String,
        code: String
    ) async throws -> String {
        guard let url = URL(string: normalizedBaseString(baseURL) + "/auth/token") else {
            throw HAAuthError.invalidURL
        }

        let formPairs = [
            "grant_type=authorization_code",
            "code=\(formURLEncode(code))",
            "client_id=\(formURLEncode(clientId))"
        ]
        let bodyString = formPairs.joined(separator: "&")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        request.httpBody = bodyString.data(using: .utf8)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw HAAuthError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw HAAuthError.tokenExchangeFailed("HTTP \(status)")
        }

        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let shortToken = json["access_token"] as? String,
            !shortToken.isEmpty
        else {
            throw HAAuthError.tokenExchangeFailed("响应缺少 access_token")
        }

        // Persist full OAuth hassTokens JSON so the embedded WKWebView auto-authenticates
        // directly into the user's real Home Assistant Lovelace web dashboard!
        let expiresIn = (json["expires_in"] as? Double) ?? 1800.0
        let refreshToken = (json["refresh_token"] as? String) ?? ""
        let expiresMs = Int64((Date().timeIntervalSince1970 + expiresIn) * 1000.0)
        let webTokens: [String: Any] = [
            "hassUrl": normalizedBaseString(baseURL),
            "clientId": clientId,
            "expires": expiresMs,
            "refresh_token": refreshToken,
            "access_token": shortToken,
            "token_type": "Bearer"
        ]
        if let webData = try? JSONSerialization.data(withJSONObject: webTokens),
           let webJSON = String(data: webData, encoding: .utf8) {
            KeychainHelper.saveWebTokensJSON(webJSON)
        }

        // Automatically mint a 10-year Long-Lived Access Token over WebSocket.
        // If minting fails for any reason, gracefully fall back to the short-lived token.
        if let longLived = await mintLongLivedToken(baseURL: baseURL, shortLivedAccessToken: shortToken) {
            return longLived
        }
        return shortToken
    }

    private func mintLongLivedToken(baseURL: URL, shortLivedAccessToken: String) async -> String? {
        guard let wsURL = ServerConfig.websocketURL(from: baseURL.absoluteString) else {
            return nil
        }

        let ephemeral = URLSession(configuration: .ephemeral)
        defer { ephemeral.invalidateAndCancel() }

        let wsTask = ephemeral.webSocketTask(with: wsURL)
        wsTask.maximumMessageSize = 4 * 1024 * 1024
        wsTask.resume()

        do {
            // 1. Expect auth_required
            _ = try await receiveJSON(from: wsTask)

            // 2. Send auth frame with short-lived token
            try await sendJSON(["type": "auth", "access_token": shortLivedAccessToken], on: wsTask)

            // 3. Expect auth_ok
            let authResp = try await receiveJSON(from: wsTask)
            guard (authResp["type"] as? String) == "auth_ok" else {
                return nil
            }

            // 4. Request a 10-year Long-Lived Access Token
            let suffix = String(Int(Date().timeIntervalSince1970) % 10000)
            let mintFrame: [String: Any] = [
                "id": 1,
                "type": "auth/long_lived_access_token",
                "client_name": "HomeAssistantTV (\(suffix))",
                "lifespan": 3650
            ]
            try await sendJSON(mintFrame, on: wsTask)

            // 5. Read result frame
            let resultResp = try await receiveJSON(from: wsTask)
            wsTask.cancel(with: .normalClosure, reason: nil)
            if (resultResp["success"] as? Bool) == true,
               let llat = resultResp["result"] as? String,
               !llat.isEmpty {
                return llat
            }
            return nil
        } catch {
            wsTask.cancel(with: .goingAway, reason: nil)
            return nil
        }
    }

    // MARK: - HTTP / WS Helpers

    private func postJSON(baseURL: URL, path: String, body: [String: Any]) async throws -> [String: Any] {
        guard let url = URL(string: normalizedBaseString(baseURL) + path) else {
            throw HAAuthError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw HAAuthError.network(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let errJSON = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let msg = errJSON["message"] as? String {
                throw HAAuthError.serverError(msg)
            }
            throw HAAuthError.serverError("HTTP \(http.statusCode)")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HAAuthError.serverError("服务器返回非 JSON 响应")
        }
        return json
    }

    private func sendJSON(_ obj: [String: Any], on wsTask: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await wsTask.send(.string(text))
    }

    private func receiveJSON(from wsTask: URLSessionWebSocketTask) async throws -> [String: Any] {
        let message = try await wsTask.receive()
        let data: Data
        switch message {
        case .string(let text):
            data = Data(text.utf8)
        case .data(let raw):
            data = raw
        @unknown default:
            return [:]
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func normalizedBaseString(_ url: URL) -> String {
        var s = url.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private func canonicalClientId(from url: URL) -> String {
        normalizedBaseString(url) + "/"
    }

    private func formURLEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
