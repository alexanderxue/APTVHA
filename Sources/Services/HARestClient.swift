//
//  HARestClient.swift
//  HomeAssistantTV
//
//  REST client for Home Assistant. Uses only Foundation (URLSession).
//

import Foundation

/// Errors surfaced by the REST client.
enum HARestError: LocalizedError {
    case invalidURL
    case invalidResponse
    case httpStatus(Int)
    case decoding(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的服务器地址"
        case .invalidResponse: return "无效的服务器响应"
        case .httpStatus(let code):
            if code == 401 { return "认证失败（401）：Token 无效" }
            return "服务器返回错误（HTTP \(code)）"
        case .decoding(let detail): return "解析失败：\(detail)"
        case .transport(let detail): return "网络错误：\(detail)"
        }
    }
}

/// Thin async REST wrapper around a Home Assistant instance.
struct HARestClient {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Headers

    private func authorizedRequest(url: URL, method: String, token: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        return request
    }

    // MARK: - GET /api/

    /// Verify the base URL and token by hitting the API root.
    /// - Returns: The server's API status dictionary on success.
    @discardableResult
    func testConnection(config: ServerConfig) async throws -> [String: AnyCodable] {
        guard let url = config.restURL(path: "/api/") else { throw HARestError.invalidURL }
        let request = authorizedRequest(url: url, method: "GET", token: config.token)
        let (data, response) = try await perform(request)
        try validate(response)
        if let decoded = try? JSONDecoder().decode([String: AnyCodable].self, from: data) {
            return decoded
        }
        return [:]
    }

    // MARK: - GET /api/states

    /// Fetch the full list of entity states (used as the WebSocket first-screen fallback).
    func fetchStates(config: ServerConfig) async throws -> [HAEntity] {
        guard let url = config.restURL(path: "/api/states") else { throw HARestError.invalidURL }
        let request = authorizedRequest(url: url, method: "GET", token: config.token)
        let (data, response) = try await perform(request)
        try validate(response)
        do {
            return try JSONDecoder().decode([HAEntity].self, from: data)
        } catch {
            throw HARestError.decoding(error.localizedDescription)
        }
    }

    // MARK: - POST /api/services/{domain}/{service}

    /// Call a service on the given domain.
    @discardableResult
    func callService(
        config: ServerConfig,
        domain: String,
        service: String,
        data: [String: Any] = [:]
    ) async throws -> Data {
        guard let url = config.restURL(path: "/api/services/\(domain)/\(service)") else {
            throw HARestError.invalidURL
        }
        var request = authorizedRequest(url: url, method: "POST", token: config.token)
        request.httpBody = try? JSONSerialization.data(withJSONObject: data)
        let (responseData, response) = try await perform(request)
        try validate(response)
        return responseData
    }

    // MARK: - GET /api/camera_proxy/{entityId}

    /// Fetch a single still snapshot from a camera entity.
    func fetchCameraSnapshot(config: ServerConfig, entityId: String) async throws -> Data {
        guard let url = config.restURL(path: "/api/camera_proxy/\(entityId)") else {
            throw HARestError.invalidURL
        }
        var request = authorizedRequest(url: url, method: "GET", token: config.token)
        // Fail fast for offline cameras so they don't stall live camera tiles.
        request.timeoutInterval = 6
        // The camera proxy returns image bytes, not JSON.
        request.setValue(nil, forHTTPHeaderField: "Content-Type")
        let (data, response) = try await perform(request)
        try validate(response)
        return data
    }

    // MARK: - Plumbing

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw HARestError.transport(error.localizedDescription)
        }
    }

    private func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw HARestError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw HARestError.httpStatus(http.statusCode)
        }
    }
}
