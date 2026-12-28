import Foundation

struct HatchRegion: Identifiable {
    let path: Polyline
    var holes: [UInt64]? = nil
    var generated = [Polyline]()
    var id: UInt64 { path.id }

    func change(_ spec: HatchSpec) -> HatchChange {
        let used = Set([id]+spec.holes)
        let paths = generated.filter { used.contains($0.id) }
        return HatchChange(boundary:id,spec:spec,boundaries:paths.isEmpty ? nil : paths)
    }

    static func coordinates(_ command: String) throws -> (SIMD2<Double>,Double?) {
        let parts = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        let invalid = CADFailure(reason:"请输入 HATCH x,y 或 HATCH x,y 标高。")
        guard (2...3).contains(parts.count), parts.first == "HATCH" else { throw invalid }
        let p = try TouchDraft.coordinate(String(parts[1]))
        if parts.count == 2 { return (p,nil) }
        guard let z = Double(parts[2]), z.isFinite else { throw invalid }
        return (p,z)
    }
}

private struct RingCandidate {
    let path: Polyline
    let low,high: SIMD2<Double>
    init(_ path: Polyline) throws {
        self.path = path
        guard path.vertices.count >= 2 else { throw Hatch.invalid }
        var lo = path.vertices[0].point, hi = lo
        for i in path.vertices.indices {
            let v = path.vertices[i]
            // The entire arc lies within one sagitta of its chord, even
            // for a sweep over 180 degrees. This is a broad phase only.
            let w = path.vertices[(i+1)%path.vertices.count].point
            let d = w-v.point
            let margin = abs(v.bulge)*hypot(d.x,d.y)*0.5
            guard margin.isFinite else { throw Hatch.invalid }
            for axis in 0..<2 {
                lo[axis] = min(lo[axis],min(v.point[axis],w[axis])-margin)
                hi[axis] = max(hi[axis],max(v.point[axis],w[axis])+margin)
            }
        }
        low = lo
        high = hi
    }

    func overlaps(_ other: RingCandidate) -> Bool {
        low.x <= other.high.x && low.y <= other.high.y && high.x >= other.low.x && high.y >= other.low.y
    }

    var data: [OCVertexData] {
        path.vertices.map { OCVertexData(x:$0.point.x,y:$0.point.y,bulge:$0.bulge,start:0,end:0) }
    }

    func contains(_ p: SIMD2<Double>) throws -> Bool {
        guard low.x <= p.x, low.y <= p.y, high.x >= p.x, high.y >= p.y else { return false }
        let vertices = data
        switch oc_ring_location(vertices,vertices.count,p.x,p.y) {
        case 0: return false
        case 1: return true
        case 2: throw CADFailure(reason:"选点位于边界上，请在区域内部取点。")
        default: throw CADFailure(reason:"无法确定选点与边界 #\(path.id) 的关系，请检查轮廓。")
        }
    }
}

private struct TraceKey: Hashable {
    let elevation: Double
    let count: Int
    let anchor: SIMD2<Double>

    init?(_ path: Polyline) {
        guard path.closed, let first = path.vertices.min(by:{ a,b in
            a.point.x == b.point.x ? a.point.y < b.point.y : a.point.x < b.point.x
        }) else { return nil }
        elevation = path.z
        count = path.vertices.count
        anchor = first.point
    }

    // Ring direction and start index are immaterial, but the original arc
    // parameters must match. Never merge separate, nearly coincident walls.
    func matches(_ path: Polyline,_ candidate: Polyline) -> Bool {
        let a = path.vertices, b = candidate.vertices
        guard let i = a.firstIndex(where:{ $0.point == anchor }),
              let j = b.firstIndex(where:{ $0.point == anchor }) else { return false }
        var forward = true, reverse = true
        for k in 0..<count {
            let vertex = a[(i+k)%count]
            let next = b[(j+k)%count]
            let previous = (j+count-k)%count
            forward = forward && vertex.point == next.point && vertex.bulge == next.bulge
            reverse = reverse && vertex.point == b[previous].point && vertex.bulge == -b[(previous+count-1)%count].bulge
            if !forward && !reverse { return false }
        }
        return true
    }
}

