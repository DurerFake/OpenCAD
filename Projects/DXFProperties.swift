import Foundation

/// Apply disjoint byte edits to the layer table and AcDbEntity headers.
/// All geometry, object dictionaries, blocks and unknown records stay opaque.
enum DXFProperties {
    private struct Field {
        let code: Int
        let text: String
        let value: Range<Int>
        let whole: Range<Int>
    }

    static func patch(_ data: Data, scene: Drawing, changes: [PropertyChange],
                      handles: [UInt64:UInt64]) throws -> Data {
        guard !changes.isEmpty else { return data }
        let invalid = CADFailure(reason:"无法验证 DXF 图层表、颜色或对象引用，已保留本机属性。")
        guard !data.contains(0) else { throw invalid }
        let created = changes.filter { $0.create }.map { $0.layer }
        var layers = Set(changes.filter { $0.object == nil }.map { $0.layer }).subtracting(created)
        let ids = Set(changes.compactMap { $0.object })
        var objects = [UInt64:Segment]()
        for line in scene.lines where ids.contains(line.id) {
            guard scene.supportsProperties(line) else { throw invalid }
            objects[handles[line.id] ?? line.id] = line
        }
        guard objects.count == ids.count else { throw invalid }

        var cursor = data.startIndex
        func row() throws -> Range<Int> {
            guard cursor < data.endIndex else { throw invalid }
            let start = cursor
            let end = data[start...].firstIndex(of:10) ?? data.endIndex
            cursor = min(end+1,data.endIndex)
            return start..<(end > start && data[end-1] == 13 ? end-1 : end)
        }
        func text(_ range: Range<Int>) -> String {
            String(decoding:data[range],as:UTF8.self).trimmingCharacters(in:.whitespaces)
        }
        var edits = [(Range<Int>,String)]()
        var section = "", kind = "", variable = "", version = ""
        var fields = [Field]()
        var seed: Field?, count: Field?, table: String?, tableEnd: Int?, owner: String?
        var inLayers = false
        var names = Set<String>()
        var maximum: UInt64 = 0
        var used = Set<UInt64>()
        var plot: String?
        func one(_ code: Int) throws -> Field {
            let matches = fields.filter { $0.code == code }
            guard matches.count == 1, let field = matches.first else { throw invalid }
            return field
        }
        func newline(_ field: Field) -> String {
            field.value.upperBound < data.endIndex && data[field.value.upperBound] == 13 ? "\r\n" : "\n"
        }
        func color(_ rgb: UInt32?, after anchor: Field, entity: Bool) throws {
            guard !fields.contains(where:{ $0.code == 430 || $0.code == 102 }) else { throw invalid }
            for code in entity ? [62,420] : [420] {
                let matches = fields.filter { $0.code == code }
                guard matches.count <= 1 else { throw invalid }
                if let field = matches.first { edits.append((field.whole,"")) }
            }
            if let rgb {
                let end = anchor.whole.upperBound
                let eol = newline(anchor)
                edits.append((end..<end,"420\(eol)\(rgb)\(eol)"))
            }
        }
        func finish() throws {
            if section == "TABLES" {
                if kind == "TABLE", try one(2).text == "LAYER" {
                    guard table == nil else { throw invalid }
                    table = try one(5).text
                    count = try one(70)
                    inLayers = true
                } else if kind == "ENDTAB", inLayers {
                    inLayers = false
                } else if kind == "BLOCK_RECORD", try one(2).text.uppercased() == "*MODEL_SPACE" {
                    guard owner == nil else { throw invalid }
                    owner = try one(5).text
                } else if kind == "LAYER" {
                    let name = try one(2).text
                    guard inLayers, try one(330).text == table, names.insert(name.uppercased()).inserted else { throw invalid }
                    if name == "0" { plot = try one(390).text }
                    guard layers.remove(name) != nil else { return }
                    let flags = try one(70)
                    guard let bits = Int(flags.text), bits >= 0, bits & 16 == 0,
                          let info = scene.layerInfo[name], let prior = scene.baseLayerInfo[name] else { throw invalid }
                    if info.locked != prior.locked {
                        edits.append((flags.value,String(info.locked ? bits | 4 : bits & ~4)))
                    }
                    if info.rgb != prior.rgb { try color(info.rgb,after:one(62),entity:false) }
                }
            }
            guard section == "ENTITIES", let handle = fields.first(where:{ $0.code == 5 }),
                  let id = UInt64(handle.text,radix:16), let line = objects.removeValue(forKey:id) else { return }
            let expected = scene.polylines[line.id] == nil ? line.kind : "LWPOLYLINE"
            guard kind == expected, let owner, try one(330).text == owner,
                  fields.first(where:{ $0.code == 100 })?.text == "AcDbEntity",
                  !fields.contains(where:{ $0.code == 67 && $0.text != "0" }),
                  names.contains(line.layer.uppercased()) || created.contains(line.layer),
                  PropertyChange.validName(line.layer) else { throw invalid }
            let layer = try one(8)
            if layer.text != line.layer { edits.append((layer.value,line.layer)) }
            try color(line.rgb,after:layer,entity:true)
        }
        while cursor < data.endIndex {
            let start = cursor
            guard let code = Int(text(try row())) else { throw invalid }
            let range = try row()
            let v = text(range)
            if code == 0 {
                try finish()
                // The next record starts here. Insert before ENDTAB, not at
                // the point where processing that record later completes.
                if v == "ENDTAB", inLayers { tableEnd = start }
                fields.removeAll(keepingCapacity:true)
                if kind == "ENDSEC" { section = "" }
                kind = v
                variable = ""
                continue
            }
            let field = Field(code:code,text:v,value:range,whole:start..<cursor)
            if kind == "SECTION", code == 2, section.isEmpty { section = v }
            if section == "HEADER" {
                if code == 9 { variable = v }
                if variable == "$ACADVER", code == 1 { version = v }
                if variable == "$HANDSEED", code == 5 {
                    guard seed == nil else { throw invalid }
                    seed = field
                }
            } else if code == 5 || code == 105 {
                guard let h = UInt64(v,radix:16), used.insert(h).inserted else { throw invalid }
                maximum = max(maximum,h)
            } else if (320...369).contains(code) || (390...399).contains(code) || [480,481,1005].contains(code) {
                guard let h = UInt64(v,radix:16) else { throw invalid }
                maximum = max(maximum,h)
            }
            if section == "TABLES" || section == "ENTITIES" {
                guard fields.count < 600100 else { throw invalid }
                fields.append(field)
            }
        }
        guard kind == "EOF", ["AC1021","AC1024","AC1027","AC1032"].contains(version),
              layers.isEmpty, objects.isEmpty, let tableEnd, let table, let count,
              Int(count.text) == names.count else { throw invalid }
        if !created.isEmpty {
            guard let seed, var handle = UInt64(seed.text,radix:16), handle > maximum,
                  handle < UInt64(UInt32.max)-UInt64(created.count), names.count + created.count <= 32767,
                  let plot, UInt64(plot,radix:16) != nil else { throw invalid }
            let eol = newline(count)
            var records = ""
            for name in created {
                guard PropertyChange.validName(name), let info = scene.layerInfo[name],
                      names.insert(name.uppercased()).inserted else { throw invalid }
                let pairs = ["  0","LAYER","  5",String(handle,radix:16,uppercase:true),"330",table,
                             "100","AcDbSymbolTableRecord","100","AcDbLayerTableRecord","  2",name,
                             " 70",info.locked ? "4" : "0"," 62","7","420",String(info.rgb),
                             "  6","Continuous","370","-3","390",plot]
                records += pairs.joined(separator:eol)+eol
                handle += 1
            }
            edits.append((tableEnd..<tableEnd,records))
            edits.append((count.value,String(names.count)))
            edits.append((seed.value,String(handle,radix:16,uppercase:true)))
        }
        var output = Data()
        cursor = data.startIndex
        for (r,value) in edits.sorted(by:{ ($0.0.lowerBound,$0.0.upperBound) < ($1.0.lowerBound,$1.0.upperBound) }) {
            guard r.lowerBound >= cursor else { throw invalid }
            output.append(data[cursor..<r.lowerBound])
            output.append(contentsOf:value.utf8)
            cursor = r.upperBound
        }
        output.append(data[cursor...])
        return output
    }
}
