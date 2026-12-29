import Foundation
import simd

/// One rational Bézier segment. Keep coordinates Euclidean to avoid
/// multiplying large world coordinates by the original DXF weights.
struct SplineSpan {
    typealias P = SIMD3<Double>
    struct Control {
        var p: P
        var w: Double
        func blend(_ other: Control,_ t: Double) -> Control {
            let a = w*(1-t), b = other.w*t
            return Control(p:p+(other.p-p)*(b/(a+b)),w:a+b)
        }
    }
    let net: [Control]
    var a: P { net[0].p }
    var b: P { net[net.count-1].p }

    // Elevate the numerator by one degree and subtract W(t) times the
    // chord. Divide each coefficient by the corresponding elevated
    // denominator coefficient. Positive weights give a convex hull bound.
    var deviation: Double {
        var bound = 0.0
        for i in 1..<net.count {
            let l = net[i-1], r = net[i]
            let x = Double(i)*l.w, y = Double(net.count-i)*r.w
            let delta = (l.p-b)*(x/(x+y)) + (r.p-a)*(y/(x+y))
            let length = simd_length(delta)
            if !length.isFinite { return .infinity }
            bound = max(bound,length)
        }
        return bound
    }

    func point(_ t: Double) -> P {
        var v = net
        for n in stride(from:v.count-1,through:1,by:-1) {
            for i in 0..<n { v[i] = v[i].blend(v[i+1],t) }
        }
        return v[0].p
    }

    func halves() -> [SplineSpan] {
        var v = net, l = [net[0]], r = [net[net.count-1]]
        for n in stride(from:v.count-1,through:1,by:-1) {
            for i in 0..<n { v[i] = v[i].blend(v[i+1],0.5) }
            l.append(v[0])
            r.append(v[n-1])
        }
        return [SplineSpan(net:l),SplineSpan(net:r.reversed())]
    }

    static func extract(_ s: CADSpline) throws -> [SplineSpan] {
        try s.validate()
        let maxWeight = s.weights?.max() ?? 1
        let controls = s.controls.indices.map { Control(p:s.controls[$0],w:(s.weights?[$0] ?? 1)/maxWeight) }
        guard controls.allSatisfy({ $0.w.isNormal }) else { throw CADSpline.invalid }
        let d = s.degree, k = s.knots
        var spans = [SplineSpan]()
        for i in d..<controls.count where k[i] < k[i+1] {
            var net = [Control]()
            // Evaluate the de Boor blossom at d-j left and j right
            // knots. This also handles unclamped periodic seams.
            for j in 0...d {
                var v = Array(controls[(i-d)...i])
                for step in 1...d {
                    let t = step <= d-j ? k[i] : k[i+1]
                    for q in stride(from:d,through:step,by:-1) {
                        let start = k[i-d+q]
                        let width = k[i+q-step+1]-start
                        guard width.isFinite, width > 0 else { throw CADSpline.invalid }
                        v[q] = v[q-1].blend(v[q],(t-start)/width)
                    }
                }
                net.append(v[d])
            }
            let span = SplineSpan(net:net)
            guard span.deviation.isFinite else { throw CADSpline.invalid }
            spans.append(span)
        }
        return spans
    }
}
