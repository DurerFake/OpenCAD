import XCTest
import Metal
import simd
@testable import OpenCAD

final class GradientTests: XCTestCase {
    private let order: [GradientPreset] = [.linear,.cylinder,.inverseCylinder,.sphere,.hemisphere,
                                           .curved,.inverseSphere,.inverseHemisphere,.inverseCurved]

    func testProfilesSurviveSaveAndDXFRoundTrip() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gradients",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertTrue(d.omissions.isEmpty)
        XCTAssertEqual(d.hatches.compactMap { $0.gradientPreset },order)
        var edits = [Edit]()
        for (i,h) in d.hatches.enumerated() {
            let record = try XCTUnwrap(h.original)
            XCTAssertEqual(record.spec.angle,15,accuracy:1e-9)
            XCTAssertEqual(h.gradientShift,0.25)
            XCTAssertEqual(h.area,1512,accuracy:1e-9)
            XCTAssertEqual(h.gradientV.count,h.triangles.count)
            var spec = record.spec
            spec.gradientPreset = order[(i+1)%order.count]
            spec.angle = Double(30+i)
            spec.gradientShift = Double(i)/8
            if i == 8 {
                spec.gradientTint = 0.75
                spec.lastRGB = nil
            }
            edits.append(Edit(hatch:HatchChange(boundary:record.id,spec:spec)))
        }
        _ = try await Library.shared.save(History(done:edits),item:item,source:d)
        let restored = try await Library.shared.open(item)
        let copy = try await Library.shared.export(item,scene:restored,target:"dxf")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try copy.bytes.write(to:temp)
        let reread = try Drawing.load(temp)
        XCTAssertEqual(reread.hatches.count,9)
        for (i,h) in reread.hatches.enumerated() {
            XCTAssertEqual(h.gradientPreset,order[(i+1)%9])
            XCTAssertEqual(h.gradientShift,Double(i)/8)
            XCTAssertEqual(h.original?.loops,d.hatches[i].original?.loops)
            XCTAssertEqual(h.gradientTint,i == 8 ? 0.75 : nil)
            XCTAssertEqual(h.lastRGB,i == 8 ? 0x8f9ec1 : 0x4becc3)
        }
        XCTAssertEqual(try Data(contentsOf:url),try Data(contentsOf:item.url))
        try storeHatchProbe(copy.bytes,"gradient-gallery")
    }

    func testUnknownProfileReportedAndInvalidParametersRejected() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gradients",withExtension:"dxf"))
        let raw = try String(contentsOf:url,encoding:.utf8)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try Data(raw.replacingOccurrences(of:"LINEAR",with:"UNKNOWN_PROFILE").utf8).write(to:temp)
        let d = try Drawing.load(temp)
        XCTAssertEqual(d.hatches.count,8)
        XCTAssertTrue(d.omissions.keys.contains { $0.contains("渐变") })
        let path = try Polyline.parse("PLINE 0,0 8,0 8,10 0,10 C",layer:"0")
        var spec = HatchSpec(style:.gradient,angle:0)
        let old = try JSONDecoder().decode(HatchSpec.self,from:JSONEncoder().encode(spec))
        XCTAssertEqual(try old.build(path,in:[:]).gradientPreset,.linear)
        spec.gradientShift = -0.1
        XCTAssertThrowsError(try spec.build(path,in:[:]))
        spec.gradientShift = 0
        spec.gradientTint = .nan
        XCTAssertThrowsError(try spec.build(path,in:[:]))
        XCTAssertEqual(HatchSpec.tinted(0x113355,0),0)
        XCTAssertEqual(HatchSpec.tinted(0x113355,0.5),0x113355)
        XCTAssertEqual(HatchSpec.tinted(0x113355,1),0xffffff)
    }

    func testGradientCoordinatesAcrossReflectionAndClipping() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"PaperFills",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let original = try XCTUnwrap(d.hatches.first { $0.layer == "Wash" })
        var mirrored = original
        let matrix = simd_double3x3(columns:(.init(-2,0,0),.init(0,3,0),.init(40,50,1)))
        try mirrored.transform(matrix)
        XCTAssertEqual(mirrored.gradientV,original.gradientV)
        XCTAssertEqual(mirrored.triangles.map { $0.w },original.triangles.map { $0.w })
        let layout = try XCTUnwrap(d.layouts.first)
        let page = try await Library.shared.sheet(layout,item:item,model:d,hidden:[])
        let washes = page.hatches.filter { $0.layer == "Wash" }
        XCTAssertEqual(washes.count,3)
        for (i,h) in washes.enumerated() {
            let vp = try XCTUnwrap(PaperProjection(page.windows[i].value))
            XCTAssertEqual(h.gradientV.count,h.triangles.count)
            for (v,p) in zip(h.gradientV,h.triangles) {
                let modelY = (p.y-vp.center.y)/vp.scale + vp.view.y + vp.target.y
                XCTAssertEqual(v,(modelY+25)/50,accuracy:1e-9)
            }
        }
    }

    func testMetalGradientCenterAndEdge() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal is unavailable on this simulator")
        }
        let lib = try XCTUnwrap(device.makeDefaultLibrary())
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = lib.makeFunction(name:"lineVertex")
        desc.fragmentFunction = lib.makeFunction(name:"lineFragment")
        desc.colorAttachments[0].pixelFormat = .rgba8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor:desc)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let path = try Polyline.parse("PLINE -1,-1 1,-1 1,1 -1,1 C",layer:"0")
        for preset in [GradientPreset.sphere,.inverseSphere,.cylinder,.linear] {
            var spec = HatchSpec(style:.gradient,angle:0,firstRGB:0xff0000,lastRGB:0x0000ff)
            spec.gradientPreset = preset
            let hatch = try spec.build(path,in:[:])
            let samples = hatch.triangles.indices.map { GradientVertex(hatch,$0,preset) }
            let vertices = hatch.triangles.enumerated().map { index,p in
                SIMD4<Float>(Float(p.x),Float(p.y),0,Float(bitPattern:0xc2000000 | UInt32(index)))
            }
            let camera: [SIMD4<Float>] = [.init(1,1,0,0),.init(1,0,1,0)]
            let format = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:33,height:33,mipmapped:false)
            format.storageMode = .shared
            format.usage = .renderTarget
            let texture = try XCTUnwrap(device.makeTexture(descriptor:format))
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            let cmd = try XCTUnwrap(queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(cmd.makeRenderCommandEncoder(descriptor:pass))
            encoder.setRenderPipelineState(pipeline)
            vertices.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:0) }
            camera.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:1) }
            samples.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!,length:$0.count,index:2) }
            encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertices.count)
            encoder.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            XCTAssertEqual(cmd.status,.completed)
            var pixels = [UInt8](repeating:0,count:33*4)
            pixels.withUnsafeMutableBytes {
                texture.getBytes($0.baseAddress!,bytesPerRow:33*4,from:MTLRegionMake2D(0,16,33,1),mipmapLevel:0)
            }
            let center = Int(pixels[64]), edge = Int(pixels[128])
            XCTAssertEqual(pixels[67],255)
            if preset == .linear { XCTAssertTrue((126...129).contains(center)) }
            else if preset == .inverseSphere { XCTAssertLessThan(center,3); XCTAssertGreaterThan(edge,240) }
            else { XCTAssertGreaterThan(center,252); XCTAssertLessThan(edge,15) }
        }
    }
}
