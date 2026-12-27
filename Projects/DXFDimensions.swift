import Foundation

/// Explicit non-associative DXF copy. Never edits or flattens the local links.
struct DXFDimensions {
    typealias Point = SIMD3<Double>
    static let invalid = CADFailure(reason:"无法确认 DXF 尺寸记录、样式或匿名图块完整，未生成副本。")
    private(set) var edges = [UInt64]()
    private(set) var labels = 0

    private struct FileIndex {
        let version: String, model: String, table: String, eol: String
        let seed: Range<Int>, count: Range<Int>, tableEnd: Int, blocksEnd: Int, entitiesEnd: Int
        let next: UInt64, records: Int
        var names: Set<String>

        init(_ data: Data) throws {
            guard !data.contains(0) else { throw invalid }
            var cursor = data.startIndex
            func read() throws -> Range<Int> {
                guard cursor < data.endIndex else { throw invalid }
                let start = cursor
                let end = data[start...].firstIndex(of:10) ?? data.endIndex
                cursor = min(end+1,data.endIndex)
                return start..<(end > start && data[end-1] == 13 ? end-1 : end)
            }
            func text(_ range: Range<Int>) -> String {
                String(decoding:data[range],as:UTF8.self).trimmingCharacters(in:.whitespaces)
            }
            var section = "", row = "", variable = "", current = "", version = ""
            var blockTable = false, dimStyle = false, textStyle = false
            var seed: Range<Int>?, count: Range<Int>?, tableEnd: Int?, blocksEnd: Int?, entitiesEnd: Int?
            var names = Set<String>(), used = Set<UInt64>()
            var maximum: UInt64 = 0
            var table: String?, model: String?
            while cursor < data.endIndex {
                let start = cursor
                guard let code = Int(text(try read())) else { throw invalid }
                let range = try read()
                let value = text(range)
                if code == 0 {
                    if value == "ENDTAB", blockTable { tableEnd = start; blockTable = false }
                    if value == "ENDSEC" {
                        if section == "BLOCKS" { guard blocksEnd == nil else { throw invalid }; blocksEnd = start }
                        if section == "ENTITIES" { guard entitiesEnd == nil else { throw invalid }; entitiesEnd = start }
                        section = ""
                    }
                    row = value
                    current = ""
                    continue
                }
                if row == "SECTION", code == 2, section.isEmpty { section = value }
                if section == "HEADER" {
                    if code == 9 { variable = value }
                    if code == 1 && variable == "$ACADVER" { version = value }
                    if code == 5 && variable == "$HANDSEED" {
                        guard seed == nil else { throw invalid }
                        seed = range
                    }
                    continue
                }
                if code == 5 || code == 105 || (320...369).contains(code) || (390...399).contains(code) ||
                    code == 1005 || code == 480 || code == 481 {
                    guard let id = UInt64(value,radix:16) else { throw invalid }
                    if code == 5 || code == 105 {
                        guard id != 0, used.insert(id).inserted else { throw invalid }
                        current = value
                    }
                    maximum = max(maximum,id)
                }
                guard section == "TABLES" else { continue }
                if row == "TABLE" {
                    if code == 2 && value == "BLOCK_RECORD" {
                        guard tableEnd == nil else { throw invalid }
                        blockTable = true
                    }
                    if blockTable && code == 5 { table = value }
                    if blockTable && code == 70 { count = range }
                }
                if row == "DIMSTYLE", code == 2, value.uppercased() == "STANDARD" { dimStyle = true }
                if row == "STYLE", code == 2, value.uppercased() == "STANDARD" { textStyle = true }
                if row == "BLOCK_RECORD", code == 2 {
                    guard blockTable, !current.isEmpty, names.insert(value.uppercased()).inserted else { throw invalid }
                    if value.uppercased() == "*MODEL_SPACE" { model = current }
                }
            }
            guard ["AC1015","AC1018","AC1021","AC1024","AC1027","AC1032"].contains(version),
                  dimStyle, textStyle, let model, let table, let seed, let count, let tableEnd, let blocksEnd,
                  let entitiesEnd, seed.upperBound < count.lowerBound, count.upperBound < tableEnd,
                  tableEnd < blocksEnd, blocksEnd < entitiesEnd,
                  let n = UInt64(text(seed),radix:16), n > maximum, n < UInt64(UInt32.max),
                  let records = Int(text(count)), records >= 0, records <= 32767 else { throw invalid }
            self.model = model
            self.table = table
            self.seed = seed
            self.count = count
            self.tableEnd = tableEnd
            self.blocksEnd = blocksEnd
            self.entitiesEnd = entitiesEnd
            self.version = version
            self.names = names
            self.records = max(records,names.count)
            next = n
            eol = data[seed.upperBound] == 13 ? "\r\n" : "\n"
        }
    }

