import Foundation

extension Drawing {
    // Linked copies are generated after all source changes, in sorted root
    // order. Describe them to the writer in that same order without applying
    // an edit, allocating new IDs or mutating the library's saved history.
    func copyActions(snapshotArrays: Bool) throws -> [Edit] {
        var actions = history.actions
        let invalid = CADFailure(reason:"阵列的参数、源对象或成员编号不一致，已阻止导出。")
        var active = [UInt64:LinePattern]()
        for action in actions {
            if let pattern = action.pattern {
                active[action.id] = pattern.linked ? pattern : nil
            }
        }
        guard active == patterns else { throw invalid }
        if active.isEmpty {
            guard owners.isEmpty, arrayRoots.isEmpty else { throw invalid }
            return actions
        }
        guard snapshotArrays else {
            throw CADFailure(reason:"尚未允许在副本中解除阵列关联。已保留本机阵列和原图。")
        }

        var roots = [UInt64:UInt64]()
        var copies = [UInt64:UInt64]()
        for id in active.keys.sorted() {
            guard var spec = active[id] else { throw invalid }
            let sources = spec.sources(id)
            let count = try spec.total()
            guard sources.count <= 10000, spec.ids.count <= 10000,
                  (count-1)*sources.count == spec.ids.count else { throw invalid }
            for source in sources {
                guard source != 0, roots.updateValue(id,forKey:source) == nil else { throw invalid }
            }
            try spec.verifyCells()
            for i in spec.activeIndices {
                let member = spec.ids[i]
                guard member != 0, copies.updateValue(id,forKey:member) == nil else { throw invalid }
            }
            spec.linked = false
            actions.append(Edit(source:id,pattern:spec))
        }
        let wanted = Set(roots.keys).union(copies.keys)
        guard roots == arrayRoots, copies == owners, wanted.count == roots.count+copies.count else {
            throw invalid
        }
        let objects = arrayObjects(wanted)
        guard objects.count == wanted.count else { throw invalid }
        for (id,spec) in active {
            let sources = spec.sources(id)
            for index in spec.activeIndices {
                let member = spec.ids[index]
                guard let a = objects[sources[index % sources.count]], let b = objects[member],
                      supportsArray(a), supportsArray(b), a.layer == b.layer, a.a.z == b.a.z,
                      a.kind == b.kind || (polylines[a.id] != nil && polylines[b.id] != nil) else {
                    throw invalid
                }
            }
        }
        return actions
    }
}
