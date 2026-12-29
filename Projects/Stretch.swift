import Foundation
import simd

struct StretchWindow: Codable {
    typealias XY = SIMD2<Double>
    let low, high: XY
    static let invalid = CADFailure(reason:"请输入非零选框和位移，例如 STRETCH 8,-1 12,11 @5,0。")

    init(_ a: XY,_ b: XY) throws {
        guard a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite, a.x != b.x, a.y != b.y else {
            throw Self.invalid
        }
        low = simd_min(a,b)
        high = simd_max(a,b)
    }

    static func parse(_ command: String) throws -> (StretchWindow,XY) {
        let tokens = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        guard tokens.count == 4, tokens[0] == "STRETCH" else { throw invalid }
        func point(_ token: Substring) throws -> XY {
            let values = token.split(separator:",",omittingEmptySubsequences:false)
            guard values.count == 2, let x = Double(values[0]), let y = Double(values[1]) else { throw invalid }
            return XY(x,y)
        }
        let move = try Edit(id:1,command:"MOVE "+String(tokens[3]))
        return (try StretchWindow(point(tokens[1]),point(tokens[2])),XY(move.x,move.y))
    }

    func contains(_ p: XY) -> Bool {
        p.x >= low.x && p.x <= high.x && p.y >= low.y && p.y <= high.y
    }

    func contains(_ p: SIMD3<Double>) -> Bool { contains(XY(p.x,p.y)) }

    func hits(_ line: Segment,in d: Drawing) -> Bool {
        if line.block != nil { return contains(line.a) }
        if let path = d.polylines[line.id] { return path.vertices.contains { contains($0.point) } }
        if let s = d.splines[line.id] { return s.controls.contains { contains($0) } }
        if let c = d.circles[line.id] { return contains(c.center) }
        if let a = d.arcs[line.id] { return contains(a.point(0)) || contains(a.point(1)) }
        return line.kind == "LINE" && (contains(line.a) || contains(line.b))
    }

    // Evaluate the model once. Replay addresses only the saved IDs, even
    // after the visibility settings change or the drawing is reopened.
    func selection(in d: Drawing,hidden: Set<String>) throws -> [Segment] {
        var seen = Set<UInt64>()
        var result = [Segment]()
        for edge in d.lines where d.visible(edge.layer,block:edge.block,hidden:hidden) {
            let line = d.arrayObject(edge)
            guard d.supportsArray(line), seen.insert(line.id).inserted, hits(line,in:d) else { continue }
            guard d.owners[line.id] == nil else {
                throw CADFailure(reason:"选框包含关联阵列的副本，请改选源对象或先解除关联。")
            }
            guard d.editable(line.layer,block:line.block) else {
                throw CADFailure(reason:"选框中有锁定图层上的对象，请调整选框或隐藏该图层。")
            }
            result.append(line)
            guard result.count <= 10000 else { throw GroupTransform.invalid }
        }
        guard let first = result.first else {
            throw CADFailure(reason:"框内没有可拉伸的端点、顶点、控制点、圆心或图块插入点。")
        }
        guard result.allSatisfy({ $0.a.z == first.a.z }) else {
            throw CADFailure(reason:"框内对象标高不同，请缩小范围或隐藏其他图层。")
        }
        return result
    }

    // Similarity from the original chord to its replacement. This preserves
    // signed sweep, including major arcs and arcs crossing zero degrees.
    func reshape(_ arc: CADArc,by delta: XY,curve: inout CurveEdit) throws {
        let start = arc.point(0), end = arc.point(1)
        let left = contains(start), right = contains(end)
        guard left || right else { throw Self.invalid }
        if left && right {
            curve.center += SIMD3(delta.x,delta.y,0)
            return
        }
        let anchor = left ? end : start
        let moving = left ? start : end
        let u = XY(moving.x-anchor.x,moving.y-anchor.y)
        let v = u+delta
        let a = hypot(u.x,u.y), b = hypot(v.x,v.y)
        guard a > 0, b > 0, a.isFinite, b.isFinite else { throw CADArc.invalid }
        let x = u/a, y = v/b
        let c = simd_dot(x,y), s = x.x*y.y-x.y*y.x
        let r = XY(arc.center.x-anchor.x,arc.center.y-anchor.y)*(b/a)
        curve.center = anchor + SIMD3(r.x*c-r.y*s,r.x*s+r.y*c,0)
        curve.radius = arc.radius*(b/a)
        let angles = XY(arc.start,arc.end)+XY(repeating:atan2(s,c))
        curve.angles = angles
        let next = try CADArc(center:curve.center,radius:curve.radius,start:angles.x,end:angles.y)
        let expected = moving+SIMD3(delta.x,delta.y,0)
        guard DXFInsert.close(next.point(left ? 1 : 0),anchor),
              DXFInsert.close(next.point(left ? 0 : 1),expected) else { throw CADArc.invalid }
    }
}

struct StretchPreview {
    let edit: Edit
    let before,after: [Segment]
    let count: Int
}

extension Library {
    func stretchPreview(_ command: String,drawing: Drawing,hidden: Set<String>) throws -> StretchPreview {
        let (box,_) = try StretchWindow.parse(command)
        let group = try box.selection(in:drawing,hidden:hidden)
        let edit = try GroupTransform.edit(command,group:group,drawing:drawing)
        var history = drawing.history
        history.done.append(edit)
        history.redo.removeAll()
        let result = try drawing.replay(history)
        let ids = Set(group.map { $0.id })
        func edges(_ d: Drawing) -> [Segment] {
            d.lines.filter { ids.contains(d.arrayID($0)) && d.visible($0.layer,block:$0.block,hidden:hidden)
                && $0.kind != "LOCAL_DIMENSION" }
        }
        return StretchPreview(edit:edit,before:edges(drawing),after:edges(result),count:group.count)
    }
}
