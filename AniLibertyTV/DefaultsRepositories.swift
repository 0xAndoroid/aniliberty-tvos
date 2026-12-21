//
//  DefaultsRepositories.swift
//  AniLibertyTV
//
//  Created by Andrew Tretyakov on 15.11.2026.
//  Copyright © 2026 Andrew Tretyakov. All rights reserved.
//

import Combine
import Foundation

// tvOS may delete everything an app stores on the device except its UserDefaults, and it terminates an app
// whose UserDefaults reach 1 MB (it warns at 512 kB). The watch positions and the continue row therefore live
// in UserDefaults on tvOS, each under a byte budget that keeps their sum well below the warning.

enum DefaultsBudget {
    /// Encodes the longest prefix of `items` whose encoding fits in `limit` bytes, so callers order `items` by
    /// what to keep first. An item whose own encoding exceeds `recordLimit` is skipped rather than counted, so
    /// one oversized record cannot evict the rest. Assumes a longer prefix never encodes shorter, as holds for
    /// JSON arrays and objects.
    static func encodeLongestPrefix<Item>(
        of items: [Item],
        recordLimit: Int,
        within limit: Int,
        encode: ([Item]) throws -> Data
    ) rethrows -> Data {
        let items = try items.filter { try encode([$0]).count <= recordLimit }
        let all = try encode(items)
        if all.count <= limit { return all }
        var fitting = try encode([])
        var low = 0
        var high = items.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            let data = try encode(Array(items.prefix(middle)))
            if data.count <= limit {
                fitting = data
                low = middle
            } else {
                high = middle - 1
            }
        }
        return fitting
    }
}

final class EpisodesDefaultsRepository: EpisodesRepository {
    private struct Position: Codable {
        let time: TimeInterval
        let isWatched: Bool
        let updatedAt: Date
        let server: PlaybackPoint?

        var isConfirmed: Bool {
            server?.time == time && server?.watched == isWatched
        }
    }

    private static let key = "TV_POSITIONS_KEY"
    private static let byteBudget = 320_000
    /// About 25 times a real record, which holds a UUID episode ID and a few numbers.
    private static let recordLimit = 4_000

    private let lock = NSLock()

    func apply(_ change: TimeCodeChange, items: [TimeCodeData], for userID: Int?) {
        lock.withLock {
            var positions = positions
            let now = Date()
            for code in items {
                let key = Self.key(userID, code.episodeID)
                let old = positions[key]
                let current = old.map { Self.timeCode(code.episodeID, $0) }
                var server = old?.server
                guard let value = change.merge(code, into: current, server: &server) else { continue }
                positions[key] = Position(
                    time: value.time,
                    isWatched: value.isWatched,
                    updatedAt: value == current ? old?.updatedAt ?? now : now,
                    server: server
                )
            }
            // Unconfirmed positions go first: evicting one would lose progress the server never received.
            let ordered = positions.sorted { lhs, rhs in
                if lhs.value.isConfirmed != rhs.value.isConfirmed {
                    return !lhs.value.isConfirmed
                }
                return lhs.value.updatedAt > rhs.value.updatedAt
            }
            let encoder = JSONEncoder()
            if let data = try? DefaultsBudget.encodeLongestPrefix(
                of: ordered,
                recordLimit: Self.recordLimit,
                within: Self.byteBudget,
                encode: { kept in try encoder.encode(Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })) }
            ) {
                UserDefaults.standard.set(data, forKey: Self.key)
            }
        }
    }

    func getTimeCode(for userID: Int?, episodeID: String) -> TimeCodeData? {
        lock.withLock {
            positions[Self.key(userID, episodeID)].map { Self.timeCode(episodeID, $0) }
        }
    }

    func getTimeCodes(for userID: Int?, episodeIDs: [String]) -> AnyPublisher<[String: TimeCodeData], Never> {
        let positions = lock.withLock { positions }
        var timeCodes: [String: TimeCodeData] = [:]
        for episodeID in episodeIDs {
            timeCodes[episodeID] = positions[Self.key(userID, episodeID)].map { Self.timeCode(episodeID, $0) }
        }
        return .just(timeCodes)
    }

    private var positions: [String: Position] {
        UserDefaults.standard[Self.key] ?? [:]
    }

    private static func key(_ userID: Int?, _ episodeID: String) -> String {
        "\(userID ?? 0)/\(episodeID)"
    }

    private static func timeCode(_ episodeID: String, _ position: Position) -> TimeCodeData {
        TimeCodeData(
            episodeID: episodeID,
            time: position.time,
            isWatched: position.isWatched,
            updatedAt: position.updatedAt
        )
    }
}

/// The continue row, newest first.
final class HistoryDefaultsRepository: HistoryRepository {
    /// The stored layout keeps the JSON shape of the title fields it holds, which earlier builds wrote.
    private struct HistoryEntry: Codable {
        struct Name: Codable {
            let main: String
        }

        struct Poster: Codable {
            let src: String?
        }

        let id: Int
        let name: Name
        let poster: Poster
        let episodeID: String
        let viewers: [Int: String]?

        var preview: SeriesPreview {
            SeriesPreview(id: id, name: name.main, poster: URLConverter().convert(from: poster.src))
        }
    }

    private static let key = "TV_HISTORY_KEY"
    private static let byteBudget = 48_000
    /// About 10 times a real entry, which holds a title, a poster path and a few episode IDs.
    private static let recordLimit = 4_000

    private let lock = NSLock()

    func getPreviews() -> AnyPublisher<[SeriesPreview], Never> {
        .just(lock.withLock { entries }.map(\.preview))
    }

    func getActiveEpisode(for seriesID: Int, userID: Int?) -> ActiveEpisode? {
        guard let entry = lock.withLock({ entries.first { $0.id == seriesID } }) else { return nil }
        guard let viewers = entry.viewers else { return .legacy(entry.episodeID) }
        return viewers[userID ?? 0].map(ActiveEpisode.id)
    }

    func add(series: Series, episodeID: String, userID: Int?) {
        lock.withLock {
            let entries = entries
            var viewers = entries.first { $0.id == series.id }?.viewers ?? [:]
            viewers[userID ?? 0] = episodeID
            let entry = HistoryEntry(
                id: series.id,
                name: HistoryEntry.Name(main: series.name?.main ?? ""),
                poster: HistoryEntry.Poster(src: series.poster?.absoluteString),
                episodeID: episodeID,
                viewers: viewers
            )
            // An entry too large to store leaves the title's previous entry in place.
            guard let size = try? JSONEncoder().encode([entry]).count, size <= Self.recordLimit else { return }
            store([entry] + entries.filter { $0.id != series.id })
        }
    }

    func remove(seriesID: Int) {
        lock.withLock {
            store(entries.filter { $0.id != seriesID })
        }
    }

    private var entries: [HistoryEntry] {
        UserDefaults.standard[Self.key] ?? []
    }

    private func store(_ entries: [HistoryEntry]) {
        let encoder = JSONEncoder()
        if let data = try? DefaultsBudget.encodeLongestPrefix(
            of: entries,
            recordLimit: Self.recordLimit,
            within: Self.byteBudget,
            encode: encoder.encode
        ) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
