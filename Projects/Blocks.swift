import Foundation
import simd

struct BlockInstance {
    let parent: Int?
    let reference, definition: UInt64
    var basis: simd_double3x3
    var memberBasis: simd_double3x3?
    var layer = "0"
    // Entity handles repeat across INSERTs. Keep world-space geometry
    // on its owning occurrence, separate from editable top-level splines.
    var splines = [UInt64:CADSpline]()
}

struct BlockEdit: Codable, Equatable {
    let definition: UInt64
    // Nil selects all occurrences of this definition, including nested ones.
    let path: [UInt64]?
    let member: UInt64?
    let dx, dy, degrees, scale: Double

    func matrix() throws -> simd_double3x3 {
        let t = degrees * Double.pi / 180
        guard dx.isFinite, dy.isFinite, t.isFinite, scale.isFinite, scale > 0,
              definition != 0, member != 0, path?.isEmpty != true,
              dx != 0 || dy != 0 || degrees != 0 || scale != 1 else {
            throw CADFailure(reason:"请指定有效位移、旋转角度或正比例。")
        }
        let u = scale*cos(t), v = scale*sin(t)
        return simd_double3x3(columns:(SIMD3(u,v,0),SIMD3(-v,u,0),SIMD3(dx,dy,1)))
    }
}

extension Drawing {
    func ancestry(_ index: Int) -> [Int] {
        var indices = [Int]()
        var node: Int? = index
        while let i = node {
            indices.append(i)
            node = blocks[i].parent
        }
        return indices.reversed()
    }

    func referencePath(_ index: Int) -> [UInt64] {
        ancestry(index).map { blocks[$0].reference }
    }

    func targets(_ change: BlockEdit) throws -> [Int] {
        let found = blocks.indices.filter {
            blocks[$0].definition == change.definition &&
                (change.path == nil || referencePath($0) == change.path)
        }
        guard !found.isEmpty, change.path == nil || found.count == 1 else {
            throw CADFailure(reason:"图块实例路径已失效或不唯一。")
        }
        return found
    }

    // Rebuild from the original scene. Each change is in definition coordinates
    // relative to its base point. A parent transform also affects its children.
    func applyBlocks(_ changes: [BlockEdit]) throws {
        guard !changes.isEmpty else { return }
        typealias Matrix = simd_double3x3
        let identity = matrix_identity_double3x3
        let invalid = CADFailure(reason:"图块坐标、比例或成员引用无效。")
        var local = [Int:Matrix]()
        var members = [Int:[UInt64:Matrix]]()
        for change in changes {
            let m = try change.matrix()
            for i in try targets(change) {
                let basis = change.member == nil ? blocks[i].basis : (blocks[i].memberBasis ?? blocks[i].basis)
                guard basis.determinant.isFinite, abs(basis.determinant) > 1e-15 else { throw invalid }
                let delta = basis * m * basis.inverse
                if let id = change.member {
                    let old = members[i]?[id] ?? identity
                    members[i,default:[:]][id] = delta * old
                } else {
                    local[i] = delta * (local[i] ?? identity)
                }
            }
        }
        var transforms = [Int:Matrix]()
        for (i,instance) in blocks.enumerated() {
            let parent = instance.parent.flatMap { transforms[$0] }
            if parent != nil || local[i] != nil {
                transforms[i] = (parent ?? identity) * (local[i] ?? identity)
            }
        }
        try transformBlocks(transforms,members:members)
    }

    func transformBlocks(_ transforms: [Int:simd_double3x3],
                         members: [Int:[UInt64:simd_double3x3]] = [:]) throws {
        typealias Matrix = simd_double3x3
        let identity = matrix_identity_double3x3
        let invalid = CADFailure(reason:"图块坐标、比例或成员引用无效。")
        // A later edit of the same node composes on the left. Its members
        // and descendants instead inherit the entire node transform.
        for (i,m) in transforms {
            let old = blocks[i]
            blocks[i].memberBasis = m * (old.memberBasis ?? old.basis)
            if let parent = old.parent, let inherited = transforms[parent] {
                blocks[i].basis = inherited * old.basis
            }
        }
        func point(_ p: SIMD3<Double>, _ matrix: Matrix) throws -> SIMD3<Double> {
            let v = matrix * SIMD3(p.x,p.y,1)
            guard v.x.isFinite, v.y.isFinite else { throw invalid }
            return SIMD3(v.x,v.y,p.z)
        }
        for (i,m) in transforms where !blocks[i].splines.isEmpty {
            blocks[i].splines = try blocks[i].splines.mapValues { source in
                var result = source
                result.controls = try source.controls.map { try point($0,m) }
                try result.validate()
                return result
            }
        }
        var remaining = members
        for i in lines.indices {
            let line = lines[i]
            guard let node = line.block else { continue }
            let member = members[node]?[line.id]
            guard transforms[node] != nil || member != nil else { continue }
            if member != nil {
                guard line.kind == "BLOCK_LINE", line.a.z == line.b.z,
                      remaining[node]?.removeValue(forKey:line.id) != nil else { throw invalid }
            }
            let m = (transforms[node] ?? identity) * (member ?? identity)
            let a = try point(line.a,m), b = try point(line.b,m)
            guard a != b || line.a == line.b else { throw invalid }
            lines[i] = Segment(id:line.id,layer:line.layer,kind:line.kind,a:a,b:b,block:node,rgb:line.rgb,conic:try line.conic?.transformed(m))
        }
        guard remaining.values.allSatisfy({ $0.isEmpty }) else { throw invalid }
        for i in hatches.indices {
            guard let node = hatches[i].block, let m = transforms[node] else { continue }
            try hatches[i].transform(m)
        }
        for i in faces.indices {
            let f = faces[i]
            guard let node = f.block, let m = transforms[node] else { continue }
            faces[i] = try Face(layer:f.layer,a:point(f.a,m),b:point(f.b,m),c:point(f.c,m),block:node,rgb:f.rgb,
                                triangleIndex:f.triangleIndex,triangleCount:f.triangleCount)
        }
        for i in labels.indices {
            let label = labels[i]
            guard let node = label.block, let m = transforms[node] else { continue }
            let x = m * SIMD3(cos(label.angle),sin(label.angle),0)
            let y = m * SIMD3(-sin(label.angle),cos(label.angle),0)
            let h = label.height * hypot(y.x,y.y)
            guard h.isFinite, x.x.isFinite, x.y.isFinite else { throw invalid }
            labels[i] = CADLabel(position:try point(label.position,m),layer:label.layer,text:label.text,
                                 height:h,angle:atan2(x.y,x.x),block:node,attachment:label.attachment,rgb:label.rgb,attributeTag:label.attributeTag,attributeID:label.attributeID,
                                 mtextWidth:label.mtextWidth.map { $0*hypot(x.x,x.y) },frame:label.frame?.transformed(m),font:label.font,mtext:label.mtext)
        }
    }
}
