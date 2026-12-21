//
//  TimeCodeData.swift
//  Anilibria
//
//  Created by Ivan Morozov on 02.12.2025.
//  Copyright © 2025 Иван Морозов. All rights reserved.
//

import Foundation

public struct TimeCodeData: Hashable {
    var episodeID: String
    var time: TimeInterval
    var isWatched: Bool
    var updatedAt: Date?

    public init(
        episodeID: String,
        time: TimeInterval = 0,
        isWatched: Bool = false,
        updatedAt: Date? = Date()
    ) {
        self.episodeID = episodeID
        self.time = time
        self.isWatched = isWatched
        self.updatedAt = updatedAt
    }

    /// Merges `newer` into `pending`, keeping one entry per episode: the newest value, at its first position.
    static func coalescing(_ pending: [TimeCodeData], with newer: [TimeCodeData]) -> [TimeCodeData] {
        var result: [TimeCodeData] = []
        var positions: [String: Int] = [:]
        for code in pending + newer {
            if let index = positions[code.episodeID] {
                result[index] = code
            } else {
                positions[code.episodeID] = result.count
                result.append(code)
            }
        }
        return result
    }
}
