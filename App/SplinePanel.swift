import SwiftUI

struct SplinePanel: View {
    let drawing: Drawing
    let initial: CADSpline?
    let commit: (CADSpline) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CADSpline?
    @State private var index = 0
    @State private var x = ""
    @State private var y = ""
    @State private var weight = ""
    @State private var notice = ""

    private func select(_ curve: CADSpline, at i: Int) {
        draft = curve
        index = i
        x = String(curve.controls[i].x)
        y = String(curve.controls[i].y)
        weight = String(curve.weights?[i] ?? 1)
    }

    private var updated: CADSpline? {
        guard var curve = draft, let a = Double(x), let b = Double(y),
              let w = Double(weight), w > 0 else { return nil }
        curve.controls[index].x = a
        curve.controls[index].y = b
        if w != 1 && curve.weights == nil {
            curve.weights = Array(repeating:1,count:curve.uniqueCount)
        }
        curve.weights?[index] = w
        curve.synchronizeSeam()
        return curve
    }

    private func choose(_ curve: CADSpline) {
        notice = drawing.baseSplines[curve.id] == nil
            ? "修改本地曲线，可撤销。"
            : "在工作副本中修改，保留对象编号。原始文件不变。"
        select(curve,at:0)
    }

    private func fit(_ path: Polyline) {
        draft = nil
        let nodes = path.fitNodes ?? path.vertices
        guard nodes.allSatisfy({ $0.bulge == 0 && $0.start == 0 && $0.end == 0 }),
              let curve = try? CADSpline.interpolating(nodes.map { SIMD3($0.point.x,$0.point.y,path.z) },
                                                       layer:path.layer,closed:path.closed) else {
            notice = "请选择零宽直线多段线，相邻顶点不能重合。开放路径支持 3 至 342 点，闭合路径支持 3 至 341 点。"
            return
        }
        notice = "使用原始顶点拟合。保留多段线，新增独立的随层样条。"
        select(curve,at:0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("选择起点") {
                    Menu("从样条曲线选取") {
                        ForEach(drawing.splines.values.filter { drawing.owners[$0.id] == nil }.sorted { $0.id < $1.id }) { source in
                            Button("\(source.layer) · #\(String(source.id,radix:16))") {
                                choose(source)
                            }
                        }
                    }.disabled(drawing.splines.isEmpty)
                    Menu("拟合多段线顶点") {
                        ForEach(drawing.polylines.values.sorted { $0.id < $1.id }) { path in
                            Button("\(path.layer) · #\(String(path.id,radix:16))") { fit(path) }
                        }
                    }.disabled(drawing.polylines.isEmpty)
                    Text(notice.isEmpty ? "也可在二维绘图中用 SPLINE FIT 或 SPLINE CV 新建样条。" : notice)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let curve = draft {
                    Section("\(curve.layer) · \(curve.degree) 次样条") {
                        if curve.topology != nil {
                            Text(curve.periodic ? "周期样条 · 接缝控制点和权重同步更新" : "闭合样条 · 首尾控制点同步更新，修改可能改变接缝切向")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let result = updated, let lines = try? result.geometry() {
                            SplineHandles(curve:result,lines:lines,selected:index) { i,position in
                                var next = result
                                next.controls[i] = position
                                next.synchronizeSeam()
                                if (try? next.validate()) != nil { select(next,at:i) }
                            }.frame(height:220)
                            Text("轻点控制点进行选择，拖动可调整位置。").font(.caption).foregroundStyle(.secondary)
                            Stepper("控制点 \(index+1) / \(curve.controls.count)",
                                    value:Binding(get:{ index },set:{ select(result,at:$0) }),
                                    in:0...(curve.uniqueCount-1))
                        } else {
                            Text("坐标须有效，开放曲线的起终点不能重合，权重须为正数。").foregroundStyle(.orange)
                        }
                        Group {
                            LabeledContent("X") { TextField("X",text:$x) }
                            LabeledContent("Y") { TextField("Y",text:$y) }
                            LabeledContent("权重") { TextField("权重",text:$weight) }
                        }.keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                        DisclosureGroup("节点向量") {
                            Text(curve.knots.map { String($0) }.joined(separator:"  ")).font(.caption.monospaced())
                        }
                        if !drawing.editable(curve.layer) {
                            Text("请先解锁图层。")
                        } else if let result = updated, (try? result.validate()) != nil {
                            Button(drawing.splines[result.id] == nil ? "添加到工作副本" : "保存控制点") {
                                commit(result)
                            }.disabled(drawing.splines[result.id] == result)
                            if drawing.splines[result.id] != nil {
                                Button("另存为独立随层样条") {
                                    var copy = result
                                    copy.id = Polyline.newID
                                    commit(copy)
                                }
                            }
                        }
                    }
                }
            }.navigationTitle("样条曲线").navigationBarTitleDisplayMode(.inline)
                .onAppear { if draft == nil, let initial { choose(initial) } }
                .toolbar { Button("取消") { dismiss() } }
        }
    }
}
