import Foundation
import simd

struct CurveClearance {
    typealias P = SIMD3<Double>
    typealias Edge = SurfaceSelection.Edge
    enum Source {
        case point(P), edge(Edge), curve(CircularFeature)

        var range: Range<Int>? {
            if case .curve(let c) = self { return c.range }
            return nil
        }
        func outline(in d: Drawing) -> [Edge] {
            switch self {
            case .point: return []
            case .edge(let e): return [e]
            case .curve(let c): return c.range.compactMap { i in
                guard d.lines.indices.contains(i) else { return nil }
                return Edge(d.lines[i].a,d.lines[i].b)
            }
            }
        }
    }

    // A parameter interval and the maximum distance between its chord
    // and the curve at the same fraction. For affine circles, the major
    // semiaxis bounds the norm of the second derivative in radians.
    private struct Span {
        let curve: CircularFeature?
        let lo,hi: Double
        let a,b: P
        let error: Double

        init(_ source: Source,_ l: Double = 0,_ h: Double = 1) {
            lo = l
            hi = h
            switch source {
            case .point(let p): curve = nil; a = p; b = p; error = 0
            case .edge(let e): curve = nil; a = e.a; b = e.b; error = 0
            case .curve(let c):
                curve = c
                a = c.point(l)
                b = c.point(h)
                let angle = c.sweep*(h-l)
                error = c.radius*angle*angle/8
            }
        }

        func lift(_ p: P) -> P {
            guard let curve else { return p }
            let v = b-a
            let length = simd_length(v)
            guard length > 0 else { return a }
            let t = min(1,max(0,simd_dot(p-a,v/length)/length))
            return curve.point(lo+(hi-lo)*t)
        }
    }

    struct Reading {
        let pair: SpatialPair.Result
        let tolerance: Double
        var label: String {
            let d = pair.b-pair.a
            return String(format:"最短距离 ≈ %.9g  (±%.2g)\nΔX %.6g · ΔY %.6g · ΔZ %.6g",
                          pair.distance,tolerance,d.x,d.y,d.z)
        }
    }

    static func measure(_ source: Source,to target: CircularFeature) throws -> Reading {
        let left = Span(source), right = Span(.curve(target))
        let scale = max(left.curve?.radius ?? 0,target.radius)
        let coord = [left.a,left.b,right.a,right.b].map { simd_length($0) }.max() ?? 0
        let epsilon = max(scale*1e-9,coord.ulp*32)
        var best = SpatialPair.Result()
        // Independent radial lower bound avoids subdividing a continuum
        // of equal minima for concentric arcs or a point at the center.
        var floorDistance = 0.0
        if target.ellipse == nil {
            let center = left.curve?.center ?? left.a
            let offset = center-target.center
            let r = left.curve?.radius ?? 0
            if left.curve?.ellipse == nil && (left.curve != nil || left.a == left.b) {
                let gap = hypot(offset.x,offset.y)
                floorDistance = hypot(max(0,abs(r-target.radius)-gap,gap-r-target.radius),offset.z)
                func radial(_ p: P,_ c: CircularFeature,reverse: Bool) {
                    var v = p-c.center
                    v.z = 0
                    let length = simd_length(v)
                    guard length > 0 else { return }
                    let q = c.center+v*(c.radius/length)
                    if c.includes(q) {
                        if reverse { best.offer(q,p) } else { best.offer(p,q) }
                    }
                }
                for p in [left.a,left.b] { radial(p,target,reverse:false) }
                if let c = left.curve {
                    for p in [right.a,right.b] { radial(p,c,reverse:true) }
                }
            }
        }
        best.offer(left.a,right.a)
        var pending = [(left,right)]
        var budget = 100000
        while !pending.isEmpty && best.distance > floorDistance+epsilon {
            var next = [(Span,Span)]()
            for (a,b) in pending {
                budget -= 1
                guard budget >= 0 else { throw CADFailure(reason:"曲线过于接近，无法在计算限额内确认距离。") }
                var chord = SpatialPair.Result()
                chord.compare(Edge(a.a,a.b),Edge(b.a,b.b))
                guard chord.distance.isFinite else { throw CADFailure(reason:"曲线超出可测量范围。") }
                if chord.distance-a.error-b.error >= best.distance-epsilon { continue }
                best.offer(a.lift(chord.a),b.lift(chord.b))
                if chord.distance-a.error-b.error >= best.distance-epsilon { continue }
                let splitLeft = a.error > b.error
                let s = splitLeft ? a : b
                let mid = (s.lo+s.hi)/2
                guard let c = s.curve, mid > s.lo, mid < s.hi else {
                    throw CADFailure(reason:"无法确认曲线测量精度。")
                }
                for child in [Span(.curve(c),s.lo,mid),Span(.curve(c),mid,s.hi)] {
                    next.append(splitLeft ? (child,b) : (a,child))
                }
            }
            pending = next
        }
        guard best.distance.isFinite, epsilon.isFinite, epsilon > 0 else {
            throw CADFailure(reason:"曲线数据无效。")
        }
        return Reading(pair:best,tolerance:epsilon)
    }

    var first: Source?
    var second: Source?
    var reading: Reading?

    mutating func pick(_ tap: CGPoint,target: DistanceTarget,point: P?,camera: Camera,
                       drawing: Drawing,size: CGSize,hidden: Set<String>) throws {
        if target == .edgeCurve && (first == nil || reading != nil) {
            guard let edge = camera.distanceEdge(tap,in:drawing,size:size,hidden:hidden) else {
                throw CADFailure(reason:"请点选可见直边。")
            }
            self = CurveClearance(first:.edge(edge))
            return
        }
        guard let c = camera.curve(at:tap,in:drawing,size:size,hidden:hidden) else {
            throw CADFailure(reason:"请点选可见的圆、椭圆或弧线。")
        }
        if target == .curves && (first == nil || reading != nil) {
            self = CurveClearance(first:.curve(c))
            return
        }
        guard let source = point.map(Source.point) ?? first, source.range != c.range else {
            throw CADFailure(reason:"请另选一条曲线。")
        }
        reading = try Self.measure(source,to:c)
        first = source
        second = .curve(c)
    }
}
