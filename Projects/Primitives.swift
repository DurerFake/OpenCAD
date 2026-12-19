import Foundation

enum ShapeKind: String, CaseIterable, Codable {
    case line = "LINE", rectangle = "RECTANG", circle = "CIRCLE", arc = "ARC"
    var title: String {
        switch self {
        case .line: return "直线"
        case .rectangle: return "矩形"
        case .circle: return "圆"
        case .arc: return "圆弧"
        }
    }
}

struct Primitive: Codable {
    let kind: ShapeKind
    let first: SIMD2<Double>
    let second: SIMD2<Double>
    let layer: String
    private(set) var arc: CADArc?
    private var inputRadius: Double?
    var radius: Double { inputRadius ?? (second.x - first.x) }

    init(_ text: String, layer: String) throws {
        let args = text.uppercased().split(whereSeparator: { $0.isWhitespace })
        let error = CADFailure(reason:"请输入有效的坐标或半径")
        guard let word = args.first, let shape = ShapeKind(rawValue:String(word)),
              shape == .arc ? (args.count == 4 || args.count == 5) : args.count == 3 else { throw error }
        func point(_ arg: Substring) throws -> SIMD2<Double> {
            let pair = arg.split(separator:",",omittingEmptySubsequences:false)
            guard pair.count == 2, let x = Double(pair[0]), let y = Double(pair[1]),
                  x.isFinite, y.isFinite else { throw error }
            return SIMD2(x,y)
        }
        if shape == .arc {
            let curve: CADArc
            let start = try point(args[1])
            if args.count == 4 {
                curve = try CADArc(start,point(args[2]),point(args[3]))
            } else {
                guard let radius = Double(args[2]), let a = Double(args[3]), let b = Double(args[4]),
                      a.isFinite, b.isFinite else { throw CADArc.invalid }
                func radians(_ value: Double) -> Double {
                    value.truncatingRemainder(dividingBy:360) * .pi / 180
                }
                curve = try CADArc(center:.init(start.x,start.y,0),radius:radius,start:radians(a),end:radians(b))
            }
            self.kind = shape
            self.layer = layer
            self.first = .init(curve.center.x,curve.center.y)
            self.second = .init(curve.point(1).x,curve.point(1).y)
            self.arc = curve
            return
        }
        let a = try point(args[1])
        var b: SIMD2<Double>
        if shape == .circle {
            guard let radius = Double(args[2]), radius > 0 else { throw error }
            inputRadius = radius
            b = a + SIMD2(radius,0)
        } else if args[2].first == "@" {
            b = a + (try point(args[2].dropFirst()))
        } else {
            b = try point(args[2])
        }
        guard a != b, (b.x-a.x).isFinite, (b.y-a.y).isFinite else { throw error }
        if shape == .rectangle && (a.x == b.x || a.y == b.y) { throw error }
        self.kind = shape
        self.first = a
        self.second = b
        self.layer = layer
    }

    func segments(id: UInt64) -> [Segment] {
        let a = first, b = second
        let points: [SIMD2<Double>]
        switch kind {
        case .arc: return arc?.segments(id:id,layer:layer) ?? []
        case .line: points = [a,b]
        case .rectangle: points = [a,.init(b.x,a.y),b,.init(a.x,b.y),a]
        case .circle:
            let r = radius
            points = (0...144).map { i in
                let t = Double(i % 144) * Double.pi / 72
                return a + SIMD2(cos(t),sin(t)) * r
            }
        }
        return zip(points,points.dropFirst()).map { p,q in
            Segment(id:id,layer:layer,kind:kind == .rectangle ? "LWPOLYLINE" : kind.rawValue,
                    a:.init(p.x,p.y,0),b:.init(q.x,q.y,0))
        }
    }
}
