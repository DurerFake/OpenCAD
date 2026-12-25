import Foundation
import simd

struct PaperLayout: Identifiable, Equatable {
    let id: UInt64
    let name: String
    let order: UInt32
}

struct PaperWindow {
    let value: OCSheetWindow
    let frozen: Set<String>
}

struct PaperProjection {
    let center, half, view: SIMD2<Double>
    let target, right, up: SIMD3<Double>
    let angle, scale: Double
    let top: Bool

    // A viewport's model geometry occupies a depth interval behind paper
    // graphics. Keep projected XY independent from the depth normalization.
    let normal: SIMD3<Double>
    private let depthOrigin: SIMD3<Double>
    private let depthExtent: Double

    init?(_ w: OCSheetWindow,model: Drawing? = nil) {
        let values = [w.center.x,w.center.y,w.target.x,w.target.y,w.view_x,w.view_y,
                      w.width,w.height,w.view_height,w.twist,w.target.z,w.direction.x,w.direction.y,w.direction.z]
        guard values.allSatisfy({ $0.isFinite }), w.width > 0, w.height > 0, w.view_height > 0,
              (w.height/w.view_height).isFinite else { return nil }
        center = .init(w.center.x,w.center.y)
        half = .init(w.width/2,w.height/2)
        target = .init(w.target.x,w.target.y,w.target.z)
        // DCS basis according to the arbitrary-axis rule. The view direction
        // points from target towards the observer. Twist acts after projection.
        let direction = SIMD3(w.direction.x,w.direction.y,w.direction.z)
        let length = simd_length(direction)
        guard length > 0, length.isFinite else { return nil }
        normal = direction/length
        depthOrigin = model?.center ?? .zero
        if let model, !model.faces.isEmpty || !model.ribbons.isEmpty {
            depthExtent = model.extent
        } else { depthExtent = 0 }
        top = normal.x == 0 && normal.y == 0 && normal.z > 0
        let nearPole = abs(normal.x) < 1.0/64 && abs(normal.y) < 1.0/64
        let reference = nearPole ? SIMD3<Double>(0,1,0) : SIMD3<Double>(0,0,1)
        let x = simd_normalize(simd_cross(reference,normal))
        let y = simd_cross(normal,x)
        let c = cos(w.twist), s = sin(w.twist)
        right = x*c-y*s
        up = x*s+y*c
        view = .init(w.view_x,w.view_y)
        angle = w.twist
        scale = w.height/w.view_height
    }

    func project(_ p: SIMD3<Double>) -> SIMD2<Double> {
        let a = p-target
        let rotated = SIMD2(simd_dot(a,right),simd_dot(a,up))
        return center+(rotated-view)*scale
    }

    func depth(_ p: SIMD3<Double>) -> Double {
        guard depthExtent > 0 else { return 0 }
        let z = simd_dot((p-depthOrigin)/depthExtent,normal)
        return (z-1)*max(half.x,half.y)*0.5
    }

    // Clip each chord in paper coordinates. A segment may cross both sides
    // of the viewport with neither endpoint inside.
    func clip(_ first: SIMD3<Double>,_ last: SIMD3<Double>) -> (SIMD3<Double>,SIMD3<Double>)? {
        let a = project(first), delta = project(last)-a
        var lo = 0.0, hi = 1.0
        for i in 0..<2 {
            guard a[i].isFinite, delta[i].isFinite else { return nil }
            let left = center[i]-half[i],right = center[i]+half[i]
            if delta[i] == 0 {
                if a[i] < left || a[i] > right { return nil }
            } else {
                let t = (left-a[i])/delta[i],u = (right-a[i])/delta[i]
                lo = max(lo,min(t,u))
                hi = min(hi,max(t,u))
                if lo >= hi { return nil }
            }
        }
        let p = a+delta*lo,q = a+delta*hi
        guard p != q else { return nil }
        let z = depth(first), dz = depth(last)-z
        guard z.isFinite, dz.isFinite else { return nil }
        return (.init(p.x,p.y,z+lo*dz),.init(q.x,q.y,z+hi*dz))
    }
}

