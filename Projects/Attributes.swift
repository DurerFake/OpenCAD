import Foundation

struct AttributeChange: Codable {
    let id: UInt64
    let owner: UInt64
    let tag: String
    let value: String

    static let invalid = CADFailure(reason:"文字或属性归属、文字编码或附加数据无法安全核对，未写入副本。")

    static func valid(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 255 &&
        text == text.trimmingCharacters(in:.whitespacesAndNewlines) &&
        text.rangeOfCharacter(from:CharacterSet.controlCharacters.union(.newlines)) == nil &&
        !text.contains("\\") && !text.contains("%<") && !text.contains("%%")
    }

    func apply(_ drawing: Drawing) throws {
        guard id != 0, owner != 0, Self.valid(value) else { throw Self.invalid }
        var found = false
        for i in drawing.labels.indices where drawing.labels[i].attributeID == id {
            let label = drawing.labels[i]
            guard label.attributeTag == tag, let index = label.block,
                  drawing.blocks[index].reference == owner,
                  drawing.editable(label.layer,block:index) else { throw Self.invalid }
            drawing.labels[i].text = value
            found = true
        }
        if !found { throw Self.invalid }
    }

    // Replace only group 1 of standard TEXT or single-line ATTRIB records. A DXF
    // owner can be the model space rather than the enclosing INSERT, so
    // validate the sequence as well as the handle and attribute name.
    static func patch(_ data: Data,changes: [UInt64:AttributeChange],labels: [UInt64:TextChange] = [:]) throws -> Data {
        guard !changes.isEmpty || !labels.isEmpty else { return data }
        guard Set(changes.keys).isDisjoint(with:labels.keys) else { throw invalid }
        guard !data.contains(0) else { throw invalid }
        var cursor = data.startIndex
        func read() throws -> Range<Int> {
            guard cursor < data.endIndex else { throw invalid }
            let start = cursor
            let end = data[cursor...].firstIndex(of:10) ?? data.endIndex
            cursor = min(end+1,data.endIndex)
            return start..<(end > start && data[end-1] == 13 ? end-1 : end)
        }
        func text(_ r: Range<Int>) -> String {
            String(decoding:data[r],as:UTF8.self).trimmingCharacters(in:.whitespaces)
        }
        var section = "", kind = "", version = "", variable = ""
        var page = -1
        var parent: UInt64?, id: UInt64?, tag: String?, value: Range<Int>?
        var flags: Int?, opaque = false, single = false
        var multi = false, start: Int?, last: Int?
        var chunks = Data()
        var found = Set<UInt64>()
        var edits = [(Range<Int>,Data)]()
        func finish() throws {
            if kind == "INSERT" { parent = id }
            else if kind != "ATTRIB" { parent = nil }
            guard let id else { return }
            if let change = labels[id] {
                if kind == "MTEXT" {
                    guard section == "ENTITIES", multi, !opaque, let start, let value,
                          found.insert(id).inserted, MText.valid(change.before),
                          let decoded = CADText.decode(chunks,page:version >= "AC1021" ? 0 : page),
                          decoded.replacingOccurrences(of:"\\P",with:"\n") == change.before else { throw TextChange.invalid }
                    let eol = Data((value.upperBound < data.endIndex && data[value.upperBound] == 13 ? "\r\n" : "\n").utf8)
                    edits.append((start..<value.upperBound,try MText.dxf(change.value,modern:version >= "AC1021",page:page,eol:eol)))
                    return
                }
                guard kind == "TEXT", section == "ENTITIES", single, !opaque, let value,
                      found.insert(id).inserted, AttributeChange.valid(change.value),
                      CADText.decode(Data(data[value]),page:version >= "AC1021" ? 0 : page) == change.before
                else { throw TextChange.invalid }
                let encoded = version >= "AC1021" ? Data(change.value.utf8) : try CADText.legacy(change.value,page:page)
                edits.append((value,encoded))
                return
            }
            guard let change = changes[id] else { return }
            guard kind == "ATTRIB", section == "BLOCKS" || section == "ENTITIES",
                  parent == change.owner, single, !opaque, tag == change.tag,
                  let flags, flags & 3 == 0, let value, found.insert(id).inserted else { throw invalid }
            let encoded = version >= "AC1021" ? Data(change.value.utf8) : try CADText.legacy(change.value,page:page)
            edits.append((value,encoded))
        }
        while cursor < data.endIndex {
            let lineStart = cursor
            guard let code = Int(text(try read())) else { throw invalid }
            let range = try read()
            let v = text(range)
            if code == 0 {
                try finish()
                kind = v
                if v == "ENDSEC" { section = "" }
                multi = false; start = nil; last = nil; chunks.removeAll(keepingCapacity:true)
                id = nil; tag = nil; value = nil; flags = nil; single = false; opaque = false
                continue
            }
            if kind == "SECTION", code == 2, section.isEmpty { section = v }
            if section == "HEADER" {
                if code == 9 { variable = v }
                if variable == "$ACADVER", code == 1 { version = v }
                if variable == "$DWGCODEPAGE", code == 3 { page = CADText.page(v) }
                continue
            }
            if code == 5 {
                if id != nil { opaque = true }
                id = UInt64(v,radix:16)
            }
            if !labels.isEmpty, (320...369).contains(code) || (390...399).contains(code) || [480,481,1005].contains(code),
               let ref = UInt64(v,radix:16), labels[ref] != nil { throw TextChange.invalid }
            if kind == "MTEXT" {
                switch code {
                case 1,3:
                    if value != nil || (last != nil && last != lineStart) || chunks.count + range.count > 65536 {
                        opaque = true
                    } else {
                        start = start ?? lineStart
                        chunks.append(data[range])
                        last = cursor
                        if code == 1 { value = range }
                    }
                case 100:
                    if v == "AcDbMText" { multi = true }
                    else if v != "AcDbEntity" { opaque = true }
                case 67,75...79,101,102,360,1000...1071: opaque = true
                default: break
                }
                continue
            }
            guard kind == "ATTRIB" || kind == "TEXT" else { continue }
            if kind == "TEXT" && [2,3,67,70,360].contains(code) { opaque = true }
            switch code {
            case 1:
                if value != nil || v.contains("%<") { opaque = true }
                value = range
            case 2:
                if tag != nil { opaque = true }
                tag = CADText.decode(Data(data[range]),page:version >= "AC1021" ? 0 : page)
            case 70:
                if flags != nil { opaque = true }
                flags = Int(v)
            case 100:
                if v == (kind == "TEXT" ? "AcDbText" : "AcDbAttribute") { single = true }
                if v == "AcDbMText" { opaque = true }
            case 101,102,1000...1071: opaque = true
            default: break
            }
        }
        guard kind == "EOF", found.count == changes.count + labels.count,
              ["AC1015","AC1018","AC1021","AC1024","AC1027","AC1032"].contains(version) else { throw invalid }
        var result = Data()
        cursor = data.startIndex
        for (range,replacement) in edits {
            result.append(data[cursor..<range.lowerBound])
            result.append(replacement)
            cursor = range.upperBound
        }
        result.append(data[cursor...])
        return result
    }
}
