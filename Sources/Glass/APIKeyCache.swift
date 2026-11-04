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
    private var generation = 0

    /// Cached key, reading the Keychain only on a miss. Errors are not cached, and a read that
    /// raced an `invalidate()` is returned but not stored.
    func get() -> String? {
        lock.lock()
        if loaded { defer { lock.unlock() }; return value }
        let gen = generation
        lock.unlock()
        let key: String?
        do { key = try Keychain().get(account: Keychain.apiKeyAccount) } catch { return nil }
        lock.lock()
        if gen == generation {
            value = key
            loaded = true
        }
        lock.unlock()
        return key
    }

    func invalidate() {
        lock.lock()
        generation += 1
        loaded = false
        value = nil
        lock.unlock()
    }

    func warm() {
        DispatchQueue.global(qos: .userInitiated).async { _ = self.get() }
    }
}
