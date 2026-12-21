//
//  TokenRepository.swift
//  Anilibria
//
//  Created by Ivan Morozov on 27.10.2024.
//  Copyright © 2024 Иван Морозов. All rights reserved.
//

import DITranquillity
import Foundation
import Combine

final class TokenRepositoryPart: DIPart {
    static func load(container: DIContainer) {
        container.register(TokenRepositoryImp.init)
            .as(TokenRepository.self)
            .as(Clearable.self)
            .lifetime(.single)
    }
}

protocol TokenRepository: Clearable {
    func set(token: String)
    func getToken() -> AnyPublisher<String?, Never>
}

final class TokenRepositoryImp: TokenRepository {
    private let key: String = "USER_TOKEN"
    private let storage: SecureStorage

    init(storage: SecureStorage) {
        self.storage = storage
    }

    func set(token: String) {
        do {
            try storage.save(key: key, item: token)
        } catch {
            assertionFailure(error.localizedDescription)
        }
    }

    func getToken() -> AnyPublisher<String?, Never> {
        storage.get(key: key)
    }

    func clear() {
        do {
            try storage.remove(key: key)
        } catch {
            assertionFailure(error.localizedDescription)
        }
    }
}
