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
    #if !os(tvOS)
    func fetchSeriesHistory() -> AnyPublisher<[Series], Never>
    #endif
    func fetchHistoryPreviews() -> AnyPublisher<[SeriesPreview], Never>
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

    @MainActor private var queues: [Int: TransferQueue<Future<Void, Error>.Promise>] = [:]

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

    #if !os(tvOS)
    func fetchSeriesHistory() -> AnyPublisher<[Series], Never> {
        historyRepository.getSeriesHistory()
    }
    #endif

    func fetchHistoryPreviews() -> AnyPublisher<[SeriesPreview], Never> {
        historyRepository.getPreviews()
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
        if let userID {
            onMain {
                if self.queues[userID, default: TransferQueue()].upload(timeCodes) {
                    self.drain(for: userID)
                }
            }
        }
        timecodesUpdates.send(TimeCodeUpdates(seriesID: series.id, userID: userID, timeCodes: timeCodes))
    }

    func syncTimeCodes(userID: Int?) -> AnyPublisher<Void, Error> {
        guard let userID else { return .just(()) }
        return Deferred {
            let id = UUID()
            return Future<Void, Error> { promise in
                self.onMain {
                    if self.queues[userID, default: TransferQueue()].download(id: id, waiter: promise) {
                        self.drain(for: userID)
                    }
                }
            }
            .handleEvents(receiveCancel: {
                self.onMain { self.queues[userID]?.abandon(id) }
            })
        }
        .eraseToAnyPublisher()
    }

    private func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(work) }
        }
    }

    // The server returns no revision. Serialize requests, not just callbacks, so an old read cannot cross an acknowledgement.
    @MainActor
    private func drain(for userID: Int) {
        Task { @MainActor in
            while let next = queues[userID]?.head {
                do {
                    guard session.currentUserID == userID else { throw CancellationError() }
                    switch next {
                    case .upload(let items):
                        let request = SaveTimecodesRequest(items: items)
                        for try await _ in backendRepository.request(request).values {
                            episodesRepository.apply(.accepted, items: items, for: userID)
                        }
                    case .download(let waiters):
                        try await download(for: userID)
                        waiters.forEach { $0.waiter(.success(())) }
                    }
                } catch {
                    switch next {
                    case .upload:
                        log(.warning, "Episode progress saved locally but not uploaded")
                    case .download(let waiters):
                        waiters.forEach { $0.waiter(.failure(error)) }
                    }
                }
                queues[userID]?.finishHead()
            }
            queues[userID] = nil
        }
    }

    @MainActor
    private func download(for userID: Int) async throws {
        let key = "SYNC_TIME_KEY_\(userID)"
        let date: Date? = UserDefaults.standard[key]
        let request = GetTimecodesRequest(since: date?.addingTimeInterval(-120))
        for try await items in backendRepository.request(request).values {
            let edited = Set((queues[userID]?.queuedUploads ?? []).map(\.episodeID))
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

/// One user's progress transfers: the head is in flight and the rest wait in order. Uploads join the first
/// waiting upload and reads join a waiting read at the tail, so at most one upload and two reads wait at a time.
struct TransferQueue<Waiter> {
    struct Pending {
        let id: UUID
        let waiter: Waiter
    }

    enum Transfer {
        case upload([TimeCodeData])
        case download([Pending])
    }

    private(set) var transfers: [Transfer] = []

    var head: Transfer? {
        transfers.first
    }

    /// The progress waiting to upload behind the head.
    var queuedUploads: [TimeCodeData] {
        transfers.dropFirst().flatMap { transfer -> [TimeCodeData] in
            if case .upload(let items) = transfer { return items }
            return []
        }
    }

    /// Returns true when the queue was idle, so the caller starts draining it.
    mutating func upload(_ items: [TimeCodeData]) -> Bool {
        for index in transfers.indices.dropFirst() {
            if case .upload(let pending) = transfers[index] {
                transfers[index] = .upload(TimeCodeData.coalescing(pending, with: items))
                return false
            }
        }
        transfers.append(.upload(items))
        return transfers.count == 1
    }

    /// Returns true when the queue was idle, so the caller starts draining it.
    mutating func download(id: UUID, waiter: Waiter) -> Bool {
        let pending = Pending(id: id, waiter: waiter)
        if transfers.count > 1, case .download(let waiters) = transfers[transfers.count - 1] {
            transfers[transfers.count - 1] = .download(waiters + [pending])
            return false
        }
        transfers.append(.download([pending]))
        return transfers.count == 1
    }

    /// Drops a waiting read's subscriber, and the read once nobody waits for it. A read in flight still runs.
    mutating func abandon(_ id: UUID) {
        for index in transfers.indices.dropFirst() {
            guard case .download(let waiters) = transfers[index], waiters.contains(where: { $0.id == id }) else {
                continue
            }
            let remaining = waiters.filter { $0.id != id }
            if remaining.isEmpty {
                transfers.remove(at: index)
            } else {
                transfers[index] = .download(remaining)
            }
            return
        }
    }

    mutating func finishHead() {
        transfers.removeFirst()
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
