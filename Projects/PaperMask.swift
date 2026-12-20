import Foundation
import simd

struct PaperMask: Equatable {
    typealias V = SIMD2<Double>
    enum Boundary: Equatable {
        case rectangle
        case ellipse(center: V,u: V,v: V)
        case polygon([V])
    }
    let handle: UInt64
    let low, high: V
    let boundary: Boundary

    init?(_ vp: PaperProjection,handle: UInt64,page: Drawing) {
        self.handle = handle
        low = vp.center-vp.half
        high = vp.center+vp.half
        if handle == 0 { boundary = .rectangle; return }
        if let circle = page.circles[handle] {
            boundary = .ellipse(center:V(circle.center.x,circle.center.y),
                                u:V(circle.radius,0),v:V(0,circle.radius))
        } else if let path = page.polylines[handle] {
            guard path.closed, path.vertices.count <= 8192 else { return nil }
            var points = [V]()
            for i in path.vertices.indices {
                let a = path.vertices[i], b = path.vertices[(i+1)%path.vertices.count]
                let n = 1+Int(abs(4*atan(a.bulge))*24)
                guard points.count+n <= 8192 else { return nil }
                for j in 0..<n {
                    let p = a.position(to:b,fraction:Double(j)/Double(n))
                    guard p.x.isFinite, p.y.isFinite else { return nil }
                    if points.last != p { points.append(p) }
                }
            }
            if points.first == points.last && !points.isEmpty { points.removeLast() }
            guard points.count >= 3 else { return nil }
            boundary = .polygon(points)
        } else if let f = page.curves.first(where:{ $0.id == handle && $0.block == nil && $0.closed }),
                  let ellipse = f.ellipse {
            boundary = .ellipse(center:V(f.center.x,f.center.y),u:V(ellipse.u.x,ellipse.u.y),
                                v:V(ellipse.v.x,ellipse.v.y))
        } else { return nil }
    }

    var cost: Int {
        if case .polygon(let points) = boundary { return points.count }
        return 1
    }

    private func cross(_ a: V,_ b: V) -> Double { a.x*b.y-a.y*b.x }

    func contains(_ p: V) -> Bool {
        guard p.x >= low.x, p.y >= low.y, p.x <= high.x, p.y <= high.y else { return false }
        switch boundary {
        case .rectangle: return true
        case .ellipse(let center,let u,let v):
            let q = p-center
            return hypot(cross(q,v),cross(u,q)) <= abs(cross(u,v))
        case .polygon(let points):
            var inside = false
            var a = points[points.count-1]
            for b in points {
                let side = cross(b-a,p-a)
                if side == 0 && simd_dot(p-a,p-b) <= 0 { return true }
                if (a.y > p.y) != (b.y > p.y) && (side > 0) == (b.y > a.y) { inside.toggle() }
                a = b
            }
            return inside
        }
    }

    // Input is already clipped to the rectangular viewport. A single chord
    // can leave and re-enter a concave boundary any number of times.
    func pieces(_ a: SIMD3<Double>,_ b: SIMD3<Double>,
                emit: (SIMD3<Double>,SIMD3<Double>) throws -> Void) rethrows {
        let start = V(a.x,a.y), d = V(b.x-a.x,b.y-a.y)
        switch boundary {
        case .rectangle:
            try emit(a,b)
        case .ellipse(let center,let u,let v):
            // Transform to the unit disk, then intersect by perpendicular distance.
            let det = cross(u,v)
            let offset = start-center
            let p = V(cross(offset,v),cross(u,offset))/det
            let delta = V(cross(d,v),cross(u,d))/det
            let length = hypot(delta.x,delta.y)
            guard length > 0, length.isFinite else { return }
            let axis = delta/length
            let h = abs(cross(p,axis))
            guard h < 1 else { return }
            let half = sqrt((1-h)*(1+h))
            let mid = -simd_dot(p,axis)
            let lo = max(0,(mid-half)/length), hi = min(1,(mid+half)/length)
            if lo < hi { try emit(a+(b-a)*lo,a+(b-a)*hi) }
        case .polygon(let points):
            // Half-open crossing rule counts a tangential vertex zero or
            // twice. Merge collinear boundary intervals with the interior.
            let length = hypot(d.x,d.y)
            guard length > 0, length.isFinite else { return }
            let axis = d/length
            var cuts = [Double]()
            var spans = [SIMD2<Double>]()
            var p = points[points.count-1]-start
            var y = cross(axis,p)
            for vertex in points {
                let q = vertex-start
                let z = cross(axis,q)
                if (y > 0) != (z > 0) {
                    let hit = p+(q-p)*(y/(y-z))
                    cuts.append(simd_dot(hit,axis)/length)
                } else if y == 0 && z == 0 {
                    let s = simd_dot(p,axis)/length,t = simd_dot(q,axis)/length
                    spans.append(.init(min(s,t),max(s,t)))
                }
                p = q
                y = z
            }
            cuts.sort()
            for i in stride(from:1,to:cuts.count,by:2) {
                spans.append(.init(cuts[i-1],cuts[i]))
            }
            spans.sort { $0.x < $1.x }
            var lo = 0.0, hi = 0.0
            for span in spans where span.y > 0 && span.x < 1 {
                if span.x > hi {
                    if hi > lo { try emit(a+(b-a)*lo,a+(b-a)*hi) }
                    lo = span.x
                }
                hi = min(1,max(hi,span.y))
            }
            if hi > lo { try emit(a+(b-a)*lo,a+(b-a)*hi) }
        }
    }
}
