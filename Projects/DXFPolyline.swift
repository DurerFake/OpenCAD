import Foundation

// Replace the geometry tail of simple model-space LWPOLYLINE records only.
// Preserve the handle, owner, layer and every other object byte-for-byte.
enum DXFPolyline {
    static func patch(_ data: Data, shapes: [UInt64:Polyline]) throws -> Data {
        guard !shapes.isEmpty else { return data }
        let invalid = CADFailure(reason:"多段线包含引用、特殊属性或不支持的记录，无法安全写回。")
        guard !data.contains(0) else { throw invalid }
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
        func close(_ end: Int) throws {
            guard section == "ENTITIES", kind == "LWPOLYLINE", let h = codes.firstIndex(of:5),
                  let id = UInt64(values[h],radix:16), let p = shapes[id] else { return }
            guard seen.insert(id).inserted, p.id == id, p.z == 0,
                  codes.starts(with:[5,330,100,8,100,90,70]),
                  let owner, UInt64(values[1],radix:16) == owner,
                  values[2] == "AcDbEntity", values[3] == p.layer, values[4] == "AcDbPolyline",
                  let n = Int(values[5]), n >= 2, n <= 100000,
                  ["0","1"].contains(values[6]), geometryStart > 0 else { throw invalid }
            var cursor = 7
            for _ in 0..<n {
                guard cursor+1 < codes.count, codes[cursor] == 10, codes[cursor+1] == 20 else { throw invalid }
                cursor += 2
                for code in [40,41,42] where cursor < codes.count && codes[cursor] == code { cursor += 1 }
            }
            guard cursor == codes.count else { throw invalid }
            let eol = data[geometryStart-1] == 10 && geometryStart > 1 && data[geometryStart-2] == 13 ? "\r\n" : "\n"
            var text = " 90\(eol)\(p.vertices.count)\(eol) 70\(eol)\(p.closed ? 1 : 0)\(eol)"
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
                guard let ref = UInt64(v,radix:16), shapes[ref] == nil else { throw invalid }
            }
            if (code == 5 || code == 105), let id = UInt64(v,radix:16), shapes[id] != nil,
               !(section == "ENTITIES" && kind == "LWPOLYLINE" && code == 5) { throw invalid }
            if section == "ENTITIES", kind == "LWPOLYLINE" {
                guard codes.count < 500010 else { throw invalid }
                if code == 90 { geometryStart = start }
                codes.append(code)
                values.append(v)
            }
        }
        guard kind == "EOF", seen == Set(shapes.keys) else { throw invalid }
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
