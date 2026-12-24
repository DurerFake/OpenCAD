import Foundation
import CoreFoundation

enum CADText {
    // LibreDWG code page numbers. Zero denotes UTF-8 input, including
    // modern text DXF. Wide DWG strings use a separate UTF-16 callback path.
    static func page(_ name: String) -> Int {
        switch name.uppercased() {
        case "ANSI_936","GBK": return 39
        case "GB2312": return 31
        case "ANSI_950","BIG5": return 41
        case "ANSI_1252": return 30
        default: return -1
        }
    }

    private static func encoding(_ name: String) -> String.Encoding? {
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(cf))
    }

    private static let simplified = encoding("GB18030")
    private static let traditional = encoding("Big5")

    private static func chinese(_ page: Int) -> String.Encoding? {
        switch page {
        case 31,39: return simplified
        case 24,41: return traditional
        default: return nil
        }
    }

    static func decode(_ bytes: Data,page: Int) -> String? {
        let text: String?
        if bytes.allSatisfy({ $0 < 128 }) {
            text = String(decoding:bytes,as:UTF8.self)
        } else if let encoding = chinese(page) {
            text = String(data:bytes,encoding:encoding)
        } else if page == 30 {
            text = String(data:bytes,encoding:.windowsCP1252)
        } else {
            text = String(data:bytes,encoding:.utf8)
        }
        return text.map(expand)
    }

    static func expand(_ text: String) -> String {
        guard text.contains("\\U+") else { return text }
        let bytes = Array(text.utf8)
        var result = [UInt8]()
        var i = 0
        func unit(_ at: Int) -> UInt32? {
            guard at+7 <= bytes.count, bytes[at] == 92, bytes[at+1] == 85, bytes[at+2] == 43 else { return nil }
            var value: UInt32 = 0
            for x in bytes[(at+3)..<(at+7)] {
                value <<= 4
                switch x {
                case 48...57: value += UInt32(x-48)
                case 65...70: value += UInt32(x-55)
                case 97...102: value += UInt32(x-87)
                default: return nil
                }
            }
            return value
        }
        while i < bytes.count {
            if bytes[i] == 92 && i+1 < bytes.count && bytes[i+1] == 92 {
                result += [92,92]
                i += 2
                continue
            }
            if var value = unit(i) {
                var length = 7
                if (0xd800...0xdbff).contains(value), let second = unit(i+7),
                   (0xdc00...0xdfff).contains(second) {
                    value = 0x10000 + ((value-0xd800)<<10) + second-0xdc00
                    length = 14
                }
                if let scalar = Unicode.Scalar(value), value >= 32 {
                    result += String(scalar).utf8
                    i += length
                    continue
                }
            }
            result.append(bytes[i])
            i += 1
        }
        return String(decoding:result,as:UTF8.self)
    }

    static func legacy(_ value: String,page: Int,limit: Int = 255) throws -> Data {
        var bytes = Data()
        for scalar in value.unicodeScalars {
            if scalar.isASCII {
                bytes.append(UInt8(scalar.value))
            } else if page != 31, let encoding = chinese(page),
                      let pair = String(scalar).data(using:encoding), pair.count == 2,
                      String(data:pair,encoding:encoding) == String(scalar) {
                bytes.append(pair)
            } else {
                for unit in String(scalar).utf16 {
                    bytes.append(contentsOf:String(format:"\\U+%04X",Int(unit)).utf8)
                }
            }
        }
        guard bytes.count <= limit, decode(bytes,page:page) == value else {
            throw CADFailure(reason:"旧版图纸编码后文字或属性超过 \(limit) 字节或无法无损还原，修改保留在本机。")
        }
        return bytes
    }
}
