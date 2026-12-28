import Foundation

struct PolyVertex: Codable, Equatable {
    var point: SIMD2<Double>
    var bulge = 0.0
    var start = 0.0
    var end = 0.0

    func position(to next: PolyVertex, fraction t: Double) -> SIMD2<Double> {
        if t == 0 { return point }
        if t == 1 { return next.point }
        let d = next.point-point
        if abs(bulge) < 1e-12 { return point+d*t }
        let h = (1/bulge-bulge)/4
        let center = d*0.5 + SIMD2(-d.y,d.x)*h
        let a = 4*atan(bulge)*t
        let factor = 2*sin(a/2)*sin(a/2)
        return point + center*factor + SIMD2(center.y,-center.x)*sin(a)
    }
}

struct Polyline: Identifiable, Codable, Equatable {
    var id: UInt64
    var layer: String
    var z = 0.0
    var closed = false { didSet { if closed != oldValue { fitNodes = nil } } }
    var vertices = [PolyVertex]() { didSet { fitNodes = nil } }
    var rgb: UInt32?
    // Local construction geometry only. Direct topology changes invalidate
    // it so DECURVE cannot silently discard a later vertex edit.
    var fitNodes: [PolyVertex]?
    var edgeCount: Int { vertices.count - (closed ? 0 : 1) }
    static var newID: UInt64 { UInt64.random(in:(1 << 63)...UInt64.max) }
    static var invalid: CADFailure { CADFailure(reason:"请检查顶点、重复坐标、凸度和非负线宽。") }

    static func parse(_ text: String,layer: String) throws -> Polyline {
        var args = text.uppercased().split(whereSeparator:{ $0.isWhitespace })
        if args.first == "POLYGON" { return try PolygonMode.parse(args,layer:layer) }
        guard args.first == "PLINE" else { throw invalid }
        args.removeFirst()
        if args.contains("A") || args.contains("T") { return try TouchDraft.mixedPath(args,layer:layer) }
        var result = Polyline(id:newID,layer:layer)
        var fitting: String?
        if args.last == "FIT" {
            fitting = "FIT"
            args.removeLast()
        } else if args.count >= 2, args.dropLast().last == "SPLINE" {
            fitting = args.suffix(2).joined(separator:" ")
            args.removeLast(2)
        }
        if args.last == "C" { result.closed = true; args.removeLast() }
        for arg in args {
            let relative = arg.first == "@"
            let values = arg.dropFirst(relative ? 1 : 0).split(separator:",",omittingEmptySubsequences:false)
            guard (2...3).contains(values.count), let x = Double(values[0]), let y = Double(values[1]),
                  !relative || !result.vertices.isEmpty else { throw invalid }
            let base = relative ? (result.vertices.last?.point ?? .zero) : .zero
            result.vertices.append(PolyVertex(point:base + SIMD2(x,y),bulge:values.count == 3 ? Double(values[2]) ?? .nan : 0))
        }
        _ = try result.geometry()
        if let fitting { return try result.fitting(command:fitting) }
        return result
    }

    func geometry() throws -> (edges:[Segment],ribbon:[Face]) {
        guard id != 0, z.isFinite, (2...100000).contains(vertices.count) else { throw Self.invalid }
        var edges = [Segment](), ribbon = [Face]()
        for i in vertices.indices {
            let v = vertices[i]
            guard v.point.x.isFinite, v.point.y.isFinite, v.bulge.isFinite,
                  v.start.isFinite, v.end.isFinite, v.start >= 0, v.end >= 0 else { throw Self.invalid }
            if i >= edgeCount { break }
            let next = vertices[(i+1)%vertices.count]
            guard next.point != v.point else { throw Self.invalid }
            let count = 1+Int(abs(4*atan(v.bulge))*24)
            guard edges.count+count <= 250000 else { throw CADFailure(reason:"多段线预览超出容量。") }
            var a = SIMD3(v.point.x,v.point.y,z)
            for j in 1...count {
                let t = Double(j)/Double(count)
                let p = v.position(to:next,fraction:t)
                let b = SIMD3(p.x,p.y,z)
                let d = b-a
                let length = hypot(d.x,d.y)
                guard length > 0, length.isFinite else { throw Self.invalid }
                edges.append(Segment(id:id,layer:layer,kind:count == 1 ? "LWPOLYLINE" : "LWPOLYLINE_ARC",a:a,b:b,rgb:rgb))
                if v.start > 0 || v.end > 0 {
                    let normal = SIMD3(-d.y,d.x,0)/(2*length)
                    let left = normal*(v.start+(v.end-v.start)*Double(j-1)/Double(count))
                    let right = normal*(v.start+(v.end-v.start)*t)
                    guard (left.x+left.y+right.x+right.y).isFinite else { throw Self.invalid }
                    ribbon.append(Face(layer:layer,a:a-left,b:a+left,c:b-right,rgb:rgb))
                    ribbon.append(Face(layer:layer,a:b-right,b:a+left,c:b+right,rgb:rgb))
                }
                a = b
            }
        }
        return (edges,ribbon)
    }

