import Foundation
import simd

struct CADLabel {
    let position: SIMD3<Double>
    let layer: String
    let text: String
    let height: Double
    let angle: Double
    var block: Int?
}

struct Segment: Identifiable {
    let id: UInt64
    let layer: String
    let kind: String
    let a, b: SIMD3<Double>
    var block: Int?
}

struct Face {
    let layer: String
    let a,b,c: SIMD3<Double>
    var block: Int?
}

final class Drawing {
    var base: [Segment] = []
    var polylines: [UInt64:Polyline] = [:]
    var basePolylines: [UInt64:Polyline] = [:]
    var ribbons: [Face] = []
    private var ambiguousPolylines = Set<UInt64>()
    var baseLabels: [CADLabel] = []
    var baseFaces: [Face] = []
    var blocks: [BlockInstance] = []
    private var activeBlock: Int?
    var history = History()
    var patterns: [UInt64:LinePattern] = [:]
    var owners: [UInt64:UInt64] = [:]
    var lines: [Segment] = []
    var labels: [CADLabel] = []
    var faces: [Face] = []
    var omissions: [String: Int] = [:]
    var warning: Int32 = 0
    var layers: [String] = []
    var center = SIMD3<Double>.zero
    var extent = 1.0

    static func load(_ url: URL) throws -> Drawing {
        let d = Drawing()
        let ptr = Unmanaged.passUnretained(d).toOpaque()
        let dx = url.pathExtension.lowercased().hasPrefix("dxf")
        d.warning = oc_read_blocks(url.path, dx ? 1 : 0, ptr, { raw, id, type, layer, p, q in
            guard let raw, let type, let layer else { return }
            let result = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let name = String(validatingUTF8: layer) ?? "未知图层"
            let kind = String(cString: type)
            guard let a = p?.pointee, let b = q?.pointee else {
                result.omissions[name + " · " + kind, default: 0] += 1
                return
            }
            result.lines.append(Segment(id: id, layer: name, kind: kind,
                                        a: .init(a.x,a.y,a.z), b: .init(b.x,b.y,b.z),block:result.activeBlock))
        }, { raw, _, layer, bytes, wide, origin, height, angle in
            guard let raw, let bytes, let layer else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            let name = String(validatingUTF8:layer) ?? "未知图层"
            let value: String?
            if wide != 0 {
                value = String(decodingCString:bytes.assumingMemoryBound(to:UInt16.self),as:UTF16.self)
            } else {
                value = String(validatingUTF8:bytes.assumingMemoryBound(to:CChar.self))
            }
            guard let value, (origin.x + origin.y + origin.z + height + angle).isFinite else {
                d.omissions[name + " · 文字编码或位置异常",default:0] += 1
                return
            }
            let plain = value.replacingOccurrences(of:"\\P",with:"\n")
            d.labels.append(CADLabel(position:.init(origin.x,origin.y,origin.z),layer:name,
                                     text:plain,height:height,angle:angle,block:d.activeBlock))
        }, { raw,layer,a,b,c in
            guard let raw,let layer else { return }
            let scene = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            guard (a.x+a.y+a.z+b.x+b.y+b.z+c.x+c.y+c.z).isFinite else {
                scene.omissions["无效面片",default:0] += 1
                return
            }
            scene.faces.append(Face(layer:String(validatingUTF8:layer) ?? "未知图层",
                                    a:.init(a.x,a.y,a.z),b:.init(b.x,b.y,b.z),c:.init(c.x,c.y,c.z),block:scene.activeBlock))
        }, { raw,enter,ref,definition,origin,x,y in
            guard let raw else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            if enter != 0 {
                let instance = BlockInstance(parent:d.activeBlock,reference:ref,definition:definition,
                    basis:.init(columns:(.init(x.x,x.y,0),.init(y.x,y.y,0),.init(origin.x,origin.y,1))))
                d.activeBlock = d.blocks.count
                d.blocks.append(instance)
            } else if let current = d.activeBlock {
                d.activeBlock = d.blocks[current].parent
            }
        }, { raw,id,layer,index,closed,p,k,start,end in
            guard let raw, let layer, id != 0 else { return }
            let d = Unmanaged<Drawing>.fromOpaque(raw).takeUnretainedValue()
            guard !d.ambiguousPolylines.contains(id) else { return }
            if index == 0 && d.polylines[id] == nil {
                d.polylines[id] = Polyline(id:id,layer:String(validatingUTF8:layer) ?? "未知图层",z:p.z,closed:closed != 0)
            }
            guard d.polylines[id]?.vertices.count == Int(index), index < 100000,
                  p.x.isFinite, p.y.isFinite, p.z.isFinite, k.isFinite, start.isFinite, end.isFinite else {
                d.ambiguousPolylines.insert(id)
                d.polylines.removeValue(forKey:id)
                d.omissions["多段线不可编辑",default:0] += 1
                return
            }
            d.polylines[id]?.vertices.append(PolyVertex(point:.init(p.x,p.y),bulge:k,start:start,end:end))
        })
        guard d.warning >= 0 else {
            throw CADFailure(reason: d.warning == -3 ? "图纸超过当前预览容量。" : "无法读取模型空间，请检查图纸格式。")
        }
        d.layers = Set(d.lines.map { $0.layer } + d.labels.map { $0.layer } + d.faces.map { $0.layer }).sorted()
        d.base = d.lines
        d.basePolylines = d.polylines
        d.refreshWidths()
        d.baseLabels = d.labels
        d.baseFaces = d.faces
        d.fit()
        return d
    }
    func fit() {
        let d = self
        if let start = d.lines.first?.a ?? d.labels.first?.position ?? d.faces.first?.a {
            var low = start, high = start
            for line in d.lines {
                for i in 0..<3 {
                    low[i] = min(low[i],line.a[i],line.b[i])
                    high[i] = max(high[i],line.a[i],line.b[i])
                }
            }
            for face in faces {
                for i in 0..<3 {
                    low[i] = min(low[i],face.a[i],face.b[i],face.c[i])
                    high[i] = max(high[i],face.a[i],face.b[i],face.c[i])
                }
            }
            for label in labels {
                for i in 0..<3 {
                    low[i] = min(low[i],label.position[i])
                    high[i] = max(high[i],label.position[i])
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
