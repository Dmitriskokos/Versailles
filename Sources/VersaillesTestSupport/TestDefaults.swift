import Foundation

/// The settings of one test, under a name of its own: use it in place of `UserDefaults(suiteName:)`.
public enum TestDefaults {
    public static func open(_ suite: String) -> UserDefaults? {
        #if os(Linux)
        OneAtATime(suiteName: suite)
        #else
        UserDefaults(suiteName: suite)
        #endif
    }
}

#if os(Linux)
/// Foundation on Linux asks `getpwuid` whose settings they are at each write; two threads asking at once get a broken name, and the write is lost.
private final class OneAtATime: UserDefaults {
    private static let turn = NSRecursiveLock()

    override func object(forKey key: String) -> Any? { Self.turn.withLock { super.object(forKey: key) } }
    override func set(_ value: Any?, forKey key: String) { Self.turn.withLock { super.set(value, forKey: key) } }
    override func removeObject(forKey key: String) { Self.turn.withLock { super.removeObject(forKey: key) } }
    override func dictionaryRepresentation() -> [String: Any] { Self.turn.withLock { super.dictionaryRepresentation() } }
    override func persistentDomain(forName name: String) -> [String: Any]? { Self.turn.withLock { super.persistentDomain(forName: name) } }
    override func setPersistentDomain(_ domain: [String: Any], forName name: String) {
        Self.turn.withLock { super.setPersistentDomain(domain, forName: name) }
    }
    override func removePersistentDomain(forName name: String) { Self.turn.withLock { super.removePersistentDomain(forName: name) } }
    override func synchronize() -> Bool { Self.turn.withLock { super.synchronize() } }
}
#endif
