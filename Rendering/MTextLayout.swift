import Foundation
import CoreText
import CoreGraphics

// Retain authored spacing for round-trip verification. The preview is
// rebuilt after text edits, block transforms and local font changes.
struct MTextInfo: Equatable {
    let spacing: Double
    let style, flow: UInt32
    var layout: MTextLayout?

    init(_ frame: OCTextFrame) {
        spacing = frame.spacing.isFinite ? frame.spacing : 0
        style = frame.spacingStyle
        flow = frame.flow
    }

    static func == (a: Self,b: Self) -> Bool {
        a.spacing == b.spacing && a.style == b.style && a.flow == b.flow
    }
}

struct MTextRow {
    let text: String
    let line: CTLine?
    let strokes: StrokeRun?
    let width, cap, above, below: Double
    var baseline = 0.0
    var left = 0.0

    init(_ text: String,draw: CTLine?,strokes: StrokeRun? = nil) {
        self.text = text
        line = draw
        self.strokes = strokes
        if let run = strokes {
            cap = run.above
            width = run.width/run.above
            above = 1
            below = run.below/run.above
        } else if let draw {
            let unit = MTextLayout.cap
            cap = unit
            var a: CGFloat = 0, d: CGFloat = 0
            width = CTLineGetTypographicBounds(draw,&a,&d,nil)/unit
            above = max(1,Double(a)/unit)
            below = Double(d)/unit
        } else {
            cap = 1
            width = 0
            above = 1
            below = 0
        }
    }
}

struct MTextLayout {
    static let font = CTFontCreateWithName("Helvetica" as CFString,64,nil)
    static let cap = max(1,Double(CTFontGetCapHeight(font)))
    let rows: [MTextRow]
    let width, height: Double
    let plain: String
    let strokeCount, fallbackCount, cost: Int
    let example: String?
    let formatted: Bool

    // Use upright glyphs. A paragraph break starts the next column on
    // the left. Retain the horizontal reference width for attachment.
    init?(vertical label: CADLabel,font: SHXFont?) {
        guard let frame = label.frame, label.height > 0,
              label.text.utf8.count <= 16384, (1...9).contains(label.attachment) else { return nil }
        let unit = hypot(frame.across.x,frame.across.y)
        let box = (label.mtextWidth ?? 0)/unit
        guard unit > 0, box.isFinite, box >= 0 else { return nil }
        let runs = label.mtext == nil ? MTextRuns(literal:label.text) : MTextRuns(label.text,height:label.height)
        plain = runs.value.string
        formatted = runs.formatted
        let spacing = label.mtext?.spacing ?? 1
        let step = ((0.25...4).contains(spacing) ? spacing : 1)*5/3
        var glyphs = [MTextRow]()
        var offset = 0, work = 0, columns = 1
        var down = 0.0, deepest = 1.0, widest = 1.0
        var miss: String?
        for character in plain {
            let text = String(character)
            let length = text.utf16.count
            defer { offset += length }
            if character.isNewline {
                columns += 1
                guard columns <= 512 else { return nil }
                down = 0
                continue
            }
            guard glyphs.count < 4096 else { return nil }
            var glyph: MTextRow
            if !formatted, let path = font?.run(text) {
                work += path.cost
                guard work <= 100000 else { return nil }
                glyph = MTextRow(text,draw:nil,strokes:path)
            } else {
                if !formatted && font != nil && miss == nil { miss = text }
                let range = NSRange(location:offset,length:length)
                let part = runs.value.attributedSubstring(from:range)
                glyph = MTextRow(text,draw:CTLineCreateWithAttributedString(part))
            }
            glyph.left = Double(columns-1) // Column index until the pitch is known.
            glyph.baseline = down+glyph.above
            deepest = max(deepest,glyph.baseline+glyph.below)
            down = glyph.baseline+glyph.below+0.1
            widest = max(widest,glyph.width)
            glyphs.append(glyph)
        }
        guard let first = glyphs.first else { return nil }
        let pitch = label.mtext?.style == 2 ? step : max(step,widest)
        width = max(box,widest+Double(columns-1)*pitch)
        height = deepest
        for i in glyphs.indices {
            let glyph = glyphs[i]
            glyphs[i].left = width-glyph.left*pitch-(widest+glyph.width)/2
        }
        firstBaseline = first.baseline
        rows = glyphs
        strokeCount = glyphs.filter { $0.strokes != nil }.count
        fallbackCount = glyphs.count-strokeCount
        cost = work+plain.utf8.count+glyphs.count
        example = miss
    }

