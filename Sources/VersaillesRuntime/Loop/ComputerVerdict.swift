/// Words said with the shortcut held, asked whether this computer played them. Only that clear proof bars them: in doubt, or with
/// nothing measured, the key says that they are the person's.
public struct ComputerVerdict: Sendable {
    /// What a fast command waits for it, and then goes on as if nothing had been measured.
    public static let fastLimit: Duration = .milliseconds(100)
    private let task: Task<Bool, Never>

    public init(_ measure: @escaping @Sendable () async -> Bool) { task = Task { await measure() } }

    /// Whether they came out of this computer. With no `limit`, all of it is waited for; after `limit`, false.
    public func saysSo(within limit: Duration? = nil) async -> Bool {
        guard let limit else { return await task.value }
        // The measure cannot be cancelled: whoever answers first is read, and the other is left to end.
        let (answers, answer) = AsyncStream<Bool>.makeStream()
        Task { answer.yield(await task.value) }
        Task {
            try? await Task.sleep(for: limit)
            answer.yield(false)
        }
        for await said in answers { return said }
        return false
    }
}
