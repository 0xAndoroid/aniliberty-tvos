@testable import AniLibertyTV
import Combine
import Foundation
import Testing

struct TimeCodeChangeTests {
    private let local = TimeCodeData(episodeID: "e1", time: 120, updatedAt: nil)
    private let remote = TimeCodeData(episodeID: "e1", time: 600, updatedAt: nil)

    @Test func acceptedUploadRecordsTheBaselineAndKeepsTheRow() {
        var server: PlaybackPoint?
        let result = TimeCodeChange.accepted.merge(local, into: local, server: &server)
        #expect(result == local)
        #expect(server == PlaybackPoint(local))
    }

    @Test func downloadReplacesARowTheServerAlreadyConfirmed() {
        var server: PlaybackPoint? = PlaybackPoint(local)
        let result = TimeCodeChange.downloaded(edited: []).merge(remote, into: local, server: &server)
        #expect(result == remote)
        #expect(server == PlaybackPoint(remote))
    }

    @Test func downloadKeepsAnEditAwaitingUpload() {
        var server: PlaybackPoint? = PlaybackPoint(TimeCodeData(episodeID: "e1", time: 30))
        let result = TimeCodeChange.downloaded(edited: ["e1"]).merge(remote, into: local, server: &server)
        #expect(result == local)
        #expect(server == PlaybackPoint(remote))
    }

    @Test func downloadKeepsARowWithoutBaseline() {
        var server: PlaybackPoint?
        let result = TimeCodeChange.downloaded(edited: []).merge(remote, into: local, server: &server)
        #expect(result == local)
    }

    @Test func coalescingKeepsTheNewestValueAtItsFirstPosition() {
        let first = TimeCodeData(episodeID: "e1", time: 10, updatedAt: nil)
        let second = TimeCodeData(episodeID: "e2", time: 20, updatedAt: nil)
        let newer = TimeCodeData(episodeID: "e1", time: 90, updatedAt: nil)
        let third = TimeCodeData(episodeID: "e3", time: 30, updatedAt: nil)
        #expect(TimeCodeData.coalescing([first, second], with: [newer, third]) == [newer, second, third])
    }
}

struct TransferQueueTests {
    private let code = TimeCodeData(episodeID: "e1", time: 10, updatedAt: nil)

    @Test func waitingReadsShareOneRequestAndLeaveWhenAbandoned() {
        var queue = TransferQueue<Int>()
        let startsDraining = queue.upload([code])
        #expect(startsDraining)
        let ids = (0..<20).map { _ in UUID() }
        for (index, id) in ids.enumerated() {
            let started = queue.download(id: id, waiter: index)
            #expect(!started)
        }
        #expect(queue.transfers.count == 2)
        ids.forEach { queue.abandon($0) }
        #expect(queue.transfers.count == 1)
    }

    @Test func readsDoNotMoveAheadOfALaterUpload() {
        var queue = TransferQueue<Int>()
        _ = queue.upload([code])
        _ = queue.download(id: UUID(), waiter: 1)
        _ = queue.upload([code])
        _ = queue.download(id: UUID(), waiter: 2)
        _ = queue.upload([TimeCodeData(episodeID: "e1", time: 90, updatedAt: nil)])
        _ = queue.download(id: UUID(), waiter: 3)
        let shape = queue.transfers.map { transfer -> String in
            switch transfer {
            case .upload(let items): return "U\(items.map(\.time))"
            case .download(let waiters): return "D\(waiters.map(\.waiter))"
            }
        }
        #expect(shape == ["U[10.0]", "D[1]", "U[90.0]", "D[2, 3]"])
    }
}

struct DefaultsBudgetTests {
    private let encoder = JSONEncoder()

    @Test func keepsTheLongestPrefixThatFits() throws {
        // ["aaaa"] takes 8 bytes and each further item 7, so four items take 29 and five 36.
        let items = ["aaaa", "bbbb", "cccc", "dddd", "eeee"]
        let data = try DefaultsBudget.encodeLongestPrefix(of: items, recordLimit: 100, within: 30, encode: encoder.encode)
        #expect(try JSONDecoder().decode([String].self, from: data) == ["aaaa", "bbbb", "cccc", "dddd"])
    }

    @Test func skipsAnOversizedRecordInsteadOfEvictingTheRest() throws {
        let items = [String(repeating: "x", count: 200), "aaaa", "bbbb"]
        let data = try DefaultsBudget.encodeLongestPrefix(of: items, recordLimit: 100, within: 150, encode: encoder.encode)
        #expect(try JSONDecoder().decode([String].self, from: data) == ["aaaa", "bbbb"])
    }
}

struct OTPLoginTests {
    @Test func successfulResponseArrivesBeforeCompletion() async throws {
        let login: AnyPublisher<LoginResponse, Error> = .just(LoginResponse(token: "accepted"))
        for _ in 0..<500 {
            let responses = try await login.withOTPLoginTimeout(10).collect().firstValue()
            try #require(responses.map(\.token) == ["accepted"])
        }
    }
}

struct OTPSignInErrorTests {
    @Test(arguments: [401, 500])
    func treatsAnUnacceptedCodeAsPending(code: Int) {
        #expect(OTPSignInError.classify(loginError: AppError.network(statusCode: code)) as? OTPSignInError == .pending)
    }

    @Test func treatsAMissingCodeAsExpired() {
        #expect(OTPSignInError.classify(loginError: AppError.network(statusCode: 404)) as? OTPSignInError == .expired)
    }

    @Test func passesOtherFailuresThrough() {
        let error = OTPSignInError.classify(loginError: AppError.network(statusCode: 403))
        #expect(error as? OTPSignInError == nil)
    }
}
