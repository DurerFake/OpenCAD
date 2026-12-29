import SwiftUI
import simd

enum DistanceTarget: String, CaseIterable {
    case point = "点到点", edge = "点到边", face = "点到面"
    case edges = "边到边", edgeFace = "边到面", faces = "面到面"
    case pointCurve = "点到曲线", edgeCurve = "边到曲线", curves = "曲线间"
    var needsCurve: Bool { self == .pointCurve || self == .edgeCurve || self == .curves }
    var needsMesh: Bool { self == .face || self == .edgeFace || self == .faces }
    var isPair: Bool { self == .curves || self == .edgeCurve || self == .edges || self == .edgeFace || self == .faces }
}

struct Clearance {
    typealias Point = SIMD3<Double>
    typealias Edge = SurfaceSelection.Edge
    let end: Point
    let outline: [Edge]
    let planeDistance: Double?

    static func closest(_ p: Point,to edge: Edge) -> Point {
        let d = edge.b-edge.a
        let length = simd_length(d)
        guard length > 0 else { return edge.a }
        let t = simd_dot(p-edge.a,d/length)/length
        if t <= 0 { return edge.a }
        if t >= 1 { return edge.b }
        return edge.a+d*t
    }

    init(from p: Point,edge: Edge) {
        end = Self.closest(p,to:edge)
        outline = [edge]
        planeDistance = nil
    }

    init?(from p: Point,hit: SurfaceHit,in drawing: Drawing) {
        guard let poly = SurfaceSelection.Polygon(hit.index,in:drawing) else { return nil }
        // The point can project outside the tapped triangle but inside another
        // triangle of the same CAD face. Test the whole finite polygon.
        var best: Point?
        var distance = Double.infinity
        func consider(_ q: Point) {
            let d = simd_distance(p,q)
            if d < distance { best = q; distance = d }
        }
        for i in poly.range {
            let f = drawing.faces[i]
            let ab = f.b-f.a, ac = f.c-f.a
            let n = simd_normalize(simd_cross(ab,ac))
            let q = (p-f.a)-n*simd_dot(p-f.a,n)
            if simd_dot(simd_cross(ab,q),n) >= 0 &&
                simd_dot(simd_cross(ac-ab,q-ab),n) >= 0 &&
                simd_dot(simd_cross(-ac,q-ac),n) >= 0 {
                consider(f.a+q)
            } else {
                for edge in [Edge(f.a,f.b),Edge(f.b,f.c),Edge(f.c,f.a)] {
                    consider(Self.closest(p,to:edge))
                }
            }
        }
        guard let best else { return nil }
        end = best
        outline = poly.edges
        planeDistance = poly.plane.map { abs(simd_dot(p-$0.origin,$0.normal)) }
    }
}

extension Camera {
    func distanceEdge(_ tap: CGPoint,in d: Drawing,size: CGSize,hidden: Set<String>) -> SurfaceSelection.Edge? {
        typealias Edge = SurfaceSelection.Edge
        let window = pickWindow(tap,in:d,size:size,reach:20)
        let normal = SIMD3(sin(yaw)*sin(pitch),cos(yaw)*sin(pitch),cos(pitch))
        typealias Hit = (edge: Edge,screen: CGPoint,distance: CGFloat,depth: Double)
        var hits = [Hit]()
        func consider(_ edge: Edge) {
            let u = screen(edge.a,in:d,size:size), v = screen(edge.b,in:d,size:size)
            let x = v.x-u.x, y = v.y-u.y
            let length = x*x+y*y
            guard length > 1e-10 else { return }
            let t = min(1,max(0,((tap.x-u.x)*x+(tap.y-u.y)*y)/length))
            let q = CGPoint(x:u.x+t*x,y:u.y+t*y)
            let delta = hypot(q.x-tap.x,q.y-tap.y)
            guard delta <= 20 else { return }
            let z = simd_dot(edge.a-d.center+(edge.b-edge.a)*Double(t),normal)
            if z.isFinite { hits.append((edge,q,delta,z)) }
        }
        let kinds: Set<String> = ["LINE","BLOCK_LINE","LWPOLYLINE","POLYLINE_2D","POLYLINE_3D"]
        for i in PickIndex.query(d.lineIndex,window,count:d.lines.count) {
            let s = d.lines[i]
            guard kinds.contains(s.kind), s.conic == nil, d.visible(s.layer,block:s.block,hidden:hidden) else { continue }
            consider(Edge(s.a,s.b))
        }
        var seen = Set<Int>()
        for i in PickIndex.query(d.faceIndex,window,count:d.faces.count) {
            let f = d.faces[i]
            guard d.visible(f.layer,block:f.block,hidden:hidden),
                  seen.insert(i-Int(f.triangleIndex)).inserted,
                  let polygon = SurfaceSelection.Polygon(i,in:d) else { continue }
            for edge in polygon.edges { consider(edge) }
        }
        // Test occlusion in pick order, so dense overlapping meshes do not
        // trigger one depth query per candidate edge.
        hits.sort { $0.distance == $1.distance ? $0.depth > $1.depth : $0.distance < $1.distance }
        for hit in hits.prefix(128) {
            if !wireframe, !d.faces.isEmpty, let front = surfaceHit(hit.screen,in:d,size:size,hidden:hidden),
               front.depth > hit.depth+0.0002*d.extent { continue }
            return hit.edge
        }
        return nil
    }
}
