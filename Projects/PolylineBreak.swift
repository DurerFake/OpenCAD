import Foundation

// Distances follow the original centerline, including signed bulge arcs.
// Never use display chords to place a cut or to interpolate widths.
struct PolylineBreak {
    typealias XY = SIMD2<Double>
    let source: Polyline
    let stations: [Double]
    var length: Double { stations.last ?? 0 }
    static var invalid: CADFailure {
        CADFailure(reason:"请沿中心线指定有效距离。开放路径的单切点须在内部，两切点不能重合或移除整条路径。")
    }

    init(_ shape: Polyline) throws {
        guard shape.edgeCount > 0, shape.vertices.count <= 100000 else { throw Self.invalid }
        var marks = [0.0]
        var sum = 0.0
        for i in 0..<shape.edgeCount {
            let v = shape.vertices[i]
            let d = shape.vertices[(i+1)%shape.vertices.count].point-v.point
            let chord = hypot(d.x,d.y)
            let b = abs(v.bulge)
            let distance = b < 1e-12 ? chord : chord*(b+1/b)*atan(b)
            guard distance.isFinite, sum+distance > sum, (sum+distance).isFinite else { throw Self.invalid }
            sum += distance
            marks.append(sum)
        }
        source = shape
        stations = marks
    }

    private func edge(_ i: Int) -> (PolyVertex,PolyVertex) {
        (source.vertices[i],source.vertices[(i+1)%source.vertices.count])
    }

    func nearest(_ point: XY,within tolerance: Double) -> Double? {
        var best = tolerance
        var result: Double?
        for i in 0..<source.edgeCount {
            let (a,b) = edge(i)
            let d = b.point-a.point
            let q = point-a.point
            func consider(_ t: Double) {
                let delta = a.position(to:b,fraction:t)-point
                let error = hypot(delta.x,delta.y)
                if error <= best {
                    best = error
                    result = stations[i]+(stations[i+1]-stations[i])*t
                }
            }
            if abs(a.bulge) < 1e-12 {
                let scale = hypot(d.x,d.y)
                let axis = d/scale
                let t = (q.x*axis.x+q.y*axis.y)/scale
                consider(max(0,min(1,t)))
            } else {
                consider(0)
                consider(1)
                let h = (1/a.bulge-a.bulge)/4
                let center = d*0.5+XY(-d.y,d.x)*h
                let r = q-center
                guard r != .zero else { continue }
                let theta = atan2(center.y*q.x-center.x*q.y,-center.x*r.x-center.y*r.y)
                let sweep = 4*atan(a.bulge)
                let t = CADArc.normalized(sweep < 0 ? -theta : theta)/abs(sweep)
                if t > 0 && t < 1 { consider(t) }
            }
        }
        return result
    }

    func location(_ distance: Double) -> XY? {
        guard distance >= 0, distance <= length else { return nil }
        for i in 0..<source.edgeCount where distance <= stations[i+1] {
            let (a,b) = edge(i)
            return a.position(to:b,fraction:(distance-stations[i])/(stations[i+1]-stations[i]))
        }
        return nil
    }

    // Concatenate retained intervals before appending the terminal vertex.
    // This keeps a closing arc intact across the former start of a loop.
    private func piece(_ ranges: [Range<Double>],id: UInt64) throws -> Polyline {
        var vertices = [PolyVertex]()
        var end: XY?
        var expected = 0.0
        for range in ranges where !range.isEmpty {
            expected += range.upperBound-range.lowerBound
            for i in 0..<source.edgeCount {
                let low = stations[i], high = stations[i+1]
                if high <= range.lowerBound { continue }
                if low >= range.upperBound { break }
                let t = (max(low,range.lowerBound)-low)/(high-low)
                let u = (min(high,range.upperBound)-low)/(high-low)
                let (a,b) = edge(i)
                let first = a.position(to:b,fraction:t)
                if let end, end != first { throw Self.invalid }
                if t == 0 && u == 1 { vertices.append(a) }
                else {
                    let bulge = abs(a.bulge) < 1e-12 ? 0 : tan(atan(a.bulge)*(u-t))
                    let width = a.end-a.start
                    vertices.append(PolyVertex(point:first,bulge:bulge,
                                               start:t == 0 ? a.start : a.start+width*t,
                                               end:u == 1 ? a.end : a.start+width*u))
                }
                end = a.position(to:b,fraction:u)
            }
        }
        guard let end, vertices.count < 100000 else { throw Self.invalid }
        if !source.closed, ranges.last?.upperBound == length, let tail = source.vertices.last {
            vertices.append(tail)
        } else { vertices.append(PolyVertex(point:end)) }
        var path = source
        path.id = id
        path.closed = false
        path.vertices = vertices
        guard let measure = PolylineMeasures(path), abs(measure.length-expected) <= expected*1e-8 else {
            throw Self.invalid
        }
        _ = try path.geometry()
        return path
    }

    func cut(_ first: Double,_ second: Double? = nil) throws -> [Polyline] {
        func checked(_ value: Double) throws -> Double {
            guard value.isFinite, value >= 0, value <= length else { throw Self.invalid }
            // Snap only arithmetic round-off at an existing vertex.
            let exact = stations.first { abs($0-value) <= 8*max($0.ulp,value.ulp) } ?? value
            return source.closed && exact == length ? 0 : exact
        }
        let a = try checked(first)
        let b = try second.map(checked) ?? a
        guard second == nil || a != b else { throw Self.invalid }
        if source.closed {
            let ranges = b < a ? [b..<a] : [b..<length,0..<a]
            return [try piece(ranges,id:source.id)]
        }
        let low = min(a,b), high = max(a,b)
        guard second != nil || (low > 0 && high < length), low > 0 || high < length else { throw Self.invalid }
        var result = [Polyline]()
        if low > 0 { result.append(try piece([0..<low],id:source.id)) }
        if high < length {
            result.append(try piece([high..<length],id:result.isEmpty ? source.id : Polyline.newID))
        }
        return result
    }

    func parse(_ command: String) throws -> (Double,Double?) {
        let tokens = command.uppercased().split(whereSeparator:{ $0.isWhitespace })
        guard (2...3).contains(tokens.count), tokens[0] == "BREAK",
              let first = Double(tokens[1]), first.isFinite else { throw Self.invalid }
        if tokens.count == 2 { return (first,nil) }
        guard let second = Double(tokens[2]), second.isFinite else { throw Self.invalid }
        return (first,second)
    }
}

extension Drawing {
    func breakRestriction(_ id: UInt64) -> String? {
        if arrayRoots[id] != nil || owners[id] != nil {
            return "断开多段线前，请先解除阵列关联。"
        }
        if importedHatches.contains(where:{ $0.original?.links.contains(id) == true }) {
            return "原图关联填充的边界不能断开。"
        }
        if hatchSpecs[id] != nil || hatchSpecs.values.contains(where:{ $0.holes.contains(id) }) {
            return "断开多段线前，请先移除关联的本地填充。"
        }
        return nil
    }
}
