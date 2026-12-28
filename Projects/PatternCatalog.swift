import Foundation

struct PATCatalog: Identifiable {
    struct Entry: Identifiable {
        let id: Int  // Source line, unique even for repeated pattern names.
        let name, note, definition: String
        let rows: [HatchRow]

        func matches(_ query: String) -> Bool {
            query.isEmpty || name.localizedCaseInsensitiveContains(query) ||
                note.localizedCaseInsensitiveContains(query)
        }

        // Show a small sample at the pattern's own spacing. Use the same
        // clipping and dash phase as the full drawing, with bounded work.
        func sample() throws -> Hatch {
            let step = rows.map { abs($0.offset.y*cos($0.angle)-$0.offset.x*sin($0.angle)) }.min() ?? 0
            guard step.isFinite, step > 1e-12 else { throw Hatch.invalid }
            let span = step*5
            for row in rows where !row.dashes.isEmpty {
                let cycle = row.dashes.reduce(0.0) { $0+abs($1) }
                guard cycle >= span/200 else { throw Hatch.dense }
            }
            let box = try Polyline.parse("PLINE \(-span),\(-span) \(span),\(-span) \(span),\(span) \(-span),\(span) C",layer:"0")
            return try Hatch(layer:"0",paths:[box],gradient:false,angle:0,rows:rows)
        }
    }

    struct File: Codable {
        let id: UUID
        let name: String
        let bytes: Data
        let page: Int
    }

    let id: UUID
    let name: String
    let entries: [Entry]
    let rejected: [Int]
    static let limit = 1024*1024
    static var invalid: CADFailure { CADFailure(reason:"请选择包含有效图案的 PAT 文件，单个文件不超过 1 MB。请核对字符编码。") }

    init(_ file: File) throws {
        guard !file.bytes.isEmpty, file.bytes.count <= Self.limit, !file.bytes.contains(0),
              [0,39,41].contains(file.page), let decoded = CADText.decode(file.bytes,page:file.page) else {
            throw Self.invalid
        }
        id = file.id
        name = file.name
        var valid = [Entry](), skipped = [Int]()
        var number = 0, header = "", lines = [String]()
        func finish() throws {
            guard number != 0 else { return }
            guard valid.count+skipped.count < 4096 else {
                throw CADFailure(reason:"单个 PAT 文件最多读取 4096 个图案。")
            }
            let parts = header.dropFirst().split(separator:",",maxSplits:1,omittingEmptySubsequences:false)
            let title = header.isEmpty ? "无标题" : String(parts.first ?? "").trimmingCharacters(in:.whitespaces)
            let description = parts.count > 1 ? String(parts[1]).trimmingCharacters(in:.whitespaces) : ""
            let text = (header.isEmpty ? lines : [header]+lines).joined(separator:"\n")
            guard !title.isEmpty, title.utf8.count <= 256, (1...128).contains(lines.count),
                  lines.allSatisfy({ $0.utf8.count <= 8192 }),
                  let rows = try? HatchRow.parse(text,scale:1,rotation:0),
                  rows.allSatisfy({ row in
                      let step = row.offset.y*cos(row.angle)-row.offset.x*sin(row.angle)
                      let cycle = row.dashes.reduce(0.0) { $0+abs($1) }
                      return step.isFinite && abs(step)>1e-12 && cycle.isFinite &&
                          (row.dashes.isEmpty || (cycle > 0 && row.dashes.contains { $0 >= 0 }))
                  }) else { skipped.append(number); return }
            valid.append(Entry(id:number,name:title,note:description,definition:text,rows:rows))
        }
        let text = decoded.first == "\u{feff}" ? String(decoded.dropFirst()) : decoded
        for (i,raw) in text.split(omittingEmptySubsequences:false,whereSeparator:{ $0.isNewline }).enumerated() {
            let line = raw.prefix { $0 != ";" }.trimmingCharacters(in:.whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("*") {
                try finish()
                number = i+1
                header = line
                lines = []
            } else {
                if number == 0 { number = i+1 }
                if lines.count <= 128 { lines.append(line) }
            }
        }
        try finish()
        guard !valid.isEmpty else { throw Self.invalid }
        entries = valid
        rejected = skipped
    }

    static func examples() throws -> Self {
        let text = """
        *BRICK,错缝砖墙
        0,0,0,0,5
        90,0,0,5,10,5,-5
        *WEAVE,交错短线
        0,0,0,4,4,6,-2
        90,7,-3,4,4,6,-2
        *HONEY,六边形
        0,0,0,3,1.7320508075688772,2,-4
        60,2,0,3,1.7320508075688772,2,-4
        120,0,0,3,1.7320508075688772,2,-4
        *CROSS,十字定位
        0,-1,0,0,6,2,-4
        90,0,-1,0,6,2,-4
        *DOT,交错点阵
        0,0,0,2,2,0,-4
        *DOUBLE,双线剖面
        45,0,0,0,6
        45,0,1.5,0,6
        """
        return try Self(File(id:UUID(),name:"内置图案",bytes:Data(text.utf8),page:0))
    }
}

extension Library {
    private func patternFiles(_ item: Project) throws -> [PATCatalog.File] {
        let url = item.url.appendingPathExtension("ocpat")
        guard FileManager.default.fileExists(atPath:url.path) else { return [] }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        let limit = 8*PATCatalog.limit
        guard let data = try handle.read(upToCount:limit+1), data.count <= limit else { throw PATCatalog.invalid }
        return try JSONDecoder().decode([PATCatalog.File].self,from:data)
    }

    func catalogs(_ item: Project) throws -> [PATCatalog] {
        try patternFiles(item).map { try PATCatalog($0) }
    }

    func addPatterns(_ item: Project,url: URL,page: Int) throws -> PATCatalog {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount:PATCatalog.limit+1) else { throw PATCatalog.invalid }
        let file = PATCatalog.File(id:UUID(),name:url.lastPathComponent,bytes:bytes,page:page)
        let catalog = try PATCatalog(file)
        var files = try patternFiles(item)
        if let previous = files.first(where:{ $0.bytes == bytes && $0.page == page }) {
            return try PATCatalog(previous)
        }
        guard files.count < 16, files.reduce(bytes.count,{ $0+$1.bytes.count }) <= 4*PATCatalog.limit else {
            throw CADFailure(reason:"每个项目最多导入 16 个 PAT 文件，总计不超过 4 MB。")
        }
        files.append(file)
        try JSONEncoder().encode(files).write(to:item.url.appendingPathExtension("ocpat"),options:.atomic)
        return catalog
    }

    func removePatterns(_ item: Project,id: UUID) throws {
        let files = try patternFiles(item).filter { $0.id != id }
        try JSONEncoder().encode(files).write(to:item.url.appendingPathExtension("ocpat"),options:.atomic)
    }
}
