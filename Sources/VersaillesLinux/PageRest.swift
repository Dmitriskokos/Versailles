import Foundation

/// Whether a browser has done all that it was asked. The answer is not for who asks: what is known is that each page works in a single thread, and
/// so does the browser, and that a thread rests only when nothing is left for it to do. Asked something, a page has seen to it once it rested for
/// a while, all its rests together: one with a film or a clock in it never stops for long. The browser hears of it after that.
enum PageRest {
    /// How much rest is enough, of the pages and then of the browser. A page also stops for a moment in the middle of something.
    static let enough = (pages: 20.0, browser: 10.0)
    private static let looks = Duration.milliseconds(2)

    /// What a thread did until now, in nanoseconds: for how long it ran and for how long it waited for its turn.
    struct Told: Equatable, Sendable { var ran: Double, waited: Double, isResting = true }

    /// The rest of a browser and of its pages since something was asked, in milliseconds.
    struct Work {
        private let first: [Int32: Told]
        private var last: [Int32: Told], at: ContinuousClock.Instant
        private(set) var rested: [Int32: Double] = [:]
        private let browser: Int32

        init(_ told: [Int32: Told], browser: Int32, at now: ContinuousClock.Instant) { (first, last, self.browser, at) = (told, told, browser, now) }

        /// - Parameter told: a thread that nobody told of before is taken as new, and one that is resting now for having rested until the last look only.
        /// - Returns: whether what was asked is over.
        mutating func isOver(_ told: [Int32: Told], at now: ContinuousClock.Instant) -> Bool {
            let hadPages = pagesRested(told)
            // What a page tells the browser it tells while it runs.
            if !hadPages, told.contains(where: { $0.key != browser && last[$0.key] != $0.value }) { rested[browser] = 0 }
            else { rest(browser, told, at: now) }
            for page in told.keys where page != browser { rest(page, told, at: now) }
            (last, at) = (told, now)
            return pagesRested(told) && rested[browser, default: 0] >= PageRest.enough.browser
        }

        /// The other way around: whether the browser has seen to all that the pages had told it when this began, and they know it did.
        mutating func isClear(_ told: [Int32: Told], at now: ContinuousClock.Instant) -> Bool {
            let hadBrowser = rested[browser, default: 0] >= PageRest.enough.browser
            for thread in told.keys where hadBrowser || thread == browser { rest(thread, told, at: now) }
            (last, at) = (told, now)
            // One that did not run since has nothing to hear of.
            return hadBrowser && told.count > 1 && told.allSatisfy { thread, did in
                thread == browser || (did.isResting && did == first[thread]) || rested[thread, default: 0] >= PageRest.enough.browser
            }
        }

        private func pagesRested(_ told: [Int32: Told]) -> Bool {
            told.count > 1 && told.keys.allSatisfy { $0 == browser || rested[$0, default: 0] >= PageRest.enough.pages }
        }

        private mutating func rest(_ thread: Int32, _ told: [Int32: Told], at now: ContinuousClock.Instant) {
            guard let before = last[thread], let did = told[thread], did.isResting else { return }
            let passed = at.duration(to: now) / .milliseconds(1)
            rested[thread, default: 0] += max(0, passed - max(0, did.ran - before.ran + did.waited - before.waited) / 1_000_000)
        }
    }

    /// Waits until nothing that a browser and its pages told each other before now is still on its way. While something is, a page that is asked
    /// tells of no more; what it begins to tell from now on has all that was drawn until now.
    /// - Returns: the threads to watch. Nil when `limit` came before.
    static func clear(browser: Int32, until limit: ContinuousClock.Instant) async -> Set<Int32>? {
        let threads = pages(of: browser)
        return await watch(threads, browser: browser, until: limit) { $0.isClear($1, at: $2) } ? threads : nil
    }

    /// Asks, and waits until what was asked is over.
    /// - Returns: false when `limit` came before.
    static func after(_ threads: Set<Int32>, browser: Int32, until limit: ContinuousClock.Instant, _ ask: () async -> Bool) async -> Bool {
        guard await ask() else { return false }
        return await watch(threads, browser: browser, until: limit) { $0.isOver($1, at: $2) }
    }

    /// One page that is gone, or that came since, may be the one that was to answer.
    static func areStill(_ threads: Set<Int32>, of browser: Int32) -> Bool { pages(of: browser).isSubset(of: threads) }

    private static func watch(_ threads: Set<Int32>, browser: Int32, until limit: ContinuousClock.Instant,
                              isDone: (inout Work, [Int32: Told], ContinuousClock.Instant) -> Bool) async -> Bool {
        var work = Work(told(of: threads), browser: browser, at: .now)
        while ContinuousClock.now < limit {
            try? await Task.sleep(for: looks)
            let told = told(of: threads)
            guard !Task.isCancelled, told.count == threads.count else { return false }
            if isDone(&work, told, .now) { return true }
        }
        return false
    }

    private static func told(of threads: Set<Int32>) -> [Int32: Told] {
        Dictionary(uniqueKeysWithValues: threads.compactMap { thread in
            guard let counts = text("/proc/\(thread)/task/\(thread)/schedstat"), let stat = text("/proc/\(thread)/task/\(thread)/stat") else { return nil }
            return told(counts: counts, stat: stat).map { (thread, $0) }
        })
    }

    static func told(counts: String, stat: String) -> Told? {
        let counts = counts.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard counts.count == 3, let state = afterName(stat).first else { return nil }
        return Told(ran: counts[0], waited: counts[1], isResting: state == "S")
    }

    /// The main thread of a browser and of each of its pages, which has the number of the process.
    private static func pages(of browser: Int32) -> Set<Int32> {
        var inside: [Int32: [Int32]] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? [] {
            guard let process = Int32(name), let parent = text("/proc/\(process)/stat").flatMap(parent(in:)) else { continue }
            inside[parent, default: []].append(process)
        }
        var all: Set<Int32> = [browser], pending = [browser]
        while let one = pending.popLast() {
            for process in inside[one] ?? [] {
                pending.append(process)
                if text("/proc/\(process)/cmdline")?.contains("--type=renderer") == true { all.insert(process) }
            }
        }
        return all
    }

    /// The name of the program is between parentheses, and may have anything in it.
    private static func afterName(_ stat: String) -> [Substring] { stat.lastIndex(of: ")").map { stat[stat.index(after: $0)...].split(whereSeparator: \.isWhitespace) } ?? [] }
    static func parent(in stat: String) -> Int32? { afterName(stat).dropFirst().first.flatMap { Int32($0) } }
    private static func text(_ path: String) -> String? { FileManager.default.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) } }
}
