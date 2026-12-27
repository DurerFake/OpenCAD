import Foundation

extension Edit {
    var erasedIDs: [UInt64] {
        if let removal { return removal }
        return tool == .erase ? [id] : []
    }
}

extension Drawing {
    func erase(_ ids: [UInt64]) throws {
        let selected = Set(ids)
        let invalid = CADFailure(reason:"无法唯一识别同一标高的直线、圆、圆弧、平面样条或轻量多段线。")
        guard !selected.isEmpty, selected.count == ids.count, ids.count <= 10000,
              !selected.contains(0) else { throw invalid }
        var found = Set<UInt64>()
        var z: Double?
        for (i,line) in lines.enumerated() where selected.contains(line.id) {
            guard line.block == nil, supportsArray(line), line.a.z.isFinite,
                  z == nil || z == line.a.z else { throw invalid }
            z = line.a.z
            if !found.insert(line.id).inserted {
                guard i > 0, line.kind != "LINE", lines[i-1].id == line.id,
                      lines[i-1].kind == line.kind || polylines[line.id] != nil else { throw invalid }
            }
        }
        guard found == selected else { throw invalid }
        for fill in importedHatches where fill.original?.links.contains(where:selected.contains) == true {
            throw CADFailure(reason:"选择中有原图关联填充的边界，已保留整组对象。")
        }
        lines.removeAll { selected.contains($0.id) }
        for id in ids {
            splines.removeValue(forKey:id)
            polylines.removeValue(forKey:id)
            circles.removeValue(forKey:id)
            arcs.removeValue(forKey:id)
        }
    }
}

extension DWGLinePatch {
    // Run after all additions, edits and private block copies so that existing
    // entities can still be used as templates for independent copies.
    static func erasing(_ data: Data,targets: [UInt64:String]) throws -> Data {
        guard !targets.isEmpty else { return data }
        let invalid = CADFailure(reason:"无法确认 DWG 对象引用和索引安全。删除写回只支持部分 R2000 图纸，工作副本已保留。")
        guard targets.count <= 10000, data.starts(with:Data("AC1015".utf8)) else { throw invalid }
        let types: [String:UInt32] = ["LINE":0,"CIRCLE":1,"ARC":2,"LWPOLYLINE":3,"SPLINE":4]
        let items = try targets.sorted(by:{ $0.key < $1.key }).map { id,name in
            guard let kind = types[name] else { throw invalid }
            return OCRemoval(handle:id,kind:kind)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:url) }
        try data.write(to:url,options:.atomic)
        var storage: UnsafeMutablePointer<UInt8>?
        var length = 0
        let status = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            items.withUnsafeBufferPointer { list in
                oc_erase_dwg(url.path,bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count,
                             list.baseAddress,list.count,&storage,&length)
            }
        }
        guard status == 0, let storage else { throw invalid }
        return Data(bytesNoCopy:storage,count:length,deallocator:.free)
    }
}

/// Remove whole records without rewriting any surviving bytes. A reference to
/// a target anywhere in the input (including OBJECTS, XData and layouts) vetoes
/// the entire operation. Never remove a block definition or a paper-space entity.
enum DXFErase {
    static let invalid = CADFailure(reason:"无法确认待删除对象的引用、归属或附加数据安全，未生成副本。")

    static func patch(_ data: Data, targets: [UInt64:String]) throws -> Data {
        guard !targets.isEmpty else { return data }
        guard targets.count <= 10000, targets[0] == nil, !data.contains(0) else { throw invalid }
        var cursor = data.startIndex
        func read() throws -> String {
            guard cursor < data.endIndex else { throw invalid }
            let start = cursor
            let end = data[start...].firstIndex(of:10) ?? data.endIndex
            cursor = min(data.endIndex,end+1)
            return String(decoding:data[start..<end],as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        var section = "", kind = "", version = "", variable = ""
        var model: UInt64?, handle: UInt64?, owner: UInt64?
        var record = 0, handles = Set<UInt64>(), ranges = [Range<Int>]()
        var unsafe = false, hasLayer = false, modelSection = false
        var classes = [String]()
        let expected = ["LINE":["AcDbEntity","AcDbLine"],
                        "CIRCLE":["AcDbEntity","AcDbCircle"],
                        "ARC":["AcDbEntity","AcDbCircle","AcDbArc"],
                        "SPLINE":["AcDbEntity","AcDbSpline"],
                        "LWPOLYLINE":["AcDbEntity","AcDbPolyline"]]
        func finish(_ end: Int) throws {
            guard let id = handle, let target = targets[id] else { return }
            guard section == "ENTITIES", target == kind, expected[kind] == classes,
                  model != nil, owner == model, hasLayer, !unsafe else { throw invalid }
            ranges.append(record..<end)
        }
        while cursor < data.endIndex {
            let start = cursor
            guard let code = Int(try read()) else { throw invalid }
            let value = try read()
            if code == 0 {
                try finish(start)
                guard kind != "EOF" else { throw invalid }
                kind = value
                record = start
                handle = nil
                owner = nil
                unsafe = false
                hasLayer = false
                classes.removeAll(keepingCapacity:true)
                if kind == "ENDSEC" { section = "" }
                if kind == "ACAD_PROXY_ENTITY" || kind == "ACAD_PROXY_OBJECT" { throw invalid }
                continue
            }
            if kind == "SECTION" {
                // Only the first pair names the section. HEADER variables
                // such as $DIMSTYLE and $FINGERPRINTGUID also use code 2.
                guard code == 2, section.isEmpty, !value.isEmpty else { throw invalid }
                kind = ""
                section = value
                if value == "ENTITIES" {
                    guard !modelSection else { throw invalid }
                    modelSection = true
                }
            }
            if (320...369).contains(code) || (390...399).contains(code) || [480,481,1005].contains(code) {
                guard let ref = UInt64(value,radix:16), targets[ref] == nil else { throw invalid }
                if code == 330 && owner == nil { owner = ref }
                else { unsafe = true }
            }
            if section == "HEADER" {
                if code == 9 { variable = value }
                if variable == "$ACADVER" && code == 1 { version = value }
                if code == 5, let id = UInt64(value,radix:16), targets[id] != nil { throw invalid }
                continue
            }
            if code == 5 || code == 105 {
                guard let id = UInt64(value,radix:16), handles.insert(id).inserted else { throw invalid }
                if handle != nil {
                    if targets[id] != nil { throw invalid }
                    unsafe = true
                } else { handle = id }
            }
            if section == "TABLES", kind == "BLOCK_RECORD", code == 2, value.uppercased() == "*MODEL_SPACE" {
                guard model == nil, let handle, handle != 0 else { throw invalid }
                model = handle
            }
            if section == "ENTITIES" {
                if code == 100 { classes.append(value) }
                if code == 8 { hasLayer = !value.isEmpty }
                if code == 67 && value != "0" { unsafe = true }
                if code == 410 && value.uppercased() != "MODEL" { unsafe = true }
                if [66,102,105,360,999].contains(code) || (310...319).contains(code) || code >= 1000 { unsafe = true }
            }
        }
        guard kind == "EOF", section.isEmpty, ranges.count == targets.count,
              ["AC1015","AC1018","AC1021","AC1024","AC1027","AC1032"].contains(version) else { throw invalid }
        var output = Data()
        var from = data.startIndex
        for range in ranges {
            output.append(data[from..<range.lowerBound])
            from = range.upperBound
        }
        output.append(data[from...])
        return output
    }
}
