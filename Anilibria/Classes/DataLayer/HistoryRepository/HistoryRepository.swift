//
//  HistoryRepository.swift
//  Anilibria
//
//  Created by Ivan Morozov on 02.12.2025.
//  Copyright © 2025 Иван Морозов. All rights reserved.
//

import DITranquillity
import Foundation
import Combine
import CoreData

final class HistoryRepositoryPart: DIPart {
    static func load(container: DIContainer) {
        #if os(tvOS)
        container.register(HistoryDefaultsRepository.init)
            .as(HistoryRepository.self)
            .lifetime(.single)
        #else
        container.register(HistoryRepositoryImp.init)
            .as(HistoryRepository.self)
            .lifetime(.single)
        #endif
    }
}

protocol HistoryRepository {
    #if !os(tvOS)
    func getSeriesHistory() -> AnyPublisher<[Series], Never>
    #endif
    func getPreviews() -> AnyPublisher<[SeriesPreview], Never>
    func getActiveEpisode(for seriesID: Int, userID: Int?) -> ActiveEpisode?
    func add(series: Series, episodeID: String, userID: Int?)
    func remove(seriesID: Int)
}

final class HistoryRepositoryImp: HistoryRepository {
    let holder: CoreDataHolder

    init(holder: CoreDataHolder) {
        self.holder = holder

        self.migrationIfNeeded()
    }

    func getSeriesHistory() -> AnyPublisher<[Series], Never> {
        return holder.getBackgroundContext()
            .map { context in
                let decoder = JSONDecoder()
                return context.fetch(
                    SeriesDataEntity.self,
                    sortDescriptors: [NSSortDescriptor(key: "updatedAt", ascending: false)]
                )
                .compactMap { $0.getSeries(with: decoder) }
            }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func getPreviews() -> AnyPublisher<[SeriesPreview], Never> {
        getSeriesHistory()
            .map { $0.map(SeriesPreview.init) }
            .eraseToAnyPublisher()
    }

    func add(series: Series, episodeID: String, userID: Int?) {
        let context = holder.context
        context.performAndWait {
            let predicate = NSPredicate(
                format: "id == %i",
                series.id
            )
            let entity = context.fetch(SeriesDataEntity.self, predicate: predicate).first
            if entity != nil {
                entity?.update(with: series, episodeID: episodeID)
            } else {
                SeriesDataEntity.make(from: series, episodeID: episodeID, context: context)
            }
            context.saveIfNeeded()
            let key = "ACTIVE_EPISODES_\(series.id)"
            var ids: [Int: String] = UserDefaults.standard[key] ?? [:]
            ids[userID ?? 0] = episodeID
            UserDefaults.standard[key] = ids
        }
    }

    func remove(seriesID: Int) {
        let context = holder.context
        context.performAndWait {
            let predicate = NSPredicate(
                format: "id == %i",
                seriesID
            )
            context.deleteAll(SeriesDataEntity.self, predicate: predicate)
            UserDefaults.standard.removeObject(forKey: "ACTIVE_EPISODES_\(seriesID)")
            context.saveIfNeeded()
        }
    }

    func getActiveEpisode(for seriesID: Int, userID: Int?) -> ActiveEpisode? {
        if let ids: [Int: String] = UserDefaults.standard["ACTIVE_EPISODES_\(seriesID)"] {
            return ids[userID ?? 0].map(ActiveEpisode.id)
        }
        let context = holder.context
        return context.performAndWait {
            let predicate = NSPredicate(
                format: "id == %i",
                seriesID
            )
            let entity = context.fetch(SeriesDataEntity.self, predicate: predicate).first
            if let id = entity?.activeEpisodeID {
                return .legacy(id)
            }

            if let index = entity?.activeEpisodeIndex {
                return ActiveEpisode.index(Int(index))
            }

            return nil
        }
    }
}

extension SeriesDataEntity {
    func getSeries(with decoder: JSONDecoder = JSONDecoder()) -> Series? {
        guard let series else { return nil }
        return try? decoder.decode(Series.self, from: series)
    }

    @discardableResult
    static func make(
        from series: Series,
        episodeID: String? = nil,
        episodeIndex: Int = -1,
        updatedAt: Date = Date(),
        context: NSManagedObjectContext
    ) -> SeriesDataEntity? {
        guard let data = try? JSONEncoder().encode(series) else {
            return nil
        }
        let newEntity = SeriesDataEntity(context: context)
        newEntity.id = Int64(series.id)
        newEntity.series = data
        newEntity.activeEpisodeID = episodeID
        newEntity.activeEpisodeIndex = Int32(episodeIndex)
        newEntity.updatedAt = updatedAt
        return newEntity
    }

    func update(with series: Series, episodeID: String) {
        guard let data = try? JSONEncoder().encode(series) else {
            return
        }
        self.series = data
        self.activeEpisodeID = episodeID
        self.activeEpisodeIndex = -1
        self.updatedAt = Date()
    }
}

enum ActiveEpisode {
    case id(String)
    case legacy(String)
    case index(Int)
}
