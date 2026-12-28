import Foundation
import simd

// Trace the bounded faces of a planar graph. Only the resulting contours
// become editable entities. Splitting and snapping never change source data.
private struct TraceEdge {
    typealias XY = SIMD2<Double>
    let a,b: XY
    let layer: String
    let arc: CircularFeature?
    let lo,hi: XY
    var cuts: [(Double,XY)] = []

    init(_ p: SIMD3<Double>,_ q: SIMD3<Double>,layer: String,arc: CircularFeature?) {
        a = XY(p.x,p.y)
        b = XY(q.x,q.y)
        self.layer = layer
        self.arc = arc
        var low = XY(min(p.x,q.x),min(p.y,q.y))
        var high = XY(max(p.x,q.x),max(p.y,q.y))
        arc?.quadrants { r in
            low = XY(min(low.x,r.x),min(low.y,r.y))
            high = XY(max(high.x,r.x),max(high.y,r.y))
        }
        lo = low
        hi = high
        cuts = [(0,a),(1,b)]
    }

    func geometry(_ z: Double) -> SnapGeometry {
        if let arc { return .curve(arc) }
        return .segment(.init(a.x,a.y,z),.init(b.x,b.y,z))
    }

    mutating func split(_ p: XY,tolerance: Double) {
        guard simd_distance(p,a)>tolerance, simd_distance(p,b)>tolerance else { return }
        let t: Double
        if let arc {
            let angle = atan2(p.y-arc.center.y,p.x-arc.center.x)-arc.start
            t = CADArc.normalized(arc.sweep < 0 ? -angle : angle)/abs(arc.sweep)
        } else {
            t = simd_dot(p-a,b-a)/simd_length_squared(b-a)
        }
        if t > 0 && t < 1 { cuts.append((t,p)) }
    }
}

private struct TraceGraph {
    typealias XY = SIMD2<Double>
    struct Half {
        let from,to: Int
        let angle,bulge: Double
        let layer: String
    }
    let tolerance: Double
    let z: Double
    var points = [XY]()
    var grid = [SIMD2<Int>:[Int]]()
    var edges = [Half]()
    var outgoing = [[Int]]()

    mutating func node(_ p: XY) throws -> Int {
        let cell = (p/tolerance).rounded(.down)
        guard abs(cell.x) < 1e17, abs(cell.y) < 1e17 else { throw Hatch.invalid }
        let key = SIMD2(Int(cell.x),Int(cell.y))
        for x in -1...1 {
            for y in -1...1 {
                for i in grid[SIMD2(key.x+x,key.y+y)] ?? [] where simd_distance(points[i],p) <= tolerance {
                    return i
                }
            }
        }
        let i = points.count
        points.append(p)
        outgoing.append([])
        grid[key,default:[]].append(i)
        return i
    }

    mutating func insert(_ edge: TraceEdge) throws {
        let cuts = edge.cuts.sorted { $0.0 < $1.0 }
        var start = try node(edge.a)
        var last = 0.0
        for (t,p) in cuts.dropFirst() {
            let end = try node(p)
            if start == end { continue }
            let sweep = (edge.arc?.sweep ?? 0)*(t-last)
            let k = tan(sweep/4)
            let delta = points[end]-points[start]
            let chord = atan2(delta.y,delta.x)
            guard edges.count < 100000, outgoing[start].count < 256, outgoing[end].count < 256 else { throw Hatch.dense }
            func half(_ u: Int,_ v: Int,_ angle: Double,_ bulge: Double) -> Half {
                Half(from:u,to:v,angle:CADArc.normalized(angle),bulge:bulge,layer:edge.layer)
            }
            outgoing[start].append(edges.count)
            edges.append(half(start,end,chord-sweep/2,k))
            outgoing[end].append(edges.count)
            edges.append(half(end,start,chord+Double.pi+sweep/2,-k))
            start = end
            last = t
        }
    }

