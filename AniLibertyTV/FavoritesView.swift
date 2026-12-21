//
//  FavoritesView.swift
//  AniLibertyTV
//
//  Created by Andrew Tretyakov on 14.11.2026.
//  Copyright © 2026 Andrew Tretyakov. All rights reserved.
//

import SwiftUI

struct FavoritesView: View {
    private struct LoadKey: Equatable {
        let userID: Int?
        let revision: Int
    }

    @Environment(AppModel.self) private var app

    @State private var pages = SeriesPages()
    @State private var revision = 0
    @State private var loadedKey: LoadKey?

    var body: some View {
        SeriesStack {
            if app.user == nil {
                ContentUnavailableView {
                    Label(L10n.Common.Collections.favorites, systemImage: "star")
                } description: {
                    Text("Войдите в профиль, чтобы видеть избранные релизы")
                }
            } else {
                ScrollView {
                    PagedSeriesGrid(pages: pages, emptyMessage: L10n.Stub.Collection.message)
                }
                .onReceive(app.favorites.favoritesUpdates()) { _ in
                    revision += 1
                }
            }
        }
        .task(id: LoadKey(userID: app.user?.id, revision: revision)) {
            let key = LoadKey(userID: app.user?.id, revision: revision)
            guard app.user != nil else {
                pages.reset()
                loadedKey = nil
                return
            }
            guard key != loadedKey || pages.items.isEmpty else { return }
            loadedKey = key
            await pages.reload { [favorites = app.favorites] page, limit in
                favorites.fetchSeries(limit: limit, page: page, data: SeriesSearchData())
            }
        }
    }
}
