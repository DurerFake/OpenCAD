import Foundation

struct CurveEdit: Codable, Equatable, Identifiable {
    let id: UInt64
    var center: SIMD3<Double>
    var radius: Double
    var angles: SIMD2<Double>?

    init?(in d: Drawing,id: UInt64) {
        self.id = id
        if let c = d.circles[id] {
            center = c.center
            radius = c.radius
        } else if let arc = d.arcs[id] {
            center = arc.center
            radius = arc.radius
            angles = .init(arc.start,arc.end)
        } else { return nil }
    }

    var native: OCCurveUpdate {
        OCCurveUpdate(handle:id,center:.init(x:center.x,y:center.y,z:center.z),radius:radius,
                      start:angles?.x ?? 0,end:angles?.y ?? 0,arc:angles == nil ? 0 : 1)
    }

    func geometry() throws -> (arc:CADArc?,points:[SIMD3<Double>]) {
        guard radius > 0, (abs(center.x)+radius).isFinite, (abs(center.y)+radius).isFinite,
              center.z.isFinite, center.x+radius != center.x, center.y+radius != center.y else { throw CADArc.invalid }
        if let angles {
            let arc = try CADArc(center:center,radius:radius,start:angles.x,end:angles.y)
            let n = 1+Int(arc.sweep*24)
            return (arc,(0...n).map { arc.point(Double($0)/Double(n)) })
        }
        let points = (0...144).map { i -> SIMD3<Double> in
            let t = Double(i%144) * .pi/72
            return center + SIMD3(cos(t),sin(t),0)*radius
        }
        return (nil,points)
    }

    func apply(to d: Drawing) throws {
        let error = CADFailure(reason:"无法唯一确定可编辑的圆或圆弧。")
        guard id != 0, let old = CurveEdit(in:d,id:id), (old.angles == nil) == (angles == nil),
              center.z == old.center.z, let first = d.lines.firstIndex(where:{ $0.id == id }),
              let last = d.lines.lastIndex(where:{ $0.id == id }) else { throw error }
        let source = d.lines[first]
        let kind = angles == nil ? "CIRCLE" : "ARC"
        guard d.lines[first...last].allSatisfy({ $0.id == id && $0.block == nil && $0.kind == kind &&
              $0.layer == source.layer && $0.rgb == source.rgb }) else { throw error }
        let (arc,points) = try geometry()
        guard d.lines.count-(last-first+1)+points.count-1 <= 1000000 else { throw error }
        let segments = zip(points,points.dropFirst()).map { a,b in
            Segment(id:id,layer:source.layer,kind:kind,a:a,b:b,rgb:source.rgb)
        }
        d.lines.replaceSubrange(first...last,with:segments)
        if let arc { d.arcs[id] = arc }
        else { d.circles[id] = CADCircle(center:center,radius:radius) }
    }
}
