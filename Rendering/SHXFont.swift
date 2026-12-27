import Foundation
import CoreGraphics

// Only horizontal SHX fonts. All offsets are inside the selected local file.
final class SHXFont {
    static let limit = 8*1024*1024
    static let invalid = CADFailure(reason:"无法读取 SHX 字体。请选择 8 MB 以内的 Shapes 字体或 Unicode Unifont。大字体请使用单独的 Bigfont 入口。")
    let mainSize: Int
    let big: SHXBigFont?
    var size: Int { mainSize + (big?.size ?? 0) }
    var fileCount: Int { (mainSize > 0 ? 1 : 0) + (big == nil ? 0 : 1) }
    let above, below: Double
    private let unicode: Bool
    private let glyphs: [Int:ArraySlice<UInt8>]
    private let cache = NSCache<NSString,StrokeRun>()

    init(data: Data) throws {
        guard data.count <= Self.limit else { throw Self.invalid }
        mainSize = data.count
        big = nil
        let bytes = Array(data)
        unicode = bytes.starts(with:"AutoCAD-86 unifont 1.0\r\n".utf8)
        guard unicode || bytes.starts(with:"AutoCAD-86 shapes 1.0\r\n".utf8) ||
                bytes.starts(with:"AutoCAD-86 shapes 1.1\r\n".utf8) else { throw Self.invalid }
        var source = ShapeBytes(bytes:bytes.dropFirst(unicode ? 24 : 23))
        guard try source.byte() == 26 else { throw Self.invalid }
        var records = [Int:ArraySlice<UInt8>]()
        func read(_ number: Int,_ size: Int) throws {
            guard size >= 2, size <= source.bytes.count, records[number] == nil else { throw Self.invalid }
            let record = source.bytes.prefix(size)
            source.bytes = source.bytes.dropFirst(size)
            guard let zero = record.firstIndex(of:0), zero+1 < record.endIndex, record.last == 0 else { throw Self.invalid }
            records[number] = record[(zero+1)...]
        }
        if unicode {
            let count = try source.word()
            guard count > 1, try source.word() == 0 else { throw Self.invalid }
            for i in 0..<count {
                let number = i == 0 ? 0 : try source.word()
                let size = try source.word()
                try read(number,size)
            }
            guard source.bytes.isEmpty else { throw Self.invalid }
        } else {
            let first = try source.word(), last = try source.word(), count = try source.word()
            var index = [(Int,Int)]()
            for _ in 0..<count { index.append((try source.word(),try source.word())) }
            guard index.first?.0 == first, index.last?.0 == last else { throw Self.invalid }
            for (id,size) in index { try read(id,size) }
            guard source.bytes.starts(with:"EOF".utf8) else { throw Self.invalid }
        }
        guard let descriptor = records.removeValue(forKey:0), !records.isEmpty else { throw Self.invalid }
        var info = ShapeBytes(bytes:descriptor)
        above = Double(try info.byte())
        below = Double(try info.byte())
        let mode = try info.byte()
        guard above > 0, mode == 0 || mode == 2 else { throw Self.invalid }
        if unicode {
            guard try info.byte() == 0 else { throw Self.invalid }
            _ = try info.byte()
        }
        guard try info.byte() == 0 else { throw Self.invalid }
        glyphs = records
        cache.countLimit = 512
        cache.totalCostLimit = 200000
    }

    // Re-pairing creates a new cache. Do not reuse cached fallbacks
    // from the previous font or code page.
    init?(main: SHXFont?,big: SHXBigFont?) {
        let primary = (main?.mainSize ?? 0) > 0 ? main : nil
        guard primary != nil || big != nil else { return nil }
        mainSize = primary?.mainSize ?? 0
        unicode = primary?.unicode ?? false
        glyphs = primary?.glyphs ?? [:]
        above = primary?.above ?? big?.above ?? 1
        below = primary?.below ?? big?.below ?? 0
        self.big = big
        cache.countLimit = 512
        cache.totalCostLimit = 200000
    }

    func run(_ text: String) -> StrokeRun? {
        guard !text.isEmpty, text.utf8.count <= 4096, !text.contains("%%"), !text.contains("\\") else { return nil }
        let key = text as NSString
        if let hit = cache.object(forKey:key) { return hit.width > 0 ? hit : nil }
        var pen = ShapePen()
        do {
            var advance = 0.0
            for scalar in text.unicodeScalars {
                pen.position = .init(advance,0)
                pen.down = true
                if let big, let code = big.code(scalar), big.glyphs[code] != nil {
                    pen.scale = above/big.above
                    try execute(code,large:true,depth:0,pen:&pen)
                } else {
                    guard unicode || scalar.isASCII else { throw Self.invalid }
                    pen.scale = 1
                    try execute(Int(scalar.value),large:false,depth:0,pen:&pen)
                }
                guard pen.stack.isEmpty, pen.position.x > advance else { throw Self.invalid }
                advance = pen.position.x
            }
            let descent = big.map { max(below,$0.below*above/$0.above) } ?? below
            let result = StrokeRun(path:pen.path,width:advance,above:above,below:descent,cost:1+pen.segments)
            cache.setObject(result,forKey:key,cost:1+pen.segments)
            return result
        } catch {
            cache.setObject(StrokeRun(path:CGMutablePath(),width:0,above:above,below:below),forKey:key,cost:1)
            return nil
        }
    }

