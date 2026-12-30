import SwiftUI
import MetalKit
import simd

struct Camera {
    var zoom = 1.0
    var offset = CGSize.zero
    var yaw = 0.0
    var pitch = 0.0
    var wireframe = false
}

// Two float4 values per gradient vertex. The negative tag in the position
// stream indexes this compact side buffer only for painted triangles.
struct GradientVertex {
    let mapping: SIMD4<Float>
    let colors: SIMD4<Float>

    init(_ hatch: Hatch,_ index: Int,_ preset: GradientPreset) {
        mapping = .init(Float(hatch.triangles[index].w),Float(hatch.gradientV[index]),
                        preset.shaderCode,Float(hatch.gradientShift))
        // Integers through 0xFFFFFF are represented exactly as Float.
        colors = .init(Float(hatch.firstRGB),Float(hatch.lastRGB),0,0)
    }
}

struct Viewport: UIViewRepresentable {
    let drawing: Drawing
    let hidden: Set<String>
    let camera: Camera
    var metrics: ViewerMetrics? = nil

    func makeCoordinator() -> Renderer { Renderer() }
    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame:.zero,device:MTLCreateSystemDefaultDevice())
        view.clearColor = MTLClearColorMake(0.035,0.065,0.11,1)
        view.isPaused = true
        view.depthStencilPixelFormat = .depth32Float
        view.enableSetNeedsDisplay = true
        context.coordinator.setup(view)
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ view: MTKView, context: Context) {
        let r = context.coordinator
        r.metrics = metrics
        let modeChanged = r.camera.wireframe != camera.wireframe
        r.camera = camera
        if r.source !== drawing || r.hidden != hidden || modeChanged {
            r.source = drawing
            r.hidden = hidden
            var points: [SIMD4<Float>] = []
            for line in drawing.lines where drawing.visible(line.layer,block:line.block,hidden:hidden) {
                let rgb = line.rgb ?? drawing.layerInfo[line.layer]?.rgb ?? 0xdde9f5
                let tag = Float(bitPattern:0x41000000 | (rgb == 0 ? 0xffffff : rgb))
                for p in [line.a,line.b] {
                    let q = (p - drawing.center) / drawing.extent
                    points.append(.init(Float(q.x),Float(q.y),Float(q.z),tag))
                }
            }
            for h in drawing.hatches where drawing.visible(h.layer,block:h.block,hidden:hidden) {
                let color = h.colorTag(0,stroke:true)
                for p in h.strokes {
                    let q = (p-drawing.center)/drawing.extent
                    points.append(.init(Float(q.x),Float(q.y),Float(q.z),color))
                }
            }
            r.count = points.count
            var gradients = [GradientVertex]()
            for h in drawing.hatches where drawing.visible(h.layer,block:h.block,hidden:hidden) {
                for (i,p) in h.triangles.enumerated() {
                    let q = (SIMD3(p.x,p.y,p.z)-drawing.center)/drawing.extent
                    let color: Float
                    if let preset = h.gradientPreset {
                        color = Float(bitPattern:0xc2000000 | UInt32(gradients.count))
                        gradients.append(GradientVertex(h,i,preset))
                    } else { color = h.colorTag(p.w) }
                    points.append(.init(Float(q.x),Float(q.y),Float(q.z),color))
                }
            }
            let surfaces = camera.wireframe ? [] : drawing.faces
            for face in [surfaces,drawing.ribbons].joined() where drawing.visible(face.layer,block:face.block,hidden:hidden) {
                let n = simd_cross(face.b-face.a,face.c-face.a)
                let len = simd_length(n)
                guard len > 0, len.isFinite else { continue }
                let light = face.paperLight ?? abs(simd_dot(n/len,simd_normalize(SIMD3<Double>(0.35,-0.45,1))))
                let rgb = face.rgb ?? drawing.layerInfo[face.layer]?.rgb ?? 0x53acc9
                let tint = rgb == 0 ? UInt32(0xffffff) : rgb
                var tag: UInt32 = 0xc1000000
                for shift in [0,8,16] {
                    let channel = Double((tint >> shift) & 255)
                    tag |= UInt32(channel*(0.22+0.38*min(light,1))) << shift
                }
                for p in [face.a,face.b,face.c] {
                    let q = (p-drawing.center)/drawing.extent
                    points.append(.init(Float(q.x),Float(q.y),Float(q.z),Float(bitPattern:tag)))
                }
            }
            r.faceCount = points.count-r.count
            r.gradients = gradients.withUnsafeBytes { bytes in
                guard let data = bytes.baseAddress, bytes.count > 0 else { return nil }
                return view.device?.makeBuffer(bytes:data,length:bytes.count,options:.storageModeShared)
            }
            if !gradients.isEmpty && r.gradients == nil {
                // Never issue an indexed read from an unbound side buffer.
                r.buffer = nil
                view.setNeedsDisplay()
                return
            }
            r.buffer = points.withUnsafeBytes { bytes in
                guard let data = bytes.baseAddress, bytes.count > 0 else { return nil }
                return view.device?.makeBuffer(bytes:data,length:bytes.count,options:.storageModeShared)
            }
        }
        view.setNeedsDisplay()
    }

    final class Renderer: NSObject, MTKViewDelegate {
        var metrics: ViewerMetrics?
        var source: Drawing?
        var hidden = Set<String>()
        var camera = Camera()
        var buffer: MTLBuffer?
        var gradients: MTLBuffer?
        var count = 0
        var faceCount = 0
        var depth: MTLDepthStencilState?
        var pipeline: MTLRenderPipelineState?
        var queue: MTLCommandQueue?

        func setup(_ view: MTKView) {
            guard let device = view.device, let lib = device.makeDefaultLibrary() else { return }
            queue = device.makeCommandQueue()
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name:"lineVertex")
            desc.fragmentFunction = lib.makeFunction(name:"lineFragment")
            desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
            desc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
            let z = MTLDepthStencilDescriptor()
            z.depthCompareFunction = .lessEqual
            z.isDepthWriteEnabled = true
            depth = device.makeDepthStencilState(descriptor:z)
            pipeline = try? device.makeRenderPipelineState(descriptor:desc)
        }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }
        func draw(in view: MTKView) {
            let begin = ViewerMetrics.now
            guard let pipeline, let frame = view.currentDrawable,
                  let pass = view.currentRenderPassDescriptor, let cmd = queue?.makeCommandBuffer(),
                  let encoder = cmd.makeRenderCommandEncoder(descriptor:pass) else { return }
            let w = max(1,Double(view.bounds.width)), h = max(1,Double(view.bounds.height))
            let scale = min(w,h)*1.72*camera.zoom
            let params = [SIMD4<Float>(Float(scale/w),Float(scale/h),Float(2*camera.offset.width/w),Float(-2*camera.offset.height/h)),
                          SIMD4<Float>(Float(cos(camera.yaw)),Float(sin(camera.yaw)),Float(cos(camera.pitch)),Float(sin(camera.pitch)))]
            if let buffer, count + faceCount > 0 {
                encoder.setRenderPipelineState(pipeline)
                encoder.setDepthStencilState(depth)
                encoder.setVertexBuffer(buffer,offset:0,index:0)
                if let gradients {
                    encoder.setVertexBuffer(gradients,offset:0,index:2)
                } else {
                    var empty = SIMD8<Float>.zero
                    encoder.setVertexBytes(&empty,length:MemoryLayout<SIMD8<Float>>.stride,index:2)
                }
                params.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:1) }
                if faceCount > 0 {
                    encoder.drawPrimitives(type:.triangle,vertexStart:count,vertexCount:faceCount)
                }
                if count > 0 { encoder.drawPrimitives(type:.line,vertexStart:0,vertexCount:count) }
            }
            encoder.endEncoding()
            cmd.present(frame)
            if let metrics {
                cmd.addCompletedHandler { buffer in
                    metrics.frame(from:begin,to:ViewerMetrics.now,success:buffer.status == .completed)
                }
            }
            cmd.commit()
        }
    }
}
