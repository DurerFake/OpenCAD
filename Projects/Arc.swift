import Foundation
import simd

/// Model-space XY arc in counterclockwise order, with angles in radians.
struct CADArc: Codable, Equatable {
    let center: SIMD3<Double>
    let radius: Double
    let start: Double
    let end: Double
    static let invalid = CADFailure(reason:"请检查圆弧半径和角度，或输入三个不同且不共线的点。")

    static func normalized(_ angle: Double) -> Double {
        let t = angle.truncatingRemainder(dividingBy:2 * .pi)
        if t == 0 { return 0 }
        return t < 0 ? t + 2 * .pi : t
    }

    var sweep: Double { Self.normalized(end-start) }

    init(center: SIMD3<Double>, radius: Double, start: Double, end: Double) throws {
        self.center = center
        self.radius = radius
        self.start = Self.normalized(start)
        self.end = Self.normalized(end)
        guard center.z.isFinite, radius > 0, radius.isFinite,
              (abs(center.x)+radius).isFinite, (abs(center.y)+radius).isFinite,
              sweep > 1e-12, 2 * Double.pi - sweep > 1e-12,
              point(0) != point(1) else { throw Self.invalid }
    }

    init(_ a: SIMD2<Double>, _ through: SIMD2<Double>, _ b: SIMD2<Double>) throws {
        // Translate to the first point before computing the circumcenter.
        let u = through-a, v = b-a
        let cross = u.x*v.y-u.y*v.x
        let squareU = simd_dot(u,u), squareV = simd_dot(v,v)
        guard abs(cross) > 1e-12 * sqrt(squareU) * sqrt(squareV) else { throw Self.invalid }
        let shift = SIMD2(squareU*v.y-squareV*u.y,squareV*u.x-squareU*v.x)/(2*cross)
        let c = a+shift
        let first = atan2(-shift.y,-shift.x)
        let last = atan2(v.y-shift.y,v.x-shift.x)
        try self.init(center:.init(c.x,c.y,0),radius:hypot(shift.x,shift.y),
                      start:cross > 0 ? first : last,end:cross > 0 ? last : first)
    }

    func point(_ fraction: Double) -> SIMD3<Double> {
        let angle = fraction == 1 ? end : start+sweep*fraction
        return center + SIMD3(cos(angle),sin(angle),0)*radius
    }

    func segments(id: UInt64,layer: String) -> [Segment] {
        let count = 1 + Int(sweep*24)
        return (0..<count).map { i in
            Segment(id:id,layer:layer,kind:"ARC",a:point(Double(i)/Double(count)),
                    b:point(Double(i+1)/Double(count)))
        }
    }

    func matches(_ other: CADArc) -> Bool {
        // DXF degrees pass through a radians conversion on import.
        func near(_ a: Double,_ b: Double) -> Bool {
            let distance = abs(a-b)
            return min(distance,abs(2 * Double.pi-distance)) < 1e-13
        }
        return center == other.center && radius == other.radius && near(start,other.start)
            && near(end,other.end) && abs(sweep-other.sweep) < 1e-13
    }
}
