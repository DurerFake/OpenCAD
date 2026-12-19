import Foundation
import simd

/// The two parameter vectors need not be perpendicular after nested INSERTs.
/// Keep the affine basis intact through replay, including reflections.
final class Conic {
    let center, u, v: SIMD3<Double>
    let start, sweep: Double
    let edges: Int
    let major, minor: Double
    let determinant: Double

    init?(center: SIMD3<Double>,u: SIMD3<Double>,v: SIMD3<Double>,start: Double,sweep: Double,edges: Int) {
        let det = u.x*v.y-u.y*v.x
        let plus = hypot(u.x+v.y,u.y-v.x)
        let minus = hypot(u.x-v.y,u.y+v.x)
        let a = (plus+minus)*0.5
        let b = abs(det)/a
        guard edges > 0, det.isFinite, a.isFinite, b.isFinite, b > 0,
              start.isFinite, abs(sweep) > 1e-12, abs(sweep) <= 2 * .pi + 1e-10,
              center.x.isFinite, center.y.isFinite, center.z.isFinite else { return nil }
        self.center = center
        self.u = u
        self.v = v
        self.start = start
        self.sweep = sweep
        self.edges = edges
        self.determinant = det
        self.major = a
        self.minor = b
    }

    var circular: Bool { abs(major-minor) <= major*1e-12 }
    var closed: Bool { abs(abs(sweep)-2 * .pi) < 1e-12 }

    func transformed(_ m: simd_double3x3) throws -> Conic {
        let p = m*SIMD3(center.x,center.y,1)
        guard let result = Conic(center:.init(p.x,p.y,center.z),u:m*u,v:m*v,start:start,sweep:sweep,edges:edges)
            else { throw CADFailure(reason:"无法保留图块曲线参数，已取消修改。") }
        return result
    }

    func point(_ fraction: Double) -> SIMD3<Double> {
        let t = start+sweep*fraction
        return center + u*cos(t) + v*sin(t)
    }

    func feature(_ line: Segment,at index: Int) -> CircularFeature {
        let radial = u*cos(start)+v*sin(start)
        let angle = atan2(radial.y,radial.x)
        return CircularFeature(id:line.id,layer:line.layer,range:index..<(index+edges),
                               center:center,radius:major,start:circular ? angle : start,
                               sweep:circular && determinant < 0 ? -sweep : sweep,
                               closed:closed,block:line.block,ellipse:circular ? nil : self)
    }

    // Integrate speed, independently of the displayed chord count. Split the
    // interval before adaptive Simpson refinement to avoid periodic aliasing.
    func length(to fraction: Double = 1) -> Double {
        func speed(_ t: Double) -> Double {
            let d = v*cos(t)-u*sin(t)
            return hypot(d.x,d.y)
        }
        func integrate(_ l: Double,_ r: Double,_ a: Double,_ m: Double,_ b: Double,
                       _ epsilon: Double,_ depth: Int) -> Double {
            let mid = (l+r)*0.5
            let x = speed((l+mid)*0.5), y = speed((mid+r)*0.5)
            let coarse = (r-l)*(a+4*m+b)/6
            let fine = (r-l)*(a+4*x+2*m+4*y+b)/12
            if depth == 0 || abs(fine-coarse) < 15*epsilon { return fine+(fine-coarse)/15 }
            return integrate(l,mid,a,x,m,epsilon/2,depth-1) + integrate(mid,r,m,y,b,epsilon/2,depth-1)
        }
        var total = 0.0
        let step = sweep*fraction/8
        for i in 0..<8 {
            let l = start+Double(i)*step, r = l+step
            total += integrate(l,r,speed(l),speed((l+r)/2),speed(r),major*1e-11,14)
        }
        return abs(total)
    }

    // A parameter midpoint generally does not divide an elliptic arc in half.
    lazy var midpoint: SIMD3<Double> = {
        let target = length()/2
        var low = 0.0, high = 1.0
        for _ in 0..<36 {
            let t = (low+high)/2
            if length(to:t) < target { low = t } else { high = t }
        }
        return point((low+high)/2)
    }()

    func extrema(_ add: (SIMD3<Double>) -> Void) {
        for t in [atan2(v.x,u.x),atan2(v.y,u.y)] {
            for angle in [t,t + .pi] {
                let span = CADArc.normalized(sweep > 0 ? angle-start : start-angle)
                if closed || span <= abs(sweep)+1e-12 || span > 2 * .pi-1e-12 {
                    add(center+u*cos(angle)+v*sin(angle))
                }
            }
        }
    }
}
