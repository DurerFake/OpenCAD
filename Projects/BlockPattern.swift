import Foundation
import simd

extension Drawing {
    func arrayID(_ edge: Segment) -> UInt64 {
        guard var i = edge.block else { return edge.id }
        while let parent = blocks[i].parent { i = parent }
        return blocks[i].reference
    }

    func arrayObject(_ edge: Segment) -> Segment {
        guard var i = edge.block else { return edge }
        while let parent = blocks[i].parent { i = parent }
        let root = blocks[i]
        let m = root.memberBasis ?? root.basis
        let p = m.columns.2
        let x = m.columns.0
        return Segment(id:root.reference,layer:root.layer,kind:"INSERT",
                       a:.init(p.x,p.y,edge.a.z),b:.init(p.x+x.x,p.y+x.y,edge.a.z),block:i)
    }

    func arrayObjects(_ ids: Set<UInt64>) -> [UInt64:Segment] {
        var result = [UInt64:Segment]()
        for edge in lines {
            let id = arrayID(edge)
            if ids.contains(id), result[id] == nil { result[id] = arrayObject(edge) }
        }
        return result
    }
}

// Index the selected subtrees once, independent of the number of copies.
struct BlockPattern {
    var nodes = [Int]()
    var edges = [Segment]()
    var labels = [CADLabel]()
    var hatches = [Hatch]()
    var hatchVertices = 0
    var faces = [Face]()

    static func collect(_ group: [Segment],in d: Drawing) throws -> [Int:BlockPattern] {
        let selected = Set(group.compactMap { $0.block })
        if selected.isEmpty { return [:] }
        let invalid = CADFailure(reason:"图块阵列需要唯一的顶层实例，所有成员必须在同一标高。")
        var trees = [Int:BlockPattern]()
        var roots = [Int:Int]()
        let z = group[0].a.z
        for (i,node) in d.blocks.enumerated() {
            if selected.contains(i) { roots[i] = i }
            else if let parent = node.parent { roots[i] = roots[parent] }
            if let root = roots[i] { trees[root,default:BlockPattern()].nodes.append(i) }
        }
        for edge in d.lines {
            guard let i = edge.block, let root = roots[i] else { continue }
            guard edge.a.z == z, edge.b.z == z else { throw invalid }
            trees[root]?.edges.append(edge)
        }
        for label in d.labels {
            guard let i = label.block, let root = roots[i] else { continue }
            guard label.position.z == z else { throw invalid }
            trees[root]?.labels.append(label)
        }
        for fill in d.hatches {
            guard let i = fill.block, let root = roots[i] else { continue }
            guard fill.bounds.allSatisfy({ $0.z == z }) else { throw invalid }
            trees[root]?.hatches.append(fill)
            trees[root]?.hatchVertices += fill.vertexCount
        }
        for face in d.faces {
            guard let i = face.block, let root = roots[i] else { continue }
            guard face.a.z == z, face.b.z == z, face.c.z == z else { throw invalid }
            trees[root]?.faces.append(face)
        }
        for i in selected where trees[i]?.edges.isEmpty != false { throw invalid }
        return trees
    }

    func append(to result: inout PatternGeometry,from d: Drawing,id: UInt64,
                matrix: simd_double3x3,limit: Int) throws {
        guard result.hatchVertices+hatchVertices+d.hatchVertices <= 1000000,
              result.lines.count+edges.count <= limit,
              result.blocks.count+nodes.count+d.blocks.count <= 100000,
              result.labels.count+labels.count+d.labels.count <= 100000,
              result.faces.count+faces.count+d.faces.count <= 1000000 else {
            throw CADFailure(reason:"图块阵列超出预览容量。")
        }
        let offset = d.blocks.count+result.blocks.count
        var indices = [Int:Int]()
        let copy = Drawing()
        var transforms = [Int:simd_double3x3]()
        for i in nodes {
            let old = d.blocks[i]
            let index = copy.blocks.count
            indices[i] = index
            transforms[index] = matrix
            copy.blocks.append(BlockInstance(parent:old.parent.flatMap { indices[$0] },
                reference:old.parent == nil ? id : old.reference,definition:old.definition,
                basis:old.basis,memberBasis:old.memberBasis,layer:old.layer,splines:old.splines))
        }
        copy.lines = edges.map { var e = $0; e.block = e.block.flatMap { indices[$0] }; return e }
        copy.labels = labels.map { var e = $0; e.attributeID = nil; e.block = e.block.flatMap { indices[$0] }; return e }
        copy.faces = faces.map { var e = $0; e.block = e.block.flatMap { indices[$0] }; return e }
        copy.hatches = hatches.map { var h = $0; h.block = h.block.flatMap { indices[$0] }; return h }
        try copy.transformBlocks(transforms)
        result.hatchVertices += hatchVertices
        for var h in copy.hatches { h.block = h.block.map { $0+offset }; result.hatches.append(h) }
        for node in copy.blocks {
            result.blocks.append(BlockInstance(parent:node.parent.map { $0+offset },
                reference:node.reference,definition:node.definition,
                basis:node.parent == nil ? matrix * node.basis : node.basis,
                memberBasis:node.memberBasis,layer:node.layer,splines:node.splines))
        }
        for var e in copy.lines { e.block = e.block.map { $0+offset }; result.lines.append(e) }
        for var e in copy.labels { e.block = e.block.map { $0+offset }; result.labels.append(e) }
        for var e in copy.faces { e.block = e.block.map { $0+offset }; result.faces.append(e) }
    }
}
