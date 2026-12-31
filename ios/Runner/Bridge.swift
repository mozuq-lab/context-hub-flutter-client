import Flutter
import Security
import UIKit

/// iPadでDartから呼ぶ、限定されたOSの機能。記録の写し・未送信の依頼・設定の読み書きはDart（`lib/remote/`）が行う。
final class Bridge {
  private let channel: FlutterMethodChannel
  /// キーチェーンに置く秘密の名前。選んで深掘りで使うClaudeのAPIキーと、Mac miniの窓口の合鍵。
  private let secretNames: Set<String> = ["anthropic-api-key", "app-server-token"]
  private enum Failure: Error { case invalid, io }

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "com.mozuqlab.contexthub/vault", binaryMessenger: messenger)
    channel.setMethodCallHandler { [self] call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      if call.method == "openExternal" {
        guard let raw = args["url"] as? String, let url = URL(string: raw),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { result(failure()); return }
        UIApplication.shared.open(url) { result($0 ? nil : self.failure()) }
        return
      }
      do { result(try invoke(call.method, args)) } catch { result(failure()) }
    }
  }

  private func failure() -> FlutterError {
    FlutterError(code: "device_access", message: "端末の保存先または機能を使えません。", details: nil)
  }

  private func invoke(_ method: String, _ args: [String: Any]) throws -> Any? {
    switch method {
    case "appDataDirectory": return try appData().path
    case "readSecret": return try readSecret(args)
    case "writeSecret": try writeSecret(args); return nil
    case "deleteSecret":
      let status = SecItemDelete(try secretQuery(args) as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.io }
      return nil
    default: return FlutterMethodNotImplemented
    }
  }

  /// アプリ専用領域。記録の写しを含むため、iCloudやパソコンへのバックアップに入れない。
  private func appData() throws -> URL {
    let fm = FileManager.default
    var base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent("ContextHub Client", isDirectory: true)
    // 端末を起動して最初にロックを解除するまでは読めないようにする。中に作るファイルにも引き継がれる。
    try fm.createDirectory(
      at: base, withIntermediateDirectories: true,
      attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try base.setResourceValues(values)
    return base
  }

  /// キーチェーンの汎用パスワード項目。この端末だけに置き、バックアップからほかの端末へ移さない。
  private func secretQuery(_ args: [String: Any]) throws -> [String: Any] {
    guard let name = args["name"] as? String, secretNames.contains(name) else { throw Failure.invalid }
    return [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.mozuqlab.contexthub",
            kSecAttrAccount as String: name]
  }

  private func readSecret(_ args: [String: Any]) throws -> String? {
    var query = try secretQuery(args)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data,
          let value = String(data: data, encoding: .utf8) else { throw Failure.io }
    return value
  }

  private func writeSecret(_ args: [String: Any]) throws {
    guard let value = args["value"] as? String, !value.isEmpty, value.utf8.count <= 4096 else { throw Failure.invalid }
    let query = try secretQuery(args)
    let attributes: [String: Any] = [
      kSecValueData as String: Data(value.utf8),
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      let item = query.merging(attributes) { _, new in new }
      guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.io }
    } else if status != errSecSuccess {
      throw Failure.io
    }
  }
}
