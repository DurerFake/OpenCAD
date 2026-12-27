import Foundation

enum MText {
    static let limit = 4096

    // Escaped backslashes are literals, even immediately before a P.
    static func paragraphs(_ raw: String) -> String {
        guard raw.contains("\\P") else { return raw }
        var result = ""
        var input = raw.makeIterator()
        while let c = input.next() {
            guard c == "\\", let next = input.next() else { result.append(c); continue }
            if next == "P" { result.append("\n") }
            else { result.append(c); result.append(next) }
        }
        return result
    }

    static func valid(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= limit,
              !value.contains("\\"), !value.contains("%%"), !value.contains("%<"),
              !value.contains("{"), !value.contains("}"),
              value == value.trimmingCharacters(in:.whitespacesAndNewlines) else { return false }
        let lines = value.components(separatedBy:"\n")
        let invalid = CharacterSet.controlCharacters.union(.newlines)
        return lines.count <= 256 && lines.allSatisfy { $0.rangeOfCharacter(from:invalid) == nil }
    }

    static func dwg(_ value: String,page: Int) throws -> Data {
        guard valid(value) else { throw TextChange.invalid }
        return try CADText.legacy(value.replacingOccurrences(of:"\n",with:"\\P"),page:page,limit:16384)
    }

    // DXF uses consecutive group 3 chunks and a final group 1. Avoid splitting
    // a multibyte code point, a paragraph introducer or a Unicode escape.
    static func dxf(_ value: String,modern: Bool,page: Int,eol: Data) throws -> Data {
        guard valid(value) else { throw TextChange.invalid }
        var chunk = Data(), result = Data()
        for scalar in value.unicodeScalars {
            let unit = scalar == "\n" ? "\\P" : String(scalar)
            let encoded = modern ? Data(unit.utf8) : try CADText.legacy(unit,page:page)
            if chunk.count + encoded.count > 250 {
                result.append(contentsOf:"  3".utf8)
                result.append(eol)
                result.append(chunk)
                result.append(eol)
                chunk.removeAll(keepingCapacity:true)
            }
            chunk.append(encoded)
        }
        result.append(contentsOf:"  1".utf8)
        result.append(eol)
        result.append(chunk)
        return result
    }
}

extension CADLabel {
    func accepts(_ value: String) -> Bool {
        mtextWidth == nil ? AttributeChange.valid(value) : MText.valid(value)
    }

    // Estimate the occupied rectangle in units of character height. System
    // fonts approximate drawing fonts, so keep some space for line leading.
    var textSpan: SIMD2<Double> {
        if let layout = mtext?.layout ?? font?.columns { return .init(layout.width,layout.height) }
        guard let width = mtextWidth, height > 0 else {
            return .init(Double(max(1,text.count))*0.7,1)
        }
        let wrap = width > 0 ? max(1,width/height) : Double.infinity
        var rows = 0.0, longest = 1.0
        for line in text.split(separator:"\n",omittingEmptySubsequences:false) {
            let length = line.unicodeScalars.reduce(0.0) { $0 + ($1.isASCII ? 0.7 : 1) }
            longest = max(longest,min(wrap,length))
            rows += max(1,ceil(length/wrap))
        }
        return .init(longest,max(1,rows)*1.3)
    }
}
