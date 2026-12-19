import Foundation

struct Segment: Identifiable {
    let id: UInt64
    let layer: String
    let kind: String
    let a, b: SIMD3<Double>
}

final class Drawing {
    var base: [Segment] = []
    var history = History()
    var lines: [Segment] = []
    var omissions: [String: Int] = [:]
    var warning: Int32 = 0
    var layers: [String] = []
    var center = SIMD3<Double>.zero
    var extent = 1.0

    static func load(_ url: URL) throws -> Drawing {
        let d = Drawing()
        let ptr = Unmanaged.passUnretained(d).toOpaque()
        let dx = url.pathExtension.lowercased().hasPrefix("dxf")
        d.warning = oc_read(url.path, dx ? 1 : 0, ptr) { raw, id, type, layer, p, q in
            guard let raw, let type, let layer else { return }
            let result = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let name = String(validatingUTF8: layer) ?? "未知图层"
            let kind = String(cString: type)
            guard let a = p?.pointee, let b = q?.pointee else {
                result.omissions[name + " · " + kind, default: 0] += 1
                return
            }
            result.lines.append(Segment(id: id, layer: name, kind: kind,
                                        a: .init(a.x,a.y,a.z), b: .init(b.x,b.y,b.z)))
        }
        guard d.warning >= 0 else {
            throw CADFailure(reason: d.warning == -3 ? "图纸超过当前预览容量。" : "无法读取模型空间，请检查图纸格式。")
        }
        d.layers = Set(d.lines.map { $0.layer }).sorted()
        d.base = d.lines
        d.fit()
        return d
    }
    func fit() {
        let d = self
        if let start = d.lines.first?.a {
            var low = start, high = start
            for line in d.lines {
                for i in 0..<3 {
                    low[i] = min(low[i],line.a[i],line.b[i])
                    high[i] = max(high[i],line.a[i],line.b[i])
                }
            }
            d.center = low * 0.5 + high * 0.5
            let span = high - low
            d.extent = max(span.x,span.y,span.z,1e-9)
        }
    }
}
struct CADFailure: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}
