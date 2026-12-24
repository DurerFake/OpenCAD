import Foundation
import simd

private extension SIMD3 where Scalar == Double {
    var nativePoint: OCPoint { OCPoint(x:x,y:y,z:z) }
}

private extension CircularFeature {
    var nativeEllipse: OCEllipse {
        let u = ellipse?.u ?? SIMD3(radius,0,0)
        let v = ellipse?.v ?? SIMD3(0,radius,0)
        return OCEllipse(center:center.nativePoint,u:u.nativePoint,v:v.nativePoint)
    }
}

/// Model-space intersections, finite by default. A projected crossing of objects at
/// different elevations cannot serve as a measured point.
enum SnapGeometry {
    case segment(SIMD3<Double>,SIMD3<Double>)
    case curve(CircularFeature)

    private static func planar(_ p: SIMD3<Double>) -> SIMD2<Double> { .init(p.x,p.y) }

    func intersections(with other: SnapGeometry, unboundedLine: Bool = false, emit: (SIMD3<Double>) -> Void) {
        switch (self,other) {
        case let (.segment(a,b),.segment(c,d)):
            func point(_ p: SIMD3<Double>) -> OCPoint { .init(x:p.x,y:p.y,z:p.z) }
            var t = 0.0, u = 0.0, hit = OCPoint()
            if oc_intersection(point(a),point(b),point(c),point(d),&hit,&t,&u) == 1,
               (0...1).contains(t), (0...1).contains(u) { emit(.init(hit.x,hit.y,hit.z)) }
        case let (.curve(c),.segment(a,b)), let (.segment(a,b),.curve(c)):
            guard a.z == b.z, a.z == c.center.z else { return }
            if c.ellipse != nil {
                var hits = [OCPoint](repeating:OCPoint(),count:2)
                let count = oc_segment_ellipse(a.nativePoint,b.nativePoint,c.nativeEllipse,&hits)
                for hit in hits.prefix(Int(count)) {
                    let p = SIMD3(hit.x,hit.y,hit.z)
                    if c.includes(p) { emit(p) }
                }
                return
            }
            let edge = Self.planar(b-a)
            let length = hypot(edge.x,edge.y)
            guard length.isFinite, length > 0 else { return }
            let direction = edge/length
            let offset = Self.planar(c.center-a)
            let along = simd_dot(offset,direction)
            let distance = abs(offset.x*direction.y-offset.y*direction.x)
            guard distance <= c.radius else { return }
            let gap = sqrt(c.radius-distance)*sqrt(c.radius+distance)
            for step in [along-gap,along+gap] where unboundedLine || (step >= 0 && step <= length) {
                let p = a+(b-a)*(step/length)
                if c.includes(p) { emit(p) }
                if gap == 0 { break }
            }
        case let (.curve(a),.curve(b)):
            guard a.center.z == b.center.z else { return }
            if a.ellipse != nil || b.ellipse != nil {
                var hits = [OCPoint](repeating:OCPoint(),count:4)
                let count = oc_ellipse_intersections(a.nativeEllipse,b.nativeEllipse,&hits)
                for hit in hits.prefix(Int(count)) {
                    let p = SIMD3(hit.x,hit.y,hit.z)
                    if a.includes(p) && b.includes(p) { emit(p) }
                }
                return
            }
            let delta = Self.planar(b.center-a.center)
            let distance = hypot(delta.x,delta.y)
            guard distance > 0, distance.isFinite, distance <= a.radius+b.radius,
                  distance >= abs(a.radius-b.radius) else { return }
            let along = (distance+(a.radius-b.radius)*(a.radius+b.radius)/distance)/2
            let height = sqrt(max(0,(a.radius-along)*(a.radius+along)))
            let unit = delta/distance
            let normal = SIMD2(-unit.y,unit.x)
            for h in [height,-height] {
                let v = unit*along+normal*h
                let p = a.center+SIMD3(v.x,v.y,0)
                if a.includes(p) && b.includes(p) { emit(p) }
                if height == 0 { break }
            }
        }
    }
}
