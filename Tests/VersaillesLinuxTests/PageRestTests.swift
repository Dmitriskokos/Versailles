import Foundation
import Testing
@testable import VersaillesLinux

@Suite("When a browser has done what it was asked")
struct PageRestTests {
    private let start = ContinuousClock.now
    /// The browser is 1.
    private func isOver(_ work: inout PageRest.Work, _ told: [Int32: PageRest.Told], at milliseconds: Double) -> Bool { work.isOver(told, at: start + .milliseconds(milliseconds)) }
    private func told(ran: Double, waited: Double = 0, isResting: Bool = true) -> PageRest.Told { .init(ran: ran * 1_000_000, waited: waited * 1_000_000, isResting: isResting) }

    @Test("It is over when every page rested enough, and the browser after them")
    func over() {
        let still = [1: told(ran: 5), 2: told(ran: 5), 3: told(ran: 5)] as [Int32: PageRest.Told]
        var work = PageRest.Work(still, browser: 1, at: start), other = still
        #expect(!isOver(&work, still, at: 15))
        other[3] = told(ran: 15)
        #expect(!isOver(&work, other, at: 25), "one of them was at work")
        #expect(!isOver(&work, other, at: 31), "all the pages rested, and the browser for too short a time since one ran")
        #expect(isOver(&work, other, at: 36))
    }

    @Test("Nothing is on its way once the browser rested, and after it the pages that ran since")
    func clear() {
        func isClear(_ work: inout PageRest.Work, _ told: [Int32: PageRest.Told], at milliseconds: Double) -> Bool { work.isClear(told, at: start + .milliseconds(milliseconds)) }
        let still = [1: told(ran: 5), 2: told(ran: 5), 3: told(ran: 5)] as [Int32: PageRest.Told]
        var work = PageRest.Work(still, browser: 1, at: start), other = still
        #expect(!isClear(&work, still, at: 8))
        #expect(!isClear(&work, still, at: 12), "the browser rested, and only now")
        #expect(isClear(&work, still, at: 13), "no page ran")
        work = PageRest.Work(still, browser: 1, at: start)
        other[3] = told(ran: 6)
        #expect(!isClear(&work, other, at: 12))
        #expect(!isClear(&work, other, at: 20), "it may have heard of it only now")
        #expect(isClear(&work, other, at: 23))
        work = PageRest.Work([1: told(ran: 0)], browser: 1, at: start)
        #expect(!isClear(&work, [1: told(ran: 0)], at: 50) && !isClear(&work, [1: told(ran: 0)], at: 90), "with no page there is nobody to ask")
    }

    @Test("A page that never stops for long rests a little at a time, and the time it waited for its turn is no rest")
    func neverStill() {
        func now(_ step: Int, waited: Double = 0) -> [Int32: PageRest.Told] { [1: told(ran: 0), 2: told(ran: Double(step) * 10, waited: Double(step) * waited)] }
        func steps(waited: Double) -> Int? {
            var work = PageRest.Work(now(0), browser: 1, at: start)
            return (1...40).first { isOver(&work, now($0, waited: waited), at: Double($0) * 16) }
        }
        #expect(steps(waited: 0) == 5, "six milliseconds in every sixteen, and then the browser")
        #expect(steps(waited: 6) == nil)
    }

    @Test("What was not there, what runs right now and a browser with no page are not at rest")
    func unknown() {
        for now: [Int32: PageRest.Told] in [[1: told(ran: 0), 2: told(ran: 0, isResting: false)], [1: told(ran: 0), 2: told(ran: 0), 3: told(ran: 0, isResting: false)], [1: told(ran: 0)]] {
            var work = PageRest.Work([1: told(ran: 0), 2: told(ran: 0)], browser: 1, at: start)
            #expect(!isOver(&work, now, at: 100) && !isOver(&work, now, at: 200) && !isOver(&work, now, at: 300))
        }
    }

    @Test("What the system tells of a thread is read after the name of its program, whatever the name has")
    func told() {
        #expect(PageRest.parent(in: "41 (chrome) S 40 1 1 0") == 40)
        #expect(PageRest.parent(in: "41 (a) S 7 (b) R 40 1 1 0") == 40)
        #expect(PageRest.parent(in: "") == nil)
        #expect(PageRest.told(counts: "5 6 7\n", stat: "41 (a) R b) S 40 1") == .init(ran: 5, waited: 6))
        #expect(PageRest.told(counts: "5 6 7\n", stat: "41 (a) R 40 1") == .init(ran: 5, waited: 6, isResting: false))
        #expect(PageRest.told(counts: "", stat: "41 (a) R 40 1") == nil)
    }
}
