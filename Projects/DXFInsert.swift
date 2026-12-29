import Foundation
import simd

/// Keep the source definition and Z parameters. Only orthogonal XY bases
/// can be represented by an INSERT rotation and signed scale factors.
struct DXFInsert {
    let name, layer, elevation, scaleZ: String
    let mirroredX: Bool
    let range: Range<Int>
    static let invalid = CADFailure(reason:"图块含附加数据、非正交变换或无法核对的引用，已保留本机修改。")

    init(codes: [Int],values: [String],range: Range<Int>) throws {
        let optional = codes.dropFirst(9)
        guard codes.starts(with:[5,330,100,8,100,2,10,20,30]),
              values[4] == "AcDbBlockReference", !values[5].isEmpty,
              !values[5].hasPrefix("*"), !values[5].contains("|"),
              values[5].utf8.allSatisfy({ $0 >= 32 && $0 < 127 }),
              Set(optional).count == optional.count,
              optional.allSatisfy({ [41,42,43,50].contains($0) }) else { throw Self.invalid }
        for i in 6..<codes.count {
            guard let x = Double(values[i]), x.isFinite,
                  !(41...43).contains(codes[i]) || x != 0 else { throw Self.invalid }
        }
        self.range = range
        name = values[5]
        layer = values[3]
        elevation = values[8]
        scaleZ = codes.firstIndex(of:43).map { values[$0] } ?? "1"
        mirroredX = codes.firstIndex(of:41).map { (Double(values[$0]) ?? 0) < 0 } ?? false
    }

    func geometry(_ node: BlockInstance) throws -> [String] {
        let m = node.memberBasis ?? node.basis
        let x = m.columns.0, y = m.columns.1, p = m.columns.2
        let sx = hypot(x.x,x.y) * (mirroredX ? -1.0 : 1.0)
        let sy = m.determinant/sx
        let angle = atan2(x.y/sx,x.x/sx)
        guard node.parent == nil, node.layer == layer,
              sx.isFinite, sy.isFinite, sx != 0, sy != 0,
              p.x.isFinite, p.y.isFinite, angle.isFinite,
              hypot(y.x+sy*sin(angle),y.y-sy*cos(angle)) <= abs(sy)*1e-12 else { throw Self.invalid }
        return [" 10",String(p.x)," 20",String(p.y)," 30",elevation,
                " 41",String(sx)," 42",String(sy)," 43",scaleZ," 50",String(angle*180 / .pi)]
    }

    static func close(_ a: SIMD3<Double>,_ b: SIMD3<Double>) -> Bool {
        (0..<3).allSatisfy { i in
            a[i] == b[i] || abs(a[i]-b[i]) <= max(1e-10,64*max(a[i].ulp,b[i].ulp))
        }
    }

    static func verify(_ scene: Drawing,_ check: Drawing,handles: [UInt64:UInt64],changes: DXFDefinitions) throws {
        guard scene.blocks.count == check.blocks.count else { throw invalid }
        for (i,pair) in zip(scene.blocks,check.blocks).enumerated() {
            let (a,b) = pair
            let reference = a.parent.flatMap { changes.members[$0]?[a.reference] }
            let m = a.memberBasis ?? a.basis
            guard a.parent == b.parent, (changes.definitions[i] ?? a.definition) == b.definition,
                  (reference ?? handles[a.reference] ?? a.reference) == b.reference, a.layer == b.layer,
                  (0..<3).allSatisfy({ close(m[$0],b.basis[$0]) }) else { throw invalid }
        }
    }

    // Display chords alone cannot establish knot, topology or weight equality.
    // A private clone can change a member handle without changing its spline.
    static func verifySplines(_ scene: Drawing,_ check: Drawing,changes: DXFDefinitions) throws {
        let failure = CADFailure(reason:"图块样条的控制点、节点或权重未通过复核，未生成副本。")
        guard scene.blocks.count == check.blocks.count else { throw failure }
        for (i,node) in scene.blocks.enumerated() {
            let actual = check.blocks[i].splines
            guard node.splines.count == actual.count else { throw failure }
            var seen = Set<UInt64>()
            for (id,s) in node.splines {
                let key = changes.members[i]?[id] ?? id
                guard seen.insert(key).inserted, let other = actual[key],
                      other.id == key, s.layer == other.layer, s.degree == other.degree,
                      s.topology == other.topology, s.weights == other.weights, s.knots == other.knots,
                      s.controls.count == other.controls.count,
                      zip(s.controls,other.controls).allSatisfy({ close($0.0,$0.1) }) else { throw failure }
            }
        }
    }

    static func sameLabel(_ a: CADLabel,_ b: CADLabel) -> Bool {
        if a == b { return true }
        guard a.block != nil, a.block == b.block, a.layer == b.layer, a.rgb == b.rgb,
              a.font == b.font, a.mtext == b.mtext, a.attachment == b.attachment, a.attributeTag == b.attributeTag, a.attributeID == b.attributeID, a.textID == b.textID, a.text == b.text, a.paperClip == b.paperClip else { return false }
        if let frame = a.frame {
            guard let other = b.frame, frame.equivalent(other) else { return false }
        } else if b.frame != nil { return false }
        if let width = a.mtextWidth {
            guard let other = b.mtextWidth, abs(width-other) <= 1e-8*max(1,abs(width)) else { return false }
        } else if b.mtextWidth != nil { return false }
        return close(a.position,b.position) && close(.init(a.height,cos(a.angle),sin(a.angle)),
                                                     .init(b.height,cos(b.angle),sin(b.angle)))
    }

    static func sameFace(_ a: Face,_ b: Face) -> Bool {
        if a == b { return true }
        return a.block != nil && a.block == b.block && a.layer == b.layer && a.rgb == b.rgb &&
            a.triangleIndex == b.triangleIndex && a.triangleCount == b.triangleCount &&
            close(a.a,b.a) && close(a.b,b.b) && close(a.c,b.c)
    }
}
