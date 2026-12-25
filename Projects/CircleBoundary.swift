import Foundation
import simd

extension CADCircle {
    // Keep this representation identical to the HATCH reader. These vertices
    // are only used for filling. The model-space entity remains a CIRCLE.
    func boundary(id: UInt64,layer: String) -> Polyline {
        let a = PolyVertex(point:.init(center.x+radius,center.y),bulge:1)
        let b = PolyVertex(point:.init(center.x-radius,center.y),bulge:1)
        return Polyline(id:id,layer:layer,z:center.z,closed:true,vertices:[a,b])
    }
}

extension Drawing {
    func fillPaths(_ keys: Set<UInt64>? = nil) -> [UInt64:Polyline] {
        var result = polylines
        guard !circles.isEmpty else { return result }
        if let keys, !keys.contains(where:{ circles[$0] != nil }) { return result }
        for line in lines where line.block == nil && line.kind == "CIRCLE" {
            let id = line.id
            guard result[id] == nil, keys?.contains(id) != false, let circle = circles[id] else { continue }
            result[id] = circle.boundary(id:id,layer:line.layer)
        }
        return result
    }
}

extension Polyline {
    var circularBoundary: CADCircle? {
        guard closed, vertices.count == 2, vertices[0].bulge == vertices[1].bulge,
              abs(vertices[0].bulge) == 1 else { return nil }
        let a = vertices[0].point, b = vertices[1].point
        let c = a*0.5+b*0.5
        return CADCircle(center:.init(c.x,c.y,z),radius:simd_distance(a,b)/2)
    }

    // A chord preview can miss a grazing contact. Test radial extrema of
    // every straight and circular edge before accepting a circle as a loop.
    func touches(_ circle: CADCircle) -> Bool {
        let center = SIMD2(circle.center.x,circle.center.y)
        let r = circle.radius
        if let other = circularBoundary {
            let d = simd_distance(other.center,circle.center)
            let tolerance = 1e-10*max(r,other.radius)
            return d <= r+other.radius+tolerance && d+tolerance >= abs(r-other.radius)
        }
        for i in 0..<edgeCount {
            let a = vertices[i].point-center
            let b = vertices[(i+1)%vertices.count].point-center
            let delta = b-a
            let bulge = vertices[i].bulge
            var low = min(simd_length(a),simd_length(b))
            var high = max(simd_length(a),simd_length(b))
            if abs(bulge)<1e-12 {
                let t = max(0,min(1,-simd_dot(a,delta)/simd_dot(delta,delta)))
                low = min(low,simd_length(a+delta*t))
            } else {
                let normal = SIMD2(-delta.y,delta.x)
                let h = (1/bulge-bulge)/4
                let c = a + delta*0.5 + normal*h
                let distance = simd_length(c)
                let radius = simd_distance(a,c)
                let start = atan2(a.y-c.y,a.x-c.x)
                let axis = atan2(c.y,c.x)
                func onArc(_ angle: Double) -> Bool {
                    let t = CADArc.normalized(bulge>0 ? angle-start : start-angle)
                    return t <= abs(4*atan(bulge))+1e-12
                }
                if onArc(axis) { high = max(high,distance+radius) }
                if onArc(axis + .pi) { low = min(low,abs(distance-radius)) }
            }
            if low <= r*(1+1e-10) && high >= r*(1-1e-10) { return true }
        }
        return false
    }
}
