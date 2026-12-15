import AppModels
import Foundation
import os
import Testing

@Suite struct FolderWatchTests {
    private let card = URL(fileURLWithPath: "/Volumes/Card", isDirectory: true)
    private let server = URL(fileURLWithPath: "/Volumes/Server/Pulls", isDirectory: true)

    @Test func aFolderIsLookedAtAndLookedAtAgain() async {
        let answer = OSAllocatedUnfairLock(initialState: FolderReach.there)
        let watch = FolderWatch { _ in answer.withLock { $0 } }
        #expect(watch.reach(of: card) == nil)

        watch.look(at: [card])
        #expect(await eventually { watch.reach(of: card) == .there })
        answer.withLock { $0 = .driveNotConnected }
        watch.look(at: [card])
        // Until the new answer is in, the old one stands
        #expect(watch.reach(of: card) == .there)
        #expect(await eventually { watch.reach(of: card) == .driveNotConnected })
    }

    @Test func aServerThatDoesNotAnswerHoldsUpNothingElse() async {
        let goesOn = DispatchSemaphore(value: 0)
        let looks = OSAllocatedUnfairLock(initialState: 0)
        let server = server
        let watch = FolderWatch { folder in
            guard folder == server else { return .there }
            looks.withLock { $0 += 1 }
            goesOn.wait()
            return .missing
        }
        // As when the app comes to the front again and again
        for _ in 0..<50 { watch.look(at: [server, card]) }

        #expect(await eventually { watch.reach(of: card) == .there })
        #expect(watch.reach(of: server) == nil)
        #expect(await eventually { looks.withLock { $0 } == 1 })

        // Once it answers it is asked once more, since things may have changed while it was silent
        goesOn.signal()
        #expect(await eventually { looks.withLock { $0 } == 2 })
        goesOn.signal()
        #expect(await eventually { watch.reach(of: server) == .missing })
        #expect(looks.withLock { $0 } == 2)
    }
}
