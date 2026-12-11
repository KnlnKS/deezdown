import Foundation
import Testing
@testable import DeezDownKit

@Test func `the ledger remembers a download across launches until its file is gone`() async throws {
    let sandbox = try Sandbox()
    let file = sandbox.root.appending(path: "downloaded.json")
    let kept = try sandbox.write(Data(), to: "Album/01.flac")
    let lost = try sandbox.write(Data(), to: "Album/02.flac")

    let ledger = DownloadLedger(file: file)
    await ledger.record(.track("1"), at: kept)
    await ledger.record(.track("2"), at: lost)
    await ledger.record(.album("9"), at: kept.deletingLastPathComponent())
    try FileManager.default.removeItem(at: lost)

    let relaunched = DownloadLedger(file: file)
    await relaunched.prune()
    var snapshots = relaunched.snapshots.makeAsyncIterator()
    #expect(await snapshots.next() == [.track("1"): kept, .album("9"): kept.deletingLastPathComponent()])
}
