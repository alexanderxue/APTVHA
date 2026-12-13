//
//  KeychainHelper.swift
//  HomeAssistantTV
//
//  Secure token storage with a graceful UserDefaults fallback for sideloaded
//  (unsigned) tvOS builds where the Keychain may be unavailable.
//

import Foundation
import Security

enum KeychainHelper {
    /// Service identifier used for all keychain items.
    private static let service = "com.homeassistant.tv.app"

    /// UserDefaults key used when the Keychain is unavailable.
    private static func fallbackKey(_ key: String) -> String {
        "fallback.\(key)"
    }

    /// Store a string value. Tries the Keychain first; on failure falls back to
    /// UserDefaults so a sideloaded build never loses configuration.
    @discardableResult
    static func setString(_ value: String, forKey key: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]

        // Remove any existing item first.
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        // Restrict accessibility where the platform supports it.
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecSuccess {
            // Keep fallback in sync so a later keychain-less read still works.
            UserDefaults.standard.set(value, forKey: fallbackKey(key))
            return true
        }

        // Keychain failed (common on unsigned/sideloaded tvOS) -> fallback.
        UserDefaults.standard.set(value, forKey: fallbackKey(key))
        return false
    }

    /// Read a string value, preferring the Keychain then the UserDefaults fallback.
    static func string(forKey key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess,
           let data = item as? Data,
           let str = String(data: data, encoding: .utf8) {
            return str
        }

        // Fallback path.
        return UserDefaults.standard.string(forKey: fallbackKey(key))
    }

    /// Delete a stored value from both the Keychain and the fallback store.
    @discardableResult
    static func remove(forKey key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        let status = SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: fallbackKey(key))
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Typed helpers for the access token

    private static let tokenKey = "ha.accessToken"
    private static let webTokensKey = "ha.webHassTokensJSON"

    static func saveToken(_ token: String) {
        _ = setString(token, forKey: tokenKey)
    }

    static func loadToken() -> String? {
        string(forKey: tokenKey)
    }

    static func deleteToken() {
        _ = remove(forKey: tokenKey)
        _ = remove(forKey: webTokensKey)
    }

    static func saveWebTokensJSON(_ json: String) {
        _ = setString(json, forKey: webTokensKey)
    }

    static func loadWebTokensJSON() -> String? {
        string(forKey: webTokensKey)
    }
}
