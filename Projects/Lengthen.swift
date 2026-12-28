import Foundation

struct LengthChange: Codable {
    enum Mode: String, Codable, CaseIterable {
        case total = "TOTAL", delta = "DELTA", percent = "PERCENT"
        case angle = "ANGLE", deltaAngle = "DELTAANGLE"

        var angular: Bool { self == .angle || self == .deltaAngle }
        var title: String {
            switch self {
            case .total: return "目标总长"
            case .delta: return "长度增量"
            case .percent: return "原长百分比"
            case .angle: return "目标圆心角（度）"
            case .deltaAngle: return "圆心角增量（度）"
            }
        }
    }

    let mode: Mode
    let value: Double
    let start: Bool
    static var invalid: CADFailure {
        CADFailure(reason:"请指定移动端点和有效长度。结果长度须大于零，圆弧须小于一整圈。")
    }

    init(_ command: String) throws {
        let words = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        guard words.count == 4, words[0] == "LENGTHEN", ["START","END"].contains(String(words[1])),
              let mode = Mode(rawValue:String(words[2])), let value = Double(words[3]),
              value.isFinite, value != 0, value > 0 || mode == .delta || mode == .deltaAngle
        else { throw Self.invalid }
        self.mode = mode
        self.value = value
        start = words[1] == "START"
    }

    func target(_ length: Double,radius: Double? = nil) throws -> Double {
        guard length.isFinite, length > 0, value.isFinite else { throw Self.invalid }
        let result: Double
        switch mode {
        case .total: result = value
        case .delta: result = length+value
        case .percent: result = length*(value/100)
        case .angle,.deltaAngle:
            guard let radius else { throw Self.invalid }
            result = (mode == .angle ? 0 : length)+radius*(value * .pi/180)
        }
        guard result.isFinite, result > 0, result != length else { throw Self.invalid }
        return result
    }

    func revised(_ source: CurveEdit) throws -> CurveEdit {
        guard let arc = try source.geometry().arc else { throw Self.invalid }
        let sweep = try target(arc.radius*arc.sweep,radius:arc.radius)/arc.radius
        guard sweep > 1e-12, sweep < 2 * .pi-1e-12 else { throw Self.invalid }
        var result = source
        result.angles = start ? .init(CADArc.normalized(arc.end-sweep),arc.end)
                              : .init(arc.start,CADArc.normalized(arc.start+sweep))
        guard let updated = try result.geometry().arc,
              abs(updated.sweep-sweep) <= 1e-10 else { throw Self.invalid }
        return result
    }

    // Work from the fixed end. Shortening can consume whole segments.
    // A partial arc keeps its center and the sign of its original sweep.
    func revised(_ source: Polyline) throws -> Polyline {
        guard !source.closed, source.vertices.count >= 2, let original = PolylineMeasures(source) else {
            throw Self.invalid
        }
        let goal = try target(original.length)
        var path = source
        if start { path.reverse() }
        var remaining = goal
        let last = path.edgeCount-1
        for i in 0...last {
            let a = path.vertices[i], b = path.vertices[i+1]
            let delta = b.point-a.point
            let chord = hypot(delta.x,delta.y)
            let bulge = abs(a.bulge) < 1e-12 ? 0 : a.bulge
            let angle = 4*atan(bulge)
            let length = bulge == 0 ? chord : chord*(abs(bulge)+1/abs(bulge))*abs(angle)/4
            guard length.isFinite, length > 0 else { throw Self.invalid }
            if abs(remaining-length) <= length*1e-13 { remaining = length }
            if i < last && remaining > length {
                remaining -= length
                continue
            }
            let t = remaining/length
            guard t > 0, t.isFinite, abs(angle*t) < 2 * .pi-1e-12 else { throw Self.invalid }
            guard var end = path.vertices.last else { throw Self.invalid }
            end.point = a.position(to:b,fraction:t)
            path.vertices.removeSubrange((i+1)...)
            path.vertices[i].bulge = tan(angle*t/4)
            // On extension retain the specified end width. On a cut use
            // the actual interpolated width at the cut point.
            if t < 1 { path.vertices[i].end = a.start+(a.end-a.start)*t }
            path.vertices.append(end)
            break
        }
        if start { path.reverse() }
        guard let actual = PolylineMeasures(path), abs(actual.length-goal) <= goal*1e-8 else {
            throw Self.invalid
        }
        _ = try path.geometry()
        return path
    }
}
