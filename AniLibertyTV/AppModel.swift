//
//  AppModel.swift
//  AniLibertyTV
//
//  Created by Andrew Tretyakov on 14.11.2026.
//  Copyright © 2026 Andrew Tretyakov. All rights reserved.
//

import Combine
import DITranquillity
import Observation

@MainActor
@Observable
final class AppModel {
    let main: MainService
    let catalog: CatalogService
    let player: PlayerService
    let session: SessionService
    let favorites: FavoriteService

    private(set) var sessionState: SessionState = .guest
    var user: User? { sessionState.user }

    @ObservationIgnored private var sessionSubscription: AnyCancellable?

    private struct FavoriteKey: Hashable {
        let userID: Int
        let seriesID: Int
    }

    @ObservationIgnored private var favoriteWrites: [FavoriteKey: Task<Bool, Error>] = [:]

    convenience init() {
        let configuration = DependenciesConfigurationBase()
        configuration.setup()
        let container = configuration.configuredContainer()
        self.init(
            main: container.resolve(),
            catalog: container.resolve(),
            player: container.resolve(),
            session: container.resolve(),
            favorites: container.resolve()
        )
    }

    init(main: MainService, catalog: CatalogService, player: PlayerService, session: SessionService, favorites: FavoriteService) {
        // The tvOS screens are written in Russian only, so the shared strings stay in Russian too.
        Language.current = .ru
        self.main = main
        self.catalog = catalog
        self.player = player
        self.session = session
        self.favorites = favorites

        sessionSubscription = session.fetchState().sink { [weak self] state in
            self?.sessionState = state
        }
    }

    /// A write survives Back. Reopening the same title joins its result rather than reading the pre-write state.
    func favoriteState(for id: Int) async throws -> Bool {
        guard let user else { throw CancellationError() }
        let key = FavoriteKey(userID: user.id, seriesID: id)
        if let write = favoriteWrites[key] { return try await write.value }
        return try await favorites.getFavoriteState(for: id).firstValue()
    }

    func setFavorite(_ add: Bool, for series: Series) async throws -> Bool {
        guard let user else { throw CancellationError() }
        let key = FavoriteKey(userID: user.id, seriesID: series.id)
        if let write = favoriteWrites[key] { return try await write.value }
        let write = Task {
            guard self.user?.id == user.id else { throw CancellationError() }
            try await favorites.favorite(add: add, series: series).firstValue()
            return add
        }
        favoriteWrites[key] = write
        defer { favoriteWrites[key] = nil }
        return try await write.value
    }
}

extension Publisher {
    func firstValue() async throws -> Output {
        for try await value in values {
            return value
        }
        throw CancellationError()
    }
}
