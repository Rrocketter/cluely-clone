import Foundation
import GlassCore

/// Caches the API key so the first Keychain read in a fresh process (which can take seconds)
/// happens off the main thread at launch, not when the user presses a hotkey.
/// Settings invalidates it whenever the key is saved or removed.
final class APIKeyCache: @unchecked Sendable {
    static let shared = APIKeyCache()

    private let lock = NSLock()
    private var loaded = false
    private var value: String?

    /// Cached key, reading the Keychain only on a miss.
    func get() -> String? {
        lock.lock()
        if loaded { defer { lock.unlock() }; return value }
        lock.unlock()
        let key = (try? Keychain().get(account: Keychain.apiKeyAccount)) ?? nil
        lock.lock()
        value = key
        loaded = true
        lock.unlock()
        return key
    }

    func invalidate() {
        lock.lock()
        loaded = false
        value = nil
        lock.unlock()
    }

    func warm() {
        DispatchQueue.global(qos: .userInitiated).async { _ = self.get() }
    }
}