    private func execute(_ id: Int,large: Bool,depth: Int,pen: inout ShapePen) throws {
        guard depth < 16, let bytes = (large ? big?.glyphs[id] : glyphs[id]) else { throw Self.invalid }
        var source = ShapeBytes(bytes:bytes)
        var skip = false
        while !source.bytes.isEmpty {
            try pen.step()
            let code = try source.byte()
            let active = !skip
            skip = false
            switch code {
            case 0: return
            case 1,2: if active { pen.down = code == 1 }
            case 3,4:
                let n = Double(try source.byte())
                if active {
                    pen.scale *= code == 3 ? 1/n : n
                    guard (1e-7...1e7).contains(pen.scale) else { throw Self.invalid }
                }
            case 5:
                guard pen.stack.count < 32 else { throw Self.invalid }
                if active { pen.stack.append(pen.position) }
            case 6:
                if active {
                    guard let p = pen.stack.popLast() else { throw Self.invalid }
                    pen.position = p
                }
            case 7:
                let child = unicode && !large ? try source.word() : try source.byte()
                // Extended scaled primitive references need a separate decoder.
                if large && child == 0 { throw Self.invalid }
                if active { try execute(child,large:large,depth:depth+1,pen:&pen) }
            case 8,9,12,13:
                let repeated = code == 9 || code == 13
                repeat {
                    try pen.step()
                    let delta = try SIMD2<Double>(source.signed(),source.signed())
                    if repeated && delta == .zero { break }
                    let bulge = code >= 12 ? try source.signed()/127 : 0
                    if active { try pen.move(delta*pen.scale,bulge:bulge) }
                } while repeated
            case 10,11:
                let a = code == 11 ? try source.byte() : 0
                let b = code == 11 ? try source.byte() : 0
                let hi = code == 11 ? try source.byte() : 0
                let radius = Double(hi*256 + (try source.byte()))*pen.scale
                let spec = try source.byte()
                let sign = spec & 128 == 0 ? 1.0 : -1.0
                let octants = spec & 15
                let start = Double((spec >> 4) & 7) + sign*Double(a)/256
                let span = Double(octants == 0 ? 8 : octants) + Double((b == 0 ? 256 : b)-256-a)/256
                if active {
                    guard span > 0, span <= 8, radius > 0 else { throw Self.invalid }
                    let t = start * .pi/4
                    let radial = SIMD2(cos(t),sin(t))*radius
                    try pen.arc(radial,sweep:sign*span * .pi/4)
                }
            case 14: skip = active
            case 15: throw Self.invalid
            default:
                if active {
                    let direction = code & 15
                    let delta = SIMD2(ShapePen.axis[direction],ShapePen.axis[(direction+12)%16])
                    try pen.move(delta*(Double(code >> 4)*pen.scale),bulge:0)
                }
            }
        }
        throw Self.invalid
    }
}

final class StrokeRun {
    let path: CGPath
    let width, above, below: Double
    let cost: Int
    init(path: CGPath,width: Double,above: Double,below: Double,cost: Int = 1) {
        self.cost = cost
        self.path = path
        self.width = width
        self.above = above
        self.below = below
    }
}

private struct ShapeBytes {
    var bytes: ArraySlice<UInt8>
    mutating func byte() throws -> Int {
        guard let value = bytes.popFirst() else { throw SHXFont.invalid }
        return Int(value)
    }
    mutating func word() throws -> Int {
        let low = try byte()
        return low + 256*(try byte())
    }
    mutating func signed() throws -> Double {
        Double(Int8(truncatingIfNeeded:try byte()))
    }
}

private struct ShapePen {
    static let axis: [Double] = [1,1,1,0.5,0,-0.5,-1,-1,-1,-1,-1,-0.5,0,0.5,1,1]
    var position = SIMD2<Double>.zero
    var stack = [SIMD2<Double>]()
    var down = true
    var scale = 1.0
    var segments = 0
    private var remaining = 32768
    let path = CGMutablePath()

    mutating func step() throws {
        guard remaining > 0 else { throw SHXFont.invalid }
        remaining -= 1
    }
    mutating func move(_ delta: SIMD2<Double>,bulge: Double) throws {
        if bulge != 0 && down {
            let k = (1/bulge-bulge)/4
            let radial = SIMD2(delta.y,-delta.x)*k - delta*0.5
            let end = position+delta
            try arc(radial,sweep:4*atan(bulge))
            position = end
        } else { try line(position+delta) }
    }
    mutating func arc(_ radial: SIMD2<Double>,sweep: Double) throws {
        let center = position-radial
        let count = down ? max(1,Int(ceil(abs(sweep)*24))) : 1
        for i in 1...count {
            let t = sweep*Double(i)/Double(count)
            let p = radial*cos(t) + SIMD2(-radial.y,radial.x)*sin(t)
            try line(center+p)
        }
    }
    mutating func line(_ end: SIMD2<Double>) throws {
        try step()
        guard abs(end.x) <= 1e7, abs(end.y) <= 1e7 else { throw SHXFont.invalid }
        if down {
            segments += 1
            let start = CGPoint(x:position.x,y:position.y)
            if path.isEmpty || path.currentPoint != start { path.move(to:start) }
            path.addLine(to:.init(x:end.x,y:end.y))
        }
        position = end
    }
}
