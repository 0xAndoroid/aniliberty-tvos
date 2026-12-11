//
//  NSManagedObjectContextExtension.swift
//  Anilibria
//
//  Created by Ivan Morozov on 13.11.2025.
//  Copyright © 2025 Иван Морозов. All rights reserved.
//

import Foundation
import CoreData

public extension NSManagedObjectContext {
    func saveIfNeeded() {
        if !hasChanges { return }
        do {
            try save()
        } catch {
            assertionFailure("\(error)")
            rollback()
        }
    }

    func deleteAll<Entity: NSManagedObject>(
        _ type: Entity.Type,
        predicate: NSPredicate? = nil
    ) {
        let request = Entity.fetchRequest()
        request.predicate = predicate
        let deleteRequest = NSBatchDeleteRequest(fetchRequest: request)
        deleteRequest.resultType = .resultTypeObjectIDs
        let deleteResult = try? execute(deleteRequest) as? NSBatchDeleteResult
        if let ids = deleteResult?.result as? [NSManagedObjectID] {
            NSManagedObjectContext.mergeChanges(
                fromRemoteContextSave: [NSDeletedObjectsKey: ids],
                into: [self]
            )
        }
    }

    func fetch<Entity: NSManagedObject>(_ type: Entity.Type,
                                        sortDescriptors: [NSSortDescriptor] = [],
                                        predicate: NSPredicate? = nil) -> [Entity] {
        let request = Entity.fetchRequest()
        request.sortDescriptors = sortDescriptors
        request.predicate = predicate

        if let result = try? fetch(request) as? [Entity] {
            return result
        }
        return []
    }
}
