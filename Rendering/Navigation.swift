import SwiftUI

enum StandardView: String, CaseIterable {
    case top = "俯视", front = "前视", right = "右视", iso = "等轴测"
    var camera: Camera {
        switch self {
        case .top: return Camera()
        case .front: return Camera(pitch:-Double.pi/2)
        case .right: return Camera(yaw:-Double.pi/2,pitch:-Double.pi/2)
        case .iso: return Camera(yaw:-Double.pi/4,pitch:-acos(1/sqrt(3.0)))
        }
    }
}

extension Camera {
    // Use the visible projected bounds without changing the model-space origin.
    func fitted(_ d: Drawing,hidden: Set<String>,size: CGSize) -> Camera {
        var result = Camera(yaw:yaw,pitch:pitch,wireframe:wireframe)
        guard size.width > 0, size.height > 0 else { return result }
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        let c = cos(yaw),s = sin(yaw),u = cos(pitch),v = sin(pitch)
        func include(_ p: SIMD3<Double>) {
            let q = (p-d.center)/d.extent
            let x = q.x*c-q.y*s
            let y = (q.x*s+q.y*c)*u-q.z*v
            if x.isFinite && y.isFinite {
                minX = min(minX,x)
                maxX = max(maxX,x)
                minY = min(minY,y)
                maxY = max(maxY,y)
            }
        }
        for line in d.lines where d.visible(line.layer,block:line.block,hidden:hidden) {
            include(line.a)
            include(line.b)
        }
        for face in [d.faces,d.ribbons].joined() where d.visible(face.layer,block:face.block,hidden:hidden) {
            include(face.a)
            include(face.b)
            include(face.c)
        }
        for hatch in d.hatches where d.visible(hatch.layer,block:hatch.block,hidden:hidden) {
            let a = hatch.bounds[0], b = hatch.bounds[1]
            include(a)
            include(b)
            include(.init(a.x,b.y,a.z))
            include(.init(b.x,a.y,a.z))
        }
        for label in d.labels where d.visible(label.layer,block:label.block,hidden:hidden) {
            if let line = SingleLine(label) {
                for point in line.corners { include(point) }
                continue
            }
            let span = label.textSpan
            let width = span.x * label.height
            let height = span.y * label.height
            let c = cos(label.angle), s = sin(label.angle)
            let along = SIMD3<Double>(c * width,s * width,0)
            let up = SIMD3<Double>(-s * height,c * height,0)
            let n = (1...9).contains(label.attachment) ? label.attachment-1 : 6
            let origin = label.position - along*(Double(n%3)/2) - up*(1-Double(n/3)/2)
            include(origin)
            include(origin+along)
            include(origin+up)
            include(origin+along+up)
        }
        guard minX.isFinite, minY.isFinite else { return result }
        let w = Double(size.width),h = Double(size.height)
        let unit = min(w,h)
        let span = max((maxX-minX)*unit/w,(maxY-minY)*unit/h)
        result.zoom = span > 1e-12 ? min(2000,1/span) : 1
        let factor = unit*0.86*result.zoom
        result.offset = .init(width:-(minX+maxX)*factor*0.5,height:(minY+maxY)*factor*0.5)
        return result
    }

    static func focused(_ label: CADLabel,in d: Drawing,size: CGSize) -> Camera {
        var result = Camera()
        let unit = Double(min(size.width,size.height))
        guard unit > 0 else { return result }
        let span = label.textSpan
        let targetHeight = min(22,unit*0.4/max(1,hypot(span.x,span.y)))
        let relative = max(1e-10,label.height/d.extent)
        result.zoom = min(2000,max(0.02,targetHeight/(unit*0.86*relative)))
        let line = SingleLine(label)
        if let line {
            let width = abs(line.along.x)+abs(line.up.x)
            let height = abs(line.along.y)+abs(line.up.y)
            let ratio = max(width/Double(size.width),height/Double(size.height))
            if ratio > 0 {
                result.zoom = min(result.zoom,0.85*d.extent/(ratio*unit*0.86))
            }
        }
        let p = result.screen(line?.center ?? label.position,in:d,size:size)
        result.offset = CGSize(width:size.width/2-p.x,height:size.height/2-p.y)
        return result
    }
}
