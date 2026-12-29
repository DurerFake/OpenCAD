import Foundation
import simd

enum PatternMode: String, Codable, CaseIterable {
    case grid = "矩形", polar = "环形", path = "路径"
}

struct PatternGeometry {
    var hatches = [Hatch]()
    var hatchVertices = 0
    var blocks = [BlockInstance]()
    var faces = [Face]()
    var labels = [CADLabel]()
    var lines = [Segment]()
    var memberRanges = [Range<Int>]()
    var splines = [UInt64:CADSpline]()
    var paths = [UInt64:Polyline]()
    var arcs = [UInt64:CADArc]()
    var circles = [UInt64:CADCircle]()
}

struct LinePattern: Codable, Equatable {
    var mode = PatternMode.grid
    var linked = true
    var count = 4
    var rows = 2
    var dx = 10.0
    var dy = 10.0
    var centerX = 0.0
    var centerY = 0.0
    var sweep = 360.0
    var rotate = true
    // Vertices relative to the source start. The first vertex is implicit.
    var vertices = [SIMD2<Double>(100,0), SIMD2<Double>(100,50)]
    var ids: [UInt64] = []
    // Optional so histories saved before grouped arrays still decode.
    var additional: [UInt64]?
    var omitted: Set<PatternCell>?
    var members: [UInt64] { additional ?? [] }
    func sources(_ primary: UInt64) -> [UInt64] { [primary] + members }

    func total() throws -> Int {
        let height = mode == .grid ? rows : 1
        guard (1...4096).contains(count), (1...4096).contains(height),
              (2...4096).contains(count * height) else {
            throw CADFailure(reason:"阵列总数需为 2 至 4096，含源对象。")
        }
        return count * height
    }

    func prepared(previous: LinePattern?) throws -> LinePattern {
        let n = try total()
        guard members.count < 10000, (members.count+1)*(n-1) <= 10000,
              Set(members).count == members.count, !members.contains(0) else {
            throw CADFailure(reason:"请检查重复源对象，阵列副本总数不能超过 10,000 个。")
        }
        var next = self
        next.ids = []
        // Preserve identity by position and source even after reordering.
        var oldColumns: [UInt64:Int] = [0:0]
        for (i,id) in (previous?.members ?? []).enumerated() { oldColumns[id] = i+1 }
        let oldWidth = (previous?.members.count ?? 0)+1
        let columns = ([UInt64(0)]+members).map { oldColumns[$0] }
        for slot in 1..<n {
            let prior = previous.flatMap { previousSlot(slot,in:$0) }
            for column in columns {
                if let previous, let column, let prior, previous.ids.indices.contains((prior-1)*oldWidth+column) {
                    next.ids.append(previous.ids[(prior-1)*oldWidth+column])
                } else {
                    next.ids.append(UInt64.random(in:(1 << 63)...UInt64.max))
                }
            }
        }
        if let omitted {
            let kept = omitted.intersection(next.ids.indices.map { next.cell(at:$0) })
            next.omitted = kept.isEmpty ? nil : kept
        }
        return next
    }

    func copies(of line: Segment) throws -> [Segment] { try copies(of:[line]) }

    func copies(of lines: [Segment]) throws -> [Segment] {
        try geometry(of:lines,in:nil).lines
    }

