import Foundation

struct CADSpline: Codable, Identifiable, Equatable {
    var id: UInt64
    var layer: String
    let degree: Int
    var controls: [SIMD3<Double>]
    let knots: [Double]
    var weights: [Double]?
    // Absent on open splines so earlier saved histories still decode.
    var topology: Int? = nil
    var periodic: Bool { ((topology ?? 0) & 2) != 0 }
    var segmentKind: String { topology == nil ? "SPLINE" : "CLOSED_SPLINE" }
    var uniqueCount: Int { controls.count - (periodic ? degree : (topology == nil ? 0 : 1)) }

    mutating func synchronizeSeam() {
        guard uniqueCount > 0 else { return }
        for i in uniqueCount..<controls.count {
            controls[i] = controls[i-uniqueCount]
            if var values = weights {
                values[i] = values[i-uniqueCount]
                weights = values
            }
        }
    }

    static var invalid: CADFailure {
        CADFailure(reason:"请检查样条次数、同高控制点、正权重和节点向量。闭合用 C，周期控制点用 P，含接缝最多 1024 个控制点。")
    }

    func validate() throws {
        let n = controls.count
        guard id != 0, (2...10).contains(degree), n > degree, n <= 1024,
              knots.count == n+degree+1, knots[degree] < knots[n],
              controls.allSatisfy({ ($0.x+$0.y+$0.z).isFinite && $0.z == controls[0].z }),
              topology == nil || (1...3).contains(topology ?? 0),
              topology != nil || controls.first != controls.last,
              !periodic || uniqueCount > degree else { throw Self.invalid }
        if let weights {
            guard weights.count == n, weights.allSatisfy({ $0.isFinite && $0 > 0 }) else { throw Self.invalid }
        }
        for i in uniqueCount..<n {
            guard controls[i] == controls[i-uniqueCount], weights?[i] == weights?[i-uniqueCount] else { throw Self.invalid }
        }
        for (i,t) in knots.enumerated() {
            guard t.isFinite, i == 0 || t >= knots[i-1] else { throw Self.invalid }
            if periodic {
                guard i == 0 || t > knots[i-1] else { throw Self.invalid }
                if i > uniqueCount {
                    let j = i-uniqueCount
                    guard t-knots[i-1] == knots[j]-knots[j-1] else { throw Self.invalid }
                }
            } else if i <= degree {
                guard t == knots[0] else { throw Self.invalid }
            } else if i >= n {
                guard t == knots[n] else { throw Self.invalid }
            } else {
                guard t > knots[0], t < knots[n], t > knots[i-degree] else { throw Self.invalid }
            }
        }
    }

    static func parse(_ text: String,layer: String) throws -> CADSpline {
        var args = text.uppercased().split(whereSeparator:{ $0.isWhitespace })
        guard args.first == "SPLINE", args.count <= 1028 else { throw invalid }
        args.removeFirst()
        let cv = args.first == "CV"
        var degree = 3
        if cv {
            guard args.count >= 2, let value = Int(args[1]), (2...10).contains(value) else { throw invalid }
            degree = value
            args.removeFirst(2)
        } else if args.first == "FIT" { args.removeFirst() }
        let periodic = args.last == "P"
        let closed = args.last == "C" || periodic
        if closed { args.removeLast() }
        guard cv || !periodic else { throw invalid }
        var points = [SIMD3<Double>](), weights = [Double]()
        var rational = false
        for arg in args {
            let relative = arg.first == "@"
            let fields = arg.dropFirst(relative ? 1 : 0).split(separator:",",omittingEmptySubsequences:false)
            guard fields.count == 2 || (cv && fields.count == 3),
                  let x = Double(fields[0]), let y = Double(fields[1]),
                  !relative || points.last != nil else { throw invalid }
            let prior = relative ? (points.last ?? .zero) : .zero
            points.append(prior+SIMD3(x,y,0))
            rational = rational || fields.count == 3
            weights.append(fields.count == 3 ? Double(fields[2]) ?? .nan : 1)
        }
        if !cv { return try interpolating(points,layer:layer,closed:closed) }
        if closed {
            guard points.count >= 3, points.first != points.last,
                  !periodic || points.count > degree else { throw invalid }
            let repeatCount = periodic ? degree : 1
            points += Array(points.prefix(repeatCount))
            weights += Array(weights.prefix(repeatCount))
        }
        let n = points.count
        guard n > degree else { throw invalid }
        let knots = (0...(n+degree)).map { periodic ? Double($0) : Double(max(0,min(n-degree,$0-degree))) }
        let curve = CADSpline(id:Polyline.newID,layer:layer,degree:degree,controls:points,
                              knots:knots,weights:rational ? weights : nil,topology:closed ? (periodic ? 3 : 1) : nil)
        try curve.validate()
        return curve
    }

