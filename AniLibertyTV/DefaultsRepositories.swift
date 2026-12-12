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
// in UserDefaults on tvOS, each with a limit on the number of records.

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
    private static let limit = 2000

    func apply(_ change: TimeCodeChange, items: [TimeCodeData], for userID: Int?) {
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
        if positions.count > Self.limit {
            let newest = positions.sorted { lhs, rhs in
                if lhs.value.isConfirmed != rhs.value.isConfirmed {
                    return !lhs.value.isConfirmed
                }
                return lhs.value.updatedAt > rhs.value.updatedAt
            }.prefix(Self.limit)
            positions = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        UserDefaults.standard[Self.key] = positions
    }

    func getTimeCode(for userID: Int?, episodeID: String) -> TimeCodeData? {
        positions[Self.key(userID, episodeID)].map { Self.timeCode(episodeID, $0) }
    }

    func getTimeCodes(for userID: Int?, episodeIDs: [String]) -> AnyPublisher<[String: TimeCodeData], Never> {
        let positions = positions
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

/// The continue row: the newest 100 titles. An entry holds the part of a title's JSON that the row shows, so the
/// stored list also decodes as `[Series]`; the title page loads the rest from the service.
final class HistoryDefaultsRepository: HistoryRepository {
    private struct Entry: Codable {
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
    }

    private static let key = "TV_HISTORY_KEY"
    private static let limit = 100

    func getSeriesHistory() -> AnyPublisher<[Series], Never> {
        // Decoded off the main thread, as in the Core Data repository: decoding a title converts its description
        // from HTML, which takes about 2 ms a title even when the description is empty.
        Deferred { Just(UserDefaults.standard[Self.key] ?? [Series]()) }
            .subscribe(on: DispatchQueue.global(qos: .userInitiated))
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func getActiveEpisode(for seriesID: Int, userID: Int?) -> ActiveEpisode? {
        guard let entry = entries.first(where: { $0.id == seriesID }) else { return nil }
        guard let viewers = entry.viewers else { return .legacy(entry.episodeID) }
        return viewers[userID ?? 0].map(ActiveEpisode.id)
    }

    func add(series: Series, episodeID: String, userID: Int?) {
        let entries = entries
        var viewers = entries.first { $0.id == series.id }?.viewers ?? [:]
        viewers[userID ?? 0] = episodeID
        let entry = Entry(
            id: series.id,
            name: Entry.Name(main: series.name?.main ?? ""),
            poster: Entry.Poster(src: series.poster?.absoluteString),
            episodeID: episodeID,
            viewers: viewers
        )
        UserDefaults.standard[Self.key] = Array(([entry] + entries.filter { $0.id != series.id }).prefix(Self.limit))
    }

    func remove(seriesID: Int) {
        UserDefaults.standard[Self.key] = entries.filter { $0.id != seriesID }
    }

    private var entries: [Entry] {
        UserDefaults.standard[Self.key] ?? []
    }
}
