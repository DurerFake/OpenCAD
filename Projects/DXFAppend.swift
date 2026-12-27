import Foundation

/// Append native model-space geometry and validated geometric copies. Do not clone
/// reactors, extension dictionaries, XData, custom styles or paper-space data.
enum DXFAppend {
    struct Output {
        let data: Data
        let handles: [UInt64:UInt64]
    }

    static func write(_ data: Data, additions: [Segment], parents: [UInt64:UInt64],
                      paths: [UInt64:Polyline] = [:], circles: [UInt64:CADCircle] = [:],
                      arcs: [UInt64:CADArc] = [:],
                      splines: [UInt64:CADSpline] = [:],
                      created: Set<UInt64> = [], newLayers: Set<String> = [],
                      inserts: [UInt64:BlockInstance] = [:]) throws -> Output {
        if additions.isEmpty && inserts.isEmpty { return Output(data:data,handles:[:]) }
        let invalid = CADFailure(reason:"无法确认图元属性、模型空间或新编号安全，未导出副本。")
        guard additions.count <= 10000, !data.contains(0) else { throw invalid }
        var index = data.startIndex
        func read() throws -> Range<Int> {
            guard index < data.endIndex else { throw invalid }
            let start = index
            let end = data[index...].firstIndex(of:10) ?? data.endIndex
            index = min(end+1,data.endIndex)
            return start..<(end > start && data[end-1] == 13 ? end-1 : end)
        }
        func text(_ range: Range<Int>) -> String {
            String(decoding:data[range],as:UTF8.self).trimmingCharacters(in:.whitespaces)
        }
        var section = "", record = "", variable = ""
        var version = ""
        var layerNames = Set<String>()
        var seed: Range<Int>?
        var boundary: Int?
        var owner: UInt64?
        var used = Set<UInt64>()
        var maximum: UInt64 = 0
        var blockHandle: UInt64?
        var codes = [Int]()
        var values = [String]()
        let updates = Set(inserts.keys).subtracting(parents.keys)
        let needed = Set(parents.values).union(updates)
        var references = [UInt64:DXFInsert]()
        var geometryStart: Int?
        var sources = [UInt64:(UInt64,String)]()
        let copyable: Set<String> = ["LINE","ARC","CIRCLE","LWPOLYLINE","INSERT","SPLINE"]
        func finish(_ end: Int) throws {
            guard copyable.contains(record), section == "ENTITIES",
                  let pos = codes.firstIndex(of:5), let id = UInt64(values[pos],radix:16),
                  needed.contains(id) else { return }
            guard codes.starts(with:[5,330,100,8,100]),
                  values[2] == "AcDbEntity",
                  let space = UInt64(values[1],radix:16),
                  values[3].utf8.allSatisfy({ $0 >= 32 && $0 < 127 }) else { throw invalid }
            let fields = Array(codes.dropFirst(5))
            switch record {
            case "INSERT":
                guard let geometryStart else { throw invalid }
                references[id] = try DXFInsert(codes:codes,values:values,range:geometryStart..<end)
            case "LINE":
                guard values[4] == "AcDbLine", fields == [10,20,30,11,21,31] else { throw invalid }
            case "CIRCLE":
                guard values[4] == "AcDbCircle", fields == [10,20,30,40] else { throw invalid }
            case "ARC":
                guard values[4] == "AcDbCircle", fields == [10,20,30,40,100,50,51],
                      values[9] == "AcDbArc" else { throw invalid }
            case "SPLINE":
                guard values[4] == "AcDbSpline",
                      fields.allSatisfy({ [210,220,230,70,71,72,73,74,42,43,44,40,41,10,20,30].contains($0) })
                else { throw invalid }
            case "LWPOLYLINE":
                guard values[4] == "AcDbPolyline", fields.starts(with:[90,70]),
                      values[6] == "0" || values[6] == "1",
                      let n = Int(values[5]), n >= 2,
                      fields.filter({ $0 == 10 }).count == n, fields.filter({ $0 == 20 }).count == n,
                      fields.dropFirst(2).allSatisfy({ [10,20,38,40,41,42,43].contains($0) }) else { throw invalid }
            default: throw invalid
            }
            sources[id] = (space,record)
        }
        while index < data.endIndex {
            let start = index
            guard let code = Int(text(try read())) else { throw invalid }
            let range = try read()
            let v = text(range)
            if code == 0 {
                try finish(start)
                geometryStart = nil
                codes.removeAll(keepingCapacity:true)
                values.removeAll(keepingCapacity:true)
                blockHandle = nil
                variable = ""
                record = v
                if v == "ENDSEC" {
                    if section == "ENTITIES" {
                        guard boundary == nil else { throw invalid }
                        boundary = start
                    }
                    section = ""
                }
                continue
            }
            if record == "SECTION", code == 2, section.isEmpty { section = v }
            if section == "HEADER", code == 9 { variable = v }
            if section == "HEADER", variable == "$ACADVER", code == 1 { version = v }
            if section == "TABLES", record == "LAYER", code == 2 { layerNames.insert(v) }
            if code == 5 || code == 105 {
                if section == "HEADER" {
                    if variable == "$HANDSEED" && code == 5 {
                        guard seed == nil else { throw invalid }
                        seed = range
                    }
                } else {
                    guard let handle = UInt64(v,radix:16), used.insert(handle).inserted else { throw invalid }
                    maximum = max(maximum,handle)
                    if record == "BLOCK_RECORD" { blockHandle = handle }
                }
            }
            if (320...369).contains(code) || (390...399).contains(code) || code == 1005 || code == 480 || code == 481 {
                guard let reference = UInt64(v,radix:16) else { throw invalid }
                maximum = max(maximum,reference)
            }
            if section == "TABLES", record == "BLOCK_RECORD", code == 2, v.uppercased() == "*MODEL_SPACE" {
                guard owner == nil, let blockHandle else { throw invalid }
                owner = blockHandle
            }
            if section == "ENTITIES", copyable.contains(record), !needed.isEmpty {
                guard codes.count < 600010 else { throw invalid }
                if record == "INSERT", code == 10 { geometryStart = start }
                codes.append(code)
                values.append(v)
            }
        }
        guard ["AC1015","AC1018","AC1021","AC1024","AC1027","AC1032"].contains(version),
              let owner, let boundary, let seed, seed.upperBound < boundary, record == "EOF",
              var handle = UInt64(text(seed),radix:16), handle > maximum,
              handle < UInt64(UInt32.max)-UInt64(additions.count) else { throw invalid }
        let eol = data[seed.upperBound] == 13 ? "\r\n" : "\n"
        var records = Data()
        var handles = [UInt64:UInt64]()
        for line in additions {
            guard handles[line.id] == nil, !used.contains(line.id), (line.block == nil || inserts[line.id] != nil),
                  layerNames.contains(line.layer) || newLayers.contains(line.layer),
                  PropertyChange.validName(line.layer),
                  version >= "AC1021" || line.layer.utf8.allSatisfy({ $0 < 127 }) else { throw invalid }
            let kind: String
            if inserts[line.id] != nil { kind = "INSERT" }
            else if splines[line.id] != nil { kind = "SPLINE" }
            else if paths[line.id] != nil { kind = "LWPOLYLINE" }
            else if arcs[line.id] != nil { kind = "ARC" }
            else if circles[line.id] != nil { kind = "CIRCLE" }
            else { kind = "LINE" }
            if let parent = parents[line.id] {
                guard let (space,type) = sources[parent], space == owner, type == kind,
                      kind != "LINE" || line.kind == "LINE" else { throw invalid }
            } else if !created.contains(line.id) { throw invalid }
            let header = ["  0",kind,"  5",String(handle,radix:16,uppercase:true),
                          "330",String(owner,radix:16,uppercase:true),"100","AcDbEntity","  8",line.layer]
            records.append(contentsOf:(header.joined(separator:eol)+eol).utf8)
            func write(_ fields: [String]) {
                records.append(contentsOf:(fields.joined(separator:eol)+eol).utf8)
            }
            if let insert = inserts[line.id] {
                guard let parent = parents[line.id], let source = references[parent] else { throw invalid }
                write(["100","AcDbBlockReference","  2",source.name])
                write(try source.geometry(insert))
            } else if let spline = splines[line.id] {
                try spline.validate()
                guard line.kind == spline.segmentKind, spline.layer == line.layer else { throw invalid }
                write(["100","AcDbSpline","210","0","220","0","230","1",
                       " 70",String((spline.weights == nil ? 8 : 12) | (spline.topology ?? 0))," 71",String(spline.degree),
                       " 72",String(spline.knots.count)," 73",String(spline.controls.count),
                       " 74","0"," 42","1e-7"," 43","1e-7"])
                for t in spline.knots { write([" 40",String(t)]) }
                for w in spline.weights ?? [] { write([" 41",String(w)]) }
                for p in spline.controls {
                    write([" 10",String(p.x)," 20",String(p.y)," 30",String(p.z)])
                }
            } else if let p = paths[line.id] {
                guard p.id == line.id, p.layer == line.layer, p.z.isFinite,
                      (2...100000).contains(p.vertices.count) else { throw invalid }
                write(["100","AcDbPolyline"," 90",String(p.vertices.count)," 70",p.closed ? "1" : "0"])
                if p.z != 0 { write([" 38",String(p.z)]) }
                for v in p.vertices {
                    guard v.point.x.isFinite, v.point.y.isFinite, v.start.isFinite, v.end.isFinite,
                          v.start >= 0, v.end >= 0, v.bulge.isFinite else { throw invalid }
                    write([" 10",String(v.point.x)," 20",String(v.point.y)," 40",String(v.start),
                           " 41",String(v.end)," 42",String(v.bulge)])
                }
            } else if let arc = arcs[line.id] {
                guard line.kind == "ARC", arc.radius.isFinite, arc.radius > 0,
                      arc.sweep > 0, (0..<3).allSatisfy({ arc.center[$0].isFinite }) else { throw invalid }
                write(["100","AcDbCircle"," 10",String(arc.center.x)," 20",String(arc.center.y),
                       " 30",String(arc.center.z)," 40",String(arc.radius),
                       "100","AcDbArc"," 50",String(arc.start * 180 / .pi)," 51",String(arc.end * 180 / .pi)])
            } else if let c = circles[line.id] {
                guard line.kind == "CIRCLE", c.radius > 0, c.radius.isFinite,
                      (0..<3).allSatisfy({ c.center[$0].isFinite }) else { throw invalid }
                write(["100","AcDbCircle"," 10",String(c.center.x)," 20",String(c.center.y),
                       " 30",String(c.center.z)," 40",String(c.radius)])
            } else {
                guard line.kind == "LINE", line.a.z == line.b.z, line.a != line.b,
                      (0..<3).allSatisfy({ line.a[$0].isFinite && line.b[$0].isFinite }) else { throw invalid }
                write(["100","AcDbLine"," 10",String(line.a.x)," 20",String(line.a.y)," 30",String(line.a.z),
                       " 11",String(line.b.x)," 21",String(line.b.y)," 31",String(line.b.z)])
            }
            handles[line.id] = handle
            handle += 1
        }
        var result = Data(data[..<seed.lowerBound])
        result.append(contentsOf:String(handle,radix:16,uppercase:true).utf8)
        var cursor = seed.upperBound
        let replacements = try updates.map { id -> (Range<Int>,String) in
            guard let source = references[id], let insert = inserts[id],
                  sources[id]?.0 == owner else { throw invalid }
            return (source.range,try source.geometry(insert).joined(separator:eol)+eol)
        }
        for (range,value) in replacements.sorted(by:{ $0.0.lowerBound < $1.0.lowerBound }) {
            guard range.lowerBound >= cursor, range.upperBound <= boundary else { throw invalid }
            result.append(data[cursor..<range.lowerBound])
            result.append(contentsOf:value.utf8)
            cursor = range.upperBound
        }
        result.append(data[cursor..<boundary])
        result.append(records)
        result.append(data[boundary...])
        return Output(data:result,handles:handles)
    }
}
