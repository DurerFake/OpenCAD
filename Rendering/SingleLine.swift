import Foundation
import CoreText
import simd

// The two world vectors include nonuniform block scales, oblique angles and
// reflection. Keeping them independent avoids losing shear when nesting inserts.
struct TextFrame: Equatable {
    let across, up: SIMD3<Double>
    let length: Double
    let proportional, baseline: Bool

    init?(_ frame: OCTextFrame) {
        guard frame.across.x != 0 || frame.across.y != 0 else { return nil }
        across = .init(frame.across.x,frame.across.y,0)
        up = .init(frame.up.x,frame.up.y,0)
        length = frame.length
        proportional = frame.proportional != 0
        baseline = frame.baseline != 0
    }

    private init(_ x: SIMD3<Double>,_ y: SIMD3<Double>,source: TextFrame) {
        across = x
        up = y
        length = source.length * (hypot(x.x,x.y)/hypot(source.across.x,source.across.y))
        proportional = source.proportional
        baseline = source.baseline
    }

    func transformed(_ m: simd_double3x3) -> TextFrame {
        TextFrame(m * across,m * up,source:self)
    }

    func rotated(_ a: Double,scale: Double) -> TextFrame {
        let x = scale*cos(a), y = scale*sin(a)
        return transformed(.init(columns:(.init(x,y,0),.init(-y,x,0),.init(0,0,1))))
    }

    func equivalent(_ other: TextFrame) -> Bool {
        baseline == other.baseline && proportional == other.proportional &&
            abs(length-other.length) <= 1e-8*max(1,length) &&
            DXFInsert.close(across,other.across) && DXFInsert.close(up,other.up)
    }
}

private final class LineMetrics {
    static let cache: NSCache<NSString,LineMetrics> = {
        let result = NSCache<NSString,LineMetrics>()
        result.countLimit = 2048
        result.totalCostLimit = 512*1024
        return result
    }()
    static let font = CTFontCreateWithName("Helvetica" as CFString,64,nil)
    let line: CTLine
    let width, ascent, descent: Double

    init(_ text: String) {
        let value = NSAttributedString(string:text,attributes:[
            NSAttributedString.Key(kCTFontAttributeName as String): Self.font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ])
        line = CTLineCreateWithAttributedString(value)
        var a: CGFloat = 0, d: CGFloat = 0
        width = max(1,CTLineGetTypographicBounds(line,&a,&d,nil))
        ascent = Double(a)
        descent = Double(d)
    }

    static func metrics(_ text: String) -> LineMetrics {
        let key = text as NSString
        if let result = cache.object(forKey:key) { return result }
        let result = LineMetrics(text)
        cache.setObject(result,forKey:key,cost:key.length)
        return result
    }
}

struct SingleLine {
    let line: CTLine?
    let strokes: StrokeRun?
    let paragraph: MTextLayout?
    let origin, x, y: SIMD3<Double>
    let bottom, along, up: SIMD3<Double>
    var corners: [SIMD3<Double>] { [bottom,bottom+along,bottom+up,bottom+along+up] }
    var center: SIMD3<Double> { bottom + (along+up)*0.5 }

    init?(_ label: CADLabel) {
        guard let frame = label.frame else { return nil }
        paragraph = label.mtext?.layout ?? label.font?.columns
        if label.mtextWidth != nil && paragraph == nil { return nil }
        strokes = label.font?.strokes
        let width, ascent, descent, cap: Double
        if let layout = paragraph {
            line = nil
            width = layout.width
            ascent = layout.height
            descent = 0
            cap = 1
        } else if let run = strokes {
            line = nil
            width = run.width
            ascent = run.above
            descent = run.below
            cap = run.above
        } else {
            let metrics = LineMetrics.metrics(label.text)
            line = metrics.line
            width = metrics.width
            ascent = metrics.ascent
            descent = metrics.descent
            cap = max(1,Double(CTFontGetCapHeight(LineMetrics.font)))
        }
        let natural = hypot(frame.across.x,frame.across.y) * width / cap
        let fit = frame.length > 0 && natural > 0 ? frame.length/natural : 1
        x = frame.across * (fit/cap)
        y = frame.up * ((frame.proportional ? fit : 1)/cap)
        along = x * width
        up = y * (ascent+descent)
        let anchor = label.attachment-1
        let horizontal = Double(anchor % 3)/2
        // A vertical TEXT insertion point sits on the first glyph's baseline.
        let base = paragraph?.firstBaseline.map { $0-ascent } ?? 0
        let vertical = frame.baseline ? base : descent-(ascent+descent)*(1-Double(anchor/3)/2)
        origin = label.position - along*horizontal + y*vertical
        bottom = origin - y*descent
        guard (bottom.x+bottom.y+along.x+along.y+up.x+up.y).isFinite else { return nil }
    }
}