extension Library {
    func sheet(_ layout: PaperLayout,item: Project,model: Drawing,hidden: Set<String>) throws -> Drawing {
        guard layout.id != 0, model.layoutID == 0, model.layouts.contains(layout) else {
            throw CADFailure(reason:"找不到所选布局。")
        }
        let page = try Drawing.load(item.url,layout:layout.id)
        guard page.layouts.contains(layout) else { throw CADFailure(reason:"布局信息已变化，请重新打开图纸。") }
        if !page.windows.isEmpty {
            if model.warning != 0 || !model.omissions.isEmpty { page.omissions["模型预览不完整",default:0] += 1 }
        }
        var remaining = 8000000
        var clipBudget = 32000000
        var surfaceBudget = 32000000
        var surfaceVisits = 8000000
        var fillBudget = 32000000
        var fillVisits = 8000000
        for window in page.windows {
            try Task.checkCancellation()
            let excluded = hidden.union(window.frozen)
            guard let vp = PaperProjection(window.value,model:model) else {
                page.omissions["无效视口",default:0] += 1
                continue
            }
            guard let mask = PaperMask(vp,handle:window.value.boundary,page:page) else {
                page.omissions["无法解析视口裁剪边界",default:0] += 1
                continue
            }
            remaining -= model.lines.count + model.labels.count
            if remaining < 0 {
                page.omissions["视口超过预览容量",default:0] += 1
                continue
            }
            for (i,line) in model.lines.enumerated() {
                if i % 8192 == 0 { try Task.checkCancellation() }
                guard model.visible(line.layer,block:line.block,hidden:excluded),
                      let (a,b) = vp.clip(line.a,line.b) else { continue }
                clipBudget -= mask.cost
                guard clipBudget >= 0 else { throw CADFailure(reason:"视口裁剪超出预览容量。") }
                try mask.pieces(a,b) { first,last in
                    guard page.lines.count < 1000000 else { throw CADFailure(reason:"布局线段超过预览容量。") }
                    page.lines.append(Segment(id:line.id,layer:line.layer,kind:"VIEWPORT_EDGE",a:first,b:last,
                                              rgb:line.rgb ?? model.layerInfo[line.layer]?.rgb))
                }
            }
            let hasSurfaces = !model.faces.isEmpty || !model.ribbons.isEmpty
            let clipper = hasSurfaces || !model.hatches.isEmpty ? (try? PaperFill(vp,mask:mask)) : nil
            if hasSurfaces {
                surfaceVisits -= model.faces.count + model.ribbons.count
                if surfaceVisits < 0 || surfaceBudget < 0 {
                    page.omissions["视口面片超过预览容量",default:0] += 1
                } else if let clipper {
                    do {
                        try clipper.surfaces(from:model,to:page,hidden:excluded,budget:&surfaceBudget)
                    } catch is CADFailure {
                        page.omissions["视口面片裁剪失败或超限",default:0] += 1
                    }
                } else {
                    page.omissions["视口面片边界无法分解",default:0] += 1
                }
            }
            if !model.hatches.isEmpty {
                fillVisits -= model.hatchVertices
                if fillVisits < 0 || fillBudget < 0 {
                    page.omissions["视口填充超过预览容量",default:0] += 1
                } else if let clipper {
                    for fill in model.hatches where model.visible(fill.layer,block:fill.block,hidden:excluded) {
                        do {
                            let limit = 1000000-page.hatchVertices
                            if let projected = try clipper.project(fill,budget:&fillBudget,limit:limit) {
                                try page.addHatch(projected)
                            }
                        } catch is CADFailure {
                            page.omissions["视口填充裁剪失败或超限",default:0] += 1
                            if fillBudget < 0 { break }
                        }
                    }
                } else {
                    page.omissions["视口填充边界无法分解",default:0] += 1
                }
            }
            for label in model.labels where model.visible(label.layer,block:label.block,hidden:excluded) {
                let pos = vp.project(label.position)
                let height = label.height*vp.scale
                clipBudget -= mask.cost
                guard clipBudget >= 0 else { throw CADFailure(reason:"文字裁剪超出预览容量。") }
                guard height.isFinite, mask.contains(pos) else { continue }
                guard vp.top else {
                    page.omissions["非俯视视口文字",default:0] += 1
                    continue
                }
                guard page.labels.count < 100000 else { throw CADFailure(reason:"布局文字超过预览容量。") }
                var copy = CADLabel(position:.init(pos.x,pos.y,0),layer:label.layer,text:label.text,
                                    height:height,angle:label.angle+vp.angle,attachment:label.attachment,
                                    rgb:label.rgb ?? model.layerInfo[label.layer]?.rgb,attributeTag:label.attributeTag,
                                    mtextWidth:label.mtextWidth.map { $0*vp.scale },frame:label.frame?.rotated(vp.angle,scale:vp.scale),font:label.font,mtext:label.mtext)
                copy.paperClip = mask
                page.labels.append(copy)
            }
        }
        page.applyFonts(model.strokeFonts)
        page.refreshLayers()
        page.fit()
        return page
    }
}
