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

enum DraftSegment: String, CaseIterable {
    case straight = "直线", arc = "三点弧", tangent = "相切弧"
}

struct DraftBend {
    let bulge: Double
    let through: SIMD2<Double>?
}

struct TouchDraft {
    var tool = DraftTool.line
    var mode = PolygonMode.vertex
    var sides = 6
    var closed = false
    var points = [SIMD2<Double>]()
    var segment = DraftSegment.straight
    var through: SIMD2<Double>?
    var bends = [Int:DraftBend]()
    var full: Bool { tool == .path ? closed || points.count >= 100000 : points.count >= (tool == .arc ? 3 : 2) }
    var reference: SIMD2<Double>? { through ?? points.last }

    mutating func undoPoint() {
        if through != nil { through = nil; return }
        guard !points.isEmpty else { return }
        if closed { closed = false } else { points.removeLast() }
        let bend = bends.removeValue(forKey:points.count-1)
        through = bend?.through
        segment = bend == nil ? .straight : through == nil ? .tangent : .arc
    }

    private func bend(to end: SIMD2<Double>) throws -> DraftBend {
        guard let start = points.last, start != end else { throw CADArc.invalid }
        let chord = end-start
        let bulge: Double
        if let through {
            let arc = try CADArc(start,through,end)
            let u = through-start
            let sign = u.x*chord.y-u.y*chord.x > 0 ? 1.0 : -1.0
            bulge = sign*tan(arc.sweep/4)
        } else {
            guard segment == .tangent, points.count >= 2 else {
                throw CADFailure(reason:"相切弧需要前一段，三点弧需要先选经过点。")
            }
            let i = points.count-2
            let previous = start-points[i]
            // The terminal tangent turns by half the signed sweep from the chord.
            let direction = atan2(previous.y,previous.x) + 2*atan(bends[i]?.bulge ?? 0)
            let delta = atan2(chord.y,chord.x)-direction
            let half = atan2(sin(delta),cos(delta))
            guard abs(sin(half)) > 1e-10 else { throw CADFailure(reason:"终点位于切线上，无法确定相切弧。") }
            bulge = tan(half/2)
        }
        guard bulge.isFinite, abs(bulge) >= 1e-12 else { throw CADArc.invalid }
        return DraftBend(bulge:bulge,through:through)
    }

    mutating func closePath() throws {
        guard tool == .path, !closed, points.count >= 2, let first = points.first,
              points.last != first else { throw Polyline.invalid }
        if segment != .straight {
            let closing = try bend(to:first)
            bends[points.count-1] = closing
        } else if points.count == 2 && bends.isEmpty { throw Polyline.invalid }
        through = nil
        closed = true
    }

    private var pathVertices: [PolyVertex] {
        points.indices.map { PolyVertex(point:points[$0],bulge:bends[$0]?.bulge ?? 0) }
    }

    func pendingEdges(layer: String) -> [Segment] {
        guard through != nil else { return [] }
        let path = Polyline(id:1,layer:layer,vertices:pathVertices)
        return (try? path.geometry().edges) ?? []
    }

    func polyline(layer: String) throws -> Polyline {
        guard through == nil, points.count >= 2 else { throw Polyline.invalid }
        return Polyline(id:Polyline.newID,layer:layer,closed:closed,vertices:pathVertices)
    }

    static func mixedPath(_ args: [Substring],layer: String) throws -> Polyline {
        var draft = TouchDraft(tool:.path)
        var waiting = false
        for arg in args {
            guard !draft.closed else { throw Polyline.invalid }
            if arg == "A" || arg == "T" {
                guard !waiting, !draft.points.isEmpty else { throw Polyline.invalid }
                draft.segment = arg == "A" ? .arc : .tangent
                waiting = true
            } else if arg == "C" {
                try draft.closePath()
                waiting = false
            } else {
                let point = try coordinate(String(arg),from:draft.reference)
                try draft.add(point)
                if draft.through == nil {
                    waiting = false
                    draft.segment = .straight
                }
            }
        }
        guard !waiting else { throw Polyline.invalid }
        let poly = try draft.polyline(layer:layer)
        _ = try poly.geometry()
        return poly
    }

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
        if ortho, let last = points.last, tool == .line || (tool == .path && segment == .straight) {
            if abs(p.x-last.x) >= abs(p.y-last.y) { p.y = last.y } else { p.x = last.x }
        }
        guard !full, p != points.last, p.x.isFinite, p.y.isFinite else { throw Polyline.invalid }
        if tool == .path && !points.isEmpty && segment != .straight {
            if segment == .arc && through == nil {
                through = p
                return
            }
            let next = try bend(to:p)
            bends[points.count-1] = next
            through = nil
        }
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
                poly = try polyline(layer:layer)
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
