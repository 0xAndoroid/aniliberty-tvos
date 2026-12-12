//
//  EpisodesViewModel.swift
//  Anilibria
//
//  Created by Ivan Morozov on 28.11.2025.
//  Copyright © 2025 Иван Морозов. All rights reserved.
//

import Foundation
import Combine
import DITranquillity

class EpisodesViewModel {
    private var series: Series?
    private var userID: Int?
    private var reversed: Bool = false

    private var progress: [String: TimeCodeData] = [:]
    private var episodeIndexes: [String: Int] = [:]
    private var searchQuery: String = ""

    let items = CurrentValueSubject<[EpisodeViewModel]?, Never>(nil)
    private var list: [EpisodeViewModel] = [] {
        didSet {
            isEmpty = list.isEmpty
        }
    }
    
    @Published private(set) var isEmpty: Bool = true
    @Published private(set) var activeEpisode: PlaylistItem?

    private let playerService: PlayerService
    private var playerBag = Set<AnyCancellable>()

    var playHandler: ((PlaylistItem) -> Void)?
    var showOptionsHandler: (([ChoiceGroup]) -> Void)?

    init(playerService: PlayerService) {
        self.playerService = playerService
    }

    func clear() {
        playerBag.removeAll()
        progress.removeAll()
        episodeIndexes.removeAll()
        list = []
        items.value = []
        activeEpisode = nil
    }

    func set(series: Series, userID: Int?) {
        self.userID = userID
        self.series = series
        loadTimeCodes()
    }

    private func loadTimeCodes() {
        guard let series else { return }
        playerBag.removeAll()
        var editsDuringLoad: [String: TimeCodeData]? = [:]
        playerService.getTimeCodes(userID: userID, episodeIDs: series.episodes.map(\.id))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] data in
                guard let self else { return }
                progress = data.merging(editsDuringLoad ?? [:]) { _, edit in edit }
                editsDuringLoad = nil
                episodeIndexes.removeAll(keepingCapacity: true)
                list = series.episodes.reversed().enumerated().map { offset, item in
                    self.episodeIndexes[item.id] = offset
                    return EpisodeViewModel(
                        item: item,
                        timecode: self.progress[item.id, default: .init(episodeID: item.id)],
                        didTapOnWatched: { [weak self] in self?.toggle(watching: $0) }
                    )
                }
                search(query: searchQuery)
                updateActive()
            }.store(in: &playerBag)

        playerService.observeTimecodesUpdates()
            .filter { [series, userID] in $0.seriesID == series.id && $0.userID == userID }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] data in
                guard let self else { return }
                for code in data.timeCodes {
                    editsDuringLoad?[code.episodeID] = code
                    progress[code.episodeID] = code
                    if let index = episodeIndexes[code.episodeID] {
                        list[index].timecode = code
                    }
                }
                search(query: searchQuery)
                updateActive()
            }
            .store(in: &playerBag)

        playerService.observeHistoryUpdates()
            .filter { [series] in $0.seriesID == series.id }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateActive() }
            .store(in: &playerBag)
    }

    func search(query: String) {
        searchQuery = query.lowercased()
        let result = searchQuery.isEmpty ? list : list.filter {
            $0.fullName.lowercased().contains(searchQuery)
        }
        items.value = reversed ? Array(result.reversed()) : result
    }

    func play(item: EpisodeViewModel) {
        self.playHandler?(item.item)
    }

    func toggleDirection() {
        reversed.toggle()
        if let value = items.value {
            items.value = value.reversed()
        }
    }

    func showOptions() {
        let items = [true, false].map {
            ChoiceItem(
                value: $0,
                title: $0 ? L10n.Common.watchAll : L10n.Common.unwatchAll,
                isSelected: false,
                didSelect: { [weak self] item in
                    self?.setAllAsWatched(isWatched: item)
                    return true
                }
            )
        }

        showOptionsHandler?([ChoiceGroup(items: items)])
    }

    private func setAllAsWatched(isWatched: Bool) {
        guard let series, !list.isEmpty else { return }
        playerService.set(
            timeCodes: list.lazy
                .filter { $0.timecode.isWatched != isWatched }
                .map { $0.toggleWatching().timecode },
            series: series,
            userID: userID
        )
    }

    private func toggle(watching episode: EpisodeViewModel) {
        guard let series else { return }
        playerService.set(
            timeCodes: [episode.toggleWatching().timecode],
            series: series,
            userID: userID
        )
    }


    private func updateActive() {
        guard let series else { return }
        activeEpisode = playerService.activeEpisode(for: series, userID: userID) { progress[$0] }
    }
}

private extension EpisodeViewModel {
    func toggleWatching() -> EpisodeViewModel {
        var result = self
        result.timecode.isWatched.toggle()
        if result.timecode.isWatched {
            result.timecode.time = max(0, result.item.duration - 1)
        } else {
            result.timecode.time = 0
        }
        return result
    }
}

private extension HistoryUpdates {
    var seriesID: Int {
        switch self {
        case .added(let series), .removed(let series):
            return series.id
        }
    }
}
