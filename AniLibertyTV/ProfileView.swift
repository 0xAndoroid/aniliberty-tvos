//
//  ProfileView.swift
//  AniLibertyTV
//
//  Created by Andrew Tretyakov on 14.11.2026.
//  Copyright © 2026 Andrew Tretyakov. All rights reserved.
//

import Combine
import SwiftUI

struct ProfileView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            VStack(spacing: 40) {
                if let user = app.user {
                    Text(user.name)
                        .font(.title2)
                        .foregroundStyle(Theme.text)
                    Button(L10n.Buttons.signOut) {
                        app.session.logout()
                    }
                } else {
                    Text(L10n.Common.guest)
                        .font(.title2)
                        .foregroundStyle(Theme.text)
                    if case .restoreFailed(let failure) = app.sessionState {
                        Text(failure.message)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Theme.brand)
                    } else {
                        Text("Вход открывает избранное и переносит прогресс просмотра между устройствами.")
                            .foregroundStyle(Theme.muted)
                    }
                    NavigationLink("Войти по коду") {
                        CodeSignInView()
                    }
                    NavigationLink("Войти по паролю") {
                        PasswordSignInView()
                    }
                }
            }
        }
    }
}

struct CodeSignInView: View {
    /// Codes requested without the viewer's input before the screen asks for a manual retry.
    private static let automaticCodes = 3
    private static let pollInterval: Duration = .seconds(3)

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var code: String?
    @State private var error: String?
    @State private var isStopped = false
    @State private var round = 0

    var body: some View {
        VStack(spacing: 40) {
            Text("Откройте AniLiberty на устройстве, где вы уже вошли, выберите «\(L10n.Screen.LinkDevice.title)» и введите код")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.muted)
            if let code {
                Text(code)
                    .font(.system(size: 140, weight: .bold, design: .monospaced))
                    .tracking(16)
                    .foregroundStyle(Theme.text)
            } else if isStopped {
                Text(error ?? "Срок действия кода истёк")
                    .foregroundStyle(Theme.brand)
                Button(L10n.Buttons.retry) {
                    round += 1
                }
            } else {
                ProgressView()
            }
            Button(L10n.Buttons.cancel) {
                dismiss()
            }
        }
        .frame(maxWidth: 1200)
        .toolbar(.hidden, for: .tabBar)
        .task(id: round) {
            await signIn()
        }
    }

    private func signIn() async {
        isStopped = false
        error = nil
        do {
            for _ in 0..<Self.automaticCodes {
                try Task.checkCancellation()
                let deviceID = UUID().uuidString
                code = nil
                let otp = try await app.session.getOTP(deviceID: deviceID).firstValue()
                try Task.checkCancellation()
                code = otp.code
                let deadline = ContinuousClock.now + .seconds(otp.remainingTime)
                if try await poll(code: otp.code, deviceID: deviceID, until: deadline) {
                    try Task.checkCancellation()
                    dismiss()
                    return
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error is CancellationError ? "Вход отменён" : error.message
        }
        code = nil
        isStopped = true
    }

    /// Returns false once the code expires without being accepted.
    private func poll(code: String, deviceID: String, until deadline: ContinuousClock.Instant) async throws -> Bool {
        while true {
            try Task.checkCancellation()
            let remaining = deadline - .now
            guard remaining > .zero else { return false }
            do {
                let timeout = TimeInterval(remaining.components.seconds) + TimeInterval(remaining.components.attoseconds) / 1e18
                _ = try await app.session.signIn(otpCode: code, deviceID: deviceID, timeout: timeout).firstValue()
                return true
            } catch OTPSignInError.pending {
                let left = deadline - .now
                guard left > .zero else { return false }
                try await Task.sleep(for: min(Self.pollInterval, left))
            } catch OTPSignInError.expired {
                return false
            }
        }
    }
}

private struct PasswordSignInView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var login = ""
    @State private var password = ""
    @State private var error: String?
    @State private var isSigningIn = false

    var body: some View {
        VStack(spacing: 30) {
            TextField(L10n.Screen.Auth.login, text: $login)
                .textContentType(.username)
                .keyboardType(.emailAddress)
            SecureField(L10n.Screen.Auth.password, text: $password)
                .textContentType(.password)
            Button(L10n.Buttons.signIn) {
                isSigningIn = true
            }
            .disabled(login.isEmpty || password.isEmpty || isSigningIn)
            if let error {
                Text(error)
                    .foregroundStyle(Theme.brand)
            }
        }
        .frame(maxWidth: 900)
        .task(id: isSigningIn) {
            if isSigningIn { await signIn() }
        }
        .toolbar(.hidden, for: .tabBar)
    }

    private func signIn() async {
        defer { isSigningIn = false }
        error = nil
        do {
            _ = try await app.session.signIn(login: login, password: password).firstValue()
            try Task.checkCancellation()
            dismiss()
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error is CancellationError ? "Вход отменён" : error.message
        }
    }
}
