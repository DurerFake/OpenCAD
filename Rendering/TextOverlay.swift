import SwiftUI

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
