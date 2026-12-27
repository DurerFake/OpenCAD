import Foundation

enum OrdinateFeature: String, Codable, CaseIterable {
    case start = "START", end = "END", center = "CENTER"

    var title: String {
        switch self {
        case .start: return "起点"
        case .end: return "终点"
        case .center: return "圆心"
        }
    }

    static func choices(_ kind: String) -> [Self] {
        switch kind {
        case "LINE": return [.start,.end]
        case "CIRCLE": return [.center]
        case "ARC": return [.center,.start,.end]
        default: return []
        }
    }
}

extension DimensionStyle {
    func ordinate(_ line: Segment,curve: CurveEdit?) throws -> (edges:[Segment],label:CADLabel) {
        typealias Point = SIMD3<Double>
        let bad = CADFailure(reason:"请检查坐标标注的源对象、基准点、引线长度和字高。")
        let options = OrdinateFeature.choices(line.kind)
        guard axis.isOrdinate, line.id != 0, line.block == nil,
              let point = feature ?? options.first, options.contains(point),
              height.isFinite, height > 0, offset.isFinite, offset != 0,
              (0...8).contains(precision), prefix.count <= 64, suffix.count <= 64 else { throw bad }
        let origin = datum ?? .zero
        let anchor: Point
        if let curve {
            guard curve.id == line.id, line.kind == (curve.angles == nil ? "CIRCLE" : "ARC") else { throw bad }
            let arc = try curve.geometry().arc
            if point == .center { anchor = curve.center }
            else if let arc { anchor = arc.point(point == .start ? 0 : 1) }
            else { throw bad }
        } else {
            guard line.kind == "LINE", line.a.z == line.b.z, line.a != line.b else { throw bad }
            anchor = point == .start ? line.a : line.b
        }
        let x = axis == .ordinateX
        let value = x ? anchor.x-origin.x : anchor.y-origin.y
        guard origin.x.isFinite, origin.y.isFinite, value.isFinite else { throw bad }
        var number = String(format:"%.*f",Int32(precision),value)
        if number.hasPrefix("-"), Double(number) == 0 { number.removeFirst() }
        let text = prefix+number+suffix
        let direction = x ? Point(0,1,0) : Point(1,0,0)
        let end = anchor+direction*offset
        let space = height*(0.55+Double(text.utf16.count)*0.36)
        let center = end+direction*(offset > 0 ? space : -space)
        guard (center.x+center.y+center.z).isFinite else { throw bad }
        // The first edge supplies both DXF definition points. The cross
        // identifies the measured feature even when the leader overlaps it.
        let size = min(height*0.18,abs(offset)*0.2)
        let dx = Point(size,0,0), dy = Point(0,size,0)
        var edges = [Segment]()
        for (a,b) in [(anchor,end),(anchor-dx,anchor+dx),(anchor-dy,anchor+dy)] {
            guard a != b, (a.x+a.y+a.z+b.x+b.y+b.z).isFinite else { throw bad }
            edges.append(Segment(id:line.id,layer:line.layer,kind:"LOCAL_DIMENSION",a:a,b:b))
        }
        let label = CADLabel(position:center,layer:line.layer,text:text,height:height,
                             angle:x ? Double.pi/2 : 0,attachment:5)
        return (edges,label)
    }
}
