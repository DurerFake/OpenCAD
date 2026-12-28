import Foundation

enum PolygonMode: String, CaseIterable {
    case vertex = "内接", midpoint = "外切", edge = "指定边"

    func polygon(_ n: Int,_ a: SIMD2<Double>,_ b: SIMD2<Double>,layer: String) throws -> Polyline {
        guard (3...1024).contains(n), a != b else { throw Polyline.invalid }
        let half = Double.pi/Double(n)
        let d = b-a
        let normal = SIMD2(-d.y,d.x)
        let center = self == .edge ? a + d*0.5 + normal*(0.5/tan(half)) : a
        let radius: SIMD2<Double>
        switch self {
        case .vertex: radius = d
        case .midpoint: radius = d-normal*tan(half)
        case .edge: radius = a-center
        }
        var vertices = [PolyVertex]()
        for i in 0..<n {
            let angle = Double(2*i)*half
            var p = center + radius*cos(angle) + SIMD2(-radius.y,radius.x)*sin(angle)
            if self == .edge && i < 2 { p = i == 0 ? a : b }
            if self == .vertex && i == 0 { p = b }
            vertices.append(PolyVertex(point:p))
        }
        let result = Polyline(id:Polyline.newID,layer:layer,closed:true,vertices:vertices)
        _ = try result.geometry()
        return result
    }

    static func parse(_ args: [Substring],layer: String) throws -> Polyline {
        guard (5...6).contains(args.count), let n = Int(args[1]) else { throw Polyline.invalid }
        if args[2] == "E", args.count == 5 {
            let a = try TouchDraft.coordinate(String(args[3]))
            return try edge.polygon(n,a,TouchDraft.coordinate(String(args[4]),from:a),layer:layer)
        }
        guard ["C","I"].contains(String(args[3])), let r = Double(args[4]), r > 0 else { throw Polyline.invalid }
        let a = try TouchDraft.coordinate(String(args[2]))
        let angle = args.count == 6 ? String(args[5]) : "0"
        let b = try TouchDraft.coordinate("@\(r)<\(angle)",from:a)
        return try (args[3] == "C" ? midpoint : vertex).polygon(n,a,b,layer:layer)
    }
}

enum DraftTool: String, CaseIterable {
    case line = "直线", rectangle = "矩形", circle = "圆", arc = "三点弧", path = "多段线", polygon = "正多边形"
}

struct TouchDraft {
    var tool = DraftTool.line
    var mode = PolygonMode.vertex
    var sides = 6
    var closed = false
    var points = [SIMD2<Double>]()
    var full: Bool { points.count >= (tool == .path ? 100000 : tool == .arc ? 3 : 2) }

    static func coordinate(_ input: String,from last: SIMD2<Double>? = nil) throws -> SIMD2<Double> {
        let value = input.trimmingCharacters(in:.whitespacesAndNewlines)
        let relative = value.hasPrefix("@")
        let polar = value.contains("<")
        let parts = value.dropFirst(relative ? 1 : 0).split(separator:polar ? "<" : ",",omittingEmptySubsequences:false)
        let error = CADFailure(reason:"请用 x,y 或从上一点输入 @dx,dy 或 @距离<角度。")
        guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]),
              !relative || last != nil, !polar || (relative && x > 0) else { throw error }
        let angle = y.truncatingRemainder(dividingBy:360)*Double.pi/180
        let base = relative ? (last ?? .zero) : .zero
        let point = base + (polar ? SIMD2(cos(angle),sin(angle))*x : SIMD2(x,y))
        guard point.x.isFinite, point.y.isFinite else { throw error }
        return point
    }

    mutating func add(_ input: SIMD2<Double>,ortho: Bool = false) throws {
        var p = input
        if ortho, let last = points.last, tool == .line || tool == .path {
            if abs(p.x-last.x) >= abs(p.y-last.y) { p.y = last.y } else { p.x = last.x }
        }
        guard !full, p != points.last, p.x.isFinite, p.y.isFinite else { throw Polyline.invalid }
        points.append(p)
    }

    func result(layer: String) throws -> (edit:Edit,edges:[Segment]) {
        guard points.count >= 2 else { throw Polyline.invalid }
        let a = points[0], b = points[1]
        func pair(_ p: SIMD2<Double>) -> String { "\(p.x),\(p.y)" }
        let command: String
        switch tool {
        case .path, .polygon:
            let poly: Polyline
            if tool == .polygon {
                poly = try mode.polygon(sides,a,b,layer:layer)
            } else {
                guard !closed || points.count >= 3 else { throw Polyline.invalid }
                poly = Polyline(id:Polyline.newID,layer:layer,closed:closed,vertices:points.map { PolyVertex(point:$0) })
            }
            return (Edit(poly:.init(remove:[],add:[poly])),try poly.geometry().edges)
        case .line: command = "LINE \(pair(a)) \(pair(b))"
        case .rectangle: command = "RECTANG \(pair(a)) \(pair(b))"
        case .circle: command = "CIRCLE \(pair(a)) \(hypot(b.x-a.x,b.y-a.y))"
        case .arc:
            guard points.count == 3 else { throw CADArc.invalid }
            command = "ARC \(pair(a)) \(pair(b)) \(pair(points[2]))"
        }
        let primitive = try Primitive(command,layer:layer)
        return (Edit(create:primitive),primitive.segments(id:1))
    }
}
