import Foundation

struct Move: Codable {
    let id: UInt64
    let x: Double
    let y: Double

    init(id: UInt64, command: String) throws {
        let tokens = command.uppercased().split(whereSeparator: { $0.isWhitespace })
        guard tokens.count == 2, tokens[0] == "MOVE", tokens[1].first == "@" else {
            throw CADFailure(reason:"请输入 MOVE @120,0 形式的相对位移")
        }
        let xy = tokens[1].dropFirst().split(separator:",",omittingEmptySubsequences:false)
        guard xy.count == 2, let dx = Double(xy[0]), let dy = Double(xy[1]),
              dx.isFinite, dy.isFinite, dx != 0 || dy != 0 else {
            throw CADFailure(reason:"位移必须是两个有效数字，且不能同时为零")
        }
        self.id = id
        x = dx
        y = dy
    }

    func apply(to lines: inout [Segment]) throws {
        let found = lines.indices.filter { lines[$0].id == id }
        guard id != 0, found.count == 1, let i = found.first, lines[i].kind == "LINE" else {
            throw CADFailure(reason:"无法唯一识别原始直线")
        }
        let old = lines[i]
        var a = OCPoint(x:old.a.x,y:old.a.y,z:old.a.z)
        var b = OCPoint(x:old.b.x,y:old.b.y,z:old.b.z)
        guard oc_move_line(&a,&b,x,y) == 1 else { throw CADFailure(reason:"只能移动有效的水平面直线") }
        lines[i] = Segment(id:id,layer:old.layer,kind:old.kind,a:.init(a.x,a.y,a.z),b:.init(b.x,b.y,b.z))
    }
}

struct History: Codable {
    var done: [Move] = []
    var redo: [Move] = []
}

extension Drawing {
    func replay(_ next: History) throws -> Drawing {
        let d = Drawing()
        d.base = base
        d.lines = base
        d.history = next
        d.layers = layers
        d.labels = labels
        d.omissions = omissions
        d.warning = warning
        for move in next.done { try move.apply(to:&d.lines) }
        d.fit()
        return d
    }
}

extension Library {
    func save(_ next: History, item: Project, source: Drawing) throws -> Drawing {
        let d = try source.replay(next)
        let data = try JSONEncoder().encode(next)
        try store(data, for:item.id)
        return d
    }
}
