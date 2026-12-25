import Foundation

// Rewrite simple model-space LWPOLYLINE and linked CIRCLE geometry.
// Preserve the handle, owner, layer and every other object byte-for-byte.
enum DXFPolyline {
    static func patch(_ data: Data, shapes: [UInt64:Polyline], circles: [UInt64:CADCircle] = [:], fills: [ImportedFill] = []) throws -> Data {
        let targets = Set(shapes.keys).union(circles.keys)
        guard !targets.isEmpty else { return data }
        let invalid = CADFailure(reason:"多段线或圆包含引用、特殊属性或不支持的记录，无法安全写回。")
        guard !data.contains(0) else { throw invalid }
        // Only allow references proven in both directions. The reactor on
        // the boundary and the source handle in its HATCH must agree.
        var linked = [UInt64:ImportedFill]()
        var expected = [UInt64:Set<UInt64>]()
        for fill in fills {
            for id in fill.links where id != 0 && targets.contains(id) {
                guard expected[id,default:[]].insert(fill.id).inserted else { throw invalid }
                linked[fill.id] = fill
            }
        }
        guard circles.keys.allSatisfy({ expected[$0] != nil && shapes[$0] == nil }) else { throw invalid }
        var updated = Set<UInt64>()
        var starts = [Int]()
        var index = data.startIndex
        func field() throws -> String {
            guard index < data.endIndex else { throw invalid }
            let end = data[index...].firstIndex(of:10) ?? data.endIndex
            let start = index
            index = min(data.endIndex,end+1)
            return String(decoding:data[start..<end],as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        var section = "", kind = ""
        var owner: UInt64?, block: UInt64?
        var seen = Set<UInt64>()
        var replacements = [(Range<Int>,Data)]()
        var codes = [Int](), values = [String]()
        var geometryStart = 0
        func updateHatch() throws {
            guard let raw = values.first, let id = UInt64(raw,radix:16), let source = linked[id] else { return }
            guard updated.insert(id).inserted, codes.starts(with:[5,330,100,8]),
                  let owner, UInt64(values[1],radix:16) == owner,
                  !codes.contains(where:{ $0 == 102 || $0 == 67 || $0 >= 1000 }),
                  let j = codes.firstIndex(of:91), j > 1, codes[j-1] == 71, values[j-1] == "1",
                  Int(values[j]) == source.links.count,
                  let seeds = codes.firstIndex(of:98), values[seeds] == "0",
                  codes.filter({ $0 == 330 }).count == source.links.count+1 else { throw invalid }
            var i = j+1
            func take(_ code: Int) throws -> String {
                guard i < codes.count, codes[i] == code else { throw invalid }
                defer { i += 1 }
                return values[i]
            }
            for (k,link) in source.links.enumerated() {
                let flags = try take(92)
                if flags == (k == 0 ? "1" : "0") {
                    guard try take(93) == "1", try take(72) == "2" else { throw invalid }
                    let begin = i
                    guard let x = Double(try take(10)), let y = Double(try take(20)),
                          let radius = Double(try take(40)), radius > 0,
                          Double(try take(50)) == 0, Double(try take(51)) == 360, try take(73) == "1",
                          try take(97) == "1", link != 0, UInt64(try take(330),radix:16) == link,
                          shapes[link] == nil else { throw invalid }
                    if let circle = circles[link] {
                        let key = k == 0 ? source.id : source.spec.holes[k-1]
                        let old = CADCircle(center:.init(x,y,source.outer.z),radius:radius)
                        guard circle.center.z == source.outer.z, source.loops[key]?.vertices == old.boundary(id:key,layer:"").vertices else { throw invalid }
                        let start = starts[begin]
                        let eol = start >= 2 && data[start-2] == 13 ? "\r\n" : "\n"
                        let body = " 10\(eol)\(circle.center.x)\(eol) 20\(eol)\(circle.center.y)\(eol) 40\(eol)\(circle.radius)\(eol)"
                        replacements.append((start..<starts[begin+3],Data(body.utf8)))
                    }
                    continue
                }
                guard flags == (k == 0 ? "3" : "2"), circles[link] == nil else { throw invalid }
                let begin = i
                let arcs = try take(72)
                guard ["0","1"].contains(arcs), try take(73) == "1",
                      let n = Int(try take(93)), (2...20000).contains(n) else { throw invalid }
                for _ in 0..<n {
                    _ = try take(10)
                    _ = try take(20)
                    if arcs == "1", i < codes.count, codes[i] == 42 { _ = try take(42) }
                }
                let stop = i
                guard try take(97) == "1", link != 0, UInt64(try take(330),radix:16) == link else { throw invalid }
                guard let path = shapes[link] else { continue }
                guard path.closed, path.z == source.outer.z else { throw invalid }
                let start = starts[begin]
                let eol = start >= 2 && data[start-2] == 13 ? "\r\n" : "\n"
                let curved = path.vertices.contains { $0.bulge != 0 }
                var body = " 72\(eol)\(curved ? 1 : 0)\(eol) 73\(eol)1\(eol) 93\(eol)\(path.vertices.count)\(eol)"
                for v in path.vertices {
                    body += " 10\(eol)\(v.point.x)\(eol) 20\(eol)\(v.point.y)\(eol)"
                    if curved { body += " 42\(eol)\(v.bulge)\(eol)" }
                }
                replacements.append((start..<starts[stop],Data(body.utf8)))
            }
            guard i < codes.count, codes[i] == 75 else { throw invalid }
        }
        func close(_ end: Int) throws {
            if section == "ENTITIES", kind == "HATCH" { try updateHatch(); return }
            guard section == "ENTITIES", kind == "LWPOLYLINE" || kind == "CIRCLE",
                  let h = codes.firstIndex(of:5), let id = UInt64(values[h],radix:16), targets.contains(id) else { return }
            if let required = expected[id] {
                guard codes.starts(with:[5,102]), values[1] == "{ACAD_REACTORS",
                      let stop = codes.dropFirst(2).firstIndex(of:102), values[stop] == "}",
                      stop-2 == required.count, codes[2..<stop].allSatisfy({ $0 == 330 }),
                      Set(values[2..<stop].compactMap({ UInt64($0,radix:16) })) == required else { throw invalid }
                codes.removeSubrange(1...stop)
                values.removeSubrange(1...stop)
                starts.removeSubrange(1...stop)
            }
            if let circle = circles[id] {
                guard kind == "CIRCLE", seen.insert(id).inserted, codes == [5,330,100,8,100,10,20,30,40],
                      let owner, UInt64(values[1],radix:16) == owner, values[2] == "AcDbEntity",
                      values[4] == "AcDbCircle", Double(values[7]) == circle.center.z,
                      circle.radius > 0, circle.radius.isFinite, circle.center.x.isFinite, circle.center.y.isFinite else { throw invalid }
                let start = starts[5]
                let eol = start >= 2 && data[start-2] == 13 ? "\r\n" : "\n"
                let body = " 10\(eol)\(circle.center.x)\(eol) 20\(eol)\(circle.center.y)\(eol) 30\(eol)\(circle.center.z)\(eol) 40\(eol)\(circle.radius)\(eol)"
                replacements.append((start..<end,Data(body.utf8)))
                return
            }
            guard let p = shapes[id], seen.insert(id).inserted, p.id == id, p.z.isFinite,
                  codes.starts(with:[5,330,100,8,100,90,70]),
                  let owner, UInt64(values[1],radix:16) == owner,
                  values[2] == "AcDbEntity", values[3] == p.layer, values[4] == "AcDbPolyline",
                  let n = Int(values[5]), n >= 2, n <= 100000,
                  ["0","1"].contains(values[6]), geometryStart > 0 else { throw invalid }
            var cursor = 7
            if cursor < codes.count, codes[cursor] == 38 {
                guard Double(values[cursor]) == p.z else { throw invalid }
                cursor += 1
            } else if p.z != 0 { throw invalid }
            for _ in 0..<n {
                guard cursor+1 < codes.count, codes[cursor] == 10, codes[cursor+1] == 20 else { throw invalid }
                cursor += 2
                for code in [40,41,42] where cursor < codes.count && codes[cursor] == code { cursor += 1 }
            }
            guard cursor == codes.count else { throw invalid }
            let eol = data[geometryStart-1] == 10 && geometryStart > 1 && data[geometryStart-2] == 13 ? "\r\n" : "\n"
            var text = " 90\(eol)\(p.vertices.count)\(eol) 70\(eol)\(p.closed ? 1 : 0)\(eol)"
            if p.z != 0 { text += " 38\(eol)\(p.z)\(eol)" }
            for v in p.vertices {
                text += " 10\(eol)\(v.point.x)\(eol) 20\(eol)\(v.point.y)\(eol)"
                text += " 40\(eol)\(v.start)\(eol) 41\(eol)\(v.end)\(eol) 42\(eol)\(v.bulge)\(eol)"
            }
            replacements.append((geometryStart..<end,Data(text.utf8)))
        }
        while index < data.endIndex {
            let start = index
            guard let code = Int(try field()) else { throw invalid }
            let v = try field()
            if code == 0 {
                try close(start)
                codes.removeAll(keepingCapacity:true)
                values.removeAll(keepingCapacity:true)
                starts.removeAll(keepingCapacity:true)
                geometryStart = 0
                block = nil
                kind = v
                if v == "ENDSEC" { section = "" }
                continue
            }
            if kind == "SECTION", code == 2, section.isEmpty { section = v }
            if section == "TABLES", kind == "BLOCK_RECORD" {
                if code == 5 { block = UInt64(v,radix:16) }
                if code == 2 && v.uppercased() == "*MODEL_SPACE" {
                    guard owner == nil, let block else { throw invalid }
                    owner = block
                }
            }
            if (320...369).contains(code) || (390...399).contains(code) || [480,481,1005].contains(code) {
                guard let ref = UInt64(v,radix:16) else { throw invalid }
                if targets.contains(ref) {
                    guard section == "ENTITIES", kind == "HATCH", code == 330, codes.last == 97,
                          codes.first == 5, let raw = values.first, let id = UInt64(raw,radix:16),
                          expected[ref]?.contains(id) == true else { throw invalid }
                }
            }
            if (code == 5 || code == 105), let id = UInt64(v,radix:16), targets.contains(id),
               !(section == "ENTITIES" && kind == (circles[id] == nil ? "LWPOLYLINE" : "CIRCLE") && code == 5) { throw invalid }
            if section == "ENTITIES", kind == "LWPOLYLINE" || (!circles.isEmpty && kind == "CIRCLE") || (kind == "HATCH" && !linked.isEmpty) {
                starts.append(start)
                guard codes.count < 500010 else { throw invalid }
                if code == 90 { geometryStart = start }
                codes.append(code)
                values.append(v)
            }
        }
        guard kind == "EOF", updated == Set(linked.keys), seen == targets else { throw invalid }
        var result = Data()
        var cursor = 0
        for (range,bytes) in replacements {
            result.append(data[cursor..<range.lowerBound])
            result.append(bytes)
            cursor = range.upperBound
        }
        result.append(data[cursor...])
        return result
    }
}
