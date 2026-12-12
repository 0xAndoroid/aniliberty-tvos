//
//  EpisodesRepository.swift
//  Anilibria
//
//  Created by Ivan Morozov on 26.11.2025.
//  Copyright © 2025 Иван Морозов. All rights reserved.
//

import DITranquillity
import Foundation
import Combine
import CoreData

final class EpisodesRepositoryPart: DIPart {
    static func load(container: DIContainer) {
        #if os(tvOS)
        container.register(EpisodesDefaultsRepository.init)
            .as(EpisodesRepository.self)
            .lifetime(.single)
        #else
        container.register(EpisodesRepositoryImp.init)
            .as(EpisodesRepository.self)
            .lifetime(.single)
        #endif
    }
}

protocol EpisodesRepository {
    func apply(_ change: TimeCodeChange, items: [TimeCodeData], for userID: Int?)
    func getTimeCode(for userID: Int?, episodeID: String) -> TimeCodeData?
    func getTimeCodes(for userID: Int?, episodeIDs: [String]) -> AnyPublisher<[String: TimeCodeData], Never>
}

struct PlaybackPoint: Codable, Equatable {
    let time: TimeInterval
    let watched: Bool

    init(_ code: TimeCodeData) {
        time = code.time
        watched = code.isWatched
    }
}

enum TimeCodeChange {
    case local
    case accepted
    case downloaded(edited: Set<String>)

    func merge(_ code: TimeCodeData, into current: TimeCodeData?, server: inout PlaybackPoint?) -> TimeCodeData? {
        switch self {
        case .local:
            return code
        case .accepted:
            server = PlaybackPoint(code)
            return current
        case .downloaded(let edited):
            let previous = server
            server = PlaybackPoint(code)
            // The wire has no edit version. An existing row with no baseline may be a failed pre-upgrade save.
            if let current, previous == nil || previous == server || edited.contains(code.episodeID) {
                return current
            }
            return code
        }
    }
}

final class EpisodesRepositoryImp: EpisodesRepository {
    let holder: CoreDataHolder

    init(holder: CoreDataHolder) {
        self.holder = holder
    }

    func getTimeCode(for userID: Int?, episodeID: String) -> TimeCodeData? {
        holder.context.performAndWait {
            holder.context.fetch(
                EpisodeContextEntity.self,
                predicate: NSPredicate(
                    format: "userID == %lld AND episodeID == %@",
                    Int64(userID ?? 0),
                    episodeID
                )
            )
            .first?.toTimeCode()
        }
    }

    func apply(_ change: TimeCodeChange, items: [TimeCodeData], for userID: Int?) {
        let context = holder.context
        let key = "EPISODE_SERVER_\(userID ?? 0)"
        context.performAndWait {
            var server: [String: PlaybackPoint] = UserDefaults.standard[key] ?? [:]
            let predicate = NSPredicate(
                format: "userID == %lld AND episodeID in %@",
                Int64(userID ?? 0),
                items.map(\.episodeID)
            )
            var rows: [String: EpisodeContextEntity] = [:]
            for entity in context.fetch(EpisodeContextEntity.self, predicate: predicate) {
                if let id = entity.episodeID { rows[id] = entity }
            }

            for code in items {
                let id = code.episodeID
                let current = rows[id]?.toTimeCode()
                let result = change.merge(code, into: current, server: &server[id])
                if let result, result != current {
                    let row = rows[id] ?? EpisodeContextEntity(context: context)
                    row.update(with: result, userID: userID)
                    rows[id] = row
                }
            }
            context.saveIfNeeded()
            if case .local = change { return }
            UserDefaults.standard[key] = server
        }
    }

    func getTimeCodes(for userID: Int?, episodeIDs: [String]) -> AnyPublisher<[String: TimeCodeData], Never> {
        holder.getBackgroundContext().map { context in
            let predicate = NSPredicate(
                format: "userID == %lld AND episodeID in %@",
                Int64(userID ?? 0),
                episodeIDs
            )
            return context.fetch(EpisodeContextEntity.self, predicate: predicate)
                .reduce([:], { result, item in
                    var nextResult = result
                    if let id = item.episodeID {
                        nextResult[id] = item.toTimeCode()
                    }
                    return nextResult
                })
        }.eraseToAnyPublisher()
    }
}

extension EpisodeContextEntity {
    func toTimeCode() -> TimeCodeData {
        TimeCodeData(
            episodeID: episodeID ?? "",
            time: time,
            isWatched: isWatched,
            updatedAt: updatedAt
        )
    }

    func update(with data: TimeCodeData, userID: Int?) {
        if self.episodeID?.isEmpty != false {
            self.episodeID = data.episodeID
        }
        if let id = userID {
            self.userID = Int64(id)
        } else {
            self.userID = 0
        }
        self.time = data.time
        self.isWatched = data.isWatched
        self.updatedAt = data.updatedAt
    }
}