    mutating func faces() throws -> [Polyline] {
        // Peel off dangling chains before walking the clockwise neighbor of
        // each incoming twin. The face being traced remains on the left.
        var queue = outgoing.indices.filter { outgoing[$0].count == 1 }
        while let i = queue.popLast() {
            guard let h = outgoing[i].popLast() else { continue }
            let j = edges[h].to
            outgoing[j].removeAll { $0 == (h ^ 1) }
            if outgoing[j].count == 1 { queue.append(j) }
        }
        var next = [Int](repeating:-1,count:edges.count)
        for fan in outgoing where !fan.isEmpty {
            let order = fan.sorted { edges[$0].angle < edges[$1].angle }
            for i in order.indices {
                let prior = order[(i+order.count-1)%order.count]
                if abs(sin((edges[prior].angle-edges[order[i]].angle)/2)) < 1e-11 {
                    throw CADFailure(reason:"拼接处存在重合或相切分支，请隐藏重复对象或手选闭合边界。")
                }
                next[order[i] ^ 1] = prior
            }
        }
        var result = [Polyline]()
        for first in next.indices where next[first] >= 0 {
            var vertices = [PolyVertex]()
            var h = first
            repeat {
                guard h >= 0, next[h] >= 0 else { throw Hatch.invalid }
                let edge = edges[h]
                vertices.append(PolyVertex(point:points[edge.from],bulge:edge.bulge))
                let following = next[h]
                next[h] = -1
                h = following
            } while h != first
            let path = Polyline(id:Polyline.newID,layer:edges[first].layer,z:z,closed:true,vertices:vertices)
            guard let area = PolylineMeasures(path)?.signedArea, area > 0 else { continue }
            guard PathAudit(path) == .simple else {
                throw CADFailure(reason:"拼接结果包含自交或重复边，请隔离目标图层再试。")
            }
            result.append(path)
        }
        return result
    }
}

extension Drawing {
    func traceBoundaries(elevation: Double?,hidden: Set<String>) throws -> [Polyline] {
        var planes = [Double:[TraceEdge]]()
        var count = 0
        var spans = [Int:CircularFeature]()
        for arc in curves where arc.ellipse == nil && arc.block == nil && !arc.closed && !arc.range.isEmpty {
            spans[arc.range.lowerBound] = arc
        }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let arc = spans[i]
            let end = arc?.range.upperBound ?? i+1
            guard end > i, end <= lines.count else { throw Hatch.invalid }
            i = end
            guard line.block == nil, owners[line.id] == nil, editable(line.layer), !hidden.contains(line.layer),
                  polylines[line.id]?.closed != true,
                  line.kind == "LINE" || polylines[line.id] != nil || (line.kind == "ARC" && arc != nil) else { continue }
            let a = line.a, b = lines[end-1].b
            guard a.z == b.z, a != b, elevation == nil || elevation == a.z else { continue }
            count += 1
            guard count <= 20000 else { throw Hatch.dense }
            planes[a.z,default:[]].append(TraceEdge(a,b,layer:line.layer,arc:arc))
        }
        var result = [Polyline]()
        var budget = 2_000_000
        for (z,input) in planes {
            var pieces = input.sorted { $0.lo.x < $1.lo.x }
            let precision = pieces.reduce(0.0) { r,e in max(r,e.lo.x.ulp,e.lo.y.ulp,e.hi.x.ulp,e.hi.y.ulp) }
            let tolerance = max(precision*8,1e-10)
            for j in pieces.indices {
                var k = j+1
                while k < pieces.count && pieces[k].lo.x <= pieces[j].hi.x+tolerance {
                    budget -= 1
                    guard budget >= 0 else { throw Hatch.dense }
                    defer { k += 1 }
                    if pieces[j].hi.y+tolerance < pieces[k].lo.y || pieces[k].hi.y+tolerance < pieces[j].lo.y { continue }
                    let a = pieces[j].geometry(z), b = pieces[k].geometry(z)
                    a.intersections(with:b) { p in
                        let q = SIMD2(p.x,p.y)
                        pieces[j].split(q,tolerance:tolerance)
                        pieces[k].split(q,tolerance:tolerance)
                    }
                }
            }
            var graph = TraceGraph(tolerance:tolerance,z:z)
            for edge in pieces { try graph.insert(edge) }
            result += try graph.faces()
        }
        return result
    }
}
