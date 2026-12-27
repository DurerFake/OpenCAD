import Foundation

// Horizontal AutoCAD-86 Bigfont 1.0. The index may contain empty slots
// and is not ordered by the offsets of the character programs.
struct SHXBigFont {
    let page, size: Int
    let above, below: Double
    let glyphs: [Int:ArraySlice<UInt8>]
    private let leads: Set<Int>
    static let invalid = CADFailure(reason:"无法读取 Bigfont。请选择横排 Bigfont 1.0，并检查文字编码及文件完整性。")

    init(data: Data,page: Int) throws {
        let header = Array("AutoCAD-86 bigfont 1.0\r\n\u{1a}".utf8)
        guard page == 39 || page == 41, data.count <= SHXFont.limit,
              data.starts(with:header) else { throw Self.invalid }
        let bytes = Array(data)
        var pos = header.count
        func word() throws -> Int {
            guard pos+2 <= bytes.count else { throw Self.invalid }
            defer { pos += 2 }
            return Int(bytes[pos]) | (Int(bytes[pos+1]) << 8)
        }
        guard try word() == 8 else { throw Self.invalid }
        let count = try word(), ranges = try word()
        let floor = pos + ranges*4 + count*8
        guard count >= 2, (1...256).contains(ranges), floor < bytes.count else { throw Self.invalid }
        var high = Set<Int>()
        for _ in 0..<ranges {
            let start = try word(), end = try word()
            guard start > 0, start <= end, end <= 255 else { throw Self.invalid }
            high.formUnion(start...end)
        }
        var entries = [(id:Int,start:Int,end:Int)]()
        var seen = Set<Int>()
        for _ in 0..<count {
            let id = try word(), length = try word()
            let low = try word(), upper = try word()
            let offset = low + (upper << 16)
            if length == 0 && offset == 0 { continue }
            guard length >= 2, offset >= floor, offset+length <= bytes.count,
                  seen.insert(id).inserted else { throw Self.invalid }
            entries.append((id,offset,offset+length))
        }
        var glyphs = [Int:ArraySlice<UInt8>]()
        var end = floor
        for entry in entries.sorted(by:{ $0.start < $1.start }) {
            guard entry.start >= end else { throw Self.invalid }
            end = entry.end
            let record = bytes[entry.start..<end]
            guard let first = record.firstIndex(of:0), first+1 < end, record.last == 0 else { throw Self.invalid }
            glyphs[entry.id] = record[(first+1)...]
        }
        guard let info = glyphs.removeValue(forKey:0), info.count >= 3,
              glyphs.keys.contains(where:{ high.contains($0 >> 8) }) else { throw Self.invalid }
        let i = info.startIndex
        guard info[i] > 0, info[i+2] == 0 || info[i+2] == 2 else { throw Self.invalid }
        self.page = page
        size = data.count
        above = Double(info[i])
        below = Double(info[i+1])
        self.glyphs = glyphs
        leads = high
    }

    func code(_ scalar: Unicode.Scalar) -> Int? {
        guard !scalar.isASCII,
              let bytes = try? CADText.legacy(String(scalar),page:page,limit:2),
              bytes.count == 2, leads.contains(Int(bytes[0])) else { return nil }
        return Int(bytes[0])*256+Int(bytes[1])
    }
}
