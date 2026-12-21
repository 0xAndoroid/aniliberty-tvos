//
//  SeriesView.swift
//  AniLibertyTV
//
//  Created by Andrew Tretyakov on 14.11.2026.
//  Copyright © 2026 Andrew Tretyakov. All rights reserved.
//

import SwiftUI

struct SeriesView: View {
    private enum Favorite {
        case known(Bool)
        case failed
    }

    @Environment(AppModel.self) private var app

    private let id: Int
    private let preview: SeriesPreview?

    @State private var series: Series?
    @State private var isLoaded = false
    @State private var loadedUserID: Int??
    @State private var timeCodes: [String: TimeCodeData] = [:]
    @State private var activeEpisode: PlaylistItem?
    @State private var favorite: Favorite?
    /// Set while a favorite read or write is outstanding; a new user's read supersedes it via `favoriteRequest`.
    @State private var isUpdatingFavorite = false
    @State private var favoriteRequest = 0
    @State private var playing: PlaylistItem?
    @State private var playbackError: String?
    @State private var loadError: String?
    @State private var alertMessage: String?
    @State private var isDescriptionShown = false

    @FocusState private var isPlayFocused: Bool

    init(id: Int, preview: SeriesPreview?) {
        self.id = id
        self.preview = preview
    }

    init(series: Series) {
        id = series.id
        preview = SeriesPreview(series)
        _series = State(initialValue: series)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                header
                episodes
            }
        }
        .scrollClipDisabled()
        .toolbar(.hidden, for: .tabBar)
        .task(id: app.user?.id) {
            if loadedUserID != .some(app.user?.id) {
                isLoaded = false
                timeCodes = [:]
                activeEpisode = nil
                favorite = nil
                favoriteRequest += 1
                isUpdatingFavorite = false
            }
            await load()
        }
        .fullScreenCover(isPresented: isPlaying) {
            // Shown only once the player is gone: an alert cannot present over a dismissing cover.
            if let playbackError {
                alertMessage = playbackError
                self.playbackError = nil
            }
            Task { await loadProgress() }
        } content: {
            if let playing, let series {
                PlayerView(series: series, episode: playing, userID: app.user?.id, service: app.player) { message in
                    playbackError = message
                    self.playing = nil
                }
                .ignoresSafeArea()
            }
        }
        .fullScreenCover(isPresented: $isDescriptionShown) {
            VStack(alignment: .leading, spacing: 30) {
                Text(name)
                    .font(.title3)
                    .fontWeight(.bold)
                Text(description)
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: 1400)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
        }
        .alert(L10n.Alert.Title.error, isPresented: isAlertShown) {
            Button(L10n.Buttons.ok) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 60) {
            PosterImage(url: series?.poster ?? preview?.poster)
                .frame(width: 400)
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(name)
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(Theme.text)
                    if let english = series?.name?.english, !english.isEmpty {
                        Text(english)
                            .font(.headline)
                            .foregroundStyle(Theme.muted)
                    }
                }
                Text(facts.joined(separator: " · "))
                    .foregroundStyle(Theme.muted)
                if let notification = series?.notification, !notification.isEmpty {
                    Text(notification)
                        .foregroundStyle(Theme.brand)
                }
                Button {
                    isDescriptionShown = true
                } label: {
                    Text(description)
                        .lineLimit(6)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 10)
                HStack(spacing: 30) {
                    if let activeEpisode {
                        Button {
                            play(activeEpisode)
                        } label: {
                            Label(playTitle(for: activeEpisode), systemImage: "play.fill")
                        }
                        .focused($isPlayFocused)
                        .onAppear {
                            isPlayFocused = true
                        }
                    }
                    favoriteButton
                }
            }
        }
    }

    @ViewBuilder
    private var favoriteButton: some View {
        if let favorite {
            Button {
                guard !isUpdatingFavorite else { return }
                switch favorite {
                case .known(let isFavorite):
                    Task { await setFavorite(!isFavorite) }
                case .failed:
                    Task { await loadFavorite() }
                }
            } label: {
                switch favorite {
                case .known(let isFavorite):
                    Label(L10n.Common.Collections.favorites, systemImage: isFavorite ? "star.fill" : "star")
                case .failed:
                    Label("\(L10n.Common.Collections.favorites): \(L10n.Buttons.retry)", systemImage: "arrow.clockwise")
                }
            }
        }
    }

    @ViewBuilder
    private var episodes: some View {
        if let loadError {
            LoadFailure(message: loadError) {
                Task { await load() }
            }
        } else if let series, isLoaded {
            if series.playlist.isEmpty {
                Text(series.isBlocked ? L10n.Common.contentBlocked : L10n.Stub.noEpisodes)
                    .foregroundStyle(Theme.muted)
                    .focusable()
            } else {
                SectionTitle(L10n.Screen.Series.episodes)
                LazyVStack(spacing: 16) {
                    ForEach(series.playlist, id: \.id) { episode in
                        Button {
                            play(episode)
                        } label: {
                            EpisodeRow(episode: episode, timeCode: timeCodes[episode.id])
                        }
                    }
                }
            }
        } else {
            // Focusable, like the text below: a page with nothing to focus cannot be left, Menu would quit the
            // app. A title opened from the continue row has no description to focus until it has loaded.
            ProgressView()
                .frame(maxWidth: .infinity)
                .focusable()
        }
    }

    private var isPlaying: Binding<Bool> {
        Binding {
            playing != nil
        } set: { shown in
            if !shown {
                playing = nil
            }
        }
    }

    private var isAlertShown: Binding<Bool> {
        Binding {
            alertMessage != nil
        } set: { shown in
            if !shown {
                alertMessage = nil
            }
        }
    }

    private var name: String {
        series?.name?.main ?? preview?.name ?? ""
    }

    private var description: String {
        series?.desc?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var facts: [String] {
        guard let series else { return [] }
        var facts = [
            series.year.map(String.init),
            series.type?.description,
            series.season?.description,
            series.ageRating?.label
        ].compactMap { $0 }
        facts += series.genres.map(\.name)
        return facts
    }

    private func play(_ episode: PlaylistItem) {
        guard !episode.supportedQualities().isEmpty else {
            alertMessage = "Видео этой серии недоступно"
            return
        }
        playing = episode
    }

    private func playTitle(for episode: PlaylistItem) -> String {
        let started = episode.id != series?.playlist.first?.id || (timeCodes[episode.id]?.time ?? 0) > 0
        let action = started ? L10n.Buttons.continue : L10n.Buttons.watch
        return [action, episode.episode].compactMap { $0 }.joined(separator: " · ")
    }

    private func load() async {
        loadError = nil
        let userID = app.user?.id
        do {
            if let userID {
                _ = try? await app.player.syncTimeCodes(userID: userID).firstValue()
            }
            series = try await app.main.series(with: id).firstValue()
            await loadProgress()
            isLoaded = true
            loadedUserID = userID
            await loadFavorite()
        } catch {
            if !(error is CancellationError) {
                loadError = error.message
            }
        }
    }

    private func loadProgress() async {
        guard let series else { return }
        let userID = app.user?.id
        let progress = app.player.getTimeCodes(userID: userID, episodeIDs: series.playlist.map(\.id))
        guard let saved = try? await progress.firstValue(), userID == app.user?.id else { return }
        timeCodes = saved
        activeEpisode = app.player.activeEpisode(for: series, userID: userID) { saved[$0] }
    }

    private func loadFavorite() async {
        guard app.user != nil else {
            favorite = nil
            return
        }
        await updateFavorite {
            try await app.favoriteState(for: id)
        } onError: { _ in
            favorite = .failed
        }
    }

    private func setFavorite(_ add: Bool) async {
        guard let series else { return }
        await updateFavorite {
            try await app.setFavorite(add, for: series)
        } onError: { error in
            alertMessage = error.message
        }
    }

    /// Runs one favorite read or write at a time and drops its result once a later request or another user
    /// owns the state.
    private func updateFavorite(_ operation: () async throws -> Bool, onError: (Error) -> Void) async {
        guard !isUpdatingFavorite else { return }
        favoriteRequest += 1
        let request = favoriteRequest
        let userID = app.user?.id
        isUpdatingFavorite = true
        let result: Result<Bool, Error>
        do {
            result = .success(try await operation())
        } catch {
            result = .failure(error)
        }
        guard request == favoriteRequest, userID == app.user?.id else { return }
        isUpdatingFavorite = false
        switch result {
        case .success(let isFavorite):
            favorite = .known(isFavorite)
        case .failure(let error):
            if !(error is CancellationError) {
                onError(error)
            }
        }
    }
}

private struct EpisodeRow: View {
    private static let time = FormatterFactory.time.create()

    let episode: PlaylistItem
    let timeCode: TimeCodeData?

    var body: some View {
        HStack(spacing: 30) {
            if let number = episode.episode {
                Text(number)
            }
            if let title = episode.title {
                Text(title)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if timeCode?.isWatched == true {
                Label(L10n.Common.Collections.watched, systemImage: "checkmark")
                    .foregroundStyle(.secondary)
            } else if let position = timeCode?.time, position > 0 {
                let elapsed = Self.time.string(from: position) ?? ""
                let total = Self.time.string(from: episode.duration) ?? ""
                Text(episode.duration > 0 ? "\(elapsed) / \(total)" : elapsed)
                    .foregroundStyle(Theme.brand)
            } else {
                Text(Self.time.string(from: episode.duration) ?? "")
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
    }
}
