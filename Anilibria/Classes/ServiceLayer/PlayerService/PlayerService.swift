import DITranquillity
import Combine
import Foundation

final class PlayerServicePart: DIPart {
    static func load(container: DIContainer) {
        container.register(PlayerServiceImp.init)
            .as(PlayerService.self)
            .lifetime(.single)
    }
}

protocol PlayerService: AnyObject {
    func fetchSettings() -> PlayerSettings
    func update(settings: PlayerSettings)
    func observeSettings() -> AnyPublisher<PlayerSettings, Never>

    func observeHistoryUpdates() -> AnyPublisher<HistoryUpdates, Never>
    func fetchSeriesHistory() -> AnyPublisher<[Series], Never>
    func removeHistory(for series: Series)
    func activeEpisode(for series: Series, userID: Int?, progress: (String) -> TimeCodeData?) -> PlaylistItem?
    func setActiveEpisodeID(_ episodeID: String, for series: Series, userID: Int?)

    func observeTimecodesUpdates() -> AnyPublisher<TimeCodeUpdates, Never>
    func getTimeCode(userID: Int?, episodeID: String) -> TimeCodeData?
    func getTimeCodes(userID: Int?, episodeIDs: [String]) -> AnyPublisher<[String : TimeCodeData], Never>
    func syncTimeCodes(userID: Int?) -> AnyPublisher<Void, any Error>
    func set(timeCodes: [TimeCodeData], series: Series, userID: Int?)
}

final class PlayerServiceImp: PlayerService, Loggable {
    var defaultLoggingTag: LogTag { .service }

    private let session: SessionService
    private let backendRepository: BackendRepository
    private let settingsRepository: PlayerSettingsRepository
    private let historyRepository: HistoryRepository
    private let episodesRepository: EpisodesRepository
    private let settings: CurrentValueSubject<PlayerSettings, Never>
    private let historyUpdates: PassthroughSubject<HistoryUpdates, Never> = .init()
    private let timecodesUpdates: PassthroughSubject<TimeCodeUpdates, Never> = .init()

    private enum Transfer {
        case upload([TimeCodeData])
        case download(Future<Void, Error>.Promise)
    }

    private var transfers: [Int: [Transfer]] = [:]

    init(backendRepository: BackendRepository,
         settingsRepository: PlayerSettingsRepository,
         historyRepository: HistoryRepository,
         episodesRepository: EpisodesRepository,
         session: SessionService) {
        self.session = session
        self.backendRepository = backendRepository
        self.settingsRepository = settingsRepository
        self.historyRepository = historyRepository
        self.episodesRepository = episodesRepository
        settings = .init(settingsRepository.getSettings())
    }

    func fetchSettings() -> PlayerSettings {
        settings.value
    }

    func observeSettings() -> AnyPublisher<PlayerSettings, Never> {
        settings.eraseToAnyPublisher()
    }

    func observeHistoryUpdates() -> AnyPublisher<HistoryUpdates, Never> {
        historyUpdates.eraseToAnyPublisher()
    }

    func observeTimecodesUpdates() -> AnyPublisher<TimeCodeUpdates, Never> {
        timecodesUpdates.eraseToAnyPublisher()
    }

    func update(settings: PlayerSettings) {
        self.settingsRepository.set(settings: settings)
        self.settings.send(settings)
    }

    func fetchSeriesHistory() -> AnyPublisher<[Series], Never> {
        historyRepository.getSeriesHistory()
    }

    func removeHistory(for series: Series) {
        historyRepository.remove(seriesID: series.id)
        historyUpdates.send(.removed(series: series))
    }

    func getTimeCode(userID: Int?, episodeID: String) -> TimeCodeData? {
        episodesRepository.getTimeCode(for: userID, episodeID: episodeID)
    }

