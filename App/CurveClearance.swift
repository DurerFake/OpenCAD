import Foundation
import simd

struct CurveClearance {
    typealias P = SIMD3<Double>
    typealias Edge = SurfaceSelection.Edge
    enum Source {
        case point(P), edge(Edge), curve(CircularFeature), spline(CADSpline,Range<Int>)

        var range: Range<Int>? {
            if case .curve(let c) = self { return c.range }
            if case .spline(_,let r) = self { return r }
            return nil
        }
        func outline(in d: Drawing) -> [Edge] {
            switch self {
            case .point: return []
            case .edge(let e): return [e]
            case .curve,.spline: return (range ?? 0..<0).compactMap { i in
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
        let spline: SplineSpan?
        let curve: CircularFeature?
        let lo,hi: Double
        let a,b: P
        let error: Double

        init(_ s: SplineSpan) {
            spline = s
            curve = nil
            lo = 0
            hi = 1
            a = s.a
            b = s.b
            error = s.deviation
        }

        init(_ c: CircularFeature,_ l: Double,_ h: Double) {
            spline = nil
            curve = c
            lo = l
            hi = h
            a = c.point(l)
            b = c.point(h)
            let angle = c.sweep*(h-l)
            error = c.radius*angle*angle/8
        }

        init(_ p: P,_ q: P) {
            spline = nil
            curve = nil
            lo = 0
            hi = 1
            a = p
            b = q
            error = 0
        }

        static func pieces(_ source: Source) throws -> [Span] {
            switch source {
            case .point(let p): return [Span(p,p)]
            case .edge(let e): return [Span(e.a,e.b)]
            case .curve(let c): return [Span(c,0,1)]
            case .spline(let s,_): return try SplineSpan.extract(s).map { Span($0) }
            }
        }

        func halves() throws -> [Span] {
            if let spline { return spline.halves().map { Span($0) } }
            let mid = (lo+hi)/2
            guard let curve, mid > lo, mid < hi else {
                throw CADFailure(reason:"无法确认曲线测量精度。")
            }
            return [Span(curve,lo,mid),Span(curve,mid,hi)]
        }

        func lift(_ p: P) -> P {
            if curve == nil && spline == nil { return p }
            let v = b-a
            let length = simd_length(v)
            guard length > 0 else { return a }
            let t = min(1,max(0,simd_dot(p-a,v/length)/length))
            return spline?.point(t) ?? curve?.point(lo+(hi-lo)*t) ?? p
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
        try measure(source,against:.curve(target))
    }

    static func measure(_ source: Source,against destination: Source) throws -> Reading {
        let lhs = try Span.pieces(source), rhs = try Span.pieces(destination)
        guard let left = lhs.first, let right = rhs.first else { throw CADSpline.invalid }
        var scale = max(left.curve?.radius ?? 0,right.curve?.radius ?? 0)
        var coord = 0.0
        for span in lhs+rhs {
            coord = max(coord,simd_length(span.a),simd_length(span.b))
            if let spline = span.spline {
                for control in spline.net {
                    scale = max(scale,simd_distance(control.p,span.a))
                    coord = max(coord,simd_length(control.p))
                }
            }
        }
        let hasSpline = left.spline != nil || right.spline != nil
        let epsilon = max(scale*(hasSpline ? 1e-8 : 1e-9),coord.ulp*64)
        var best = SpatialPair.Result()
        // Independent radial lower bound avoids subdividing a continuum
        // of equal minima for concentric arcs or a point at the center.
        var floorDistance = 0.0
        if !hasSpline, let target = right.curve, target.ellipse == nil {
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
        var pending = [(Span,Span)]()
        // An initial hull-box pass keeps distant knot pairs out of the queue.
        func bounds(_ s: Span) -> (P,P) {
            var low = simd_min(s.a,s.b), high = simd_max(s.a,s.b)
            if let spline = s.spline {
                for c in spline.net {
                    low = simd_min(low,c.p)
                    high = simd_max(high,c.p)
                }
            } else if let c = s.curve {
                let extent = P(c.radius,c.radius,0)
                return (c.center-extent,c.center+extent)
            }
            return (low,high)
        }
        let boxes = rhs.map(bounds)
        for a in lhs {
            let (lo,hi) = bounds(a)
            for i in rhs.indices {
                let (low,high) = boxes[i]
                let gap = simd_max(P.zero,simd_max(low-hi,lo-high))
                if simd_length(gap) >= best.distance { continue }
                best.offer(a.a,rhs[i].a)
                guard pending.count < 100000 else { throw CADFailure(reason:"重叠曲段过多，无法确认距离。") }
                pending.append((a,rhs[i]))
            }
        }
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
                for child in try s.halves() {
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
        guard let c = camera.distanceCurve(at:tap,in:drawing,size:size,hidden:hidden) else {
            throw CADFailure(reason:"请点选可见的圆、椭圆、弧线或样条。")
        }
        if target == .curves && (first == nil || reading != nil) {
            self = CurveClearance(first:c)
            return
        }
        guard let source = point.map(Source.point) ?? first, source.range != c.range else {
            throw CADFailure(reason:"请另选一条曲线。")
        }
        reading = try Self.measure(source,against:c)
        first = source
        second = c
    }
}
