import SwiftUI

struct LayerInfo: Equatable {
    let rgb: UInt32
    let off, frozen, locked: Bool
    var status: String {
        [off ? "关闭" : nil,frozen ? "冻结" : nil,locked ? "锁定" : nil].compactMap { $0 }.joined(separator:" · ")
    }

    static func color(_ value: UInt32) -> Color {
        let v = value == 0 ? 0xffffff : value
        return Color(.sRGB,red:Double(v >> 16 & 255)/255,green:Double(v >> 8 & 255)/255,blue:Double(v & 255)/255)
    }
}

extension Drawing {
    var originalHidden: Set<String> {
        Set(layerInfo.compactMap { name,info in info.off || info.frozen ? name : nil })
    }

    func visible(_ layer: String,block: Int?,hidden: Set<String>) -> Bool {
        if hidden.isEmpty { return true }
        if hidden.contains(layer) { return false }
        var node = block
        while let i = node {
            if hidden.contains(blocks[i].layer) { return false }
            node = blocks[i].parent
        }
        return true
    }

    func editable(_ layer: String,block: Int? = nil) -> Bool {
        if layerInfo[layer]?.locked == true { return false }
        var node = block
        while let i = node {
            if layerInfo[blocks[i].layer]?.locked == true { return false }
            node = blocks[i].parent
        }
        return true
    }

    func checkLayers(_ edit: Edit) throws {
        guard layerInfo.values.contains(where:{ $0.locked }) else { return }
        let failure = CADFailure(reason:"操作涉及锁定的图层，已保留上次保存的版本。")
        func checkSubtrees(_ roots: Set<Int>) throws {
            var affected = Set<Int>()
            for (i,b) in blocks.enumerated() where roots.contains(i) || (b.parent.map { affected.contains($0) } ?? false) {
                guard editable(b.layer,block:b.parent) else { throw failure }
                affected.insert(i)
            }
            func protected(_ layer: String,_ index: Int?) -> Bool {
                guard let index, affected.contains(index) else { return false }
                return !editable(layer)
            }
            if lines.contains(where:{ protected($0.layer,$0.block) }) ||
                labels.contains(where:{ protected($0.layer,$0.block) }) ||
                hatches.contains(where:{ protected($0.layer,$0.block) }) ||
                faces.contains(where:{ protected($0.layer,$0.block) }) { throw failure }
        }
        if let ids = edit.removal {
            let selected = Set(ids)
            if lines.contains(where:{ selected.contains($0.id) && !editable($0.layer,block:$0.block) }) { throw failure }
            return
        }
        if let group = edit.group {
            let selected = Set(group.ids)
            if lines.contains(where:{ selected.contains($0.id) && !editable($0.layer,block:$0.block) }) { throw failure }
            for fill in importedHatches where !editable(fill.layer) {
                if fill.original?.links.contains(where:selected.contains) == true { throw failure }
            }
            let references = Set(group.blocks.compactMap { $0.path?.first })
            try checkSubtrees(Set(blocks.indices.filter { blocks[$0].parent == nil && references.contains(blocks[$0].reference) }))
            return
        }
        if let changes = edit.textChanges {
            let selected = Set(changes.map { $0.id })
            for label in labels {
                if let id = label.textID, selected.contains(id), !editable(label.layer) { throw failure }
            }
            return
        }
        if let change = edit.attribute {
            for label in labels where label.attributeID == change.id {
                if !editable(label.layer,block:label.block) { throw failure }
            }
            return
        }
        if let block = edit.blockEdit {
            try checkSubtrees(Set(try targets(block)))
            return
        }
        if let shape = edit.primitive {
            if !editable(shape.layer) { throw failure }
            return
        }
        if let spline = edit.spline {
            guard editable(spline.layer) else { throw failure }
            if let old = splines[spline.id], !editable(old.layer) { throw failure }
            return
        }
        if let poly = edit.poly {
            let affected = Set(poly.remove)
            for fill in importedHatches where !editable(fill.layer) {
                if fill.original?.links.contains(where:affected.contains) == true { throw failure }
            }
            if poly.add.contains(where:{ !editable($0.layer) }) { throw failure }
            for id in poly.remove {
                if let p = polylines[id], !editable(p.layer) { throw failure }
            }
            return
        }
        if edit.curve != nil || edit.cut != nil {
            for fill in importedHatches where !editable(fill.layer) {
                if fill.original?.links.contains(edit.id) == true { throw failure }
            }
        }
        if let boundaries = edit.hatch?.boundaries, boundaries.contains(where:{ !editable($0.layer) }) {
            throw failure
        }
        if let hatch = edit.hatch, let source = importedHatches.first(where:{ $0.original?.id == hatch.boundary }),
           !editable(source.layer) { throw failure }
        var ids = Set(edit.pair.map { [$0.first,$0.second] } ?? [edit.id])
        if let move = edit.patternMove { try checkLayers(Edit(primary:edit.id,group:move)) }
        if let pattern = edit.pattern {
            ids.formUnion(pattern.members)
            ids.formUnion(patterns[edit.id]?.members ?? [])
            try checkSubtrees(Set(blocks.indices.filter {
                blocks[$0].parent == nil && ids.contains(blocks[$0].reference)
            }))
        }
        if lines.contains(where:{ ids.contains($0.id) && !editable($0.layer,block:$0.block) }) { throw failure }
    }
}

extension Library {
    func persistLayers(_ hidden: Set<String>, for project: Project) throws {
        let data = try JSONEncoder().encode(hidden.sorted())
        try data.write(to:project.url.appendingPathExtension("layers.json"),options:.atomic)
    }

    func hiddenLayers(for project: Project, fallback: Set<String>) throws -> Set<String> {
        let path = project.url.appendingPathExtension("layers.json")
        guard FileManager.default.fileExists(atPath:path.path) else { return fallback }
        return try JSONDecoder().decode(Set<String>.self,from:Data(contentsOf:path))
    }
}