    func geometry(of lines: [Segment],in drawing: Drawing?,limit: Int = 1000000) throws -> PatternGeometry {
        let n = try total()
        let invalid = CADFailure(reason:"请检查阵列间距、中心、角度或路径坐标。")
        let sourceIDs = Set(lines.map { $0.id })
        guard let line = lines.first, lines.count <= 10000,
              lines.map({ $0.id }) == sources(line.id), sourceIDs.count == lines.count,
              !sourceIDs.contains(0), ids.count == (n-1)*lines.count, ids.count <= 10000,
              Set(ids).count == ids.count, sourceIDs.isDisjoint(with:ids), !ids.contains(0),
              lines.allSatisfy({ (($0.kind == "LINE" && $0.block == nil) || drawing?.supportsArray($0) == true) && $0.a != $0.b &&
                  $0.a.z == line.a.z && $0.b.z == line.a.z && $0.a.z.isFinite }) else {
            throw CADFailure(reason:"阵列需要同一标高的独立二维图元，且图元编号不能重复。")
        }
        typealias XY = SIMD2<Double>
        let anchor = drawing?.arrayAnchor(line) ?? line.a
        let start = XY(anchor.x,anchor.y)
        var points = [XY.zero]
        var distances = [0.0]
        var angles = [Double]()
        switch mode {
        case .grid:
            guard count == 1 || dx != 0, rows == 1 || dy != 0 else { throw invalid }
        case .polar:
            guard sweep.isFinite, abs(sweep) <= 360, sweep != 0,
                  rotate || start != XY(centerX,centerY) else { throw invalid }
        case .path:
            guard !vertices.isEmpty, vertices.count <= 1024 else { throw invalid }
            for vertex in vertices {
                let delta = vertex - points[points.count-1]
                let length = hypot(delta.x,delta.y)
                let next = distances[distances.count-1] + length
                guard next.isFinite, next > distances[distances.count-1] else { throw invalid }
                points.append(vertex)
                distances.append(next)
                angles.append(atan2(delta.y,delta.x))
            }
        }
        try verifyCells()
        let trees = try drawing.map { try BlockPattern.collect(lines,in:$0) } ?? [:]
        var result = PatternGeometry()
        var leg = 0
        for i in 1..<n {
            var offset = XY.zero
            var pivot = start
            var angle = 0.0
            switch mode {
            case .grid:
                offset = XY(Double(i % count)*dx,Double(i / count)*dy)
            case .polar:
                pivot = XY(centerX,centerY)
                angle = sweep * .pi / 180 * Double(i) / Double(abs(sweep) == 360 ? n : n-1)
            case .path:
                let target = distances[distances.count-1] * (Double(i)/Double(n-1))
                while leg+1 < angles.count && distances[leg+1] <= target { leg += 1 }
                let fraction = (target-distances[leg]) / (distances[leg+1]-distances[leg])
                offset = points[leg] + (points[leg+1]-points[leg])*fraction
                angle = angles[leg]-angles[0]
            }
            let c = cos(angle), s = sin(angle)
            func turn(_ v: XY) -> XY { XY(v.x*c-v.y*s,v.x*s+v.y*c) }
            let origin = angle == 0 ? start + offset : pivot + turn(start-pivot) + offset
            // One rigid transform for every endpoint in the group. Shared
            // endpoints must remain exactly coincident after rotation.
            func transform(_ p: SIMD3<Double>) -> XY {
                let xy = XY(p.x,p.y)
                if angle == 0 { return xy+offset }
                return rotate ? pivot+turn(xy-pivot)+offset : xy+(origin-start)
            }
            for (column,member) in lines.enumerated() {
                let index = (i-1)*lines.count+column
                if omitted?.contains(cell(at:index)) == true { continue }
                let id = ids[index]
                let firstEdge = result.lines.count
                if let root = member.block, let drawing, let tree = trees[root] {
                    let t = transform(.zero)
                    let u = rotate ? c : 1.0
                    let v = rotate ? s : 0.0
                    let matrix = simd_double3x3(columns:(.init(u,v,0),.init(-v,u,0),.init(t.x,t.y,1)))
                    try tree.append(to:&result,from:drawing,id:id,matrix:matrix,limit:limit)
                } else if var spline = drawing?.splines[member.id] {
                    spline.id = id
                    spline.controls = spline.controls.map { point in
                        let xy = transform(point)
                        return SIMD3(xy.x,xy.y,point.z)
                    }
                    result.lines += try spline.geometry(rgb:member.rgb)
                    result.splines[id] = spline
                } else if var path = drawing?.polylines[member.id] {
                    path.id = id
                    let z = path.z
                    path.mapVertices { v in
                        var copy = v
                        copy.point = transform(.init(v.point.x,v.point.y,z))
                        return copy
                    }
                    let edges = try path.geometry().edges
                    result.lines += edges
                    result.paths[id] = path
                } else if let drawing, var curve = CurveEdit(in:drawing,id:member.id) {
                    let point = transform(curve.center)
                    curve.center = .init(point.x,point.y,curve.center.z)
                    if rotate, let old = curve.angles { curve.angles = old+XY(repeating:angle) }
                    let geometry = try curve.geometry()
                    if let arc = geometry.arc { result.arcs[id] = arc }
                    else { result.circles[id] = CADCircle(center:curve.center,radius:curve.radius) }
                    for (a,b) in zip(geometry.points,geometry.points.dropFirst()) {
                        result.lines.append(Segment(id:id,layer:member.layer,kind:member.kind,
                                                    a:a,b:b,rgb:member.rgb))
                    }
                } else {
                    let a = transform(member.a), b = transform(member.b)
                    guard a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite, a != b else { throw invalid }
                    result.lines.append(Segment(id:id,layer:member.layer,kind:"LINE",
                                                a:.init(a.x,a.y,member.a.z),b:.init(b.x,b.y,member.b.z),rgb:member.rgb))
                }
                result.memberRanges.append(firstEdge..<result.lines.count)
                guard result.lines.count <= limit else { throw CADFailure(reason:"阵列超出图纸预览容量。") }
            }
        }
        return result
    }
}

