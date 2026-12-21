//
//  MainRequestModifier.swift
//  Anilibria
//
//  Created by Ivan Morozov on 27.10.2024.
//  Copyright © 2024 Иван Морозов. All rights reserved.
//

import Foundation
import Combine

extension MainRetrier: AsyncRequestModifier {
    func modify(_ request: any BackendAPIRequest) -> AnyPublisher<any BackendAPIRequest, Never> {
        guard let request = request as? any AuthorizableAPIRequest, let sessionService else {
            return .just(request)
        }
        return sessionService.authorization().map { authorization -> any BackendAPIRequest in
            guard let authorization else { return request }
            var result = request
            result.requestData.headers["Authorization"] = "Bearer \(authorization.token)"
            result.requestData.sessionID = authorization.id
            return result
        }.eraseToAnyPublisher()
    }
}
