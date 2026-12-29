import Foundation

struct PatternRoute {
    typealias XY = SIMD2<Double>
    enum Shape {
        case path(PolylineBreak)
        case round(XY,Double,Double,Double)
    }
    let shape: Shape
    let length: Double
    let closed: Bool
    let reverse: Bool

    static let invalid = CADFailure(reason:"路径须为同高的独立直线、圆、圆弧或轻量多段线，不能使用源组自身或关联副本。")

    init(_ spec: LinePattern,drawing d: Drawing?,source: Segment) throws {
        reverse = spec.reversePath == true
        var path: Polyline
        if let id = spec.guideID {
            guard let d, id != 0, d.owners[id] == nil, !spec.sources(source.id).contains(id),
                  !spec.ids.contains(id) else { throw Self.invalid }
            if let arc = d.arcs[id] {
                guard arc.center.z == source.a.z else { throw Self.invalid }
                shape = .round(XY(arc.center.x,arc.center.y),arc.radius,arc.start,arc.sweep)
                length = arc.radius*arc.sweep
                closed = false
                return
            }
            if let circle = d.circles[id] {
                guard circle.center.z == source.a.z else { throw Self.invalid }
                shape = .round(XY(circle.center.x,circle.center.y),circle.radius,0,2 * .pi)
                length = circle.radius*2 * .pi
                closed = true
                return
            }
            if let poly = d.polylines[id] {
                guard poly.z == source.a.z else { throw Self.invalid }
                path = poly
            } else {
                var found: Segment?
                for line in d.lines where line.id == id && line.kind == "LINE" && line.block == nil {
                    guard found == nil, line.a.z == source.a.z, line.b.z == source.a.z else { throw Self.invalid }
                    found = line
                }
                guard let line = found else { throw Self.invalid }
                path = Polyline(id:id,layer:line.layer,vertices:[
                    PolyVertex(point:XY(line.a.x,line.a.y)),PolyVertex(point:XY(line.b.x,line.b.y))])
            }
        } else {
            guard !spec.vertices.isEmpty, spec.vertices.count <= 1024 else { throw Self.invalid }
            path = Polyline(id:1,layer:"0",vertices:([XY.zero]+spec.vertices).map { PolyVertex(point:$0) })
        }
        if reverse {
            path.reverse()
            if path.closed, let last = path.vertices.last {
                path.vertices = [last] + path.vertices.dropLast()
            }
        }
        let chain = try PolylineBreak(path)
        shape = .path(chain)
        length = chain.length
        closed = path.closed
    }

    // Moving to the guide start is explicit and happens only on commit.
    // A later source move or a translated guide preserves the relative route.
    func placementEdit(_ spec: LinePattern,group: [Segment],drawing: Drawing,moveSource: Bool) throws -> Edit {
        guard let first = group.first else { throw Self.invalid }
        var edit = Edit(source:first.id,pattern:spec)
        if moveSource, spec.guideID != nil {
            let anchor = drawing.arrayAnchor(first)
            let delta = sample(0).point-XY(anchor.x,anchor.y)
            if delta != .zero {
                let command = "MOVE @\(delta.x),\(delta.y)"
                let move = try GroupTransform.edit(command,group:group,drawing:drawing)
                guard let transform = move.group else { throw Self.invalid }
                edit.patternMove = transform
            }
        }
        return edit
    }

    // Tangents are directed. At an interior vertex use the outgoing edge.
    func sample(_ distance: Double) -> (point:XY,heading:Double) {
        switch shape {
        case let .round(center,r,start,sweep):
            let t = distance/length
            let a = start + sweep*(reverse ? (closed ? -t : 1-t) : t)
            return (center+XY(cos(a),sin(a))*r,a+(reverse ? -Double.pi/2 : Double.pi/2))
        case .path(let chain):
            var low = 0, high = chain.source.edgeCount
            while low+1 < high {
                let middle = (low+high)/2
                if chain.stations[middle] <= distance { low = middle }
                else { high = middle }
            }
            let vertices = chain.source.vertices
            let a = vertices[low], b = vertices[(low+1)%vertices.count]
            let t = (distance-chain.stations[low])/(chain.stations[low+1]-chain.stations[low])
            let d = b.point-a.point
            let sweep = abs(a.bulge) < 1e-12 ? 0 : 4*atan(a.bulge)
            return (a.position(to:b,fraction:t),atan2(d.y,d.x)+sweep*(t-0.5))
        }
    }

    func placements(count: Int,pitch: Double?) throws -> [(offset:XY,angle:Double)] {
        guard (2...4096).contains(count), length.isFinite, length > 0 else { throw Self.invalid }
        if let pitch {
            let last = pitch*Double(count-1)
            guard pitch > 0, last.isFinite,
                  closed ? last < length-4*length.ulp : last <= length+4*length.ulp else {
                throw CADFailure(reason:"固定间距须为正数，末项不能超出路径或与闭合路径起点重合。")
            }
        }
        let start = sample(0)
        let intervals = Double(closed ? count : count-1)
        return (0..<count).map { i in
            let distance = pitch.map { min(length,Double(i)*$0) } ?? length*(Double(i)/intervals)
            let value = sample(distance)
            return (value.point-start.point,value.heading-start.heading)
        }
    }
}