extension Drawing {
    func region(at p: SIMD2<Double>,elevation: Double?,hidden: Set<String>,trace: Bool = false) throws -> HatchRegion {
        var paths = fillPaths()
        var generated = [Polyline]()
        var traced = Set<UInt64>()
        if trace {
            var existing = [TraceKey:[Polyline]]()
            for path in polylines.values where path.closed && !hidden.contains(path.layer) {
                if let key = TraceKey(path) { existing[key,default:[]].append(path) }
            }
            for ring in try traceBoundaries(elevation:elevation,hidden:hidden) {
                if let key = TraceKey(ring), let matches = existing[key] {
                    let equal = matches.filter { key.matches(ring,$0) }
                    guard equal.count <= 1 else { throw CADFailure(reason:"存在多条相同边界，请隐藏重复图层后重试。") }
                    if let match = equal.first {
                        traced.insert(match.id)
                        continue
                    }
                }
                guard paths[ring.id] == nil else { throw Hatch.invalid }
                paths[ring.id] = ring
                traced.insert(ring.id)
                generated.append(ring)
            }
        }
        var rings = [RingCandidate]()
        var selected: RingCandidate?
        var minimum = Double.infinity
        for path in paths.values where path.closed && !hidden.contains(path.layer) &&
            (elevation == nil || path.z == elevation) {
            let ring = try RingCandidate(path)
            rings.append(ring)
            guard try ring.contains(p) else { continue }
            if let selected, selected.path.z != path.z {
                throw CADFailure(reason:"多个标高覆盖此点，请用 HATCH x,y 标高 指定平面。")
            }
            guard let area = PolylineMeasures(path)?.area, area > 0, area.isFinite else { throw Hatch.invalid }
            if area < minimum { minimum = area; selected = ring }
        }
        guard let selected else {
            throw CADFailure(reason:"没有找到包含该点的闭合区域，请检查间隙、图层和标高。")
        }
        let outer = selected.path
        guard editable(outer.layer), owners[outer.id] == nil else {
            throw CADFailure(reason:"所选区域属于锁定图层或关联阵列成员。")
        }
        // Opening an existing local fill must not replace its manually selected holes.
        if hatchSpecs[outer.id] != nil { return HatchRegion(path:outer) }
        let nodes = traced.contains(outer.id) ? Set(outer.vertices.map(\.point)) : []
        let data = selected.data
        var budget = 2_000_000
        var holes = [UInt64]()
        guard PathAudit(outer) == .simple else { throw Hatch.invalid }
        for other in rings where other.path.id != outer.id && other.path.z == outer.z && selected.overlaps(other) {
            // Adjacent planar faces can share a wall. They are not islands.
            if traced.contains(other.path.id) && !nodes.isEmpty &&
                other.path.vertices.contains(where:{ nodes.contains($0.point) }) { continue }
            let count = other.path.vertices.count
            budget -= data.count+count
            guard budget >= 0, data.count+count <= 20000 else { throw Hatch.dense }
            let pair = data+other.data
            let sizes = [data.count,count]
            var levels = [UInt16](repeating:0,count:2)
            let audit = oc_audit_rings(pair,pair.count,sizes,2,&levels)
            if audit.status == -3 { continue } // disjoint or an enclosing parent
            guard audit.status == 1, levels == [0,1] else {
                throw CADFailure(reason:"边界 #\(outer.id) 与 #\(other.path.id) 存在交叠或无法核对，请改用手选边界。")
            }
            guard owners[other.path.id] == nil, editable(other.path.layer) else {
                throw CADFailure(reason:"区域包含锁定或关联阵列边界，请改用手选边界。")
            }
            holes.append(other.path.id)
            guard holes.count < 512 else { throw Hatch.dense }
        }
        holes.sort()
        let spec = HatchSpec(style:.solid,holes:holes,islandMode:.outer)
        _ = try spec.build(outer,in:paths)
        let included = Set([outer.id]+holes)
        return HatchRegion(path:outer,holes:holes,generated:generated.filter { included.contains($0.id) })
    }
}
