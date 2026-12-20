import Foundation

struct PaperLayout: Identifiable, Equatable {
    let id: UInt64
    let name: String
    let order: UInt32
}

struct PaperProjection {
    let center, half, target, view: SIMD2<Double>
    let angle, scale: Double

    init?(_ w: OCSheetWindow) {
        let values = [w.center.x,w.center.y,w.target.x,w.target.y,w.view_x,w.view_y,
                      w.width,w.height,w.view_height,w.twist]
        guard values.allSatisfy({ $0.isFinite }), w.width > 0, w.height > 0, w.view_height > 0,
              (w.height/w.view_height).isFinite else { return nil }
        center = .init(w.center.x,w.center.y)
        half = .init(w.width/2,w.height/2)
        target = .init(w.target.x,w.target.y)
        view = .init(w.view_x,w.view_y)
        angle = w.twist
        scale = w.height/w.view_height
    }

    func project(_ p: SIMD3<Double>) -> SIMD2<Double> {
        let a = SIMD2(p.x,p.y)-target
        let c = cos(angle),s = sin(angle)
        let rotated = SIMD2(a.x*c-a.y*s,a.x*s+a.y*c)
        return center+(rotated-view)*scale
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
        return (.init(p.x,p.y,0),.init(q.x,q.y,0))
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
            if !model.hatches.isEmpty { page.omissions["视口填充",default:0] += model.hatches.count }
            if !model.faces.isEmpty { page.omissions["视口面片仅显示边线",default:0] += model.faces.count }
            if !model.ribbons.isEmpty { page.omissions["视口变宽线仅显示中心线",default:0] += 1 }
            if model.warning != 0 || !model.omissions.isEmpty { page.omissions["模型预览不完整",default:0] += 1 }
        }
        var remaining = 8000000
        for window in page.windows {
            try Task.checkCancellation()
            guard let vp = PaperProjection(window) else {
                page.omissions["无效视口",default:0] += 1
                continue
            }
            remaining -= model.lines.count + model.labels.count
            if remaining < 0 {
                page.omissions["视口超过预览容量",default:0] += 1
                continue
            }
            for (i,line) in model.lines.enumerated() {
                if i % 8192 == 0 { try Task.checkCancellation() }
                guard model.visible(line.layer,block:line.block,hidden:hidden),
                      let (a,b) = vp.clip(line.a,line.b) else { continue }
                guard page.lines.count < 1000000 else { throw CADFailure(reason:"布局线段超过预览容量。") }
                page.lines.append(Segment(id:line.id,layer:line.layer,kind:"VIEWPORT_EDGE",a:a,b:b,
                                          rgb:line.rgb ?? model.layerInfo[line.layer]?.rgb))
            }
            for label in model.labels where model.visible(label.layer,block:label.block,hidden:hidden) {
                let pos = vp.project(label.position)
                let height = label.height*vp.scale
                guard height.isFinite, abs(pos.x-vp.center.x)<=vp.half.x,
                      abs(pos.y-vp.center.y)<=vp.half.y else { continue }
                guard page.labels.count < 100000 else { throw CADFailure(reason:"布局文字超过预览容量。") }
                var copy = CADLabel(position:.init(pos.x,pos.y,0),layer:label.layer,text:label.text,
                                    height:height,angle:label.angle+vp.angle,attachment:label.attachment,
                                    rgb:label.rgb ?? model.layerInfo[label.layer]?.rgb)
                copy.paperClip = [vp.center-vp.half,vp.center+vp.half]
                page.labels.append(copy)
            }
        }
        page.refreshLayers()
        page.fit()
        return page
    }
}
