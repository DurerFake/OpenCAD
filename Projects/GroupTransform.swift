import Foundation
import simd

// One group operation, recorded as one undo step. Block transforms are
// stored in definition coordinates so subsequent instance edits compose normally.
struct GroupTransform: Codable {
    typealias XY = SIMD2<Double>
    typealias Point = SIMD3<Double>
    let ids: [UInt64]
    let blocks: [BlockEdit]
    let pivot: XY
    let offset: XY
    let degrees: Double
    let factor: Double
    var window: StretchWindow?
    static let invalid = CADFailure(reason:"请选择同高、可编辑且编号唯一的二维对象，并检查基点和变换参数。")

    var radians: Double { degrees * .pi / 180 }
    var axis: XY {
        switch degrees {
        case 90,-270: return .init(0,factor)
        case 180,-180: return .init(-factor,0)
        case -90,270: return .init(0,-factor)
        default: return XY(cos(radians),sin(radians))*factor
        }
    }
    func transform(_ p: XY) -> XY {
        if let window, !window.contains(p) { return p }
        if factor == 1 && degrees == 0 { return p+offset }
        let v = p-pivot, u = axis
        return pivot+XY(v.x*u.x-v.y*u.y,v.x*u.y+v.y*u.x)+offset
    }
    func point(_ p: Point) throws -> Point {
        let xy = transform(XY(p.x,p.y))
        guard xy.x.isFinite, xy.y.isFinite else { throw Self.invalid }
        return Point(xy.x,xy.y,p.z)
    }

    static func edit(_ command: String,group: [Segment],drawing d: Drawing) throws -> Edit {
        let tokens = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        guard let first = group.first, group.count <= 10000, Set(group.map { $0.id }).count == group.count,
              group.allSatisfy({ d.supportsArray($0) && $0.a.z == first.a.z && d.owners[$0.id] == nil &&
                                 d.editable($0.layer,block:$0.block) }),
              let token = tokens.first else { throw invalid }
        if token == "STRETCH" {
            let (box,delta) = try StretchWindow.parse(command)
            let hit = group.filter { box.hits($0,in:d) }
            var edit = try similarity(hit,drawing:d,pivot:.zero,offset:delta,degrees:0,scale:1)
            edit.group?.window = box
            return edit
        }
        if token == "ALIGN" {
            let alignment = try AlignmentGuide(tokens:tokens).parameters()
            return try similarity(group,drawing:d,pivot:alignment.pivot,offset:alignment.offset,
                                  degrees:alignment.degrees,scale:alignment.factor)
        }
        guard let tool = LineTool(rawValue:String(token)),
              [.move,.copy,.rotate,.scale,.erase].contains(tool) else { throw invalid }
        if tool == .erase {
            guard tokens.count == 1 else { throw invalid }
            guard group.allSatisfy({ $0.block == nil }) else {
                throw CADFailure(reason:"多选删除仅支持独立直线、圆、圆弧、平面样条与轻量多段线，请取消选择图块。")
            }
            let ids = group.map { $0.id }
            let selected = Set(ids)
            guard selected.allSatisfy({ d.dimensions[$0] == nil && d.arrayRoots[$0] == nil }),
                  !d.patterns.values.contains(where:{ $0.mode == .path && $0.guideID.map(selected.contains) == true }),
                  !d.hatchSpecs.contains(where:{ selected.contains($0.key) || $0.value.holes.contains(where:selected.contains) }),
                  !d.importedHatches.contains(where:{ $0.original?.links.contains(where:selected.contains) == true })
            else { throw CADFailure(reason:"请先移除关联尺寸、填充或解除阵列。原图关联填充边界不可删除。") }
            return Edit(removing:ids)
        }
        let anchor = d.arrayAnchor(first)
        var pivot = XY(anchor.x,anchor.y)
        var args = tokens
        if (tool == .rotate || tool == .scale) && tokens.count == 3 {
            let xy = tokens[1].split(separator:",",omittingEmptySubsequences:false)
            guard xy.count == 2, let x = Double(xy[0]), let y = Double(xy[1]),
                  x.isFinite, y.isFinite else { throw invalid }
            pivot = XY(x,y)
            args.remove(at:1)
        }
        let op = try Edit(id:first.id,command:args.joined(separator:" "))
        if tool == .copy {
            guard group.allSatisfy({ d.arrayRoots[$0.id] == nil }) else {
                throw CADFailure(reason:"请先解除阵列关联再复制源对象。")
            }
            var pattern = LinePattern(mode:.path,linked:false,count:2,rotate:false,vertices:[XY(op.x,op.y)])
            pattern.additional = group.dropFirst().map { $0.id }
            return Edit(source:first.id,pattern:try pattern.prepared(previous:nil))
        }
        let offset = tool == .move ? XY(op.x,op.y) : .zero
        let degrees = tool == .rotate ? op.x.truncatingRemainder(dividingBy:360) : 0
        let scale = tool == .scale ? op.x : 1
        return try similarity(group,drawing:d,pivot:pivot,offset:offset,degrees:degrees,scale:scale)
    }

