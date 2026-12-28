import Foundation
import VersaillesCore
import VersaillesPlatform

/// Reads the whole accessibility tree of the document a snapshot shows, only to look for instructions aimed at
/// the agent (`ScreenInstructionDetector`).
///
/// The observation the planner gets is bounded (500 elements) and leaves out elements without an area: a page
/// can hide its instructions past the bound or in a box of zero size. The suspicious-page rule
/// (`SuspiciousPagePolicy`) must not depend on that cut, nor on what part of the snapshot went into the prompt,
/// so the coordinator asks for this reading before the first step that acts on a document.
public protocol PageInstructionScanning: Sendable {
    /// What is known of the whole tree of the document `snapshot` shows, read once per document and kept; nil when it
    /// could not be read. A long page is read in parts: the first is waited for, the others are not.
    func pageInstructionScan(for snapshot: AccessibilitySnapshot) async -> PageInstructionScan?
    /// What is known already, waiting for nothing: for a step that only moves over the page.
    func pageInstructionScanSoFar(for snapshot: AccessibilitySnapshot) async -> PageInstructionScan?
    /// Waits for the last part of the reading, for a step that may not go on less. A reading that was given up on is begun again. Still
    /// not whole when the document could not be read to its end.
    func wholePageInstructionScan(for snapshot: AccessibilitySnapshot) async -> PageInstructionScan?
}

extension PageInstructionScanning {
    public func pageInstructionScanSoFar(for snapshot: AccessibilitySnapshot) async -> PageInstructionScan? { nil }
    public func wholePageInstructionScan(for snapshot: AccessibilitySnapshot) async -> PageInstructionScan? {
        await pageInstructionScan(for: snapshot)
    }
}

/// What the reading of a document's tree found so far.
public struct PageInstructionScan: Sendable, Equatable {
    /// Where the reader actually found this part, which can change between two calls into the same application.
    public let document: ScreenDocument
    public var assessment: ScreenInstructionAssessment
    /// False while part of the page was not read: finding nothing says nothing yet.
    public var isWhole: Bool
    /// How many elements were read, in all the parts.
    var elements = 0

    public init(document: ScreenDocument, assessment: ScreenInstructionAssessment, isWhole: Bool) {
        self.document = document
        self.assessment = assessment
        self.isWhole = isWhole
    }
}

/// The few readings kept by `ScreenObserver`, one per document, oldest dropped first.
struct PageScanCache {
    struct Entry {
        var query: AccessibilityQuery
        var first: Task<PageInstructionScan?, Never>
        /// The latest part, which counts everything read before it.
        var latest: PageInstructionScan?
        /// Parts in a row that read nothing new. One may be a reading that lost its place and began again, and read as much
        /// as the first; after two, what is missing does not answer.
        var idleParts = 0
        var isStuck: Bool { idleParts > 1 }
        var parts = 1
        /// Something changed on the screen while it was not whole.
        var changed = false
        /// It was read once more for that: a page that never rests is not read forever.
        var isReadAgain = false
    }

    private(set) var order: [ScreenDocument] = []
    private var entries: [ScreenDocument: Entry] = [:]
    let capacity: Int

    init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    subscript(document: ScreenDocument) -> Entry? { entries[document] }

    mutating func insert(_ entry: Entry, for document: ScreenDocument) {
        if entries[document] == nil { order.append(document) }
        entries[document] = entry
        while order.count > capacity {
            let dropped = order.removeFirst()
            entries.removeValue(forKey: dropped)
        }
    }

    /// What a reading in parts already passed may be other now.
    mutating func changed(_ document: ScreenDocument) {
        guard entries[document]?.latest?.isWhole != true else { return }
        entries[document]?.changed = true
    }

    /// The query of the next part. The first one asked for after a change begins the page again, once.
    mutating func nextQuery(for document: ScreenDocument) -> AccessibilityQuery? {
        if let entry = entries[document], entry.changed, !entry.isReadAgain {
            readAgain(document)
            entries[document]?.isReadAgain = true
        }
        return entries[document]?.query
    }

    /// Begins the reading again, keeping what was found.
    mutating func readAgain(_ document: ScreenDocument) {
        entries[document]?.query.sweep = UUID()
        entries[document]?.idleParts = 0
        entries[document]?.parts = 1
    }

    mutating func forget(_ document: ScreenDocument) {
        entries.removeValue(forKey: document)?.first.cancel()
        order.removeAll { $0 == document }
    }

    /// Takes in a part of the reading named `sweep`. `counts`: it is one more, and was not cut short for another reading.
    mutating func update(_ document: ScreenDocument, sweep: UUID?, with part: PageInstructionScan, counts: Bool) {
        guard var entry = entries[document], entry.query.sweep == sweep else { return }
        var part = part
        // The last part of a reading in parts with a change in the middle is not the last: the page is read once more.
        if entry.changed, !entry.isReadAgain, entry.latest != nil { part.isWhole = false }
        // What was found stays found, whatever the page became since.
        if let before = entry.latest?.assessment, before.probability > part.assessment.probability { part.assessment = before }
        if counts {
            entry.parts += 1
            entry.idleParts = entry.latest?.elements == part.elements ? entry.idleParts + 1 : 0
        }
        entry.latest = part
        entries[document] = entry
    }

    /// A part that could not be read is one of the few there are: an application that is gone is not asked forever.
    mutating func partFailed(_ document: ScreenDocument, sweep: UUID?) {
        guard entries[document]?.query.sweep == sweep else { return }
        entries[document]?.parts += 1
    }

    mutating func removeAll() {
        for entry in entries.values { entry.first.cancel() }
        entries.removeAll()
        order.removeAll()
    }
}

enum PageInstructionReading {
    /// The query for the reading: the same application as the snapshot, every element whatever its frame,
    /// far past the planner's bound.
    static func query(for app: AppRef, base: AccessibilityQuery) -> AccessibilityQuery {
        var query = base
        query.app = app
        query.record = .nothing
        query.sweep = UUID()
        return query
    }

    /// The assessment of a full reading, without Versailles' own interface.
    static func assess(
        _ snapshot: AccessibilitySnapshot,
        ownProcessID: Int32?,
        ownBundleIdentifiers: Set<String>
    ) -> ScreenInstructionAssessment {
        var readable = snapshot
        readable.elements.removeAll { element in
            ObservationMetadataExtractor.isOwnVersailles(
                owner: element.app ?? snapshot.app,
                ownProcessID: ownProcessID,
                ownBundleIdentifiers: ownBundleIdentifiers
            )
        }
        return ScreenInstructionDetector.assess(snapshot: readable)
    }
}