    var firstBaseline: Double?

    init?(_ label: CADLabel, font: SHXFont?) {
        guard let info = label.mtext, let box = label.mtextWidth,
              let frame = label.frame, (1...9).contains(label.attachment),
              label.height > 0, label.text.utf8.count <= 16384 else { return nil }
        let unit = hypot(frame.across.x,frame.across.y)
        guard unit > 0, unit.isFinite, box >= 0, box.isFinite else { return nil }
        let limit = box > 0 ? box/unit : Double.infinity
        guard limit > 0, box == 0 || limit.isFinite else { return nil }
        let paragraphText = MTextRuns(label.text,height:label.height)
        plain = paragraphText.value.string
        formatted = paragraphText.formatted
        let str = plain as NSString
        let factor = (0.25...4).contains(info.spacing) ? info.spacing : 1
        let step = factor * 5/3
        var lines = [MTextRow]()
        var offset = 0
        var firstMiss: String?
        var work = 0
        let canStroke = !formatted
        for paragraph in plain.components(separatedBy:"\n") {
            let count = (paragraph as NSString).length
            defer { offset += count+1 }
            if paragraph.isEmpty {
                lines.append(MTextRow("",draw:nil))
            } else if canStroke, let font,
                      let result = Self.wrap(paragraph,font:font,limit:limit,work:&work) {
                lines.append(contentsOf:result)
            } else {
                if firstMiss == nil && canStroke && font != nil { firstMiss = String(paragraph.prefix(60)) }
                let part = paragraphText.value.attributedSubstring(from:NSRange(location:offset,length:count))
                let setter = CTTypesetterCreateWithAttributedString(part)
                var start = 0
                while start < count {
                    guard lines.count < 512 else { return nil }
                    let suggested = CTTypesetterSuggestLineBreak(setter,start,min(1e9,limit*Self.cap))
                    let length = suggested > 0 ? suggested : str.rangeOfComposedCharacterSequence(at:offset+start).length
                    guard length > 0, length <= count-start else { return nil }
                    let line = CTTypesetterCreateLine(setter,CFRange(location:start,length:length))
                    let text = str.substring(with:NSRange(location:offset+start,length:length))
                    lines.append(MTextRow(text,draw:line))
                    start += length
                }
            }
            guard lines.count <= 512, work <= 100000 else { return nil }
        }
        guard !lines.isEmpty else { return nil }
        var base = lines[0].above
        var bottom = 0.0
        for i in lines.indices {
            if i > 0 {
                let separation = lines[i-1].below+lines[i].above
                base += info.style == 2 ? step : max(step,separation)
            }
            lines[i].baseline = base
            bottom = max(bottom,base+lines[i].below)
        }
        height = bottom
        width = max(box > 0 ? limit : 0,lines.map(\.width).max() ?? 0)
        rows = lines
        example = firstMiss
        strokeCount = lines.filter { $0.strokes != nil }.count
        fallbackCount = lines.filter { $0.line != nil }.count
        cost = work + plain.utf8.count + lines.count
    }

    // Prefer a word boundary. Split a long word at a glyph edge only if
    // the word does not fit by itself. Missing glyphs fall back by paragraph.
    private static func wrap(_ text: String,font: SHXFont,limit: Double,work: inout Int) -> [MTextRow]? {
        guard text.utf8.count <= 4096 else { return nil }
        let characters = Array(text)
        var widths = [Double]()
        for c in characters {
            guard let glyph = font.run(String(c)) else { return nil }
            work += glyph.cost
            guard work <= 100000 else { return nil }
            widths.append(glyph.width/glyph.above)
        }
        var lines = [MTextRow]()
        var start = 0
        while start < characters.count {
            var end = start, space: Int?, width = 0.0
            while end < characters.count {
                if characters[end] == " " && end > start { space = end }
                if end > start && width+widths[end] > limit+1e-10 { break }
                width += widths[end]
                end += 1
            }
            if end < characters.count, let space { end = space }
            let part = String(characters[start..<end])
            guard let run = font.run(part), lines.count < 512 else { return nil }
            lines.append(MTextRow(part,draw:nil,strokes:run))
            start = end
            while start < characters.count && characters[start] == " " { start += 1 }
        }
        return lines
    }
}