    private static func similarity(_ group: [Segment],drawing d: Drawing,pivot: XY,offset: XY,
                                   degrees: Double,scale: Double) throws -> Edit {
        guard let first = group.first, offset != .zero || degrees != 0 || scale != 1 else { throw invalid }
        let ids = group.filter { $0.block == nil }.map { $0.id }
        let transform = GroupTransform(ids:ids,blocks:[],pivot:pivot,offset:offset,degrees:degrees,factor:scale)
        _ = try BlockPattern.collect(group,in:d)
        let v = transform.axis, t = transform.transform(.zero)
        let world = simd_double3x3(columns:(Point(v.x,v.y,0),Point(-v.y,v.x,0),Point(t.x,t.y,1)))
        var changes = [BlockEdit]()
        for i in group.compactMap({ $0.block }) {
            let block = d.blocks[i]
            let basis = block.basis
            guard abs(basis.determinant) > 1e-15 else { throw invalid }
            let local = basis.inverse * world * basis
            let u = local.columns.0, w = local.columns.1
            guard hypot(u.x-w.y,u.y+w.x) <= scale*1e-10 else {
                throw CADFailure(reason:"此图块的非等比缩放与旋转组合会产生斜切，无法安全变换。")
            }
            let angle = basis.determinant < 0 ? -degrees : degrees
            let change = BlockEdit(definition:block.definition,path:[block.reference],member:nil,
                                   dx:local.columns.2.x,dy:local.columns.2.y,degrees:angle,scale:scale)
            _ = try change.matrix()
            changes.append(change)
        }
        let batch = GroupTransform(ids:ids,blocks:changes,pivot:pivot,offset:offset,degrees:degrees,factor:scale)
        let edit = Edit(primary:first.id,group:batch)
        try d.checkLayers(edit)
        return edit
    }

    func apply(to d: Drawing) throws {
        if let window {
            guard factor == 1, degrees == 0, offset != .zero, offset.x.isFinite, offset.y.isFinite,
                  window.low.x < window.high.x, window.low.y < window.high.y else { throw Self.invalid }
        }
        guard !ids.isEmpty else { return }
        var pending = Set(ids)
        guard pending.count == ids.count, !pending.contains(0), factor > 0, factor.isFinite else { throw Self.invalid }
        var output = [Segment]()
        output.reserveCapacity(d.lines.count)
        var i = 0
        let selected = pending
        while i < d.lines.count {
            let edge = d.lines[i], id = edge.id
            i += 1
            guard edge.block == nil && selected.contains(id) else { output.append(edge); continue }
            guard pending.remove(id) != nil, d.supportsArray(edge) else { throw Self.invalid }
            if let window, !window.hits(edge,in:d) { throw Self.invalid }
            if edge.kind == "LINE" {
                let a = try point(edge.a), b = try point(edge.b)
                guard a != b else { throw Self.invalid }
                output.append(Segment(id:id,layer:edge.layer,kind:"LINE",a:a,b:b,rgb:edge.rgb))
                continue
            }
            // Replace the whole tessellation from the analytic source.
            while i < d.lines.count && d.lines[i].block == nil && d.lines[i].id == id {
                let part = d.lines[i]
                guard part.layer == edge.layer, part.rgb == edge.rgb,
                      part.kind == edge.kind || (part.kind.hasPrefix("LWPOLYLINE") && edge.kind.hasPrefix("LWPOLYLINE"))
                else { throw Self.invalid }
                i += 1
            }
            if var spline = d.splines[id] {
                guard !d.importedHatches.contains(where:{ $0.original?.links.contains(id) == true }) else { throw Self.invalid }
                spline.controls = try spline.controls.map { try point($0) }
                output += try spline.geometry(rgb:edge.rgb)
                d.splines[id] = spline
            } else if var path = d.polylines[id] {
                if let window, !path.vertices.allSatisfy({ window.contains($0.point) }) {
                    // A local vertex edit breaks the previous curve-fit construction.
                    path.fitNodes = nil
                }
                path.mapVertices { v in
                    PolyVertex(point:transform(v.point),bulge:v.bulge,start:v.start*factor,end:v.end*factor)
                }
                output += try path.geometry().edges
                d.polylines[id] = path
            } else if var curve = CurveEdit(in:d,id:id) {
                if let window, let arc = d.arcs[id] {
                    try window.reshape(arc,by:offset,curve:&curve)
                } else {
                    curve.center = try point(curve.center)
                    curve.radius *= factor
                    if let angles = curve.angles { curve.angles = angles + XY(repeating:radians) }
                }
                let (arc,points) = try curve.geometry()
                if let arc { d.arcs[id] = arc }
                else { d.circles[id] = CADCircle(center:curve.center,radius:curve.radius) }
                for (a,b) in zip(points,points.dropFirst()) {
                    output.append(Segment(id:id,layer:edge.layer,kind:edge.kind,a:a,b:b,rgb:edge.rgb))
                }
            } else { throw Self.invalid }
            guard output.count <= 1000000 else { throw Self.invalid }
        }
        guard pending.isEmpty, output.count <= 1000000 else { throw Self.invalid }
        d.lines = output
    }
}

extension History {
    var actions: [Edit] {
        done.flatMap { edit -> [Edit] in
            if let paths = edit.hatch?.boundaries, !paths.isEmpty {
                // Keep one undo step while replay and export see both actions in order.
                var fill = edit
                fill.hatch?.boundaries = nil
                return [Edit(poly:.init(remove:[],add:paths)),fill]
            }
            if let move = edit.patternMove, edit.pattern != nil {
                var array = edit
                array.patternMove = nil
                return [Edit(primary:edit.id,group:move)] + move.blocks.map { Edit(block:$0) } + [array]
            }
            guard let group = edit.group else { return [edit] }
            return [edit] + group.blocks.map { Edit(block:$0) }
        }
    }
}
