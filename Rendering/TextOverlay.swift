import SwiftUI
import CoreText

extension PaperMask {
    func border(_ screen: (SIMD2<Double>) -> CGPoint) -> Path? {
        switch boundary {
        case .rectangle: return nil
        case .ellipse(let center,let u,let v):
            let c = screen(center), x = screen(center+u), y = screen(center+v)
            // A transformed system ellipse can flatten differently for hit
            // tests and clipping. Use a shared screen-space chord tolerance.
            let dx = SIMD2(Double(x.x-c.x),Double(x.y-c.y))
            let dy = SIMD2(Double(y.x-c.x),Double(y.y-c.y))
            let bound = hypot(dx.x,dx.y)+hypot(dy.x,dy.y)
            let count = Int(min(4096,max(128,ceil(Double.pi*sqrt(bound/0.04)))))
            var path = Path()
            for i in 0..<count {
                let angle = 2*Double.pi*Double(i)/Double(count)
                let offset = dx*cos(angle)+dy*sin(angle)
                let point = CGPoint(x:c.x+CGFloat(offset.x),y:c.y+CGFloat(offset.y))
                if i == 0 { path.move(to:point) }
                else { path.addLine(to:point) }
            }
            path.closeSubpath()
            return path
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
            var borders = [UInt64:Path]()
            for label in drawing.labels where drawing.visible(label.layer,block:label.block,hidden:hidden) {
                let p = camera.screen(label.position,in:drawing,size:size)
                let match = label.matches(query)
                let height = min(128,max(match ? 14 : 4,label.height*scale))
                var local = context
                if let clip = label.paperClip {
                    func screen(_ v: SIMD2<Double>) -> CGPoint {
                        camera.screen(.init(v.x,v.y,0),in:drawing,size:size)
                    }
                    let a = screen(clip.low), b = screen(clip.high)
                    local.clip(to:Path(CGRect(x:a.x,y:b.y,width:b.x-a.x,height:a.y-b.y)))
                    if clip.handle != 0 {
                        if borders[clip.handle] == nil { borders[clip.handle] = clip.border(screen) }
                        if let border = borders[clip.handle] {
                            local.clip(to:border,style:FillStyle(eoFill:true))
                        }
                    }
                }
                let color = LayerInfo.color(label.rgb ?? drawing.layerInfo[label.layer]?.rgb ?? 0xffffff)
                if let line = SingleLine(label) {
                    let origin = camera.screen(line.origin,in:drawing,size:size)
                    let c = cos(camera.yaw), s = sin(camera.yaw)
                    func vector(_ v: SIMD3<Double>) -> CGPoint {
                        CGPoint(x:(v.x*c-v.y*s)*scale,y:-(v.x*s+v.y*c)*cos(camera.pitch)*scale)
                    }
                    let x = vector(line.x), y = vector(line.y)
                    let matrix = CGAffineTransform(a:x.x,b:x.y,c:y.x,d:y.y,tx:origin.x,ty:origin.y)
                    let area = abs(x.x*y.y-x.y*y.x)
                    guard area.isFinite, area > 1e-12, origin.x.isFinite, origin.y.isFinite else { continue }
                    local.withCGContext { cg in
                        cg.saveGState()
                        cg.concatenate(matrix)
                        cg.textMatrix = .identity
                        cg.textPosition = .zero
                        let ink = UIColor(match ? Color.yellow : color).cgColor
                        func drawStroke(_ run: StrokeRun,_ factor: CGFloat) {
                            cg.setStrokeColor(ink)
                            cg.setLineWidth(max(0.8*factor/sqrt(area),CGFloat(run.above)*0.035))
                            cg.setLineJoin(.round)
                            cg.setLineCap(.round)
                            cg.addPath(run.path)
                            cg.strokePath()
                        }
                        if let layout = line.paragraph {
                            for row in layout.rows {
                                cg.saveGState()
                                cg.translateBy(x:CGFloat(row.left),y:CGFloat(layout.height-row.baseline))
                                let cap = CGFloat(row.cap)
                                cg.scaleBy(x:1/cap,y:1/cap)
                                cg.textMatrix = .identity
                                cg.textPosition = .zero
                                if let path = row.strokes { drawStroke(path,cap) }
                                else if let text = row.line {
                                    cg.setFillColor(ink)
                                    CTLineDraw(text,cg)
                                }
                                cg.restoreGState()
                            }
                        } else if let run = line.strokes {
                            drawStroke(run,1)
                        } else if let text = line.line {
                            cg.setFillColor(ink)
                            CTLineDraw(text,cg)
                        }
                        cg.restoreGState()
                    }
                    continue
                }
                local.translateBy(x:p.x,y:p.y)
                local.rotate(by:.radians(-label.angle-camera.yaw))
                let text = Text(label.text).font(.system(size:CGFloat(height))).foregroundColor(match ? .yellow : color)
                let index = (1...9).contains(label.attachment) ? label.attachment-1 : 6
                let anchor = UnitPoint(x:CGFloat(index%3)/2,y:CGFloat(index/3)/2)
                if let width = label.mtextWidth, width > 0, label.height > 0 {
                    let resolved = local.resolve(text)
                    let limit = CGFloat(max(height,min(100000,width/label.height*height)))
                    let measured = resolved.measure(in:CGSize(width:limit,height:CGFloat.greatestFiniteMagnitude))
                    let w = min(limit,ceil(measured.width)+1), h = ceil(measured.height)+1
                    local.draw(resolved,in:CGRect(x:-w*anchor.x,y:-h*anchor.y,width:w,height:h))
                } else { local.draw(text,at:.zero,anchor:anchor) }
            }
        }.allowsHitTesting(false)
    }
}
