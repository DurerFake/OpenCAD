import Foundation
import CoreText
import CoreGraphics

// Presentation only. Never replace the source string used by edit/export.
struct MTextRuns {
    let value: NSAttributedString
    let formatted: Bool

    private struct Format {
        var scale = 1.0
        var color: CGColor?
        var underline = false

        var attributes: [NSAttributedString.Key:Any] {
            let font = CTFontCreateCopyWithAttributes(MTextLayout.font,CGFloat(64*scale),nil,nil)
            var result: [NSAttributedString.Key:Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String):font
            ]
            if let color {
                result[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color
            } else {
                result[NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)] = true
            }
            if underline { result[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = 1 }
            return result
        }

        mutating func apply(_ command: Character,_ body: String,height: Double) -> Bool {
            switch command {
            case "C","c":
                guard let n = UInt32(body) else { return false }
                let rgb: UInt32
                if command == "C" {
                    if n == 0 || n == 256 { color = nil; return true }
                    guard n < 256 else { return false }
                    rgb = oc_aci_rgb(n)
                } else {
                    guard n <= 0xffffff else { return false }
                    rgb = ((n&255)<<16) | (n&0xff00) | (n>>16)
                }
                color = CGColor(red:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,
                                blue:CGFloat(rgb&255)/255,alpha:1)
            case "H":
                let relative = body.hasSuffix("x")
                guard let number = Double(relative ? String(body.dropLast()) : body) else { return false }
                let next = relative ? scale*number : number/height
                guard (0.01...100).contains(next) else { return false }
                scale = next
            case "f","F","A","W","T","Q","p":
                // Keep the text readable when a font or paragraph setting
                // has no equivalent in this preview.
                return true
            default: return false
            }
            return true
        }
    }

    init(literal: String) {
        formatted = false
        value = NSAttributedString(string:literal,attributes:Format().attributes)
    }

    init(_ source: String,height: Double) {
        let initial = Format()
        let literal = NSAttributedString(string:source,attributes:initial.attributes)
        formatted = source.contains("\\") || source.contains("{") || source.contains("}") ||
                    source.contains("%%") || source.contains("%<")
        guard formatted else { value = literal; return }
        let chars = Array(source)
        var state = initial, stack = [Format]()
        var pending = ""
        let output = NSMutableAttributedString(string:"")
        func flush() {
            if !pending.isEmpty {
                output.append(NSAttributedString(string:pending,attributes:state.attributes))
                pending = ""
            }
        }
        var i = 0, controls = 0
        while i < chars.count {
            let c = chars[i]
            i += 1
            if c == "%", i+1 < chars.count, chars[i] == "%",
               let symbol = ["d":"°","p":"±","c":"⌀"][chars[i+1].lowercased()] {
                pending += symbol
                i += 2
                continue
            }
            guard c == "{" || c == "}" || c == "\\" else { pending.append(c); continue }
            controls += 1
            guard controls <= 1024 else { value = literal; return }
            flush()
            if c == "{" {
                guard stack.count < 16 else { value = literal; return }
                stack.append(state)
            } else if c == "}" {
                guard let previous = stack.popLast() else { value = literal; return }
                state = previous
            } else {
                guard i < chars.count else { value = literal; return }
                let code = chars[i]
                i += 1
                switch code {
                case "\\","{","}": pending.append(code)
                case "~": pending.append("\u{00a0}")
                case "L","l": state.underline = code == "L"
                case "O","o","K","k": continue
                default:
                    guard let end = chars[i...].firstIndex(of:";") else { value = literal; return }
                    let body = String(chars[i..<end])
                    i = end+1
                    if code == "S" {
                        pending += body.replacingOccurrences(of:"#",with:"/").replacingOccurrences(of:"^",with:"/")
                    } else if !state.apply(code,body,height:height) {
                        value = literal
                        return
                    }
                }
            }
        }
        flush()
        value = stack.isEmpty ? output : literal
    }
}
