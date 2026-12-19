import Foundation

/// Append independent copies of plain model-space LINEs only. Do not clone
/// reactors, extension dictionaries, XData, custom styles or paper-space data.
enum DXFAppend {
    struct Output {
        let data: Data
        let handles: [UInt64:UInt64]
    }

    static func write(_ data: Data, additions: [Segment], parents: [UInt64:UInt64]) throws -> Output {
        if additions.isEmpty { return Output(data:data,handles:[:]) }
        let invalid = CADFailure(reason:"无法确认直线属性、模型空间或新编号安全，未导出副本。")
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
        var seed: Range<Int>?
        var boundary: Int?
        var owner: UInt64?
        var used = Set<UInt64>()
        var maximum: UInt64 = 0
        var blockHandle: UInt64?
        var codes = [Int]()
        var values = [String]()
        let needed = Set(parents.values)
        var sources = [UInt64:(UInt64,String)]()
        func finish() throws {
            guard record == "LINE", section == "ENTITIES",
                  let pos = codes.firstIndex(of:5), let id = UInt64(values[pos],radix:16),
                  needed.contains(id) else { return }
            guard codes == [5,330,100,8,100,10,20,30,11,21,31],
                  values[2] == "AcDbEntity", values[4] == "AcDbLine",
                  let space = UInt64(values[1],radix:16),
                  values[3].utf8.allSatisfy({ $0 >= 32 && $0 < 127 }) else { throw invalid }
            sources[id] = (space,values[3])
        }
        while index < data.endIndex {
            let start = index
            guard let code = Int(text(try read())) else { throw invalid }
            let range = try read()
            let v = text(range)
            if code == 0 {
                try finish()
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
            if section == "ENTITIES", record == "LINE" {
                guard codes.count < 2048 else { throw invalid }
                codes.append(code)
                values.append(v)
            }
        }
        guard let owner, let boundary, let seed, seed.upperBound < boundary, record == "EOF",
              var handle = UInt64(text(seed),radix:16), handle > maximum,
              handle < UInt64(UInt32.max)-UInt64(additions.count) else { throw invalid }
        let eol = data[seed.upperBound] == 13 ? "\r\n" : "\n"
        var records = Data()
        var handles = [UInt64:UInt64]()
        for line in additions {
            guard let parent = parents[line.id], let (space,layer) = sources[parent],
                  space == owner, layer == line.layer, line.kind == "LINE", handles[line.id] == nil,
                  line.a.z == line.b.z, line.a != line.b,
                  (0..<3).allSatisfy({ line.a[$0].isFinite && line.b[$0].isFinite }) else { throw invalid }
            let fields = ["  0","LINE","  5",String(handle,radix:16,uppercase:true),
                          "330",String(owner,radix:16,uppercase:true),"100","AcDbEntity","  8",layer,
                          "100","AcDbLine"," 10",String(line.a.x)," 20",String(line.a.y)," 30",String(line.a.z),
                          " 11",String(line.b.x)," 21",String(line.b.y)," 31",String(line.b.z)]
            records.append(contentsOf:(fields.joined(separator:eol)+eol).utf8)
            handles[line.id] = handle
            handle += 1
        }
        var result = Data(data[..<seed.lowerBound])
        result.append(contentsOf:String(handle,radix:16,uppercase:true).utf8)
        result.append(data[seed.upperBound..<boundary])
        result.append(records)
        result.append(data[boundary...])
        return Output(data:result,handles:handles)
    }
}