    mutating func bisect(_ i: Int) throws {
        guard i >= 0, i < edgeCount else { throw Self.invalid }
        var first = vertices[i]
        let next = vertices[(i+1)%vertices.count]
        var second = first
        second.point = first.position(to:next,fraction:0.5)
        first.bulge = tan(atan(first.bulge)*0.5)
        second.bulge = first.bulge
        second.start = first.start*0.5+first.end*0.5
        first.end = second.start
        vertices[i] = first
        vertices.insert(second,at:i+1)
    }

    mutating func reverse() {
        func reversed(_ old: [PolyVertex]) -> [PolyVertex] {
            old.indices.reversed().map { i in
                let prev = old[(i+old.count-1)%old.count]
                return PolyVertex(point:old[i].point,bulge:-prev.bulge,start:prev.end,end:prev.start)
            }
        }
        let saved = fitNodes.map(reversed)
        vertices = reversed(vertices)
        fitNodes = saved
    }

    func broken(at i: Int) throws -> [Polyline] {
        guard vertices.indices.contains(i) else { throw Self.invalid }
        var a = self, b = self
        if closed {
            a.vertices = Array(vertices[i...]) + Array(vertices[...i])
            a.closed = false
            return [a]
        }
        guard i > 0, i < vertices.count-1 else { throw Self.invalid }
        a.vertices = Array(vertices[...i])
        b.vertices = Array(vertices[i...])
        b.id = Self.newID
        return [a,b]
    }

    func joined(with other: Polyline) throws -> Polyline {
        guard !closed, !other.closed, layer == other.layer, z == other.z,
              id != other.id, vertices.count > 1, other.vertices.count > 1 else { throw Self.invalid }
        var a = self, b = other
        if a.vertices.first?.point == b.vertices.first?.point || a.vertices.first?.point == b.vertices.last?.point { a.reverse() }
        if a.vertices.last?.point == b.vertices.last?.point { b.reverse() }
        guard a.vertices.last?.point == b.vertices.first?.point else {
            throw CADFailure(reason:"连接需要同层、同高且端点重合的开放多段线。")
        }
        a.vertices.removeLast()
        a.vertices += b.vertices
        if a.vertices.first?.point == a.vertices.last?.point {
            a.vertices.removeLast()
            a.closed = true
        }
        return a
    }
}

struct PolyChange: Codable {
    let remove: [UInt64]
    let add: [Polyline]
}

extension Drawing {
    func replacePolylines(_ change: PolyChange) throws {
        let removed = Set(change.remove)
        guard removed.count == change.remove.count, removed.allSatisfy({ polylines[$0] != nil }) else { throw Polyline.invalid }
        for id in removed { polylines.removeValue(forKey:id) }
        lines.removeAll { removed.contains($0.id) && $0.block == nil }
        for shape in change.add {
            guard polylines[shape.id] == nil, !lines.contains(where:{ $0.id == shape.id }) else { throw Polyline.invalid }
            let geo = try shape.geometry()
            guard lines.count + geo.edges.count <= 1000000 else { throw CADFailure(reason:"图纸超过预览容量。") }
            lines.append(contentsOf:geo.edges)
            polylines[shape.id] = shape
        }
    }

    func refreshWidths() {
        ribbons.removeAll()
        for shape in polylines.values where shape.vertices.contains(where:{ $0.start != 0 || $0.end != 0 }) {
            if let result = try? shape.geometry() { ribbons += result.ribbon }
        }
    }
}
