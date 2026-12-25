import Foundation

struct DrawingFont: Identifiable, Equatable {
    let id: UInt64
    let name, file, big: String
    let vertical: Bool
    var strokes: StrokeRun?

    // Local font choices are display-only. Verify the drawing's original
    // style identity and file references separately from the rendered path.
    static func == (a: Self,b: Self) -> Bool {
        a.id == b.id && a.name == b.name && a.file == b.file && a.big == b.big && a.vertical == b.vertical
    }

    init?(_ frame: OCTextFrame,decode: (UnsafeRawPointer) -> String?) {
        guard frame.style != 0 else { return nil }
        id = frame.style
        name = frame.styleName.flatMap(decode) ?? ""
        file = frame.fontFile.flatMap(decode) ?? ""
        big = frame.bigFont.flatMap(decode) ?? ""
        vertical = frame.vertical != 0
    }

    static func filename(_ value: String) -> String {
        value.replacingOccurrences(of:"\\",with:"/").components(separatedBy:"/").last ?? ""
    }
}

struct FontUsage: Identifiable {
    let style: DrawingFont
    var id: UInt64 { style.id }
    var total = 0
    var drawn = 0
    var multiline = 0
    var mixed = 0
    var formatted = 0
    var strokeRows = 0
    var systemRows = 0
    var limited = 0
    var example: String?
}

extension Drawing {
    func applyFonts(_ fonts: [UInt64:SHXFont]) {
        strokeFonts = fonts
        var result = [UInt64:FontUsage]()
        var budget = 2_000_000
        var misses = 0
        var paragraphBudget = 2_000_000
        var rowsLeft = 100_000
        for i in labels.indices {
            if var info = labels[i].mtext {
                info.layout = nil
                if paragraphBudget > 0 && rowsLeft > 0 {
                    let font = labels[i].font.flatMap { fonts[$0.id] }
                    info.layout = MTextLayout(labels[i],font:budget > 0 && misses < 512 ? font : nil)
                    paragraphBudget -= labels[i].text.utf8.count
                    rowsLeft -= info.layout?.rows.count ?? 0
                }
                labels[i].mtext = info
            }
            guard var style = labels[i].font else { continue }
            style.strokes = nil
            let id = style.id
            var usage = result[id] ?? FontUsage(style:style)
            usage.total += 1
            if labels[i].mtextWidth != nil {
                usage.multiline += 1
                if let layout = labels[i].mtext?.layout {
                    if layout.formatted { usage.formatted += 1 }
                    usage.strokeRows += layout.strokeCount
                    usage.systemRows += layout.fallbackCount
                    if layout.strokeCount > 0 {
                        usage.drawn += 1
                        if layout.fallbackCount > 0 { usage.mixed += 1 }
                    }
                    if layout.example != nil {
                        misses += 1
                        if usage.example == nil { usage.example = layout.example }
                    }
                    if layout.strokeCount > 0 { budget -= layout.cost }
                } else { usage.limited += 1 }
            } else if !style.vertical, let font = fonts[id] {
                if budget <= 0 || misses >= 512 {
                    usage.limited += 1
                } else if let run = font.run(labels[i].text) {
                    budget -= run.cost
                    style.strokes = run
                    usage.drawn += 1
                } else {
                    misses += 1
                    if usage.example == nil { usage.example = String(labels[i].text.prefix(60)) }
                }
            }
            labels[i].font = style
            result[id] = usage
        }
        fontReport = result.values.sorted { $0.id < $1.id }
    }
}

extension Library {
    private func fontURL(_ item: Project,_ id: UInt64) -> URL {
        // Never open a path supplied by a CAD file.
        item.url.appendingPathExtension(String(id,radix:16)+".shx")
    }

    func loadFonts(_ item: Project,source: Drawing) {
        var fonts = [UInt64:SHXFont]()
        var unreadable = Set<UInt64>()
        var remaining = 32*1024*1024
        for row in source.fontReport {
            let url = fontURL(item,row.id)
            guard FileManager.default.fileExists(atPath:url.path) else { continue }
            do {
                let bytes = try readFont(url)
                guard bytes.count <= remaining, fonts.count < 16 else { throw SHXFont.invalid }
                fonts[row.id] = try SHXFont(data:bytes)
                remaining -= bytes.count
            } catch { unreadable.insert(row.id) }
        }
        source.invalidFonts = unreadable
        if !fonts.isEmpty {
            source.applyFonts(fonts)
            source.fit(buildIndices:false)
        }
    }

    private func readFont(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount:SHXFont.limit+1),
              bytes.count <= SHXFont.limit else { throw SHXFont.invalid }
        return bytes
    }

    func setFont(_ item: Project,style id: UInt64,url: URL?) throws -> Drawing {
        let drawing = try open(item)
        guard let row = drawing.fontReport.first(where:{ $0.id == id }) else {
            throw CADFailure(reason:"找不到对应的文字样式。")
        }
        let dest = fontURL(item,id)
        var fonts = drawing.strokeFonts
        fonts.removeValue(forKey:id)
        if let url {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try readFont(url)
            guard fonts.count < 16, fonts.values.reduce(data.count,{ $0+$1.size }) <= 32*1024*1024 else {
                throw CADFailure(reason:"单个项目最多关联 16 份 SHX，总大小不超过 32 MB。")
            }
            fonts[id] = try SHXFont(data:data)
            drawing.applyFonts(fonts)
            guard !row.style.vertical, (drawing.fontReport.first(where:{ $0.id == id })?.drawn ?? 0) > 0 else {
                throw CADFailure(reason:"该字体无法绘制此样式下的任何完整文字行，已保留原设置。")
            }
            try data.write(to:dest,options:.atomic)
        } else {
            if FileManager.default.fileExists(atPath:dest.path) { try FileManager.default.removeItem(at:dest) }
            drawing.applyFonts(fonts)
        }
        drawing.invalidFonts.remove(id)
        drawing.fit(buildIndices:false)
        return drawing
    }
}
