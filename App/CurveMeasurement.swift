import SwiftUI
import simd

enum SnapKind: String, CaseIterable {
    case endpoint = "端点", midpoint = "中点", center = "圆心", quadrant = "象限点", intersection = "交点"
}

struct CircularFeature {
    let id: UInt64
    let layer: String
    let range: Range<Int>
    let center: SIMD3<Double>
    let radius: Double
    let start: Double
    // Signed for polyline arcs. A full circle has no distinguished endpoints.
    let sweep: Double
    let closed: Bool

    var length: Double { radius * abs(sweep) }
    var area: Double { radius * length / 2 }
    var diameter: Double { radius * 2 }
    var degrees: Double { abs(sweep) * 180 / .pi }

    func point(_ t: Double) -> SIMD3<Double> {
        let angle = start+sweep*t
        return center+SIMD3(cos(angle),sin(angle),0)*radius
    }

    private func includesAngle(_ angle: Double) -> Bool {
        let delta = angle-start
        let span = CADArc.normalized(sweep < 0 ? -delta : delta)
        return closed || span <= abs(sweep)+1e-12 || span > 2 * .pi-1e-12
    }

    func includes(_ p: SIMD3<Double>) -> Bool {
        includesAngle(atan2(p.y-center.y,p.x-center.x))
    }

    func quadrants(_ add: (SIMD3<Double>) -> Void) {
        let offsets: [SIMD3<Double>] = [.init(radius,0,0),.init(0,radius,0),.init(-radius,0,0),.init(0,-radius,0)]
        for i in offsets.indices {
            if includesAngle(Double(i) * .pi / 2) { add(center+offsets[i]) }
        }
    }

    var label: String {
        let dimensions = String(format:"半径 %.9g   直径 %.9g",radius,diameter)
        if closed { return dimensions + String(format:"\n周长 %.9g   面积 %.9g",length,area) }
        return dimensions + String(format:"\n弧长 %.9g   圆心角 %.9g°\n扇形面积 %.9g",length,degrees,area)
    }
}

extension Drawing {
    // Cache ranges into the real display list for hit testing. No preview
    // vertex is used to infer the radius or the included angle.
    func indexCurves() {
        curves.removeAll(keepingCapacity:true)
        guard !circles.isEmpty || !arcs.isEmpty || !polylines.isEmpty else { return }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let id = line.id
            guard line.block == nil && (line.kind == "CIRCLE" || line.kind == "ARC" || polylines[id] != nil) else {
                i += 1
                continue
            }
            var end = i+1
            while end < lines.count && lines[end].id == id && lines[end].block == nil &&
                    lines[end].kind != "LOCAL_DIMENSION" { end += 1 }
            if line.kind == "CIRCLE", let circle = circles[id] {
                curves.append(.init(id:id,layer:line.layer,range:i..<end,center:circle.center,
                                    radius:circle.radius,start:0,sweep:2 * .pi,closed:true))
            } else if line.kind == "ARC", let arc = arcs[id] {
                curves.append(.init(id:id,layer:line.layer,range:i..<end,center:arc.center,
                                    radius:arc.radius,start:arc.start,sweep:arc.sweep,closed:false))
            } else if let path = polylines[id], path.edgeCount > 0 {
                var cursor = i
                let initial = curves.count
                for j in 0..<path.edgeCount {
                    let v = path.vertices[j]
                    let k = v.bulge
                    let delta = path.vertices[(j+1)%path.vertices.count].point-v.point
                    if abs(k) < 1e-12 { cursor += 1; continue }
                    guard k.isFinite else { cursor = end+1; break }
                    let sweep = 4*atan(k)
                    let next = cursor+1+Int(abs(sweep)*24)
                    guard next <= end else { cursor = end+1; break }
                    let shift = delta*0.5 + SIMD2(-delta.y,delta.x)*((1/k-k)/4)
                    let c = v.point+shift
                    let radius = hypot(shift.x,shift.y)
                    if radius > 0 && radius.isFinite && c.x.isFinite && c.y.isFinite {
                        curves.append(.init(id:id,layer:path.layer,range:cursor..<next,center:.init(c.x,c.y,path.z),
                                            radius:radius,start:atan2(-shift.y,-shift.x),sweep:sweep,closed:false))
                    }
                    cursor = next
                }
                if cursor != end { curves.removeSubrange(initial...) }
            }
            i = end
        }
    }
}

struct MeasurementBar: View {
    @Binding var ruler: Measurement
    var body: some View {
        HStack(spacing:12) {
            if ruler.mode != .curve {
                Menu {
                    Picker("捕捉",selection:$ruler.snap) {
                        ForEach(SnapKind.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Label(ruler.snap.rawValue,systemImage:"scope").font(.footnote)
                }.onChange(of:ruler.snap) { _ in ruler.hint = nil }
            }
            Text(ruler.label).font(.footnote.monospacedDigit()).textSelection(.enabled)
                .frame(maxWidth:.infinity,alignment:.leading)
            Button("清除") { ruler = Measurement(mode:ruler.mode,snap:ruler.snap) }
        }.padding(.horizontal).padding(.top,8)
    }
}
