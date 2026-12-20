import SwiftUI

extension PaperMask {
    func border(_ screen: (SIMD2<Double>) -> CGPoint) -> Path? {
        switch boundary {
        case .rectangle: return nil
        case .ellipse(let center,let u,let v):
            let c = screen(center), x = screen(center+u), y = screen(center+v)
            let transform = CGAffineTransform(a:x.x-c.x,b:x.y-c.y,c:y.x-c.x,d:y.y-c.y,tx:c.x,ty:c.y)
            let disk = Path(ellipseIn:CGRect(x:-1,y:-1,width:2,height:2))
            return disk.applying(transform)
        case .polygon(let vertices):
            var path = Path()
            path.addLines(vertices.map(screen))
            path.closeSubpath()
            return path
        }
    }
}

struct TextOverlay: View {
    let drawing: Drawing
    let camera: Camera
    let hidden: Set<String>
    let query: String
    var body: some View {
        Canvas { context,size in
            let scale = Double(min(size.width,size.height))*0.86*camera.zoom/drawing.extent
            for label in drawing.labels where drawing.visible(label.layer,block:label.block,hidden:hidden) {
                let p = camera.screen(label.position,in:drawing,size:size)
                let match = !query.isEmpty && label.text.localizedCaseInsensitiveContains(query)
                let height = min(128,max(match ? 14 : 4,label.height*scale))
                var local = context
                if let clip = label.paperClip {
                    func screen(_ v: SIMD2<Double>) -> CGPoint {
                        camera.screen(.init(v.x,v.y,0),in:drawing,size:size)
                    }
                    let a = screen(clip.low), b = screen(clip.high)
                    local.clip(to:Path(CGRect(x:a.x,y:b.y,width:b.x-a.x,height:a.y-b.y)))
                    if let border = clip.border(screen) {
                        local.clip(to:border,style:FillStyle(eoFill:true))
                    }
                }
                local.translateBy(x:p.x,y:p.y)
                local.rotate(by:.radians(-label.angle-camera.yaw))
                let color = LayerInfo.color(label.rgb ?? drawing.layerInfo[label.layer]?.rgb ?? 0xffffff)
                let text = Text(label.text).font(.system(size:CGFloat(height))).foregroundColor(match ? .yellow : color)
                let index = (1...9).contains(label.attachment) ? label.attachment-1 : 6
                let anchor = UnitPoint(x:CGFloat(index%3)/2,y:CGFloat(index/3)/2)
                local.draw(text,at:.zero,anchor:anchor)
            }
        }.allowsHitTesting(false)
    }
}
