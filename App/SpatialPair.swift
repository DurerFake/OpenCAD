import SwiftUI
import simd

// Use finite segments and all triangles of the two selected CAD features.
// The closest pair is either a piercing, a projected vertex or two edge points.
struct SpatialPair {
    typealias P = SIMD3<Double>
    typealias Edge = SurfaceSelection.Edge
    enum Feature {
        case edge(Edge)
        case face(SurfaceSelection.Polygon)

        var outline: [Edge] {
            switch self {
            case .edge(let e): return [e]
            case .face(let f): return f.edges
            }
        }
        var direction: P? {
            switch self {
            case .edge(let e): return simd_normalize(e.b-e.a)
            case .face(let f): return f.plane?.normal
            }
        }
        var isFace: Bool { if case .face = self { return true }; return false }

        func pieces(in drawing: Drawing) -> [Piece] {
            switch self {
            case .edge(let e): return [Piece(e)]
            case .face(let polygon): return polygon.range.compactMap {
                drawing.faces.indices.contains($0) ? Piece(drawing.faces[$0]) : nil
            }
            }
        }

        func same(as other: Feature) -> Bool {
            switch (self,other) {
            case let (.edge(a),.edge(b)): return a == b
            case let (.face(a),.face(b)): return a.range == b.range
            default: return false
            }
        }
    }

    struct Piece {
        let edges: [Edge]
        let triangle: Face?
        let normal: P?
        let low,high: P
        init(_ e: Edge) {
            edges = [e]
            triangle = nil
            normal = nil
            low = simd_min(e.a,e.b)
            high = simd_max(e.a,e.b)
        }
        init(_ f: Face) {
            edges = [Edge(f.a,f.b),Edge(f.b,f.c),Edge(f.c,f.a)]
            triangle = f
            normal = simd_normalize(simd_cross(f.b-f.a,f.c-f.a))
            low = simd_min(f.a,simd_min(f.b,f.c))
            high = simd_max(f.a,simd_max(f.b,f.c))
        }

        func containsProjection(_ p: P) -> Bool {
            guard let t = triangle, let n = normal else { return false }
            return simd_dot(simd_cross(t.b-t.a,p-t.a),n) >= 0 &&
                simd_dot(simd_cross(t.c-t.b,p-t.b),n) >= 0 &&
                simd_dot(simd_cross(t.a-t.c,p-t.c),n) >= 0
        }
    }

    struct Result {
        var a = P.zero, b = P.zero
        var distance = Double.infinity
        var angle: Double?

        mutating func offer(_ p: P,_ q: P) {
            let d = simd_distance(p,q)
            guard d.isFinite, d < distance else { return }
            distance = d
            a = p
            b = q
        }

        mutating func compare(_ u: Edge,_ v: Edge) {
            for p in [u.a,u.b] { offer(p,Clearance.closest(p,to:v)) }
            for q in [v.a,v.b] { offer(Clearance.closest(q,to:u),q) }
            let x = u.b-u.a, y = v.b-v.a, offset = v.a-u.a
            let n = simd_cross(x,y)
            let scale = simd_length(n)
            guard scale.isFinite, scale > 0 else { return }
            let axis = n/scale
            let s = simd_dot(simd_cross(offset,y),axis)/scale
            let t = simd_dot(simd_cross(offset,x),axis)/scale
            if s >= 0 && s <= 1 && t >= 0 && t <= 1 {
                offer(u.a+x*s,v.a+y*t)
            }
        }

        mutating func project(_ edge: Edge,onto piece: Piece,reverse: Bool) {
            guard let t = piece.triangle, let n = piece.normal else { return }
            let h = simd_dot(edge.a-t.a,n), k = simd_dot(edge.b-t.a,n)
            if (h < 0 && k > 0) || (h > 0 && k < 0) {
                let p = edge.a + (edge.b-edge.a)*(h/(h-k))
                if piece.containsProjection(p) { offer(p,p); return }
            }
            for (p,height) in [(edge.a,h),(edge.b,k)] where piece.containsProjection(p) {
                let q = p-n*height
                if reverse { offer(q,p) } else { offer(p,q) }
            }
        }

        var label: String {
            let delta = b-a
            let angleText = angle.map { String(format:" · 夹角 %.6g°",$0) } ?? ""
            return String(format:"最短距离 %.7g",distance) + angleText +
                String(format:"\nΔX %.6g · ΔY %.6g · ΔZ %.6g",delta.x,delta.y,delta.z)
        }
    }

    static func measure(_ first: Feature,_ second: Feature,in d: Drawing) throws -> Result {
        let left = first.pieces(in:d), right = second.pieces(in:d)
        var result = Result()
        if let u = first.direction, let v = second.direction {
            let sine = simd_length(simd_cross(u,v))
            let cosine = abs(simd_dot(u,v))
            let theta = first.isFace == second.isFace ? atan2(sine,cosine) : atan2(cosine,sine)
            if theta.isFinite { result.angle = theta*180/Double.pi }
        }
        var budget = 120000
        outer: for a in left {
            for b in right {
                let gap = simd_max(P.zero,simd_max(a.low-b.high,b.low-a.high))
                if simd_length(gap) >= result.distance { continue }
                budget -= 1
                guard budget >= 0 else { throw CADFailure(reason:"面片过于复杂，请改测局部边或点。") }
                for u in a.edges {
                    result.project(u,onto:b,reverse:false)
                    for v in b.edges { result.compare(u,v) }
                }
                for v in b.edges { result.project(v,onto:a,reverse:true) }
                if result.distance == 0 { break outer }
            }
        }
        guard result.distance.isFinite else { throw CADFailure(reason:"无法确认所选对象的距离。") }
        return result
    }

    var first: Feature?
    var second: Feature?
    var result: Result?

    mutating func pick(_ tap: CGPoint,target: DistanceTarget,camera: Camera,drawing: Drawing,
                       size: CGSize,hidden: Set<String>) throws {
        let starting = first == nil || result != nil
        let face = target == .faces || (!starting && target == .edgeFace)
        let feature: Feature
        if face {
            guard let hit = camera.surfaceHit(tap,in:drawing,size:size,hidden:hidden),
                  let polygon = SurfaceSelection.Polygon(hit.index,in:drawing) else {
                throw CADFailure(reason:"请点选可见面内部。")
            }
            feature = .face(polygon)
        } else {
            guard let edge = camera.distanceEdge(tap,in:drawing,size:size,hidden:hidden) else {
                throw CADFailure(reason:"请点选可见直边。")
            }
            feature = .edge(edge)
        }
        if !starting, let first {
            guard !first.same(as:feature) else { throw CADFailure(reason:"请另选一条边或另一个面。") }
            result = try Self.measure(first,feature,in:drawing)
            second = feature
        } else {
            first = feature
            second = nil
            result = nil
        }
    }
}
