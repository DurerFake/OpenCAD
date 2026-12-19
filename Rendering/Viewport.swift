import SwiftUI
import MetalKit
import simd

struct Camera {
    var zoom = 1.0
    var offset = CGSize.zero
    var yaw = 0.0
    var pitch = 0.0
}

struct Viewport: UIViewRepresentable {
    let drawing: Drawing
    let hidden: Set<String>
    let camera: Camera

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
        r.camera = camera
        if r.source !== drawing || r.hidden != hidden {
            r.source = drawing
            r.hidden = hidden
            var points: [SIMD4<Float>] = []
            for line in drawing.lines where !hidden.contains(line.layer) {
                for p in [line.a,line.b] {
                    let q = (p - drawing.center) / drawing.extent
                    points.append(.init(Float(q.x),Float(q.y),Float(q.z),line.layer == "0" ? 0 : 1))
                }
            }
            for h in drawing.hatches where !hidden.contains(h.layer) {
                let color = h.colorTag(0,stroke:true)
                for p in h.strokes {
                    let q = (p-drawing.center)/drawing.extent
                    points.append(.init(Float(q.x),Float(q.y),Float(q.z),color))
                }
            }
            r.count = points.count
            for h in drawing.hatches where !hidden.contains(h.layer) {
                for p in h.triangles {
                    let q = (SIMD3(p.x,p.y,p.z)-drawing.center)/drawing.extent
                    points.append(.init(Float(q.x),Float(q.y),Float(q.z),h.colorTag(p.w)))
                }
            }
            for face in [drawing.faces,drawing.ribbons].joined() where !hidden.contains(face.layer) {
                let n = simd_cross(face.b-face.a,face.c-face.a)
                let len = simd_length(n)
                guard len > 0, len.isFinite else { continue }
                let light = abs(simd_dot(n/len,simd_normalize(SIMD3<Double>(0.35,-0.45,1))))
                for p in [face.a,face.b,face.c] {
                    let q = (p-drawing.center)/drawing.extent
                    points.append(.init(Float(q.x),Float(q.y),Float(q.z),Float(-1-light)))
                }
            }
            r.faceCount = points.count-r.count
            r.buffer = points.withUnsafeBytes { bytes in
                guard let data = bytes.baseAddress, bytes.count > 0 else { return nil }
                return view.device?.makeBuffer(bytes:data,length:bytes.count,options:.storageModeShared)
            }
        }
        view.setNeedsDisplay()
    }

    final class Renderer: NSObject, MTKViewDelegate {
        var source: Drawing?
        var hidden = Set<String>()
        var camera = Camera()
        var buffer: MTLBuffer?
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
                params.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:1) }
                if faceCount > 0 {
                    encoder.drawPrimitives(type:.triangle,vertexStart:count,vertexCount:faceCount)
                }
                if count > 0 { encoder.drawPrimitives(type:.line,vertexStart:0,vertexCount:count) }
            }
            encoder.endEncoding()
            cmd.present(frame)
            cmd.commit()
        }
    }
}
