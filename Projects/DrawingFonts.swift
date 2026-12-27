import Foundation

struct DrawingFont: Identifiable, Equatable {
    let id: UInt64
    let name, file, big: String
    let vertical: Bool
    var strokes: StrokeRun?
    var columns: MTextLayout?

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
    var vertical = 0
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
            let flow = labels[i].mtext?.flow ?? 0
            let vertical = flow == 3 || ((flow == 0 || flow == 5) && labels[i].font?.vertical == true)
            if labels[i].mtext != nil || vertical {
                var layout: MTextLayout?
                if paragraphBudget > 0 && rowsLeft > 0 {
                    let font = budget > 0 && misses < 512 ? labels[i].font.flatMap { fonts[$0.id] } : nil
                    layout = vertical ? MTextLayout(vertical:labels[i],font:font) : MTextLayout(labels[i],font:font)
                    paragraphBudget -= labels[i].text.utf8.count
                    rowsLeft -= layout?.rows.count ?? 0
                }
                if labels[i].mtext != nil { labels[i].mtext?.layout = layout }
                else { labels[i].font?.columns = layout }
            }
            guard var style = labels[i].font else { continue }
            style.strokes = nil
            let id = style.id
            var usage = result[id] ?? FontUsage(style:style)
            usage.total += 1
            if labels[i].mtextWidth != nil || vertical {
                if vertical { usage.vertical += 1 }
                else { usage.multiline += 1 }
                if let layout = labels[i].mtext?.layout ?? style.columns {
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
            } else if let font = fonts[id] {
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
    private func fontURL(_ item: Project,_ id: UInt64,big: Bool) -> URL {
        // Never open a path supplied by a CAD file.
        item.url.appendingPathExtension(String(id,radix:16)+(big ? ".ocbig" : ".shx"))
    }

    func loadFonts(_ item: Project,source: Drawing) {
        var fonts = [UInt64:SHXFont]()
        var remaining = 32*1024*1024
        var count = 0
        for row in source.fontReport {
            for large in [false,true] {
                let url = fontURL(item,row.id,big:large)
                guard FileManager.default.fileExists(atPath:url.path) else { continue }
                do {
                    var bytes = try readFont(url,wrapped:large)
                    let page = large ? Int(bytes.removeFirst()) : 0
                    guard bytes.count <= remaining, count < 16 else { throw SHXFont.invalid }
                    if large {
                        let big = try SHXBigFont(data:bytes,page:page)
                        fonts[row.id] = SHXFont(main:fonts[row.id],big:big)
                    } else {
                        fonts[row.id] = try SHXFont(data:bytes)
                    }
                    count += 1
                    remaining -= bytes.count
                } catch {
                    if large { source.invalidBigFonts.insert(row.id) }
                    else { source.invalidFonts.insert(row.id) }
                }
            }
        }
        if !fonts.isEmpty {
            source.applyFonts(fonts)
            source.fit(buildIndices:false)
        }
    }

    private func readFont(_ url: URL,wrapped: Bool = false) throws -> Data {
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        let limit = SHXFont.limit + (wrapped ? 1 : 0)
        guard let bytes = try handle.read(upToCount:limit+1), !bytes.isEmpty,
              bytes.count <= limit else { throw SHXFont.invalid }
        return bytes
    }

    func setFont(_ item: Project,style id: UInt64,url: URL?,bigPage: Int? = nil) throws -> Drawing {
        let drawing = try open(item)
        guard drawing.fontReport.contains(where:{ $0.id == id }) else {
            throw CADFailure(reason:"找不到对应的文字样式。")
        }
        let dest = fontURL(item,id,big:bigPage != nil)
        var fonts = drawing.strokeFonts
        let old = fonts[id]
        if let url {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try readFont(url)
            let installed: SHXFont
            if let page = bigPage {
                let big = try SHXBigFont(data:data,page:page)
                guard let single = SHXFont(main:nil,big:big) else { throw SHXBigFont.invalid }
                installed = single
                fonts[id] = SHXFont(main:old,big:big)
            } else {
                installed = try SHXFont(data:data)
                fonts[id] = SHXFont(main:installed,big:old?.big)
            }
            guard fonts.values.reduce(0,{ $0+$1.fileCount }) <= 16,
                  fonts.values.reduce(0,{ $0+$1.size }) <= 32*1024*1024 else {
                throw CADFailure(reason:"单个项目最多关联 16 份 SHX，总大小不超过 32 MB。")
            }
            // Permit either half of a mixed line to be selected first, but
            // never accept an unrelated font just because its partner works.
            var seen = Set<Unicode.Scalar>()
            let useful = drawing.labels.contains { label in
                guard label.font?.id == id, seen.count < 512 else { return false }
                for scalar in label.displayText.unicodeScalars {
                    if seen.count >= 512 { break }
                    if scalar.properties.isWhitespace || !seen.insert(scalar).inserted { continue }
                    if let run = installed.run(String(scalar)), !run.path.isEmpty { return true }
                }
                return false
            }
            guard useful else {
                throw CADFailure(reason:"字体未匹配此样式的可绘制字符。请检查字体和编码，原设置已保留。")
            }
            drawing.applyFonts(fonts)
            if let page = bigPage {
                // The code page and font are committed in one atomic write.
                var wrapped = Data([UInt8(page)])
                wrapped.append(data)
                try wrapped.write(to:dest,options:.atomic)
            } else {
                try data.write(to:dest,options:.atomic)
            }
        } else {
            if FileManager.default.fileExists(atPath:dest.path) { try FileManager.default.removeItem(at:dest) }
            fonts[id] = SHXFont(main:bigPage == nil ? nil : old,big:bigPage == nil ? old?.big : nil)
            drawing.applyFonts(fonts)
        }
        if bigPage == nil { drawing.invalidFonts.remove(id) }
        else { drawing.invalidBigFonts.remove(id) }
        drawing.fit(buildIndices:false)
        return drawing
    }
}