    private static func literal(_ text: String) throws -> String {
        guard !text.contains("%%"), !text.contains("<>"), !text.contains("[]"),
              text == text.trimmingCharacters(in:.whitespacesAndNewlines),
              text.unicodeScalars.allSatisfy({ $0.value >= 32 && !#"\{}^"#.unicodeScalars.contains($0) }) else {
            throw invalid
        }
        let encoded = text.utf16.map { $0 < 127 ? String(UnicodeScalar($0)!) : String(format:"\\U+%04X",Int($0)) }.joined()
        guard encoded.utf8.count <= 240 else { throw invalid }
        return encoded
    }

    mutating func patch(_ data: Data,scene: Drawing) throws -> Data {
        guard !scene.dimensions.isEmpty else { return data }
        let failure = Self.invalid
        guard scene.omissions.isEmpty, scene.invisibleCount == 0 else { throw failure }
        let file = try FileIndex(data)
        let total = scene.dimensions.values.reduce(0) { $0+$1.count }
        guard total <= 10000, file.records+total <= 32767 else { throw failure }
        var sources = [UInt64:Segment]()
        for line in scene.lines where scene.dimensions[line.id] != nil && line.kind != "LOCAL_DIMENSION" &&
            line.block == nil && sources[line.id] == nil { sources[line.id] = line }
        var next = file.next
        func hex(_ n: UInt64) -> String { String(n,radix:16,uppercase:true) }
        func allocate() throws -> String {
            guard next < UInt64(UInt32.max), next-file.next < 100000 else { throw failure }
            defer { next += 1 }
            return hex(next)
        }
        let newline = file.eol
        func tag(_ code: Int,_ value: String) -> String {
            String(format:"%3d",code)+newline+value+newline
        }
        func point(_ code: Int,_ p: Point) -> String {
            tag(code,String(p.x))+tag(code+10,String(p.y))+tag(code+20,String(p.z))
        }
        func entity(_ kind: String,_ owner: String,_ layer: String) throws -> String {
            let id = try allocate()
            return tag(0,kind)+tag(5,id)+tag(330,owner)+tag(100,"AcDbEntity")+tag(8,layer)
        }
        var entries = "", bodies = "", entities = ""
        var number = 0
        for (id,group) in scene.dimensions.sorted(by:{ $0.key < $1.key }) {
            guard let line = sources[id], line.a.z == 0, line.b.z == 0,
                  line.layer.utf8.allSatisfy({ $0 >= 32 && $0 < 127 }) else { throw failure }
            let curve = CurveEdit(in:scene,id:id)
            for (_,style) in group.sorted(by:{ $0.key < $1.key }) {
                let (picture,label) = try style.geometry(line,curve:curve)
                let text = try Self.literal(label.text)
                let record = try allocate()
                repeat { number += 1 } while file.names.contains("*D\(number)")
                let name = "*D\(number)"
                entries += tag(0,"BLOCK_RECORD")+tag(5,record)+tag(330,file.table)
                entries += tag(100,"AcDbSymbolTableRecord")+tag(100,"AcDbBlockTableRecord")+tag(2,name)
                if file.version >= "AC1021" { entries += tag(70,"0")+tag(280,"1")+tag(281,"0") }
                bodies += try entity("BLOCK",record,"0")
                bodies += tag(100,"AcDbBlockBegin")+tag(2,name)+tag(70,"1")+point(10,.zero)+tag(3,name)+tag(1,"")
                for edge in picture {
                    edges.append(next)
                    bodies += try entity("LINE",record,"0")
                    bodies += tag(100,"AcDbLine")+point(10,edge.a)+point(11,edge.b)
                }
                labels += 1
                bodies += try entity("MTEXT",record,"0")
                bodies += tag(100,"AcDbMText")+point(10,label.position)+tag(40,String(label.height))
                bodies += tag(71,"5")+tag(1,text)+tag(7,"Standard")
                bodies += point(11,Point(cos(label.angle),sin(label.angle),0))
                bodies += try entity("ENDBLK",record,"0")
                bodies += tag(100,"AcDbBlockEnd")

                let type: Int, definition: Point
                var detail = ""
                switch style.axis {
                case .ordinateX,.ordinateY:
                    let origin = style.datum ?? .zero
                    definition = Point(origin.x,origin.y,0)
                    type = 6 + (style.axis == .ordinateX ? 64 : 0)
                    detail = tag(100,"AcDbOrdinateDimension")+point(13,picture[0].a)+point(14,picture[0].b)
                case .aligned,.horizontal,.vertical:
                    type = style.axis == .aligned ? 1 : 0
                    definition = picture[2].b
                    detail = tag(100,"AcDbAlignedDimension")+point(13,line.a)+point(14,line.b)
                    if type == 0 {
                        detail += tag(50,style.axis == .vertical ? "90" : "0")+tag(100,"AcDbRotatedDimension")
                    }
                case .diameter,.radius:
                    guard let curve else { throw failure }
                    let diameter = style.axis == .diameter
                    type = diameter ? 3 : 4
                    let tip = picture[0].b
                    definition = diameter ? curve.center-(tip-curve.center) : curve.center
                    detail = tag(100,diameter ? "AcDbDiametricDimension" : "AcDbRadialDimension")
                    detail += point(15,tip)+tag(40,String(abs(style.offset)))
                case .angle,.arcLength:
                    guard let arc = scene.arcs[id] else { throw failure }
                    let length = style.axis == .arcLength
                    if length && file.version < "AC1021" {
                        throw CADFailure(reason:"弧长标注需要 2007 或更新的文本 DXF。已保留本地标注。")
                    }
                    type = length && file.version == "AC1032" ? 8 : 5
                    let direction = (arc.point(0.5)-arc.center)/arc.radius
                    definition = arc.center+direction*(arc.radius+style.offset)
                    detail = tag(100,length ? "AcDbArcDimension" : "AcDb3PointAngularDimension")
                    detail += point(13,arc.point(0))+point(14,arc.point(1))+point(15,arc.center)
                    if length {
                        detail += tag(40,String(arc.start))+tag(41,String(arc.end))+tag(70,"0")+tag(71,"0")
                        detail += point(16,.zero)+point(17,.zero)
                    } else { detail += point(16,definition) }
                }
                let kind = style.axis == .arcLength ? "ARC_DIMENSION" : "DIMENSION"
                entities += try entity(kind,file.model,line.layer)
                entities += tag(100,"AcDbDimension")+tag(2,name)+tag(3,"Standard")
                entities += point(10,definition)+point(11,label.position)
                entities += tag(70,String(32+128+type))+tag(71,"5")+tag(1,text)+detail
            }
        }
        let edits = [(file.seed,hex(next)),(file.count,String(file.records+total)),
                     (file.tableEnd..<file.tableEnd,entries),(file.blocksEnd..<file.blocksEnd,bodies),
                     (file.entitiesEnd..<file.entitiesEnd,entities)]
        var output = Data()
        var cursor = data.startIndex
        for (range,replacement) in edits {
            output.append(data[cursor..<range.lowerBound])
            output.append(contentsOf:replacement.utf8)
            cursor = range.upperBound
        }
        output.append(data[cursor...])
        return output
    }

    // Compare every anonymous block against the local drawing before excluding
    // these newly allocated records from the ordinary source-handle checks.
    func verify(_ scene: Drawing,_ check: Drawing) throws {
        guard labels > 0 else { return }
        let expected = scene.lines.suffix(edges.count)
        let actual = check.lines.suffix(edges.count)
        guard expected.count == edges.count, actual.count == edges.count,
              check.labels.count == scene.labels.count, scene.labels.count >= labels else { throw Self.invalid }
        for (id,pair) in zip(edges,zip(expected,actual)) {
            let (a,b) = pair
            guard a.kind == "LOCAL_DIMENSION", b.kind == "DIMENSION", b.id == id, b.block == nil,
                  a.layer == b.layer, a.rgb == b.rgb, DXFInsert.close(a.a,b.a), DXFInsert.close(a.b,b.b)
            else { throw Self.invalid }
        }
        for (a,b) in zip(scene.labels.suffix(labels),check.labels.suffix(labels)) {
            guard a.text == b.text, a.attachment == b.attachment, a.layer == b.layer,
                  a.rgb == b.rgb, b.block == nil, DXFInsert.close(a.position,b.position),
                  DXFInsert.close(.init(a.height,cos(a.angle),sin(a.angle)),.init(b.height,cos(b.angle),sin(b.angle)))
            else { throw Self.invalid }
        }
    }
}
