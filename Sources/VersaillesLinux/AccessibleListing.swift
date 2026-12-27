import Foundation

/// What a program of GTK 4 says of all its objects in one answer (`Cache.GetItems`), in the time of asking about a few of them.
/// It says what each object is, never which of them a window shows: hidden ones are there as if they showed, at the place of another
/// one that nobody asked about yet and that is missing. Which are there, each object says by itself.
struct AccessibleListing: Sendable {
    struct Item: Sendable {
        var parent: Accessible?
        var childCount: Int
        var interfaces: Set<String>
        var name: String
        var role: Int
        var description: String
        var states: AccessibleStates
    }

    /// Of all the windows of a program together, hidden things included.
    static let most = 10_000

    private(set) var items: [Accessible: Item] = [:]
    /// What each object with something inside answered when asked.
    private(set) var children: [Accessible: [Accessible]] = [:]

    /// Each as `(itself, program, parent, place in the parent, how many children, interfaces, name, role, description, states)`. Nil when it
    /// says two things of the same object, for what is not a list and for a list of more than is worth going through.
    init?(_ answer: BusValue?) {
        guard case let .list(lines)? = answer?[0], lines.count <= Self.most else { return nil }
        for told in lines {
            guard told.list.count == 10, let object = Accessible(told[0]), let count = told[4]?.whole, let role = told[7]?.whole else { continue }
            let item = Item(parent: Accessible(told[2]), childCount: count, interfaces: Set((told[5]?.list ?? []).compactMap(\.text)),
                            name: told[6]?.text ?? "", role: role, description: told[8]?.text ?? "", states: AccessibleStates(told[9]))
            guard items.updateValue(item, forKey: object) == nil else { return nil }
        }
    }

    enum Verdict: Equatable {
        /// Everything in the window is known, something there shows, and the program has no password nor page of another program anywhere, not even hidden.
        case clear
        /// Something went away or did not answer: whether it was a password that is in the picture, nobody can say any more.
        case lost
        /// The window has to be read object by object. A moment ago it had these passwords, and these others whose inside nobody told.
        case unsure(passwords: [Accessible], unread: [Accessible])
    }

    /// - Returns: also the listing itself when it has all that is in the window, password or not.
    ///
    /// The first list says whom to ask what they hold, and what they name that is not in it is asked at once. While they answer the program
    /// goes on, and may move a field or turn one into a password: the list is asked for again after all of them answered, and has to agree
    /// with them and to have all they named. What it has that nobody was asked about yet is asked too, until there is no more.
    static func verdict(on window: Accessible, list: () async -> BusValue?,
                        children: ([Accessible]) async -> [(Accessible, [Accessible]?)]) async -> (verdict: Verdict, whole: AccessibleListing?) {
        guard let first = AccessibleListing(await list()) else { return (.unsure(passwords: [], unread: []), nil) }
        let pages = [AccessibleKind.webDocument, AccessibleKind.webFrame]
        var last = first, told: [Accessible: [Accessible]] = [:], secret: Set<Accessible> = first.passwords, untold = first.holders(under: window)
        var round = 0, shrank = false
        while true {
            round += 1
            // As deep as a window is read. What is left then is in the next list.
            for _ in 0..<60 where !untold.isEmpty {
                var named: Set<Accessible> = []
                for (holder, inside) in await children(untold) {
                    guard let inside else { return (.lost, nil) }
                    told[holder] = inside
                    shrank = shrank || inside.count < last.items[holder]?.childCount ?? 0
                    named.formUnion(inside)
                }
                // What another program draws in this one is never in its list.
                untold = Array(named.filter { $0.program == window.program && told[$0] == nil && last.items[$0] == nil })
            }
            // Of all of them, for one that held a password may have gone before the one that held it answered.
            guard let next = AccessibleListing(await list()), !secret.union(told.values.joined()).contains(where: {
                $0.program == window.program && next.items[$0]?.states.contains(.defunct) != false
            }) else { return (.lost, nil) }
            last = next
            secret.formUnion(last.passwords)
            // What was only hidden is still in the list, as if it showed: with a password there, it may be what a box no longer has.
            if shrank, !secret.isEmpty { return (.lost, nil) }

            let isRisky = !secret.isEmpty || last.items.values.contains { pages.contains($0.role) }
            var isKnown = true, showsSomething = false, passwords: [Accessible] = [], unread: [Accessible] = [], pending = [window], seen: Set<Accessible> = []
            while let object = pending.popLast() {
                guard seen.insert(object).inserted else { isKnown = false; continue }
                if secret.contains(object) { passwords.append(object) }
                let item = last.items[object], inside = told[object] ?? []
                if told[object] == nil, item?.childCount != 0 { unread.append(object) }
                isKnown = isKnown && item?.childCount == inside.count
                showsSomething = showsSomething || object != window && item?.states.contains(.showing) == true
                pending += inside
            }
            // A password that is listed in this window and that nothing in it holds: hidden, or its box did not tell of it.
            if secret.contains(where: { !seen.contains($0) && last.isUnder(window, $0) }) { isKnown = false }
            untold = unread.filter { last.items[$0] != nil }
            // Only what keeps growing gets this far.
            if untold.isEmpty || round == 8 {
                last.children = told
                isKnown = isKnown && showsSomething
                return (isKnown && !isRisky ? .clear : .unsure(passwords: passwords, unread: unread), isKnown ? last : nil)
            }
        }
    }

    private var passwords: Set<Accessible> { Set(items.filter { $0.value.role == AccessibleKind.passwordText }.keys) }

    /// Also when what holds it is not listed: nothing tells then that it is in another window.
    private func isUnder(_ window: Accessible, _ object: Accessible) -> Bool {
        var current = object
        for _ in 0..<60 where current != window {
            guard let parent = items[current]?.parent, items[parent] != nil else {
                return current == object || ![AccessibleKind.frame, AccessibleKind.window].contains(items[current]?.role)
            }
            current = parent
        }
        return true
    }

    /// The window and what is in it, hidden or not, of what has something inside.
    func holders(under window: Accessible) -> [Accessible] {
        let families = Dictionary(grouping: items.keys) { items[$0]?.parent }
        var found: [Accessible] = [], pending = [window], seen: Set<Accessible> = []
        while let object = pending.popLast() {
            guard seen.insert(object).inserted else { continue }
            if items[object]?.childCount != 0 { found.append(object) }
            pending += families[object] ?? []
        }
        return found
    }
}