    func getTimeCodes(userID: Int?, episodeIDs: [String]) -> AnyPublisher<[String : TimeCodeData], Never> {
        episodesRepository.getTimeCodes(for: userID, episodeIDs: episodeIDs)
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func activeEpisode(for series: Series, userID: Int?, progress: (String) -> TimeCodeData?) -> PlaylistItem? {
        let playlist = series.playlist
        let target: String?
        switch historyRepository.getActiveEpisode(for: series.id, userID: userID) {
        case .id(let episodeID):
            target = episodeID
        case .legacy(let episodeID):
            target = progress(episodeID)?.episodeID
        case .index(let index):
            let id = series.episodes[safe: index]?.id
            target = userID == nil ? id : id.flatMap { progress($0)?.episodeID }
        case nil:
            target = nil
        }
        let start = playlist.firstIndex { $0.id == target } ?? playlist.firstIndex {
            guard let code = progress($0.id) else { return false }
            return !code.isWatched && code.time > 0
        } ?? 0
        return playlist.dropFirst(start).first { progress($0.id)?.isWatched != true } ?? playlist.last
    }

    func setActiveEpisodeID(_ episodeID: String, for series: Series, userID: Int?) {
        historyRepository.add(series: series, episodeID: episodeID, userID: userID)
        historyUpdates.send(.added(series: series))
    }

    func set(timeCodes: [TimeCodeData], series: Series, userID: Int?) {
        guard !timeCodes.isEmpty else { return }
        episodesRepository.apply(.local, items: timeCodes, for: userID)
        // A guest POST returns 403, which MainRetrier interprets as an expired session.
        if let userID {
            enqueue(.upload(timeCodes), for: userID)
        }
        timecodesUpdates.send(TimeCodeUpdates(seriesID: series.id, userID: userID, timeCodes: timeCodes))
    }

    func syncTimeCodes(userID: Int?) -> AnyPublisher<Void, Error> {
        guard let userID else { return .just(()) }
        return Deferred {
            Future<Void, Error> { promise in
                self.enqueue(.download(promise), for: userID)
            }
        }
        .subscribe(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }

    // The server returns no revision. Serialize requests, not just callbacks, so an old read cannot cross an acknowledgement.
    private func enqueue(_ transfer: Transfer, for userID: Int) {
        transfers[userID, default: []].append(transfer)
        guard transfers[userID]?.count == 1 else { return }
        Task { @MainActor in
            while let next = transfers[userID]?.first {
                do {
                    guard session.currentUserID == userID else { throw CancellationError() }
                    switch next {
                    case .upload(let items):
                        let request = SaveTimecodesRequest(items: items)
                        for try await _ in backendRepository.request(request).values {
                            episodesRepository.apply(.accepted, items: items, for: userID)
                        }
                    case .download(let promise):
                        try await download(for: userID)
                        promise(.success(()))
                    }
                } catch {
                    switch next {
                    case .upload:
                        log(.warning, "Episode progress saved locally but not uploaded")
                    case .download(let promise):
                        promise(.failure(error))
                    }
                }
                transfers[userID]?.removeFirst()
            }
            transfers[userID] = nil
        }
    }

    @MainActor
    private func download(for userID: Int) async throws {
        let key = "SYNC_TIME_KEY_\(userID)"
        let date: Date? = UserDefaults.standard[key]
        let request = GetTimecodesRequest(since: date?.addingTimeInterval(-120))
        for try await items in backendRepository.request(request).values {
            var edited = Set<String>()
            for case .upload(let codes) in transfers[userID] ?? [] {
                edited.formUnion(codes.map(\.episodeID))
            }
            if !items.isEmpty {
                episodesRepository.apply(.downloaded(edited: edited), items: items, for: userID)
            }
            UserDefaults.standard[key] = request.date
        }
    }

}

extension PlayerService {
    func startTimeCode(for episode: PlaylistItem, userID: Int?) -> TimeCodeData {
        var timeCode = getTimeCode(userID: userID, episodeID: episode.id) ?? TimeCodeData(episodeID: episode.id)
        if timeCode.isWatched {
            timeCode.isWatched = false
            timeCode.time = 0
        }
        return timeCode
    }

    func save(timeCode: TimeCodeData, of episode: PlaylistItem, in series: Series, userID: Int?) {
        var timeCode = timeCode
        let ending = episode.endingRange.flatMap { range in
            range.isEmpty ? nil : TimeInterval(range.lowerBound) - 1
        }
        let watchedAfter = ending ?? (episode.duration > 0 ? episode.duration * 0.9 : nil)
        if let watchedAfter, timeCode.time > watchedAfter {
            timeCode.isWatched = true
            if episode.duration >= 1 { timeCode.time = episode.duration - 1 }
        }
        set(timeCodes: [timeCode], series: series, userID: userID)
        setActiveEpisodeID(episode.id, for: series, userID: userID)
    }
}

enum HistoryUpdates {
    case removed(series: Series)
    case added(series: Series)
}

struct TimeCodeUpdates {
    let seriesID: Int
    let userID: Int?
    let timeCodes: [TimeCodeData]
}