    // Natural cubic interpolant in chord-length parameters. Convert each
    // Hermite interval to a cubic Bezier span sharing the join control.
    static func interpolating(_ input: [SIMD3<Double>],layer: String,closed: Bool = false) throws -> CADSpline {
        guard input.count >= 3, input.count <= (closed ? 341 : 342) else { throw invalid }
        let points = closed ? input + [input[0]] : input
        let n = points.count
        var lengths = [Double](), parameter = [0.0]
        for i in 1..<n {
            let v = points[i]-points[i-1]
            let h = hypot(v.x,v.y)
            guard v.z == 0, h > 0, h.isFinite else { throw invalid }
            lengths.append(h)
            parameter.append(parameter[i-1]+h)
        }
        var second = [SIMD3<Double>](repeating:.zero,count:n)
        if closed {
            // Cyclic cubic interpolation. Jacobi contracts by 1/2 in each row.
            let m = n-1
            var rhs = second, next = second
            for i in 0..<m {
                let j = (i+m-1)%m
                let left = (points[i]-points[j])/lengths[j]
                let right = (points[i+1]-points[i])/lengths[i]
                rhs[i] = (right-left)*6
            }
            for _ in 0..<56 {
                for i in 0..<m {
                    let j = (i+m-1)%m
                    let neighbors = second[j]*lengths[j]+second[(i+1)%m]*lengths[i]
                    next[i] = (rhs[i]-neighbors)/(2*(lengths[j]+lengths[i]))
                }
                swap(&second,&next)
            }
            second[m] = second[0]
        } else {
            var upper = [Double](repeating:0,count:n)
            for i in 1..<(n-1) {
                let a = lengths[i-1], b = lengths[i]
                let diag = 2*(a+b)-a*upper[i-1]
                let left = (points[i]-points[i-1])/a
                let right = (points[i+1]-points[i])/b
                upper[i] = b/diag
                second[i] = ((right-left)*6-second[i-1]*a)/diag
            }
            for i in stride(from:n-2,through:1,by:-1) {
                second[i] = second[i]-second[i+1]*upper[i]
            }
        }
        var controls = [points[0]], knots = [Double](repeating:0,count:4)
        for i in 0..<(n-1) {
            let third = (points[i+1]-points[i])/3
            let factor = lengths[i]*lengths[i]/18
            let a = (second[i]*2+second[i+1])*factor
            let b = (second[i]+second[i+1]*2)*factor
            var first = points[i]+third-a, last = points[i+1]-third-b
            first.z = points[0].z
            last.z = points[0].z
            controls.append(contentsOf:[first,last,points[i+1]])
            knots += [Double](repeating:parameter[i+1],count:i == n-2 ? 4 : 3)
        }
        let curve = CADSpline(id:Polyline.newID,layer:layer,degree:3,controls:controls,knots:knots,weights:nil,topology:closed ? 1 : nil)
        try curve.validate()
        return curve
    }

    var controlEdges: [Segment] {
        zip(controls,controls.dropFirst()).map {
            Segment(id:id,layer:layer,kind:"LINE",a:$0.0,b:$0.1)
        }
    }

    func geometry(rgb: UInt32? = nil) throws -> [Segment] {
        let storage = try SplineBuffer(self)
        var points = [OCPoint](repeating:OCPoint(),count:96*(controls.count-degree)+1)
        let capacity = points.count
        let count = withExtendedLifetime(storage) { oc_spline_points(storage.value,&points,capacity) }
        guard count > 1 else { throw Self.invalid }
        if topology != nil {
            let first = points[0], last = points[count-1]
            guard hypot(first.x-last.x,first.y-last.y) <= 1e-7 else { throw Self.invalid }
            points[count-1] = first
        }
        var lines = [Segment]()
        for i in 1..<count {
            let a = points[i-1], b = points[i]
            lines.append(Segment(id:id,layer:layer,kind:segmentKind,a:.init(a.x,a.y,a.z),b:.init(b.x,b.y,b.z),rgb:rgb))
        }
        return lines
    }
}

// Own the arrays until the DWG writer or native evaluator has returned.
final class SplineBuffer {
    let value: OCSplineData
    private let controls: UnsafeMutablePointer<OCPoint>
    private let knots: UnsafeMutablePointer<Double>
    private let weights: UnsafeMutablePointer<Double>?

    init(_ curve: CADSpline) throws {
        try curve.validate()
        func copy<T>(_ source: [T]) -> UnsafeMutablePointer<T> {
            let p = UnsafeMutablePointer<T>.allocate(capacity:source.count)
            source.withUnsafeBufferPointer { p.initialize(from:$0.baseAddress!,count:$0.count) }
            return p
        }
        controls = copy(curve.controls.map { OCPoint(x:$0.x,y:$0.y,z:$0.z) })
        knots = copy(curve.knots)
        weights = curve.weights.map { copy($0) }
        value = OCSplineData(degree:UInt32(curve.degree),count:UInt32(curve.controls.count),
                             controls:UnsafePointer(controls),knots:UnsafePointer(knots),
                             weights:weights.map { UnsafePointer($0) },topology:UInt32(curve.topology ?? 0))
    }

    deinit { controls.deallocate(); knots.deallocate(); weights?.deallocate() }
}

extension Drawing {
    func applySpline(_ curve: CADSpline, replacingOriginal: Bool) throws {
        let id = curve.id
        guard replacingOriginal == (baseSplines[id] != nil) else { throw CADSpline.invalid }
        if let old = splines[id] {
            guard curve.layer == old.layer, curve.knots == old.knots, curve.topology == old.topology, curve.degree == old.degree,
                  curve.controls.count == old.controls.count, curve.controls.first?.z == old.controls.first?.z,
                  old.weights == nil || curve.weights != nil,
                  let start = lines.firstIndex(where:{ $0.id == id }),
                  !importedHatches.contains(where:{ $0.original?.links.contains(id) == true })
            else { throw CADSpline.invalid }
            let geometry = try curve.geometry(rgb:lines[start].rgb)
            let end = start+geometry.count
            guard end <= lines.count, lines[start..<end].allSatisfy({
                $0.id == id && $0.block == nil && $0.kind == curve.segmentKind && $0.layer == old.layer
            }), !lines[end...].contains(where:{ $0.id == id }) else { throw CADSpline.invalid }
            lines.replaceSubrange(start..<end,with:geometry)
        } else {
            guard !replacingOriginal, !lines.contains(where:{ $0.id == id }) else { throw CADSpline.invalid }
            let geometry = try curve.geometry()
            guard lines.count+geometry.count <= 1000000 else { throw CADSpline.invalid }
            lines += geometry
        }
        splines[id] = curve
    }
}