extension Drawing {
    func supportsArray(_ line: Segment) -> Bool {
        guard line.id != 0, line.a.z == line.b.z else { return false }
        if let i = line.block {
            return line.kind == "INSERT" && blocks.indices.contains(i) &&
                blocks[i].parent == nil && blocks[i].reference == line.id
        }
        switch line.kind {
        case "LINE": return true
        case "CIRCLE": return circles[line.id] != nil
        case "SPLINE","CLOSED_SPLINE": return splines[line.id] != nil
        case "ARC": return arcs[line.id] != nil
        default: return polylines[line.id] != nil
        }
    }

    func arrayAnchor(_ line: Segment) -> SIMD3<Double> {
        if let start = splines[line.id]?.controls.first { return start }
        if let c = circles[line.id] { return c.center }
        if let a = arcs[line.id] { return a.point(0) }
        if let path = polylines[line.id], let p = path.vertices.first?.point {
            return .init(p.x,p.y,path.z)
        }
        return line.a
    }

    // Linked copies are materialized after replay, so changes to the source
    // update every member. Switching to ordinary copies freezes them at this edit.
    func materialize(_ pattern: LinePattern, source: UInt64) throws {
        let sources = pattern.sources(source)
        let wanted = Set(sources)
        var matches = [UInt64:Segment]()
        let ids = Set(pattern.ids)
        let active = pattern.activeIndices
        guard lines.count+active.count <= 1000000 else { throw CADFailure(reason:"阵列超出图纸预览容量。") }
        var references = Set<UInt64>()
        for node in blocks where node.parent == nil {
            if ids.contains(node.reference) || (wanted.contains(node.reference) && !references.insert(node.reference).inserted) {
                throw CADFailure(reason:"图块实例编号冲突。")
            }
        }
        for edge in lines {
            guard wanted.contains(arrayID(edge)) || ids.contains(edge.id) else { continue }
            let line = arrayObject(edge)
            if ids.contains(edge.id) { throw CADFailure(reason:"阵列图元编号冲突。") }
            if wanted.contains(line.id) {
                guard supportsArray(line), owners[line.id] == nil,
                      !pattern.linked || arrayRoots[line.id] == nil else {
                    throw CADFailure(reason:"阵列源重复或已属于另一组关联阵列。")
                }
                if let prior = matches[line.id] {
                    guard line.block == prior.block, line.kind != "LINE", prior.kind != "LINE", prior.layer == line.layer,
                          prior.rgb == line.rgb, prior.a.z == line.a.z else {
                        throw CADFailure(reason:"无法唯一识别阵列源图元。")
                    }
                } else { matches[line.id] = line }
            }
        }
        let group = sources.compactMap { matches[$0] }
        guard group.count == sources.count else {
            throw CADFailure(reason:"阵列源图元缺失。请先解除关联，再删除源对象。")
        }
        let result = try pattern.geometry(of:group,in:self,limit:1000000-lines.count)
        for fill in result.hatches { try addHatch(fill) }
        blocks += result.blocks
        labels += result.labels
        faces += result.faces
        lines += result.lines
        for (id,curve) in result.splines { splines[id] = curve }
        for (id,path) in result.paths { polylines[id] = path }
        for (id,arc) in result.arcs { arcs[id] = arc }
        for (id,circle) in result.circles { circles[id] = circle }
        if pattern.linked {
            for id in sources { arrayRoots[id] = source }
            for i in active { owners[pattern.ids[i]] = source }
        }
    }
}
