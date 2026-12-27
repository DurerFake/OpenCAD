import XCTest
import CryptoKit
import simd
@testable import OpenCAD

extension XCTestCase {
    func storeHatchProbe(_ bytes: Data,_ name: String) throws {
        let root = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let folder = root.appendingPathComponent("HatchProbes",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try bytes.write(to:folder.appendingPathComponent(name+".dxf"),options:.atomic)
    }
}

final class OfflineTests: XCTestCase {
    func testLegacyTextCodec() throws {
        let big5 = Data([0xa4,0xa4,0xa4,0xe5])
        XCTAssertEqual(CADText.decode(big5,page:41),"中文")
        XCTAssertEqual(try CADText.legacy("中文",page:41),big5)
        XCTAssertEqual(CADText.expand(#"\U+D83D\U+DE80"#),"🚀")
        let literal = #"\\U+6CF5 \U+XX90 \U+D800"#
        XCTAssertEqual(CADText.expand(literal),literal)
        XCTAssertThrowsError(try CADText.legacy(String(repeating:"泵",count:37),page:30))
    }

    func testMultilineTextGuardrails() throws {
        let d = Drawing()
        let label = CADLabel(position:.zero,layer:"A",text:"LEFT\nRIGHT",height:2,angle:0,textID:1,mtextWidth:10)
        XCTAssertEqual(label.textSpan.x,3.5,accuracy:1e-8)
        XCTAssertEqual(label.textSpan.y,2.6,accuracy:1e-8)
        d.labels = [label]
        let change = try XCTUnwrap(TextChange.replacing(label,find:"RIGHT",with:"右侧"))
        try TextChange.apply([change],to:d)
        XCTAssertEqual(d.labels[0].text,"LEFT\n右侧")
        XCTAssertEqual(d.labels[0].mtextWidth,10)
        for invalid in [#"a\Cb"#,"{red}","%<field>%","a\rb","a\tb","abc\n",
                        String(repeating:"x",count:4097),String(repeating:"a\n",count:256)+"b"] {
            XCTAssertFalse(label.accepts(invalid))
        }
        XCTAssertFalse(AttributeChange.valid("A\nB"))
        let modern = String(repeating:"图纸",count:70)+"\n说明"
        let fields = try MText.dxf(modern,modern:true,page:0,eol:Data([10]))
        let rows = try XCTUnwrap(String(data:fields,encoding:.utf8)).components(separatedBy:"\n")
        XCTAssertEqual(rows[0],"  3")
        XCTAssertEqual(rows[2],"  1")
        XCTAssertEqual(rows[1]+rows[3],modern.replacingOccurrences(of:"\n",with:"\\P"))
        XCTAssertLessThanOrEqual(rows[1].utf8.count,250)
        let source = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Notes",withExtension:"dxf"))
        var interrupted = try Data(contentsOf:source)
        let range = try XCTUnwrap(interrupted.range(of:Data("  1\r\nLEVEL 01".utf8)))
        interrupted.replaceSubrange(range,with:Data("  3\r\nLEVEL \r\n999\r\npreserve\r\n  1\r\n01".utf8))
        let edit = TextChange(id:0x45,before:"LEVEL 01\nScale 1:100",value:"test")
        XCTAssertThrowsError(try AttributeChange.patch(interrupted,changes:[:],labels:[0x45:edit]))
    }

    func testMultilineTextRoundTrip() async throws {
        let value = "一层平面\n\n"+String(repeating:"设备A",count:60)+"\n1:100"
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Notes",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let original = try XCTUnwrap(d.labels.first { $0.textID == 0x45 })
            XCTAssertEqual(original.text,"LEVEL 01\nScale 1:100")
            XCTAssertEqual(original.mtextWidth,90)
            XCTAssertEqual(original.attachment,1)
            let edit = Edit(textChanges:[TextChange(id:0x45,before:original.text,value:value)])
            _ = try await Library.shared.save(History(done:[edit]),item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.labels.first?.text,value)
            XCTAssertTrue(scene.labels.contains { $0.matches("设备A") })
            XCTAssertEqual(try scene.replay(History()).labels,d.labels)
            let output = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try output.bytes.write(to:temp)
            let (again,check) = try await Library.shared.importFile(temp)
            XCTAssertEqual(check.labels,scene.labels)
            let short = Edit(textChanges:[TextChange(id:0x45,before:value,value:"B\n图")])
            let changed = try check.replay(History(done:[short]))
            let saved = try await Library.shared.export(again,scene:changed,target:ext)
            try saved.bytes.write(to:temp)
            XCTAssertEqual(try Drawing.load(temp).labels,changed.labels)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" {
                try storeHatchProbe(output.bytes,"mtext")
                try storeHatchProbe(saved.bytes,"short-note")
            }
        }
    }

    func testPlainTextBatchIsAtomic() throws {
        let d = Drawing()
        let a = CADLabel(position:.zero,layer:"A",text:"P-01 P-01",height:2,angle:0,textID:1)
        let b = CADLabel(position:.zero,layer:"B",text:"P-02",height:3,angle:0,textID:2)
        let note = CADLabel(position:.zero,layer:"B",text:"P-03",height:3,angle:0)
        d.labels = [a,b,note]
        d.baseLabels = d.labels
        let changes = d.labels.compactMap { TextChange.replacing($0,find:"P-",with:"泵组-") }
        XCTAssertEqual(changes.count,2)
        XCTAssertNil(TextChange.replacing(a,find:"p-",with:"X"))
        XCTAssertNil(TextChange.replacing(b,find:"P-02",with:""))
        XCTAssertNil(TextChange.replacing(b,find:"P-",with:"%<field"))
        d.layerInfo["B"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
        XCTAssertThrowsError(try TextChange.apply(changes,to:d))
        XCTAssertEqual(d.labels,d.baseLabels)
        d.layerInfo.removeAll()
        XCTAssertThrowsError(try TextChange.apply([changes[0],changes[0]],to:d))
        XCTAssertThrowsError(try TextChange.apply([TextChange(id:2,before:"wrong",value:"abc")],to:d))
        XCTAssertEqual(d.labels,d.baseLabels)
        let next = try d.replay(History(done:[Edit(textChanges:changes)]))
        XCTAssertEqual(next.labels.map(\.text),["泵组-01 泵组-01","泵组-02","P-03"])
        XCTAssertEqual(try next.replay(History()).labels,d.labels)
    }

    func testPlainTextExportAndRecovery() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let label = try XCTUnwrap(d.labels.first { $0.textID == 0x45 })
            XCTAssertEqual(label.text,"OpenCAD")
            let first = Edit(textChanges:[TextChange(id:0x45,before:label.text,value:"A-01")])
            let second = Edit(textChanges:[TextChange(id:0x45,before:"A-01",value:"一层平面 A-02")])
            let history = History(done:[first,second])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.labels.first?.text,"一层平面 A-02")
            XCTAssertTrue(scene.labels.contains { $0.matches("一层平面") })
            XCTAssertEqual(try scene.replay(History(done:[first])).labels.first?.text,"A-01")
            let output = try await Library.shared.export(item,scene:scene,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try output.bytes.write(to:temp)
            let (again,check) = try await Library.shared.importFile(temp)
            XCTAssertEqual(check.labels,scene.labels)
            let short = Edit(textChanges:[TextChange(id:0x45,before:"一层平面 A-02",value:"B")])
            let changed = try check.replay(History(done:[short]))
            let saved = try await Library.shared.export(again,scene:changed,target:ext)
            try saved.bytes.write(to:temp)
            XCTAssertEqual(try Drawing.load(temp).labels,changed.labels)
            let original = try Data(contentsOf:url)
            XCTAssertEqual(try Data(contentsOf:item.url),original)
            if ext == "dxf" {
                try storeHatchProbe(output.bytes,"text")
                let range = try XCTUnwrap(original.range(of:Data("OpenCAD".utf8)))
                var opaque = original
                opaque.replaceSubrange(range,with:Data("OpenCAD\n1001\nAPP".utf8))
                let update = TextChange(id:0x45,before:"OpenCAD",value:"ABC")
                XCTAssertThrowsError(try AttributeChange.patch(opaque,changes:[:],labels:[0x45:update]))
                var referenced = original
                referenced.replaceSubrange(range,with:Data("OpenCAD\n340\n45".utf8))
                XCTAssertThrowsError(try AttributeChange.patch(referenced,changes:[:],labels:[0x45:update]))
            }
        }
    }

    func testChineseAttributeEncodingAndReopen() async throws {
        let raw = Data([0xb1,0xc3,0xd7,0xe9])
        for (name,ext) in [("AttributesGB","dwg"),("AttributesGB","dxf"),("Attributes","dwg"),("Attributes","dxf")] {
            let gb = name == "AttributesGB"
            let generated = gb && ext == "dxf"
            let source = try XCTUnwrap(Bundle(for:Self.self).url(forResource:generated ? "Attributes" : name,withExtension:ext))
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            var original = try Data(contentsOf:source)
            if generated {
                let header = try XCTUnwrap(original.range(of:Data("ANSI_1252".utf8)))
                original.replaceSubrange(header,with:Data("ANSI_936".utf8))
                let field = try XCTUnwrap(original.range(of:Data("P-101".utf8)))
                original.replaceSubrange(field,with:raw)
            }
            try original.write(to:temp)
            let (item,d) = try await Library.shared.importFile(temp)
            XCTAssertEqual(d.labels.first { $0.attributeID == 0x40 }?.text,gb ? "泵组" : "P-101")
            let a = AttributeChange(id:0x40,owner:0x3e,tag:"ID",value:"泵组-A1")
            let b = AttributeChange(id:0x48,owner:0x46,tag:"ID",value:"阀-2")
            _ = try await Library.shared.save(History(done:[Edit(attribute:a),Edit(attribute:b)]),item:item,source:d)
            let restored = try await Library.shared.open(item)
            XCTAssertTrue(restored.labels.contains { $0.matches("泵组") })
            let output = try await Library.shared.export(item,scene:restored,target:ext)
            if ext == "dxf" {
                XCTAssertNotNil(output.bytes.range(of:gb ? raw : Data(#"\U+6CF5\U+7EC4-A1"#.utf8)))
            }
            try output.bytes.write(to:temp)
            let (again,check) = try await Library.shared.importFile(temp)
            XCTAssertEqual(check.labels,restored.labels)
            XCTAssertEqual(check.invisibleCount,3)
            let edit = AttributeChange(id:a.id,owner:a.owner,tag:"ID",value:"水泵")
            let changed = try check.replay(History(done:[Edit(attribute:edit)]))
            let second = try await Library.shared.export(again,scene:changed,target:ext)
            try second.bytes.write(to:temp)
            XCTAssertEqual(try Drawing.load(temp).labels,changed.labels)
            XCTAssertEqual(try Data(contentsOf:item.url),original)
        }
    }

    func testAttributeEditHistoryAndExport() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Attributes",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            XCTAssertNil(d.labels.first(where:{ $0.text == "Pump" })?.attributeID)
            let a = AttributeChange(id:0x40,owner:0x3e,tag:"ID",value:"PUMP-A-1001")
            let b = AttributeChange(id:0x48,owner:0x46,tag:"ID",value:"B2")
            var history = History(done:[Edit(attribute:a),Edit(attribute:b)])
            _ = try await Library.shared.save(history,item:item,source:d)
            let restored = try await Library.shared.open(item)
            XCTAssertEqual(restored.labels.filter { $0.attributeID != nil }.map { $0.text },["PUMP-A-1001","P-102","B2"])
            history.redo.append(history.done.removeLast())
            let undo = try restored.replay(history)
            XCTAssertTrue(undo.labels.contains { $0.matches("P-201") })
            history.done.append(history.redo.removeLast())
            let redo = try undo.replay(history)
            XCTAssertEqual(redo.labels,restored.labels)
            let output = try await Library.shared.export(item,scene:redo,target:ext)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:temp) }
            try output.bytes.write(to:temp)
            let (again,check) = try await Library.shared.importFile(temp)
            XCTAssertEqual(check.labels,redo.labels)
            XCTAssertEqual(check.invisibleCount,3)
            XCTAssertEqual(check.lines.map { $0.a },d.lines.map { $0.a })
            let revert = AttributeChange(id:a.id,owner:a.owner,tag:"ID",value:"P-101")
            let changed = try check.replay(History(done:[Edit(attribute:revert)]))
            let second = try await Library.shared.export(again,scene:changed,target:ext)
            try second.bytes.write(to:temp)
            XCTAssertEqual(try Drawing.load(temp).labels,changed.labels)
            let bad = AttributeChange(id:a.id,owner:b.owner,tag:"ID",value:"WRONG")
            XCTAssertThrowsError(try d.replay(History(done:[Edit(attribute:bad)])))
            d.layerInfo["Equipment"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
            XCTAssertThrowsError(try d.checkLayers(Edit(attribute:a)))
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
        XCTAssertFalse(AttributeChange.valid("100\\P200"))
        XCTAssertFalse(AttributeChange.valid(" %<field>"))
        XCTAssertFalse(AttributeChange.valid("A\nB"))
        XCTAssertTrue(AttributeChange.valid("泵组二"))
    }

    func testBlockAttributeTextAndSearch() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Attributes",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            XCTAssertEqual(d.labels.count,6)
            XCTAssertEqual(d.invisibleCount,3)
            XCTAssertTrue(d.omissions.isEmpty)
            XCTAssertEqual(d.labels.filter { $0.matches("id") }.map { $0.text },["P-101","P-102","P-201"])
            XCTAssertEqual(d.labels.filter { $0.matches("type") }.count,3)
            XCTAssertFalse(d.labels.contains { $0.matches("secret") || $0.matches("default") })
            let tag = try XCTUnwrap(d.labels.first { $0.matches("p-201") })
            XCTAssertEqual(tag.searchTitle,"ID · P-201")
            XCTAssertEqual(tag.layer,"Tags")
            XCTAssertEqual(tag.position.x,68,accuracy:1e-9)
            XCTAssertEqual(tag.position.y,14,accuracy:1e-9)
            XCTAssertEqual(tag.height,4,accuracy:1e-9)
            XCTAssertEqual(tag.angle,Double.pi/2,accuracy:1e-9)
            XCTAssertFalse(d.visible(tag.layer,block:tag.block,hidden:["Equipment"]))
            let leaf = try XCTUnwrap(tag.block)
            XCTAssertEqual(d.referencePath(leaf).count,2)
            let change = BlockEdit(definition:d.blocks[leaf].definition,path:d.referencePath(leaf),
                                   member:nil,dx:1,dy:0,degrees:0,scale:1)
            let state = History(done:[Edit(block:change)])
            _ = try await Library.shared.save(state,item:item,source:d)
            let loaded = try await Library.shared.open(item)
            let moved = try XCTUnwrap(loaded.labels.first { $0.text == "P-201" })
            XCTAssertEqual(moved.attributeTag,"ID")
            XCTAssertEqual(moved.position.y,16,accuracy:1e-9)
            XCTAssertEqual(loaded.labels[0],d.labels[0])
            let unchanged = try await Library.shared.export(item,scene:d,target:ext)
            XCTAssertEqual(unchanged.bytes,try Data(contentsOf:url))
            do {
                _ = try await Library.shared.export(item,scene:loaded,target:ext)
                XCTFail("Do not lose attached attributes during export")
            } catch is CADFailure {}
        }
    }

    func testClippedSurfaceDepthAndWidths() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Surfaces",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let layout = try XCTUnwrap(d.layouts.first)
            XCTAssertEqual(d.faces.count,4)
            XCTAssertEqual(d.ribbons.count,2)
            let page = try await Library.shared.sheet(layout,item:item,model:d,hidden:[])
            XCTAssertTrue(page.omissions.isEmpty,"\(page.omissions)")
            XCTAssertEqual(page.windows.count,3)
            let areas = [400*Double.pi,1120.0,200*Double.pi]
            for (i,window) in page.windows.enumerated() {
                let vp = try XCTUnwrap(PaperProjection(window.value,model:d))
                let mask = try XCTUnwrap(PaperMask(vp,handle:window.value.boundary,page:page))
                func inWindow(_ f: Face) -> Bool { abs(f.a.x-vp.center.x) <= 20.00001 }
                let ramp = page.faces.filter { $0.layer == "Ramp" && inWindow($0) }
                let raised = page.faces.filter { $0.layer == "Pad" && inWindow($0) }
                let band = page.ribbons.filter(inWindow)
                XCTAssertFalse(raised.isEmpty)
                XCTAssertFalse(band.isEmpty)
                let rear = try XCTUnwrap(page.lines.first { $0.layer == "Rear" && abs($0.a.x-vp.center.x) <= 20.00001 })
                var area = 0.0
                for f in ramp {
                    let ab = f.b-f.a, ac = f.c-f.a
                    area += abs(ab.x*ac.y-ab.y*ac.x)/2
                    let middle = (f.a+f.b+f.c)/3
                    XCTAssertTrue(mask.contains(.init(middle.x,middle.y)))
                    XCTAssertNotNil(f.paperLight)
                    for p in [f.a,f.b,f.c] {
                        let x = p.x-vp.center.x
                        XCTAssertEqual(p.z,vp.depth(.init(x,p.y-vp.center.y,x/4)),accuracy:1e-8)
                        XCTAssertGreaterThan(p.z,rear.a.z)
                        XCTAssertLessThan(p.z,0)
                    }
                }
                XCTAssertEqual(area,areas[i],accuracy:0.15)
                for f in raised {
                    XCTAssertEqual(f.a.z,vp.depth(.init(0,0,9)),accuracy:1e-8)
                    XCTAssertGreaterThan(f.a.z,vp.depth(.init(0,0,7.5)))
                }
                for f in band {
                    for p in [f.a,f.b,f.c] {
                        XCTAssertEqual(p.z,vp.depth(.init(0,0,2)),accuracy:1e-8)
                        let width = 1+7*(p.x-vp.center.x+30)/60
                        XCTAssertLessThanOrEqual(abs(p.y-vp.center.y+6),width/2+1e-8)
                    }
                }
            }
            let hidden = try await Library.shared.sheet(layout,item:item,model:d,hidden:["Pad","Band"])
            XCTAssertFalse(hidden.faces.contains { $0.layer == "Pad" })
            XCTAssertTrue(hidden.ribbons.isEmpty)
            XCTAssertFalse(hidden.faces.isEmpty)
            XCTAssertEqual(d.faces.count,4)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testSideSurfaceProjectionAndFreezing() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Views",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let layout = try XCTUnwrap(d.layouts.first { $0.name == "Details" })
        d.faces = [Face(layer:"Pipe",a:.init(2,1,0),b:.init(4,1,0),c:.init(2,1,4)),
                   Face(layer:"Notes",a:.init(2,3,0),b:.init(4,3,0),c:.init(2,3,4))]
        d.fit()
        let result = try await Library.shared.sheet(layout,item:item,model:d,hidden:[])
        XCTAssertEqual(result.faces.count,2)
        let a = try XCTUnwrap(result.faces.first { $0.layer == "Pipe" })
        let b = try XCTUnwrap(result.faces.first { $0.layer == "Notes" })
        XCTAssertEqual(b.a.x-a.a.x,60,accuracy:1e-8)
        XCTAssertGreaterThan(a.a.z,b.a.z)
        XCTAssertEqual(a.c.y-a.a.y,8,accuracy:1e-8)
        let plan = try XCTUnwrap(d.layouts.first { $0.name == "Plan" })
        let top = try await Library.shared.sheet(plan,item:item,model:d,hidden:[])
        XCTAssertTrue(top.faces.isEmpty)
    }

    func testProjectedHatchClippingAndGradient() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"PaperFills",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let layout = try XCTUnwrap(d.layouts.first)
            let page = try await Library.shared.sheet(layout,item:item,model:d,hidden:[])
            XCTAssertTrue(page.omissions.isEmpty,"\(page.omissions)")
            let washes = page.hatches.filter { $0.layer == "Wash" }
            let stripes = page.hatches.filter { $0.layer == "Stripes" }
            XCTAssertEqual(page.windows.count,3)
            XCTAssertEqual(washes.count,3)
            XCTAssertEqual(stripes.count,3)
            guard washes.count == 3, stripes.count == 3, page.windows.count == 3 else { continue }
            let expected = [400*Double.pi-4,1116,200*Double.pi-4]
            for (i,window) in page.windows.enumerated() {
                let vp = try XCTUnwrap(PaperProjection(window.value))
                let mask = try XCTUnwrap(PaperMask(vp,handle:window.value.boundary,page:page))
                let wash = washes[i]
                XCTAssertEqual(wash.area,expected[i],accuracy:0.15)
                XCTAssertNil(wash.original)
                XCTAssertNil(wash.block)
                for p in wash.triangles {
                    XCTAssertEqual(p.z,0)
                    if ext == "dxf" {
                        XCTAssertEqual(p.w,(p.x-vp.center.x+25)/50,accuracy:1e-9)
                    }
                }
                for j in stride(from:0,to:wash.triangles.count,by:3) {
                    let vertices = wash.triangles
                    let p = (vertices[j]+vertices[j+1]+vertices[j+2])/3
                    XCTAssertTrue(mask.contains(.init(p.x,p.y)))
                    let x = p.x-vp.center.x, y = p.y-vp.center.y
                    XCTAssertFalse(x > -12 && x < -10 && y > -2 && y < 0)
                }
                let lines = stripes[i].strokes
                XCTAssertFalse(lines.isEmpty)
                for j in stride(from:0,to:lines.count,by:2) {
                    let mid = (lines[j]+lines[j+1])/2
                    XCTAssertTrue(mask.contains(.init(mid.x,mid.y)))
                }
            }
            let hidden = try await Library.shared.sheet(layout,item:item,model:d,hidden:["Wash"])
            XCTAssertEqual(hidden.hatches.map { $0.layer },["Stripes","Stripes","Stripes"])
            XCTAssertEqual(d.hatches.count,2)
            XCTAssertEqual(try XCTUnwrap(d.hatches.first).area,2496,accuracy:1e-9)
            let vp = try XCTUnwrap(PaperProjection(page.windows[0].value))
            let mask = try XCTUnwrap(PaperMask(vp,handle:0,page:page))
            let clip = try PaperFill(vp,mask:mask)
            var budget = 100000
            let rectangle = try XCTUnwrap(clip.project(d.hatches[0],budget:&budget,limit:1000))
            XCTAssertEqual(rectangle.area,1596,accuracy:1e-8)
            XCTAssertThrowsError(try clip.project(d.hatches[0],budget:&budget,limit:2))
            budget = 0
            XCTAssertThrowsError(try clip.project(d.hatches[0],budget:&budget,limit:1000))
        }
    }

    func testRotatedFrozenHatchProjection() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Views",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let path = try Polyline.parse("PLINE 2,2 6,2 6,5 2,5 C",layer:"Pipe")
        let spec = HatchSpec(style:.gradient,angle:0)
        try d.addHatch(spec.build(path,in:[:]))
        let plan = try XCTUnwrap(d.layouts.first { $0.name == "Plan" })
        let top = try await Library.shared.sheet(plan,item:item,model:d,hidden:[])
        XCTAssertEqual(top.hatches.count,1)
        let fill = try XCTUnwrap(top.hatches.first)
        XCTAssertEqual(fill.area,48,accuracy:1e-9)
        XCTAssertEqual(fill.bounds[0].x,22,accuracy:1e-9)
        XCTAssertEqual(fill.bounds[1].y,44,accuracy:1e-9)
        for p in fill.triangles { XCTAssertEqual(p.w,(p.y-36)/8,accuracy:1e-9) }
        let side = try XCTUnwrap(d.layouts.first { $0.name == "Details" })
        let elevation = try await Library.shared.sheet(side,item:item,model:d,hidden:[])
        XCTAssertTrue(elevation.hatches.isEmpty)
    }

    func testPaperClipIntervalsAndTextMasks() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Clips",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let layout = try XCTUnwrap(d.layouts.first)
        let page = try await Library.shared.sheet(layout,item:item,model:d,hidden:[])
        XCTAssertTrue(page.omissions.isEmpty)
        XCTAssertEqual(page.windows.count,3)
        let trace = page.lines.filter { $0.kind == "VIEWPORT_EDGE" }
        let row = trace.filter { $0.a.y == 35 }.sorted { $0.a.x < $1.a.x }
        let radius = 1/sqrt(0.04*0.04+0.06*0.06)
        let spans: [(Double,Double)] = [(15,55),(75,87),(103,115),(155-radius,155+radius)]
        XCTAssertEqual(row.count,spans.count)
        for (line,span) in zip(row,spans) {
            XCTAssertEqual(line.a.x,span.0,accuracy:1e-8)
            XCTAssertEqual(line.b.x,span.1,accuracy:1e-8)
        }
        let bottom = try XCTUnwrap(trace.first { $0.a.y == 25 && $0.a.x == 75 })
        XCTAssertEqual(bottom.b.x,115,accuracy:1e-8)
        let projected = page.labels.filter { $0.paperClip != nil }
        XCTAssertEqual(projected.filter { $0.text == "Middle" }.count,2)
        XCTAssertEqual(projected.filter { $0.text == "Left" }.count,2)
        XCTAssertEqual(projected.filter { $0.text == "Right" }.count,3)
        XCTAssertFalse(projected.contains { $0.text == "Outside" })
        for window in page.windows {
            let vp = try XCTUnwrap(PaperProjection(window.value))
            let mask = try XCTUnwrap(PaperMask(vp,handle:window.value.boundary,page:page))
            let border = try XCTUnwrap(mask.border { CGPoint(x:2*$0.x+4,y:300-2*$0.y) })
            for y in stride(from:16.125,through:54.125,by:2) {
                for x in stride(from:vp.center.x-19.25,through:vp.center.x+19,by:2) {
                    let p = CGPoint(x:2*x+4,y:300-2*y)
                    XCTAssertEqual(border.contains(p,eoFill:true),mask.contains(.init(x,y)),
                                   "Clip \(mask.handle) at \(x),\(y)")
                }
            }
            XCTAssertNil(PaperMask(vp,handle:UInt64.max,page:page))
        }
        let split = try XCTUnwrap(projected.first { $0.position.x == 80 }?.paperClip)
        var reversed = [SIMD2<Double>]()
        split.pieces(.init(115,35,0),.init(75,35,0)) { a,b in reversed.append(.init(a.x,b.x)) }
        XCTAssertEqual(reversed,[.init(115,103),.init(87,75)])
        let hidden = try await Library.shared.sheet(layout,item:item,model:d,hidden:["Trace"])
        XCTAssertFalse(hidden.lines.contains { $0.kind == "VIEWPORT_EDGE" })
    }

    func testPerViewportFreezesAndViewDirection() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Views",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let plan = try XCTUnwrap(d.layouts.first { $0.name == "Plan" })
        let side = try XCTUnwrap(d.layouts.first { $0.name == "Details" })
        let top = try await Library.shared.sheet(plan,item:item,model:d,hidden:[])
        XCTAssertTrue(top.omissions.isEmpty)
        XCTAssertEqual(top.windows.map { $0.frozen },[Set(["Notes"]),Set(["Pipe"])])
        let a = try XCTUnwrap(top.labels.first { $0.text == "A" })
        let b = try XCTUnwrap(top.labels.first { $0.text == "B" })
        XCTAssertEqual(top.labels.count,3)
        XCTAssertEqual(a.position.x,24,accuracy:1e-9)
        XCTAssertEqual(a.position.y,38,accuracy:1e-9)
        XCTAssertEqual(b.position.x,84,accuracy:1e-9)
        XCTAssertEqual(b.position.y,38,accuracy:1e-9)
        XCTAssertEqual(a.angle,2*Double.pi/3,accuracy:1e-9)
        XCTAssertEqual(a.height,4,accuracy:1e-9)
        let pipes = top.lines.filter { $0.layer == "Pipe" }
        let notes = top.lines.filter { $0.layer == "Notes" }
        XCTAssertEqual(pipes.count,1)
        XCTAssertEqual(notes.count,1)
        let line = try XCTUnwrap(pipes.first)
        XCTAssertLessThan(simd_distance(line.a,a.position),1e-9)
        XCTAssertLessThan(simd_distance(line.b,.init(24,46,0)),1e-9)
        let note = try XCTUnwrap(notes.first)
        XCTAssertLessThan(simd_distance(note.a,b.position),1e-9)
        XCTAssertLessThan(simd_distance(note.b,.init(74,38,0)),1e-9)

        let hidden = try await Library.shared.sheet(plan,item:item,model:d,hidden:["Pipe"])
        XCTAssertFalse(hidden.lines.contains { $0.layer == "Pipe" })
        XCTAssertFalse(hidden.labels.contains { $0.text == "A" })
        XCTAssertTrue(hidden.labels.contains { $0.text == "B" })
        let elevation = try await Library.shared.sheet(side,item:item,model:d,hidden:[])
        let vertical = try XCTUnwrap(elevation.lines.first { $0.layer == "Pipe" && $0.a.y != $0.b.y })
        XCTAssertEqual(vertical.a,.init(30,36,0))
        XCTAssertEqual(vertical.b,.init(30,52,0))
        XCTAssertEqual(elevation.labels.map { $0.text },["Details"])
        XCTAssertEqual(elevation.omissions["非俯视视口文字"],2)
        XCTAssertEqual(d.labels.count,2)
    }

    func testLayoutIsolationAndClipping() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Sheets",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertEqual(d.layouts.map { $0.name },["Plan","Details"])
        XCTAssertTrue(d.labels.isEmpty)
        XCTAssertTrue(d.windows.isEmpty)
        let horizontal = try XCTUnwrap(d.lines.first { $0.kind == "LINE" && $0.a.y == $0.b.y })
        let edited = try d.replay(History(done:[try Edit(id:horizontal.id,command:"MOVE @0,3")]))
        XCTAssertEqual(edited.layouts,d.layouts)
        for (index,layout) in d.layouts.enumerated() {
            let page = try await Library.shared.sheet(layout,item:item,model:edited,hidden:[])
            XCTAssertEqual(page.labels.map { $0.text },[layout.name])
            XCTAssertEqual(page.windows.count,1)
            XCTAssertTrue(page.omissions.isEmpty)
            let projected = page.lines.filter { $0.kind == "VIEWPORT_EDGE" }
            let edge = try XCTUnwrap(projected.first { $0.id == horizontal.id })
            let y = 40.0 + 3.0*Double(index+1)
            XCTAssertEqual(edge.a.x,20,accuracy:1e-9)
            XCTAssertEqual(edge.b.x,100,accuracy:1e-9)
            XCTAssertEqual(edge.a.y,y,accuracy:1e-9)
            XCTAssertEqual(edge.b.y,y,accuracy:1e-9)
            for line in projected {
                for p in [line.a,line.b] {
                    XCTAssertTrue((19.999...100.001).contains(p.x) && (19.999...60.001).contains(p.y))
                }
            }
            let hidden = try await Library.shared.sheet(layout,item:item,model:edited,hidden:["0"])
            XCTAssertFalse(hidden.lines.contains { $0.kind == "VIEWPORT_EDGE" })
            do {
                _ = try await Library.shared.export(item,scene:page,target:"dxf")
                XCTFail("Paper preview must not become the export source")
            } catch is CADFailure {}
        }
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        XCTAssertThrowsError(try Drawing.load(url,layout:UInt64.max))
    }

    func testVisibleFitAndLabelFocus() throws {
        let d = Drawing()
        d.lines = [
            Segment(id:1,layer:"A",kind:"LINE",a:.init(2,3,4),b:.init(12,13,14)),
            Segment(id:2,layer:"B",kind:"LINE",a:.init(500,500,0),b:.init(600,600,0))
        ]
        d.fit()
        let size = CGSize(width:390,height:650)
        for view in StandardView.allCases {
            let camera = view.camera.fitted(d,hidden:["B"],size:size)
            let a = camera.screen(d.lines[0].a,in:d,size:size)
            let b = camera.screen(d.lines[0].b,in:d,size:size)
            XCTAssertEqual((a.x+b.x)/2,195,accuracy:1e-7)
            XCTAssertEqual((a.y+b.y)/2,325,accuracy:1e-7)
            XCTAssertTrue(CGRect(origin:.zero,size:size).contains(a))
            XCTAssertTrue(CGRect(origin:.zero,size:size).contains(b))
            XCTAssertGreaterThan(camera.zoom,20)
        }
        let label = CADLabel(position:.init(510,300,0),layer:"B",text:"管道",height:3,angle:0)
        let camera = Camera.focused(label,in:d,size:size)
        let point = camera.screen(label.position,in:d,size:size)
        XCTAssertEqual(point.x,195,accuracy:1e-7)
        XCTAssertEqual(point.y,325,accuracy:1e-7)
        XCTAssertEqual(camera.model(point,in:d,size:size).x,510,accuracy:1e-8)
    }

    func testPropertyHistory() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Layers",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let line = try XCTUnwrap(d.lines.first { $0.layer == "Walls" })
        let create = Edit(properties:PropertyChange(layer:"校核",rgb:0x22aa77,create:true))
        let move = Edit(properties:PropertyChange(object:line.id,layer:"校核",rgb:0x22aa77))
        let lock = Edit(properties:PropertyChange(layer:"校核",rgb:0x113355,locked:true))
        var history = History(done:[create,move,lock])
        _ = try await Library.shared.save(history,item:item,source:d)
        let loaded = try await Library.shared.open(item)
        XCTAssertTrue(loaded.layers.contains("校核"))
        XCTAssertFalse(loaded.editable("校核"))
        XCTAssertEqual(loaded.layerInfo["校核"]?.rgb,0x113355)
        XCTAssertEqual(loaded.lines.first { $0.id == line.id }?.rgb,0x22aa77)
        var invalid = history
        invalid.done.append(try Edit(id:line.id,command:"MOVE @1,1"))
        do {
            _ = try await Library.shared.save(invalid,item:item,source:loaded)
            XCTFail("Changed a locked object")
        } catch is CADFailure {}
        let note = Mark(id:UUID(),tool:.label,points:[.zero],text:"LOCAL_ONLY")
        try await Library.shared.persist([note],for:item)
        let output = try await Library.shared.export(item,scene:loaded,target:"dxf")
        let normalized = String(decoding:output.bytes,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        XCTAssertFalse(normalized.contains(note.text))
        // Independent Layers.dxf reference audited by ezdxf, including table size,
        // handle seed, new layer, explicit true color and untouched opaque data.
        let digest = SHA256.hash(data:Data(normalized.utf8)).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(digest,"b9cc24996720aad2590d8e0d51684199122beee37a19611eaa4914f1aeb67b17")
        let notes = try await Library.shared.notes(for:item)
        XCTAssertEqual(notes.first?.id,note.id)
        let original = String(decoding:try Data(contentsOf:url),as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        for (a,b) in [("AC1021","AC1015"),("$HANDSEED\n  5\n46","$HANDSEED\n  5\n30"),
                      ("  5\n30\n330\n17","  5\n30\n330\n18"),("Defpoints","校核")] {
            let unsafe = original.replacingOccurrences(of:a,with:b)
            XCTAssertNotEqual(unsafe,original)
            XCTAssertThrowsError(try DXFProperties.patch(Data(unsafe.utf8),scene:loaded,
                                                        changes:history.done.compactMap { $0.properties },handles:[:]))
        }
        history.redo.append(history.done.removeLast())
        let undone = try loaded.replay(history)
        XCTAssertTrue(undone.editable("校核"))
        XCTAssertEqual(undone.layerInfo["校核"]?.rgb,0x22aa77)
        history.done.append(history.redo.removeLast())
        XCTAssertFalse(try undone.replay(history).editable("校核"))
        let restore = try loaded.replay(History())
        XCTAssertNil(restore.layerInfo["校核"])
        XCTAssertFalse(restore.layers.contains("校核"))
        let inherited = Edit(properties:PropertyChange(object:line.id,layer:"Details"))
        let result = try restore.replay(History(done:[inherited]))
        let updated = try XCTUnwrap(result.lines.first { $0.id == line.id })
        XCTAssertEqual(updated.layer,"Details")
        XCTAssertNil(updated.rgb)
        XCTAssertThrowsError(try restore.replay(History(done:[Edit(properties:PropertyChange(object:line.id,layer:"Locked"))])))
        XCTAssertThrowsError(try restore.replay(History(done:[Edit(properties:PropertyChange(layer:"walls",rgb:0,create:true))])))
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testLayerAndEntityColorWriteback() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Layers",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertTrue(d.layers.contains("Defpoints"))
        let edits = [
            Edit(properties:PropertyChange(layer:"Walls",rgb:0x112233)),
            Edit(properties:PropertyChange(object:0x39,layer:"Walls")),
            Edit(properties:PropertyChange(object:0x3a,layer:"Details",rgb:0x123456)),
            try Edit(id:0x30,command:"MOVE @10,0"),
            Edit(properties:PropertyChange(layer:"Walls",rgb:0x112233,locked:true)),
            Edit(properties:PropertyChange(layer:"Empty",rgb:0x654321,create:true))
        ]
        let edited = try d.replay(History(done:edits))
        let output = try await Library.shared.export(item,scene:edited,target:"dxf")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dxf")
        defer { try? FileManager.default.removeItem(at:file) }
        try output.bytes.write(to:file)
        let check = try Drawing.load(file)
        XCTAssertEqual(check.layerInfo["Empty"]?.rgb,0x654321)
        XCTAssertEqual(check.layerInfo["Walls"]?.rgb,0x112233)
        XCTAssertFalse(check.editable("Walls"))
        XCTAssertEqual(check.lines.first { $0.id == 0x30 }?.a.x,10)
        XCTAssertNil(try XCTUnwrap(check.lines.first { $0.id == 0x39 }).rgb)
        XCTAssertEqual(check.lines.first { $0.id == 0x3a }?.rgb,0x123456)
        XCTAssertEqual(check.lines.first { $0.id == 0x3a }?.layer,"Details")
        XCTAssertEqual(check.originalHidden,d.originalHidden)
        XCTAssertEqual(check.invisibleCount,d.invisibleCount)
    }

    func testLayerColorsAndVisibility() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Layers",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertEqual(d.originalHidden,["Services","Frozen"])
        XCTAssertEqual(d.layerInfo["Walls"]?.rgb,0xff0000)
        XCTAssertEqual(d.layerInfo["Services"]?.rgb,0x00ff00)
        XCTAssertEqual(d.layerInfo["Locked"]?.locked,true)
        XCTAssertEqual(d.invisibleCount,1)
        XCTAssertEqual(d.lines.count,9)
        let walls = d.lines.filter { $0.layer == "Walls" }
        XCTAssertNil(walls.first?.rgb)
        XCTAssertEqual(walls.compactMap { $0.rgb },[0x00ffff,0x3377aa])
        let byBlock = try XCTUnwrap(d.lines.first { $0.block != nil && $0.layer == "Services" })
        XCTAssertEqual(byBlock.rgb,0xffff00)
        let child = try XCTUnwrap(d.lines.first { $0.block != nil && $0.layer == "Details" })
        XCTAssertFalse(d.visible(child.layer,block:child.block,hidden:d.originalHidden))
        XCTAssertTrue(d.visible(child.layer,block:child.block,hidden:[]))
        let size = CGSize(width:390,height:620)
        let camera = Camera()
        let tap = camera.screen(child.a,in:d,size:size)
        XCTAssertNil(camera.pickLine(tap,in:d,size:size,hidden:d.originalHidden,mode:.block))
        XCTAssertEqual(camera.pickLine(tap,in:d,size:size,hidden:[],mode:.block)?.id,child.id)
        XCTAssertNil(camera.nearest(tap,in:d,size:size,hidden:d.originalHidden))
        XCTAssertEqual(camera.nearest(tap,in:d,size:size,hidden:[]),child.a)
        let locked = try XCTUnwrap(d.lines.first { $0.layer == "Locked" })
        XCTAssertFalse(d.editable(locked.layer))
        XCTAssertEqual(camera.nearest(camera.screen(locked.a,in:d,size:size),in:d,size:size,hidden:[]),locked.a)
        let state = History(done:[try Edit(id:locked.id,command:"MOVE @1,0")])
        do {
            _ = try await Library.shared.save(state,item:item,source:d)
            XCTFail("Locked layer was modified")
        } catch is CADFailure {}
        try await Library.shared.persistLayers(["Walls"],for:item)
        let stored = try await Library.shared.hiddenLayers(for:item,fallback:d.originalHidden)
        XCTAssertEqual(stored,["Walls"])
        let loaded = try await Library.shared.open(item)
        XCTAssertTrue(loaded.history.done.isEmpty)
        let copy = try await Library.shared.export(item,scene:loaded,target:"dxf")
        XCTAssertEqual(copy.bytes,try Data(contentsOf:url))
    }

    func testCircleAndArcWriteback() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            var circle = try XCTUnwrap(CurveEdit(in:d,id:0x40))
            var arc = try XCTUnwrap(CurveEdit(in:d,id:0x3f))
            circle.center = .init(76,72,0)
            circle.radius = 8
            arc.center = .init(32,62,0)
            arc.radius = 20
            arc.angles = .init(0,Double.pi/3)
            let edits = [try Edit(id:0x3b,command:"MOVE @120,0"),try Edit(id:0x3e,command:"ROTATE 90"),
                         Edit(curve:circle),Edit(curve:arc)]
            let history = History(done:edits)
            _ = try await Library.shared.save(history,item:item,source:d)
            let loaded = try await Library.shared.open(item)
            XCTAssertEqual(CurveEdit(in:loaded,id:0x40),circle)
            XCTAssertEqual(CurveEdit(in:loaded,id:0x3f),arc)
            let output = try await Library.shared.export(item,scene:loaded,target:ext)
            if ext == "dwg" {
                let digest = SHA256.hash(data:output.bytes).map { String(format:"%02x",$0) }.joined()
                XCTAssertEqual(digest,"6c8bbfb261e8a121b051a1f218c555ebf4897af2e750441bbf3e404b5acb19ad")
                var longer = arc
                longer.angles = .init(0.5,Double.pi/3)
                let resized = try d.replay(History(done:[Edit(curve:longer)]))
                let expanded = try await Library.shared.export(item,scene:resized,target:ext)
                XCTAssertEqual(expanded.bytes.count,output.bytes.count+8)
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try output.bytes.write(to:file)
            let result = try Drawing.load(file)
            XCTAssertEqual(CurveEdit(in:result,id:0x40),circle)
            XCTAssertEqual(result.arcs[0x3f]?.center,arc.center)
            XCTAssertEqual(try XCTUnwrap(result.arcs[0x3f]).sweep,Double.pi/3,accuracy:1e-12)
            XCTAssertEqual(result.arcs[0x3f]?.radius,20)
            XCTAssertEqual(result.circles[0x41],d.circles[0x41])
            let undone = try loaded.replay(History(done:Array(edits.prefix(2))))
            XCTAssertEqual(undone.arcs,d.arcs)
            XCTAssertEqual(undone.circles,d.circles)
            XCTAssertEqual(try undone.replay(history).arcs,loaded.arcs)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            circle.radius = -1
            XCTAssertThrowsError(try d.replay(History(done:[Edit(curve:circle)])))
        }
    }

    func testDWGRecordGrowthAndTrim() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let original = try Data(contentsOf:url)
        let (item,d) = try await Library.shared.importFile(url)
        var arc = try XCTUnwrap(CurveEdit(in:d,id:0x3f))
        arc.center = .init(32,62,0)
        arc.radius = 20
        arc.angles = .init(0.5,Double.pi/3)
        let line = Segment(id:0x3b,layer:"Walls",kind:"LINE",a:.init(30,0,0),b:.init(36,60,0))
        let reference = try DWGLinePatch.apply(original,source:item.url,changed:[line.id:line],curves:[arc.id:arc])
        let digest = SHA256.hash(data:reference).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(digest,"180e4d5ea6d2df26bd10943433fef19828d2b90760626eda00d6fc54657a1fbf")
        for index in [44,79,2542,5712,5730,5881] {
            var damaged = original
            damaged[index] ^= 1
            XCTAssertThrowsError(try DWGLinePatch.apply(damaged,source:item.url,changed:[line.id:line]))
        }
        let rotate = try Edit(id:0x3b,command:"ROTATE 45")
        let move = try Edit(id:0x33,command:"MOVE @5,0")
        let history = History(done:[move,rotate,Edit(curve:arc)])
        let scene = try d.replay(history)
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        XCTAssertEqual(output.bytes.count,original.count+16)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:file) }
        try output.bytes.write(to:file)
        let (again,read) = try await Library.shared.importFile(file)
        XCTAssertEqual(read.lines.first { $0.id == 0x33 }?.a.x,5)
        XCTAssertEqual(read.lines.first { $0.id == 0x3b }?.b,scene.lines.first { $0.id == 0x3b }?.b)
        XCTAssertEqual(CurveEdit(in:read,id:arc.id),arc)
        let second = try read.replay(History(done:[try Edit(id:0x3e,command:"ROTATE 30")]))
        let next = try await Library.shared.export(again,scene:second,target:"dwg")
        XCTAssertGreaterThan(next.bytes.count,output.bytes.count)
        for tool in [PairTool.trim,.extendLine] {
            let pair = LinePair(first:0x3b,second:tool == .trim ? 0x38 : 0x39,firstStart:false,
                                secondStart:false,tool:tool,amount:0)
            let edited = try d.replay(History(done:[Edit(pair:pair)]))
            let copy = try await Library.shared.export(item,scene:edited,target:"dwg")
            try copy.bytes.write(to:file)
            let check = try Drawing.load(file)
            XCTAssertEqual(try XCTUnwrap(check.lines.first { $0.id == 0x3b }).b.y,tool == .trim ? 50 : 100,accuracy:1e-9)
        }
        XCTAssertEqual(try Data(contentsOf:item.url),original)
    }

    func testOffsetPreservesArcWidthsAndDirection() throws {
        var path = try Polyline.parse("PLINE 0,0 20,0,1 20,10 0,10,1 C",layer:"Walls")
        path.vertices[1].start = 2
        path.vertices[1].end = 3
        path.rgb = 0x889922
        path.z = 47
        let copy = try path.offset(command:"offset 2")
        XCTAssertEqual(copy.vertices.map { $0.point },[SIMD2(0,2),SIMD2(20,2),SIMD2(20,8),SIMD2(0,8)])
        XCTAssertEqual(copy.vertices[1].start,2)
        XCTAssertEqual(copy.vertices[1].end,3)
        XCTAssertEqual(copy.vertices[1].bulge,1)
        XCTAssertEqual(copy.rgb,path.rgb)
        XCTAssertEqual(copy.z,path.z)
        XCTAssertNotEqual(copy.id,path.id)
        path.reverse()
        var reverse = try path.offset(command:"OFFSET -2 ROUND")
        reverse.reverse()
        XCTAssertEqual(reverse.vertices,copy.vertices)
        for invalid in ["OFFSET","OFFSET 0","OFFSET nan","OFFSET -5","OFFSET 2 EXTRA","COPY 2"] {
            XCTAssertThrowsError(try path.offset(command:invalid))
        }
    }

    func testOffsetPolylineCopiesRoundTrip() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let original = try XCTUnwrap(d.polylines[0x3a])
            let inner = try original.offset(command:"OFFSET 5")
            let outer = try original.offset(command:"OFFSET -3 ROUND")
            XCTAssertEqual(inner.vertices[0].point,.init(5,5))
            XCTAssertEqual(outer.vertices.count,8)
            XCTAssertEqual(outer.vertices[1].bulge,tan(Double.pi/8),accuracy:1e-12)
            let edits = [inner,outer].map { Edit(poly:PolyChange(remove:[],add:[$0])) }
            let history = History(done:edits)
            _ = try await Library.shared.save(history,item:item,source:d)
            let loaded = try await Library.shared.open(item)
            XCTAssertEqual(loaded.polylines[outer.id],outer)
            let undo = try loaded.replay(History(done:[edits[0]]))
            XCTAssertNil(undo.polylines[outer.id])
            XCTAssertEqual(undo.polylines[inner.id],inner)
            let copy = try await Library.shared.export(item,scene:loaded,target:ext)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try copy.bytes.write(to:file)
            let check = try Drawing.load(file)
            XCTAssertEqual(check.polylines[0x3a],original)
            XCTAssertEqual(check.polylines.count,d.polylines.count+2)
            for p in [inner,outer] {
                XCTAssertTrue(check.polylines.values.contains { $0.vertices == p.vertices && $0.closed && $0.layer == p.layer })
            }
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"offset") }
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testR2000PolylineRoundTrip() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        var path = try Polyline.parse("PLINE 10,20,0.5 30,20,-0.25 30,40",layer:"Walls")
        path.z = 5
        path.vertices[0].start = 1
        path.vertices[0].end = 2
        path.vertices[1].start = 2
        let rect = Edit(create:try Primitive("RECTANG 1,2 4,6",layer:"Walls"))
        let scene = try d.replay(History(done:[rect,Edit(poly:PolyChange(remove:[],add:[path]))]))
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let (again,check) = try await Library.shared.importFile(temp)
        XCTAssertEqual(check.polylines[0x4a]?.closed,true)
        path.id = 0x4b
        XCTAssertEqual(check.polylines[path.id],path)
        path.vertices = [PolyVertex(point:.zero),PolyVertex(point:.init(1,2))]
        let change = Edit(poly:PolyChange(remove:[path.id],add:[path]))
        let line = Edit(create:try Primitive("LINE 1,2 10,20",layer:"Walls"))
        let second = try check.replay(History(done:[change,line]))
        let saved = try await Library.shared.export(again,scene:second,target:"dwg")
        try saved.bytes.write(to:temp)
        let final = try Drawing.load(temp)
        XCTAssertEqual(final.polylines[path.id],path)
        XCTAssertEqual(final.lines.last?.id,0x4c)
        XCTAssertEqual(final.labels,d.labels)
    }

    func testR2000ArrayAcrossHandleBoundary() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        var pattern = LinePattern()
        pattern.linked = false
        pattern.count = 20
        pattern.rows = 20
        let edit = Edit(source:0x3b,pattern:try pattern.prepared(previous:nil))
        let scene = try d.replay(History(done:[edit]))
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let (again,reread) = try await Library.shared.importFile(temp)
        XCTAssertEqual(reread.lines.count,d.lines.count+399)
        XCTAssertEqual(reread.lines.last?.id,0x1d8)
        XCTAssertEqual(reread.lines.last?.a,.init(220,190,0))
        let second = try reread.replay(History(done:[try Edit(id:0x100,command:"COPY @1,2")]))
        let next = try await Library.shared.export(again,scene:second,target:"dwg")
        try next.bytes.write(to:temp)
        let final = try Drawing.load(temp)
        XCTAssertEqual(final.lines.last?.id,0x1d9)
        XCTAssertEqual(final.lines.last?.layer,"Walls")
        XCTAssertEqual(final.labels,d.labels)
    }

    func testR2000AppendAndReopen() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        let edits = [try Edit(id:0x3b,command:"COPY @1,2"),
                     Edit(create:try Primitive("CIRCLE 10,20 5",layer:"Walls")),
                     Edit(create:try Primitive("ARC 10,20 9 15 120",layer:"Walls"))]
        let scene = try d.replay(History(done:edits))
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let reread = try Drawing.load(temp)
        XCTAssertEqual(reread.lines.first { $0.id == 0x4a }?.a,.init(31,2,0))
        XCTAssertEqual(reread.circles[0x4b]?.radius,5)
        XCTAssertEqual(reread.arcs[0x4c]?.radius,9)
        XCTAssertEqual(reread.labels,d.labels)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testR2000PatchBoundaries() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let original = try Data(contentsOf:url)
        let (item,d) = try await Library.shared.importFile(url)
        var history = History()
        history.done.append(try Edit(id:0x3b,command:"MOVE @120,0"))
        history.done.append(try Edit(id:0x3e,command:"ROTATE 90"))
        let scene = try d.replay(history)
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        XCTAssertEqual(output.bytes.count,original.count)
        let differences = original.indices.filter { output.bytes[$0] != original[$0] }
        XCTAssertEqual(differences.count,15)
        let allowed = [5062...5087,5091...5092,5191...5216,5220...5221]
        XCTAssertTrue(differences.allSatisfy { index in allowed.contains { $0.contains(index) } })
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let reread = try Drawing.load(temp)
        XCTAssertEqual(reread.lines.first { $0.id == 0x3b }?.a,.init(150,0,0))
        XCTAssertEqual(reread.lines.first { $0.id == 0x3e }?.b,.init(120,90,0))
        let deleted = try d.replay(History(done:[try Edit(id:0x3b,command:"ERASE")]))
        let erased = try await Library.shared.export(item,scene:deleted,target:"dwg")
        try erased.bytes.write(to:temp)
        let reopened = try Drawing.load(temp)
        XCTAssertFalse(reopened.lines.contains { $0.id == 0x3b })
        XCTAssertEqual(reopened.lines.count,d.lines.count-1)
        XCTAssertThrowsError(try DWGLinePatch.erasing(original,targets:[0x3b:"ARC"]))
        XCTAssertThrowsError(try DWGLinePatch.erasing(original,targets:[0x3b:"LINE",0xffff:"LINE"]))
        var bad = original
        bad[5091] ^= 1
        let moved = try XCTUnwrap(scene.lines.first { $0.id == 0x3b })
        XCTAssertThrowsError(try DWGLinePatch.apply(bad,source:item.url,changed:[moved.id:moved]))
        XCTAssertThrowsError(try DWGLinePatch.apply(Data("AC1032".utf8),source:item.url,changed:[moved.id:moved]))
        XCTAssertEqual(try Data(contentsOf:item.url),original)
    }

    func testDimensionGraphicsAndLinkedLength() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Dimensions",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertEqual(Set(d.labels.map { $0.text }),["120","60","R15"])
        XCTAssertTrue(d.labels.allSatisfy { $0.layer == "Dimensions" && $0.attachment == 5 })
        XCTAssertTrue(d.blocks.isEmpty)
        XCTAssertEqual(d.lines.filter { $0.kind == "DIMENSION" }.count,28)
        XCTAssertEqual(d.faces.count,5)
        XCTAssertTrue(d.omissions.isEmpty)
        let line = try XCTUnwrap(d.lines.first { $0.kind == "LINE" && $0.a == .zero })
        let style = DimensionStyle(offset:10,height:2,precision:1,suffix:" mm")
        let change = DimensionChange(line:line.id,style:style)
        var history = History(done:[Edit(dimension:change)])
        let original = try d.replay(history)
        XCTAssertEqual(original.labels.last?.text,"120.0 mm")
        history.done.append(try Edit(id:line.id,command:"SCALE 1.5"))
        _ = try await Library.shared.save(history,item:item,source:original)
        let loaded = try await Library.shared.open(item)
        XCTAssertEqual(loaded.labels.count,4)
        XCTAssertEqual(loaded.labels.last?.text,"180.0 mm")
        XCTAssertTrue(loaded.labels.contains { $0.text == "120" })
        XCTAssertEqual(loaded.lines.filter { $0.kind == "LOCAL_DIMENSION" }.count,7)
        var erased = history
        erased.done.append(try Edit(id:line.id,command:"ERASE"))
        XCTAssertThrowsError(try loaded.replay(erased))
        history.redo.append(history.done.removeLast())
        let undone = try loaded.replay(history)
        XCTAssertEqual(undone.labels.last?.text,"120.0 mm")
        history.done.append(Edit(dimension:DimensionChange(line:line.id,style:nil)))
        let removed = try undone.replay(history)
        XCTAssertEqual(removed.labels.count,3)
        XCTAssertEqual(removed.lines.count,d.lines.count)
        let copy = try await Library.shared.export(item,scene:removed,target:"dxf")
        XCTAssertEqual(copy.bytes,try Data(contentsOf:url))
        do {
            _ = try await Library.shared.export(item,scene:loaded,target:"dxf")
            XCTFail("Must not drop dimensions")
        } catch is CADFailure {}
    }

    func testLinkedCircularDimensions() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            var circle = try XCTUnwrap(CurveEdit(in:d,id:0x40))
            var arc = try XCTUnwrap(CurveEdit(in:d,id:0x3f))
            let source = try XCTUnwrap(d.lines.first { $0.id == circle.id })
            let camera = Camera()
            let size = CGSize(width:390,height:690)
            let tap = camera.screen((source.a+source.b)*0.5,in:d,size:size)
            XCTAssertEqual(camera.pickLine(tap,in:d,size:size,hidden:[],mode:.dimension)?.id,circle.id)
            XCTAssertNil(camera.pickLine(tap,in:d,size:size,hidden:Set(d.lines.map { $0.layer }),mode:.dimension))
            var radial = DimensionStyle(axis:.radius,offset:3,height:1,precision:1,suffix:" mm",position:0.25)
            var angular = DimensionStyle(axis:.angle,offset:4,height:1,precision:1)
            func mark(_ id: UInt64,_ style: DimensionStyle?) -> Edit {
                Edit(dimension:DimensionChange(line:id,style:style))
            }
            var history = History(done:[mark(circle.id,radial),mark(arc.id,angular)])
            let before = try d.replay(history)
            circle.center = .init(76,72,0)
            circle.radius = 8
            arc.center = .init(32,62,0)
            arc.radius = 20
            arc.angles = .init(1.75 * Double.pi,Double.pi/4)
            history.done += [Edit(curve:circle),Edit(curve:arc)]
            _ = try await Library.shared.save(history,item:item,source:before)
            let loaded = try await Library.shared.open(item)
            XCTAssertEqual(loaded.labels.suffix(2).map { $0.text },["90.0°","R8.0 mm"])
            XCTAssertEqual(loaded.dimensions[circle.id]?[0],radial)
            let edge = try XCTUnwrap(loaded.lines.first { $0.id == circle.id && $0.kind == "LOCAL_DIMENSION" })
            XCTAssertEqual(edge.a,circle.center)
            XCTAssertEqual(edge.b.y,80,accuracy:1e-9)
            let arcEdge = try XCTUnwrap(loaded.lines.first { $0.id == arc.id && $0.kind == "LOCAL_DIMENSION" })
            XCTAssertEqual(simd_distance(arcEdge.a,arc.center),24,accuracy:1e-9)
            var undo = history
            undo.redo.append(undo.done.removeLast())
            undo.redo.append(undo.done.removeLast())
            XCTAssertEqual(try loaded.replay(undo).labels,before.labels)
            radial.axis = .diameter
            angular.axis = .arcLength
            angular.offset = -3
            angular.precision = 3
            history.done += [mark(circle.id,radial),mark(arc.id,angular)]
            let restyled = try loaded.replay(history)
            XCTAssertEqual(restyled.labels.suffix(2).map { $0.text },["⌒31.416","⌀16.0 mm"])
            do {
                _ = try await Library.shared.export(item,scene:restyled,target:ext)
                XCTFail("Must preserve local curve dimensions")
            } catch is CADFailure {}
            var invalid = history
            angular.offset = -20
            invalid.done.append(mark(arc.id,angular))
            XCTAssertThrowsError(try d.replay(invalid))
            invalid = history
            invalid.done.append(mark(circle.id,angular))
            XCTAssertThrowsError(try d.replay(invalid))
            history.done += [mark(circle.id,nil),mark(arc.id,nil)]
            XCTAssertEqual(try loaded.replay(history).labels,d.labels)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testDimensionCommandsAndLegacySlots() throws {
        let legacy = Data(#"{"line":17,"style":{"axis":"对齐","offset":2,"height":1,"precision":2,"prefix":"","suffix":" mm"}}"#.utf8)
        let first = try JSONDecoder().decode(DimensionChange.self,from:legacy)
        XCTAssertNil(first.slot)
        let base = try XCTUnwrap(first.style)
        let source = Drawing()
        source.base = [Segment(id:17,layer:"A",kind:"LINE",a:.zero,b:.init(3,4,0))]
        let horizontal = try base.applying(" dimlinear   h  -3  1.5  1 ",kind:"LINE")
        let vertical = try base.applying("DIMLINEAR V 4",kind:"LINE")
        var history = History(done:[Edit(dimension:first),
            Edit(dimension:.init(line:17,style:vertical,slot:2)),
            Edit(dimension:.init(line:17,style:horizontal,slot:1))])
        let scene = try source.replay(history)
        XCTAssertEqual(scene.labels.map { $0.text },["5.00 mm","3.0 mm","4.00 mm"])
        XCTAssertEqual(scene.lines.count,22)
        history.done.append(Edit(dimension:.init(line:17,style:nil)))
        let restored = try scene.replay(history)
        XCTAssertEqual(restored.labels.map { $0.text },["3.0 mm","4.00 mm"])
        history.done.append(Edit(dimension:.init(line:17,style:base,slot:-1)))
        XCTAssertThrowsError(try scene.replay(history))
        for invalid in ["","DIMLINEAR 2","DIMLINEAR H 0","DIMARC 3","DIMALIGNED nan",
                        "DIMALIGNED 3 -1","DIMALIGNED 3 1 9","DIMALIGNED 3 2 0 2"] {
            XCTAssertThrowsError(try base.applying(invalid,kind:"LINE"))
        }
        for kind in ["LINE","CIRCLE","ARC"] {
            for axis in DimensionAxis.choices(for:kind) {
                let result = try base.applying(axis.command+" 4",kind:kind)
                XCTAssertEqual(result.axis,axis)
                XCTAssertEqual(result.suffix,base.suffix)
            }
        }
    }

    func testMultipleDimensionsOnOneArc() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            var arc = try XCTUnwrap(CurveEdit(in:d,id:0x3f))
            let base = DimensionStyle(offset:3,height:1,precision:2)
            func mark(_ slot: Int,_ command: String?) throws -> Edit {
                let style = try command.map { try base.applying($0,kind:"ARC") }
                return Edit(dimension:DimensionChange(line:arc.id,style:style,slot:slot))
            }
            var history = History(done:[try mark(0,"DIMRADIUS 2"),try mark(1,"DIMARC 4"),
                                        try mark(2,"DIMANGULAR 7 1 0")])
            arc.radius = 10
            arc.angles = .init(0,Double.pi/2)
            history.done.append(Edit(curve:arc))
            let all = try await Library.shared.save(history,item:item,source:d)
            XCTAssertEqual(all.labels.suffix(3).map { $0.text },["R10.00","⌒15.71","90°"])
            history.done.append(try mark(1,nil))
            let reduced = try await Library.shared.save(history,item:item,source:all)
            let reopened = try await Library.shared.open(item)
            XCTAssertEqual(reopened.labels,reduced.labels)
            XCTAssertEqual(reopened.labels.suffix(2).map { $0.text },["R10.00","90°"])
            XCTAssertNil(reopened.dimensions[arc.id]?[1])
            var undo = history
            undo.redo.append(undo.done.removeLast())
            XCTAssertEqual(try reopened.replay(undo).labels,all.labels)
            history.done.append(try mark(0,"DIMDIAMETER 3"))
            history.done.append(try mark(1,"DIMARC 6 1 1"))
            let replaced = try reopened.replay(history)
            XCTAssertEqual(replaced.labels.suffix(3).map { $0.text },["⌀20.00","⌒15.7","90°"])
            history.done += [try mark(0,nil),try mark(1,nil)]
            let one = try replaced.replay(history)
            do {
                _ = try await Library.shared.export(item,scene:one,target:ext)
                XCTFail("A remaining dimension must not be discarded")
            } catch is CADFailure {}
            history.done.append(try mark(2,nil))
            let empty = try one.replay(history)
            XCTAssertTrue(empty.dimensions.isEmpty)
            XCTAssertEqual(empty.labels,d.labels)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testNativeDimensionCopies() async throws {
        for file in ["Studio","Profiles"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:file,withExtension:"dxf"))
            let (item,d) = try await Library.shared.importFile(url)
            let modern = file == "Profiles"
            let layer = modern ? "Rotor" : "Walls"
            let line = Edit(create:try Primitive("LINE 100,100 130,140",layer:layer))
            let circle = Edit(create:try Primitive("CIRCLE 160,100 8",layer:layer))
            let arc = Edit(create:try Primitive("ARC 180,100 10 315 45",layer:layer))
            func mark(_ source: Edit,_ slot: Int,_ axis: DimensionAxis,_ prefix: String = "") -> Edit {
                let spec = DimensionStyle(axis:axis,offset:3+Double(slot)*4,height:1,precision:2,
                                          prefix:prefix,position:0.25)
                return Edit(dimension:DimensionChange(line:source.id,style:spec,slot:slot))
            }
            var history = History(done:[line,circle,arc,mark(line,0,.aligned,"L="),mark(line,1,.horizontal),
                mark(line,2,.vertical),mark(circle,0,.radius),mark(circle,1,.diameter),mark(arc,0,.angle)])
            let base = DimensionStyle(offset:1,height:1)
            let x = try base.applying("DIMORDINATE X END @150,110 -9",kind:"LINE")
            let y = try base.applying("DIMORDINATE Y CENTER @150,90 8",kind:"CIRCLE")
            history.done.append(Edit(dimension:.init(line:line.id,style:x,slot:3)))
            history.done.append(Edit(dimension:.init(line:circle.id,style:y,slot:2)))
            if modern { history.done.append(mark(arc,1,.arcLength)) }
            let scene = try d.replay(history)
            do {
                _ = try await Library.shared.export(item,scene:scene,target:"dxf")
                XCTFail("Association loss requires explicit consent")
            } catch is CADFailure {}
            let copy = try await Library.shared.export(item,scene:scene,target:"dxf",snapshotDimensions:true)
            try storeHatchProbe(copy.bytes,"dims"+file)
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
            defer { try? FileManager.default.removeItem(at:temp) }
            try copy.bytes.write(to:temp)
            let reopened = try Drawing.load(temp)
            XCTAssertTrue(reopened.omissions.isEmpty)
            XCTAssertEqual(reopened.lines.filter { $0.kind == "DIMENSION" }.count,
                           scene.lines.filter { $0.kind == "LOCAL_DIMENSION" }.count)
            XCTAssertEqual(reopened.labels.map { $0.text },scene.labels.map { $0.text })
            XCTAssertTrue(reopened.dimensions.isEmpty)
            XCTAssertEqual(scene.dimensions.count,3)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            var bad = history
            bad.done.append(mark(line,0,.aligned,"bad\n0\nEOF"))
            var writer = DXFDimensions()
            XCTAssertThrowsError(try writer.patch(Data(contentsOf:url),scene:d.replay(bad)))
            if !modern {
                history.done.append(mark(arc,1,.arcLength))
                XCTAssertThrowsError(try writer.patch(Data(contentsOf:url),scene:d.replay(history)))
            }
        }
    }

    func testDimensionAxesAndPlacement() throws {
        let line = Segment(id:1,layer:"A",kind:"LINE",a:.init(0,0,3),b:.init(3,4,3))
        var style = DimensionStyle(offset:2,height:0.5,precision:0)
        XCTAssertEqual(try style.geometry(line).label.text,"5")
        style.axis = .horizontal
        let horizontal = try style.geometry(line)
        XCTAssertEqual(horizontal.label.text,"3")
        XCTAssertEqual(horizontal.edges[2].a,.init(0,6,3))
        XCTAssertEqual(horizontal.edges[2].b,.init(3,6,3))
        style.axis = .vertical
        style.offset = -2
        let vertical = try style.geometry(line)
        XCTAssertEqual(vertical.label.text,"4")
        XCTAssertEqual(vertical.edges[2].a,.init(5,0,3))
        XCTAssertEqual(vertical.edges[2].b,.init(5,4,3))
        style.height = 0
        XCTAssertThrowsError(try style.geometry(line))
    }

    func testDXFHatchRejectsLossyChanges() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Hatch",withExtension:"dxf"))
        let d = try Drawing.load(url)
        let source = try String(contentsOf:url,encoding:.utf8).replacingOccurrences(of:"\r\n",with:"\n")
        let key = try XCTUnwrap(d.hatches.first?.original?.id)
        var spec = try XCTUnwrap(d.hatches.first?.original?.spec)
        spec.style = .gradient
        let scene = try d.replay(History(done:[Edit(hatch:HatchChange(boundary:key,spec:spec))]))
        func patch(_ value: String) throws -> Data {
            try DXFHatch.patch(Data(value.utf8),scene:scene,handles:[:])
        }
        XCTAssertThrowsError(try patch(source.replacingOccurrences(of:"AC1021",with:"AC1015")))
        let extra = source.replacingOccurrences(of:" 98\n0\n",with:" 98\n0\n1001\nVENDOR\n1000\nopaque\n")
        XCTAssertNotEqual(extra,source)
        XCTAssertThrowsError(try patch(extra))
        let crlf = source.replacingOccurrences(of:"\n",with:"\r\n")
        let output = String(decoding:try patch(crlf),as:UTF8.self)
        XCTAssertFalse(output.replacingOccurrences(of:"\r\n",with:"").contains("\n"))
        XCTAssertTrue(output.contains("470\r\nLINEAR\r\n  0\r\nHATCH"))
    }

    func testExplicitByLayerAndBlackHatch() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gasket",withExtension:"dxf"))
        let raw = try String(contentsOf:url,encoding:.utf8).replacingOccurrences(of:"\r\n",with:"\n")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        for byLayer in [true,false] {
            let codes = byLayer ? " 62\n256" : " 62\n256\n420\n0"
            let value = raw.replacingOccurrences(of:" 62\n4\n420\n1418636",with:codes)
            XCTAssertNotEqual(raw,value)
            try Data(value.utf8).write(to:temp)
            let d = try Drawing.load(temp)
            let fill = try XCTUnwrap(d.hatches.first)
            XCTAssertEqual(fill.followsLayer,byLayer)
            XCTAssertEqual(fill.original?.spec.colorIndex,byLayer ? 256 : nil)
            let rgb = try XCTUnwrap(d.layerInfo[fill.layer]?.rgb)
            XCTAssertEqual(fill.firstRGB,byLayer ? rgb : 0)
        }
    }

    func testDXFHatchColorModes() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Hatch",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let ring = try XCTUnwrap(d.hatches.first { $0.layer == "Ring" }?.original)
        let outer = try XCTUnwrap(d.polylines.values.min { $0.id < $1.id })
        let layerRGB = try XCTUnwrap(d.layerInfo[outer.layer]?.rgb)
        var indexed = ring.spec
        indexed.selectColor(30,layerRGB:layerRGB)
        var inherited = HatchSpec(style:.solid)
        inherited.selectColor(256,layerRGB:layerRGB)
        let history = History(done:[Edit(hatch:HatchChange(boundary:ring.id,spec:indexed)),
                                    Edit(hatch:HatchChange(boundary:outer.id,spec:inherited))])
        let scene = try d.replay(history)
        let copy = try await Library.shared.export(item,scene:scene,target:"dxf")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try copy.bytes.write(to:temp)
        let reopened = try Drawing.load(temp)
        let fixed = try XCTUnwrap(reopened.hatches.first { $0.layer == "Ring" })
        XCTAssertEqual(fixed.original?.spec.colorIndex,30)
        XCTAssertFalse(fixed.followsLayer)
        XCTAssertEqual(fixed.firstRGB,indexed.firstRGB)
        let last = try XCTUnwrap(reopened.hatches.last)
        XCTAssertTrue(last.followsLayer)
        XCTAssertEqual(last.firstRGB,layerRGB)
        XCTAssertEqual(last.original?.spec.colorIndex,256)
        XCTAssertEqual(last.original?.links,[outer.id])
        try storeHatchProbe(copy.bytes,"fill-colors")
    }

    func testDXFHatchStyles() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Hatch",withExtension:"dxf"))
        let (project,d) = try await Library.shared.importFile(url)
        let ring = try XCTUnwrap(d.hatches.first { $0.layer == "Ring" }?.original)
        let gradient = try XCTUnwrap(d.hatches.first { $0.layer == "Gradient" }?.original)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        for style in HatchStyle.allCases {
            var spec = HatchSpec(style:style,angle:27,spacing:3,scale:1.5,firstRGB:0x112233,lastRGB:0x445566)
            let first = Edit(hatch:HatchChange(boundary:gradient.id,spec:spec))
            spec.holes = ring.spec.holes
            let second = Edit(hatch:HatchChange(boundary:ring.id,spec:spec))
            let scene = try d.replay(History(done:[first,second]))
            let copy = try await Library.shared.export(project,scene:scene,target:"dxf")
            try storeHatchProbe(copy.bytes,String(describing:style))
            try copy.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            let h = try XCTUnwrap(check.hatches.first { $0.layer == "Ring" })
            XCTAssertEqual(h.original?.loops,ring.loops)
            XCTAssertEqual(h.firstRGB,0x112233)
            XCTAssertEqual(h.lastRGB,style == .gradient ? 0x445566 : 0x112233)
            XCTAssertEqual(h.rows.count,scene.hatches.first?.rows.count)
            XCTAssertEqual(h.area,1700,accuracy:1e-8)
        }
        XCTAssertEqual(try Data(contentsOf:project.url),try Data(contentsOf:url))
    }

    func testRestyleImportedFillAndRestore() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Hatch",withExtension:"dxf"))
        let (project,d) = try await Library.shared.importFile(url)
        let record = try XCTUnwrap(d.hatches.first { $0.layer == "Ring" }?.original)
        var spec = record.spec
        spec.style = .gradient
        spec.firstRGB = 0x112233
        spec.lastRGB = 0x445566
        var history = History()
        history.done.append(Edit(hatch:HatchChange(boundary:record.id,spec:spec)))
        _ = try await Library.shared.save(history,item:project,source:d)
        let loaded = try await Library.shared.open(project)
        XCTAssertEqual(loaded.hatches.count,3)
        let result = try XCTUnwrap(loaded.hatches.first { $0.layer == "Ring" })
        XCTAssertEqual(result.area,1700,accuracy:1e-9)
        XCTAssertEqual(result.colorTag(0).bitPattern,0xc1112233)
        XCTAssertEqual(result.colorTag(1).bitPattern,0xc1445566)
        history.done.append(Edit(hatch:HatchChange(boundary:record.id,spec:nil)))
        let restored = try loaded.replay(history)
        XCTAssertTrue(restored.hatchSpecs.isEmpty)
        XCTAssertEqual(restored.hatches.first?.triangles,d.hatches.first?.triangles)
        let copy = try await Library.shared.export(project,scene:restored,target:"dxf")
        XCTAssertEqual(copy.bytes,try Data(contentsOf:url))
        let pattern = try XCTUnwrap(d.hatches.first { $0.layer == "Pattern" }?.original)
        let preview = try pattern.spec.build(pattern.outer,in:pattern.loops)
        XCTAssertEqual(preview.strokes.count,d.hatches.first { $0.layer == "Pattern" }?.strokes.count)
    }

    func testImportedAndLinkedHatch() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Hatch",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertTrue(d.omissions.isEmpty)
        XCTAssertEqual(d.hatches.count,3)
        let ring = try XCTUnwrap(d.hatches.first { $0.layer == "Ring" })
        XCTAssertEqual(ring.area,1700,accuracy:1e-8)
        XCTAssertFalse(ring.triangles.isEmpty)
        let gradient = try XCTUnwrap(d.hatches.first { $0.layer == "Gradient" })
        XCTAssertEqual(gradient.colorTag(0).bitPattern,0xc1143c82)
        XCTAssertEqual(gradient.colorTag(1).bitPattern,0xc132d2a0)
        XCTAssertEqual(gradient.colorTag(0.5).bitPattern,0xc1238791)
        XCTAssertEqual(Set(gradient.triangles.map { $0.w }).count,4)
        XCTAssertFalse(try XCTUnwrap(d.hatches.first { $0.layer == "Pattern" }).strokes.isEmpty)
        let paths = d.polylines.values.sorted { $0.id < $1.id }
        XCTAssertEqual(paths.count,3)
        let outer = paths[0], hole = paths[1], circle = paths[2]
        var spec = HatchSpec(style:.solid,holes:[hole.id])
        spec.firstRGB = 0xff8800
        let fill = try spec.build(outer,in:d.polylines)
        XCTAssertEqual(fill.area,7900,accuracy:1e-7)
        spec.holes.append(circle.id)
        let cut = try spec.build(outer,in:d.polylines)
        XCTAssertEqual(cut.area,7900-400*Double.pi,accuracy:0.5)
        var state = History()
        state.done.append(Edit(hatch:HatchChange(boundary:outer.id,spec:spec)))
        var smaller = hole
        smaller.vertices[2].point.x -= 10
        smaller.vertices[3].point.x -= 10
        state.done.append(Edit(poly:PolyChange(remove:[hole.id],add:[smaller])))
        _ = try await Library.shared.save(state,item:item,source:d)
        let loaded = try await Library.shared.open(item)
        XCTAssertEqual(loaded.hatches.count,4)
        XCTAssertEqual(loaded.hatches.last?.colorTag(0.45).bitPattern,0xc1ff8800)
        XCTAssertEqual(try XCTUnwrap(loaded.hatches.last).area,cut.area+300,accuracy:1e-6)
        state.redo.append(state.done.removeLast())
        XCTAssertEqual(try XCTUnwrap(loaded.replay(state).hatches.last).area,cut.area,accuracy:1e-6)
        var broken = outer
        broken.closed = false
        var invalid = state
        invalid.done.append(Edit(poly:PolyChange(remove:[outer.id],add:[broken])))
        XCTAssertThrowsError(try loaded.replay(invalid))
        let output = try await Library.shared.export(item,scene:loaded,target:"dxf")
        let text = String(decoding:output.bytes,as:UTF8.self)
        try storeHatchProbe(output.bytes,"linked")
        let prior = try String(contentsOf:url,encoding:.utf8)
        XCTAssertEqual(text.components(separatedBy:"{ACAD_REACTORS").count,
                       prior.components(separatedBy:"{ACAD_REACTORS").count+3)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let reopened = try Drawing.load(temp)
        XCTAssertEqual(reopened.hatches.last?.original?.links,[outer.id,hole.id,circle.id])
        XCTAssertEqual(try XCTUnwrap(reopened.hatches.last).area,cut.area+300,accuracy:1e-6)
        XCTAssertEqual(reopened.hatches.last?.firstRGB,0xff8800)
        state.done.append(Edit(hatch:HatchChange(boundary:outer.id,spec:nil)))
        XCTAssertEqual(try loaded.replay(state).hatches.count,3)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testCircleHatchContactAndElevation() throws {
        let outer = CADCircle(center:.zero,radius:25).boundary(id:1,layer:"0")
        let spec = HatchSpec(style:.solid,holes:[2])
        func build(_ c: CADCircle) throws -> Hatch {
            try spec.build(outer,in:[2:c.boundary(id:2,layer:"0")])
        }
        let a = 0.017
        let tangent = SIMD3<Double>(16*cos(a),16*sin(a),0)
        XCTAssertThrowsError(try build(CADCircle(center:tangent,radius:9)))
        XCTAssertThrowsError(try build(CADCircle(center:.init(30,0,0),radius:2)))
        XCTAssertThrowsError(try build(CADCircle(center:.init(0,0,1),radius:9)))
        let ring = try build(CADCircle(center:.zero,radius:9))
        XCTAssertEqual(ring.area,544 * Double.pi,accuracy:0.6)
        let rect = try Polyline.parse("PLINE -10,-10 10,-10 10,10 -10,10 C",layer:"0")
        XCTAssertTrue(rect.touches(CADCircle(center:.zero,radius:10)))
        XCTAssertFalse(rect.touches(CADCircle(center:.zero,radius:9)))
        let cap = try Polyline.parse("PLINE -10,0,1 10,0 C",layer:"0")
        XCTAssertTrue(cap.touches(CADCircle(center:.init(0,-7,0),radius:3)))
        XCTAssertFalse(cap.touches(CADCircle(center:.init(0,-7,0),radius:2)))
    }

    func testR2000HatchStyleAndCircleRoundTrip() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gasket",withExtension:"dwg"))
        let (base,d) = try await Library.shared.importFile(url)
        let source = try XCTUnwrap(d.hatches.first?.original)
        XCTAssertEqual(source.links,[0x2f,0x30])
        var spec = source.spec
        spec.style = .pat
        spec.pattern = "*LINES\n0,0,0,0,6\n90,0,0,0,4,3,-2"
        spec.angle = 0
        var circle = try XCTUnwrap(CurveEdit(in:d,id:0x30))
        circle.center.x = 3
        circle.radius = 7
        let style = Edit(hatch:HatchChange(boundary:source.id,spec:spec))
        let history = History(done:[Edit(curve:circle),style])
        _ = try await Library.shared.save(history,item:base,source:d)
        let scene = try await Library.shared.open(base)
        let copy = try await Library.shared.export(base,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try copy.bytes.write(to:temp)
        let (item,check) = try await Library.shared.importFile(temp)
        let fill = try XCTUnwrap(check.hatches.first)
        XCTAssertEqual(fill.original?.links,source.links)
        XCTAssertEqual(fill.rows.count,2)
        XCTAssertEqual(fill.rows.last?.dashes,[3,-2])
        XCTAssertEqual(fill.strokes,scene.hatches.first?.strokes)
        XCTAssertEqual(fill.firstRGB,d.hatches.first?.firstRGB)
        XCTAssertEqual(check.circles[0x30]?.radius,7)
        XCTAssertEqual(check.circles[0x30]?.center.x,3)
        let undone = try scene.replay(History(done:[Edit(curve:circle)]))
        XCTAssertTrue(try XCTUnwrap(undone.hatches.first).rows.isEmpty)
        let moved = try await Library.shared.export(base,scene:undone,target:"dwg")
        try moved.bytes.write(to:temp)
        XCTAssertEqual(try Drawing.load(temp).circles,undone.circles)

        for kind in [HatchStyle.solid,.lines,.grid] {
            var next = try XCTUnwrap(fill.original?.spec)
            next.style = kind
            next.angle = 27
            next.spacing = 3.5
            let edit = Edit(hatch:HatchChange(boundary:source.id,spec:next))
            let changed = try check.replay(History(done:[edit]))
            let output = try await Library.shared.export(item,scene:changed,target:"dwg")
            try output.bytes.write(to:temp)
            let reread = try Drawing.load(temp)
            XCTAssertEqual(reread.hatches.first?.rows,changed.hatches.first?.rows)
            XCTAssertEqual(reread.hatches.first?.original?.links,source.links)
            XCTAssertEqual(reread.circles,check.circles)
        }
        XCTAssertEqual(try Data(contentsOf:item.url),copy.bytes)
        XCTAssertEqual(try Data(contentsOf:base.url),try Data(contentsOf:url))
        var different = spec
        different.firstRGB = 0x102030
        for change in [HatchChange(boundary:source.id,spec:different),
                       HatchChange(boundary:0x32,spec:HatchSpec(style:.solid))] {
            let unsupported = try d.replay(History(done:[Edit(hatch:change)]))
            do {
                _ = try await Library.shared.export(base,scene:unsupported,target:"dwg")
                XCTFail("Unverified DWG hatch change was exported")
            } catch is CADFailure {}
        }
    }

    func testR2000HatchColorRoundTrip() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gasket",withExtension:"dwg"))
        let (base,d) = try await Library.shared.importFile(url)
        let original = try XCTUnwrap(d.hatches.first?.original)
        XCTAssertEqual(original.spec.colorIndex,4)
        let layer = try XCTUnwrap(d.layerInfo[original.outer.layer]?.rgb)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        var item = base
        var drawing = d
        for index in [256,7,256,30,1,10,255] {
            let source = try XCTUnwrap(drawing.hatches.first?.original)
            var spec = source.spec
            spec.selectColor(index,layerRGB:layer)
            if index == 30 { spec.style = .grid }
            let edit = Edit(hatch:HatchChange(boundary:source.id,spec:spec))
            let history = History(done:[edit])
            _ = try await Library.shared.save(history,item:item,source:drawing)
            let scene = try await Library.shared.open(item)
            let copy = try await Library.shared.export(item,scene:scene,target:"dwg")
            try copy.bytes.write(to:temp)
            (item,drawing) = try await Library.shared.importFile(temp)
            let fill = try XCTUnwrap(drawing.hatches.first)
            XCTAssertEqual(fill.firstRGB,spec.firstRGB)
            XCTAssertEqual(fill.followsLayer,index == 256)
            XCTAssertEqual(fill.original?.spec.colorIndex,index)
            XCTAssertEqual(fill.original?.links,original.links)
            XCTAssertEqual(fill.rows,scene.hatches.first?.rows)
            XCTAssertEqual(drawing.circles,d.circles)
            let undone = try scene.replay(History())
            XCTAssertEqual(undone.hatches.first?.original?.spec.colorIndex,source.spec.colorIndex)
        }
        XCTAssertEqual(try Data(contentsOf:base.url),try Data(contentsOf:url))
    }

    func testR2000HatchRetainsCurvedEdges() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Profiles",withExtension:"dwg"))
        let (base,d) = try await Library.shared.importFile(url)
        var state = History()
        for fill in d.hatches {
            let source = try XCTUnwrap(fill.original)
            var spec = source.spec
            spec.style = .lines
            spec.angle = 23
            state.done.append(Edit(hatch:HatchChange(boundary:source.id,spec:spec)))
        }
        let scene = try d.replay(state)
        let copy = try await Library.shared.export(base,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try copy.bytes.write(to:temp)
        let check = try Drawing.load(temp)
        XCTAssertEqual(check.hatches.count,4)
        for (old,new) in zip(d.hatches,check.hatches) {
            XCTAssertEqual(old.original?.loops,new.original?.loops)
            XCTAssertEqual(old.firstRGB,new.firstRGB)
            XCTAssertEqual(new.rows.count,1)
        }
    }

    func testCircleHatchLinkedRoundTrip() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Gasket",withExtension:"dxf"))
        let (base,d) = try await Library.shared.importFile(url)
        XCTAssertEqual(d.hatches.first?.original?.links,[0x2f,0x30])
        XCTAssertEqual(d.fillPaths().count,5)
        var left = try XCTUnwrap(CurveEdit(in:d,id:0x30))
        left.radius = 7
        left.center.x = 2
        let spec = HatchSpec(style:.solid,holes:[0x33,0x34],firstRGB:0x4488aa)
        let add = Edit(hatch:HatchChange(boundary:0x32,spec:spec))
        let history = History(done:[Edit(curve:left),add])
        _ = try await Library.shared.save(history,item:base,source:d)
        let saved = try await Library.shared.open(base)
        XCTAssertEqual(saved.hatches.count,2)
        XCTAssertEqual(saved.hatches[0].area,576 * Double.pi,accuracy:0.6)
        XCTAssertEqual(saved.hatches[1].area,544 * Double.pi - 24,accuracy:0.6)
        XCTAssertEqual(try saved.replay(History()).hatches.count,1)
        let first = try await Library.shared.export(base,scene:saved,target:"dxf")
        try storeHatchProbe(first.bytes,"circle-links")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:file) }
        try first.bytes.write(to:file)
        let (item,opened) = try await Library.shared.importFile(file)
        let original = try XCTUnwrap(opened.hatches.last?.original)
        XCTAssertEqual(original.links,[0x32,0x33,0x34])
        var outer = try XCTUnwrap(CurveEdit(in:opened,id:0x32))
        var hole = try XCTUnwrap(CurveEdit(in:opened,id:0x33))
        outer.radius = 27
        hole.radius = 8
        hole.center.x = 67
        var slot = try XCTUnwrap(opened.polylines[0x34])
        slot.vertices[0].point.x = 48
        slot.vertices[3].point.x = 48
        let poly = Edit(poly:PolyChange(remove:[slot.id],add:[slot]))
        let changes = History(done:[Edit(curve:outer),Edit(curve:hole),poly])
        let changed = try opened.replay(changes)
        let second = try await Library.shared.export(item,scene:changed,target:"dxf")
        try storeHatchProbe(second.bytes,"circle-resized")
        try second.bytes.write(to:file)
        let reopened = try Drawing.load(file)
        XCTAssertEqual(reopened.hatches.last?.original?.links,original.links)
        XCTAssertEqual(try XCTUnwrap(reopened.hatches.last).area,665 * Double.pi - 30,accuracy:0.7)
        XCTAssertEqual(try Data(contentsOf:item.url),first.bytes)
        XCTAssertEqual(try Data(contentsOf:base.url),try Data(contentsOf:url))

        hole.center.x = 100
        XCTAssertThrowsError(try opened.replay(History(done:[Edit(curve:hole)])))
        XCTAssertThrowsError(try opened.replay(History(done:[Edit(removing:[0x33])])))
        let raw = String(decoding:first.bytes,as:UTF8.self)
        let damaged = raw.replacingOccurrences(of:"{ACAD_REACTORS",with:"{INVALID")
        let circle = try XCTUnwrap(changed.circles[0x33])
        XCTAssertThrowsError(try DXFPolyline.patch(Data(damaged.utf8),shapes:[:],circles:[0x33:circle],fills:[original]))
    }

    func testNewCircleHatchBoundaryGetsPersistentHandle() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Hatch",withExtension:"dxf"))
        let (base,d) = try await Library.shared.importFile(url)
        let hole = Edit(create:try Primitive("CIRCLE 100,-35 10",layer:"0"))
        let fill = Edit(hatch:HatchChange(boundary:0x35,spec:HatchSpec(style:.solid,holes:[hole.id])))
        let scene = try d.replay(History(done:[hole,fill]))
        let output = try await Library.shared.export(base,scene:scene,target:"dxf")
        try storeHatchProbe(output.bytes,"circle-new")
    }

    func testReopenedHatchFollowsBoundaryEdits() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Hatch",withExtension:"dxf"))
        let (base,d) = try await Library.shared.importFile(url)
        let spec = HatchSpec(style:.solid,holes:[0x36,0x37],firstRGB:0x4488aa)
        let created = try d.replay(History(done:[Edit(hatch:HatchChange(boundary:0x35,spec:spec))]))
        let first = try await Library.shared.export(base,scene:created,target:"dxf")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try first.bytes.write(to:temp)
        let (item,opened) = try await Library.shared.importFile(temp)
        let original = try XCTUnwrap(opened.hatches.last?.original)
        var outer = try XCTUnwrap(opened.polylines[0x35])
        var hole = try XCTUnwrap(opened.polylines[0x36])
        var arc = try XCTUnwrap(opened.polylines[0x37])
        outer.vertices[1].point.x = 200
        outer.vertices[2].point.x = 200
        hole.vertices.insert(PolyVertex(point:.init(38,-27)),at:2)
        arc.vertices[0].bulge = 0.65
        let paths = [outer,hole,arc]
        let edit = Edit(poly:PolyChange(remove:paths.map { $0.id },add:paths))
        var history = History(done:[edit])
        _ = try await Library.shared.save(history,item:item,source:opened)
        let saved = try await Library.shared.open(item)
        let expected = try spec.build(outer,in:saved.polylines)
        XCTAssertEqual(saved.hatches.last?.area,expected.area)
        XCTAssertEqual(saved.hatches.last?.original?.outer.vertices,outer.vertices)
        XCTAssertEqual(try saved.replay(History()).hatches.last?.original?.loops,original.loops)
        let geometry = try await Library.shared.export(item,scene:saved,target:"dxf")
        try storeHatchProbe(geometry.bytes,"relinked")
        var style = original.spec
        style.style = .gradient
        style.angle = 19
        style.lastRGB = 0x117744
        history.done.append(Edit(hatch:HatchChange(boundary:original.id,spec:style)))
        let changed = try saved.replay(history)
        let second = try await Library.shared.export(item,scene:changed,target:"dxf")
        try storeHatchProbe(second.bytes,"restyled")
        try second.bytes.write(to:temp)
        let reopened = try Drawing.load(temp)
        XCTAssertEqual(reopened.hatches.last?.original?.links,original.links)
        XCTAssertEqual(reopened.hatches.last?.area,expected.area)
        XCTAssertEqual(reopened.hatches.last?.lastRGB,0x117744)
        XCTAssertEqual(try Data(contentsOf:item.url),first.bytes)

        var broken = hole
        broken.closed = false
        XCTAssertThrowsError(try opened.replay(History(done:[Edit(poly:PolyChange(remove:[hole.id],add:[broken]))])))
        let raw = String(decoding:first.bytes,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        let corrupt = raw.replacingOccurrences(of:"{ACAD_REACTORS",with:"{UNKNOWN")
        XCTAssertNotEqual(raw,corrupt)
        XCTAssertThrowsError(try DXFPolyline.patch(Data(corrupt.utf8),shapes:[hole.id:hole],fills:[original]))
        let unlinked = raw.replacingOccurrences(of:" 97\n1\n330\n36\n",with:" 97\n1\n330\n37\n")
        XCTAssertNotEqual(raw,unlinked)
        XCTAssertThrowsError(try DXFPolyline.patch(Data(unlinked.utf8),shapes:[hole.id:hole],fills:[original]))
    }

    func testNestedHatchInstancesAndArray() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Tiles",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            XCTAssertTrue(d.omissions.isEmpty)
            XCTAssertTrue(d.importedHatches.isEmpty)
            XCTAssertEqual(d.hatches.map { $0.block },[1,1,3,3,4,4])
            guard d.hatches.count == 6 else { return }
            for (fill,area) in zip(d.hatches,[252.0,48,126,24,168,32]) {
                XCTAssertEqual(fill.area,area,accuracy:1e-8)
                XCTAssertNil(fill.original)
                XCTAssertFalse(d.visible(fill.layer,block:fill.block,hidden:["Assembly"]))
            }
            XCTAssertFalse(d.visible("Paint",block:1,hidden:["Detail"]))
            XCTAssertTrue(d.visible("Paint",block:4,hidden:["Detail"]))
            XCTAssertTrue(d.hatches[4].triangles.allSatisfy { $0.z == 4 })
            XCTAssertTrue(d.hatches[5].strokes.allSatisfy { $0.z == 4 })
            XCTAssertEqual(d.hatches[0].bounds[0].x,10,accuracy:1e-8)
            XCTAssertEqual(d.hatches[0].bounds[1].y,39,accuracy:1e-8)
            XCTAssertFalse(d.hatches[1].strokes.isEmpty)
            if ext == "dxf" {
                XCTAssertEqual(d.hatches[0].firstRGB,0x2a6fcc)
                XCTAssertEqual(d.hatches[0].lastRGB,0x37ca97)
            }
            let source = d.arrayObject(try XCTUnwrap(d.lines.first))
            let root = try XCTUnwrap(source.block)
            let change = BlockEdit(definition:d.blocks[root].definition,path:[source.id],
                                   member:nil,dx:2,dy:0,degrees:0,scale:1)
            let grid = try LinePattern(linked:false,count:2,rows:1,dx:100).prepared(previous:nil)
            let history = History(done:[Edit(block:change),Edit(source:source.id,pattern:grid)])
            _ = try await Library.shared.save(history,item:item,source:d)
            let scene = try await Library.shared.open(item)
            XCTAssertEqual(scene.hatches.count,8)
            guard scene.hatches.count == 8 else { return }
            XCTAssertEqual(scene.hatches[2].triangles,d.hatches[2].triangles)
            XCTAssertEqual(scene.hatches[6].block,6)
            for (a,b) in zip(d.hatches[0].triangles,scene.hatches[6].triangles) {
                XCTAssertEqual(a.x+104,b.x,accuracy:1e-8)
                XCTAssertEqual(a.y,b.y,accuracy:1e-8)
                XCTAssertEqual(a.w,b.w)
            }
            for (a,b) in zip(d.hatches[1].strokes,scene.hatches[7].strokes) {
                XCTAssertEqual(a.x+104,b.x,accuracy:1e-8)
                XCTAssertEqual(a.y,b.y,accuracy:1e-8)
            }
            XCTAssertEqual(try scene.replay(History()).hatches[0].triangles,d.hatches[0].triangles)
            if ext == "dxf" {
                let copy = try await Library.shared.export(item,scene:scene,target:ext)
                try storeHatchProbe(copy.bytes,"tiles")
            }
            d.layerInfo["Paint"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
            XCTAssertThrowsError(try d.checkLayers(Edit(block:change)))
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testCurvedHatchProfiles() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Profiles",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            XCTAssertTrue(d.omissions.isEmpty)
            XCTAssertEqual(d.hatches.count,4)
            let expected: [String:Double] = [
                "Rotor":787.5 * Double.pi, "Slot":720 + 225 * Double.pi,
                "Sector":75 * (Double.pi - atan2(4.0,3.0)), "Spline":1040.0/3
            ]
            var history = History()
            for fill in d.hatches {
                XCTAssertEqual(fill.area,try XCTUnwrap(expected[fill.layer]),accuracy:0.15)
                XCTAssertFalse(fill.triangles.isEmpty)
                let src = try XCTUnwrap(fill.original)
                var spec = src.spec
                spec.style = .gradient
                spec.angle = 32
                spec.firstRGB = 0x153867
                spec.lastRGB = 0x33ddaa
                history.done.append(Edit(hatch:HatchChange(boundary:src.id,spec:spec)))
            }
            let scene = try d.replay(history)
            XCTAssertEqual(scene.hatches.map { $0.area },d.hatches.map { $0.area })
            let original = try Data(contentsOf:url)
            if ext == "dwg" {
                do {
                    _ = try await Library.shared.export(item,scene:scene,target:ext)
                    XCTFail("Unsupported DWG fill edit")
                } catch is CADFailure {}
            } else {
                let copy = try await Library.shared.export(item,scene:scene,target:ext)
                try storeHatchProbe(copy.bytes,"profiles")
                let raw = String(decoding:original,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
                let broken = raw.replacingOccurrences(of:" 11\n72.0\n 21\n15.0\n",with:" 11\n71.0\n 21\n15.0\n")
                XCTAssertNotEqual(raw,broken)
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
                defer { try? FileManager.default.removeItem(at:temp) }
                try Data(broken.utf8).write(to:temp)
                let partial = try Drawing.load(temp)
                XCTAssertEqual(partial.hatches.count,3)
                XCTAssertFalse(partial.hatches.contains { $0.layer == "Slot" })
                XCTAssertFalse(partial.omissions.isEmpty)
            }
            XCTAssertEqual(try Data(contentsOf:item.url),original)
        }
    }

    func testHatchClippingAndDashes() throws {
        let outer = try Polyline.parse("PLINE 0,0 10,0 10,10 0,10 C",layer:"A")
        let hole = try Polyline.parse("PLINE 2,2 8,2 8,8 2,8 C",layer:"A")
        var spec = HatchSpec(style:.lines,angle:0,spacing:5,holes:[hole.id])
        let h = try spec.build(outer,in:[hole.id:hole])
        XCTAssertEqual(h.area,64,accuracy:1e-10)
        XCTAssertEqual(h.strokes.filter { $0.y == 5 }.map { $0.x },[0,2,8,10])
        spec.style = .pat
        spec.pattern = "*DASH\n0,0,0,0,5,1,-1\n*IGNORE\n45,0,0,0,2"
        let dashed = try spec.build(outer,in:[hole.id:hole])
        XCTAssertEqual(dashed.strokes.filter { $0.y == 5 }.map { $0.x },[0,1,8,9])
        spec.pattern = "0,0,0,0,0"
        XCTAssertThrowsError(try spec.build(outer,in:[hole.id:hole]))
        spec.style = .solid
        XCTAssertThrowsError(try spec.build(hole,in:[outer.id:outer]))
        let crossed = try Polyline.parse("PLINE 0,0 5,5 5,0 0,5 C",layer:"A")
        XCTAssertThrowsError(try HatchSpec().build(crossed,in:[:]))
    }

    func testArcWidthsSplitJoinAndReverse() throws {
        var p = try Polyline.parse("PLINE 0,0,1 @10,0 10,10",layer:"A")
        p.vertices[0].start = 2
        p.vertices[0].end = 6
        let original = p
        try p.bisect(0)
        XCTAssertEqual(p.vertices[1].point.x,5,accuracy:1e-9)
        XCTAssertEqual(p.vertices[1].point.y,-5,accuracy:1e-9)
        XCTAssertEqual(p.vertices[0].bulge,tan(Double.pi/8),accuracy:1e-12)
        XCTAssertEqual(p.vertices[0].end,4)
        XCTAssertEqual(p.vertices[1].start,4)
        let geo = try p.geometry()
        XCTAssertEqual(geo.ribbon.count,(geo.edges.count-1)*2)
        XCTAssertEqual(geo.edges.first?.a,SIMD3<Double>.zero)
        let pieces = try p.broken(at:1)
        XCTAssertEqual(pieces.count,2)
        XCTAssertEqual(try pieces[0].joined(with:pieces[1]),p)
        var backward = pieces[1]
        backward.reverse()
        XCTAssertEqual(try pieces[0].joined(with:backward),p)
        var reversed = original
        reversed.reverse()
        XCTAssertEqual(reversed.vertices[1].bulge,-1)
        XCTAssertEqual(reversed.vertices[1].start,6)
        XCTAssertEqual(reversed.vertices[1].end,2)
        reversed.reverse()
        XCTAssertEqual(reversed,original)
        XCTAssertThrowsError(try Polyline.parse("PLINE 0,0 0,0",layer:"A"))
        XCTAssertThrowsError(try Polyline.parse("PLINE 0,0,nan 1,1",layer:"A"))
        XCTAssertThrowsError(try p.broken(at:0))
        let distant = try Polyline.parse("PLINE 100,100 110,110",layer:"A")
        XCTAssertThrowsError(try p.joined(with:distant))
    }

    func testImportedPolylineRecovery() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let source = try XCTUnwrap(d.polylines.values.first)
            XCTAssertEqual(source.vertices.count,4)
            XCTAssertTrue(source.closed)
            let opened = try XCTUnwrap(source.broken(at:1).first)
            XCTAssertFalse(opened.closed)
            XCTAssertEqual(opened.vertices.first?.point,opened.vertices.last?.point)
            var p = source
            p.vertices[0].bulge = 0.5
            p.vertices[0].start = 1
            try p.bisect(0)
            var state = History()
            state.done.append(Edit(poly:PolyChange(remove:[source.id],add:[p])))
            _ = try await Library.shared.save(state,item:item,source:d)
            let loaded = try await Library.shared.open(item)
            XCTAssertEqual(loaded.polylines[source.id],p)
            XCTAssertFalse(loaded.ribbons.isEmpty)
            XCTAssertGreaterThan(loaded.lines.count,d.lines.count)
            state.redo.append(state.done.removeLast())
            let undone = try loaded.replay(state)
            XCTAssertEqual(undone.polylines[source.id],source)
            XCTAssertEqual(undone.lines.count,d.lines.count)
            XCTAssertTrue(undone.ribbons.isEmpty)
            state.done.append(state.redo.removeLast())
            XCTAssertEqual(try undone.replay(state).polylines[source.id],p)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            if ext == "dxf" {
                let output = try await Library.shared.export(item,scene:loaded,target:ext)
                let original = try Data(contentsOf:url)
                let start = try XCTUnwrap(original.range(of:Data("AcDbPolyline".utf8)))
                XCTAssertTrue(output.bytes.starts(with:original[..<start.upperBound]))
                let tail = try XCTUnwrap(original.range(of:Data("LINE".utf8),in:start.upperBound..<original.endIndex))
                XCTAssertEqual(Data(output.bytes.suffix(original.count-tail.lowerBound)),Data(original[tail.lowerBound...]))
                var linked = String(decoding:original,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
                linked = linked.replacingOccurrences(of:"  0\nEOF",with:"330\n3A\n  0\nEOF")
                XCTAssertThrowsError(try DXFPolyline.patch(Data(linked.utf8),shapes:[p.id:p]))
            } else {
                let output = try await Library.shared.export(item,scene:loaded,target:ext)
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
                defer { try? FileManager.default.removeItem(at:temp) }
                try output.bytes.write(to:temp)
                let check = try Drawing.load(temp)
                XCTAssertEqual(check.polylines[source.id],p)
                XCTAssertEqual(check.ribbons,loaded.ribbons)
                XCTAssertEqual(check.labels,d.labels)
            }
        }
    }

    func testBlockCurvesAndEllipses() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Bearings",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertEqual(d.blocks.count,6)
        XCTAssertEqual(d.curves.count,10)
        guard d.curves.count == 10 else { return }
        let rotated = d.curves[0], mirror = d.curves[4], stretched = d.curves[6]
        XCTAssertEqual(rotated.radius,6,accuracy:1e-10)
        XCTAssertEqual(rotated.center.z,1)
        XCTAssertEqual(rotated.id,stretched.id)
        XCTAssertNotEqual(rotated.block,stretched.block)
        XCTAssertLessThan(simd_distance(rotated.point(0),.init(0,6,1)),1e-10)
        XCTAssertEqual(mirror.sweep,-Double.pi/2,accuracy:1e-10)
        XCTAssertLessThan(simd_distance(mirror.point(0),.init(35,0,0)),1e-10)
        XCTAssertLessThan(simd_distance(mirror.point(1),.init(40,5,0)),1e-10)
        XCTAssertEqual(d.curves[2].length,4 * .pi,accuracy:1e-10)
        XCTAssertEqual(d.curves[5].length,2 * .pi,accuracy:1e-10)
        let ellipse = try XCTUnwrap(stretched.ellipse)
        XCTAssertEqual(ellipse.major,6,accuracy:1e-10)
        XCTAssertEqual(ellipse.minor,3,accuracy:1e-10)
        XCTAssertTrue(stretched.label.contains("长半轴"))
        XCTAssertFalse(stretched.label.contains("半径"))
        XCTAssertEqual(stretched.area,18 * .pi,accuracy:1e-10)
        XCTAssertEqual(stretched.length,29.065344661643,accuracy:1e-8)
        let quarter = try XCTUnwrap(d.curves[7].ellipse)
        XCTAssertEqual(quarter.length(),12.1105602756846,accuracy:1e-8)
        XCTAssertGreaterThan(quarter.midpoint.y,quarter.point(0.5).y)
        let native = try XCTUnwrap(d.curves.last?.ellipse)
        XCTAssertEqual(native.major,10,accuracy:1e-10)
        XCTAssertEqual(native.minor,5,accuracy:1e-10)
        var bounds = [SIMD3<Double>]()
        native.extrema { bounds.append($0) }
        XCTAssertEqual(bounds.count,4)
        XCTAssertEqual(try XCTUnwrap(bounds.map { $0.x }.max()),60+sqrt(73.0),accuracy:1e-10)

        let camera = Camera(zoom:5), size = CGSize(width:390,height:620)
        let tap = camera.screen(mirror.point(0.5),in:d,size:size)
        XCTAssertEqual(camera.curve(at:tap,in:d,size:size,hidden:[])?.block,mirror.block)
        XCTAssertNil(camera.curve(at:tap,in:d,size:size,hidden:["Assembly"]))
        XCTAssertNil(camera.curve(at:tap,in:d,size:size,hidden:["Detail"]))
        let node = try XCTUnwrap(rotated.block)
        let change = BlockEdit(definition:d.blocks[node].definition,path:d.referencePath(node),
                               member:nil,dx:1,dy:0,degrees:90,scale:2)
        let history = History(done:[Edit(block:change)])
        _ = try await Library.shared.save(history,item:item,source:d)
        let reopened = try await Library.shared.open(item)
        XCTAssertEqual(reopened.curves.count,10)
        let moved = try XCTUnwrap(reopened.curves.first)
        XCTAssertEqual(moved.radius,12,accuracy:1e-9)
        XCTAssertLessThan(simd_distance(moved.center,.init(0,2,1)),1e-9)
        XCTAssertLessThan(simd_distance(moved.point(0),reopened.lines[moved.range.lowerBound].a),1e-9)
        XCTAssertEqual(reopened.curves[4].center,mirror.center)
        XCTAssertEqual(reopened.curves[6].length,stretched.length,accuracy:1e-9)
        let undo = try reopened.replay(History())
        XCTAssertEqual(undo.curves[0].center,rotated.center)
        XCTAssertEqual(undo.curves[0].radius,rotated.radius)
        let all = BlockEdit(definition:d.blocks[node].definition,path:nil,member:nil,
                            dx:0,dy:0,degrees:0,scale:1.5)
        let changed = try d.replay(History(done:[Edit(block:all)]))
        XCTAssertEqual(changed.curves[0].radius,9,accuracy:1e-9)
        XCTAssertEqual(changed.curves[3].radius,4.5,accuracy:1e-9)
        XCTAssertEqual(changed.curves[6].length,stretched.length*1.5,accuracy:1e-8)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testCurveMeasurementOnBothFormats() async throws {
        let size = CGSize(width:390,height:640)
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (_,drawing) = try await Library.shared.importFile(url)
            for view in [StandardView.top,.iso] {
                let camera = view.camera.fitted(drawing,hidden:["Model"],size:size)
                func tap(_ point: SIMD3<Double>) -> CGPoint { camera.screen(point,in:drawing,size:size) }
                var ruler = Measurement(mode:.curve)
                ruler.tap(tap(.init(81,70,0)),camera:camera,drawing:drawing,size:size,hidden:["Model"])
                let circle = try XCTUnwrap(ruler.curve)
                XCTAssertTrue(circle.closed)
                XCTAssertEqual(circle.center,.init(75,70,0))
                XCTAssertEqual(circle.diameter,12)
                XCTAssertEqual(circle.length,12 * .pi,accuracy:1e-9)
                XCTAssertEqual(circle.area,36 * .pi,accuracy:1e-9)
                XCTAssertTrue(ruler.label.contains("周长"))
                ruler.tap(tap(.init(48,60,0)),camera:camera,drawing:drawing,size:size,hidden:["Model"])
                let arc = try XCTUnwrap(ruler.curve)
                XCTAssertEqual(arc.radius,18)
                XCTAssertEqual(arc.length,9 * .pi,accuracy:1e-9)
                XCTAssertEqual(arc.degrees,90,accuracy:1e-9)
                XCTAssertTrue(ruler.label.contains("扇形面积"))
                XCTAssertNil(camera.curve(at:tap(.init(81,70,0)),in:drawing,size:size,hidden:["Symbols"]))
                XCTAssertEqual(camera.nearest(tap(.init(75,70,0)),in:drawing,size:size,hidden:["Model"],snap:.center),circle.center)
            }
        }
    }

    func testCurveSnapsAndOcclusion() throws {
        let size = CGSize(width:390,height:620)
        let camera = Camera()
        let arc = Edit(create:try Primitive("ARC 0,0 10 315 45",layer:"a"))
        let line = Edit(create:try Primitive("LINE -4,-5 4,-5",layer:"b"))
        let d = try Drawing().replay(History(done:[arc,line]))
        func tap(_ p: SIMD3<Double>) -> CGPoint { camera.screen(p,in:d,size:size) }
        let right = SIMD3<Double>(10,0,0)
        XCTAssertEqual(camera.nearest(tap(right),in:d,size:size,hidden:[],snap:.quadrant),right)
        XCTAssertNil(camera.nearest(tap(.init(0,10,0)),in:d,size:size,hidden:[],snap:.quadrant))
        XCTAssertNil(camera.nearest(tap(right),in:d,size:size,hidden:[],snap:.endpoint))
        let mid = try XCTUnwrap(camera.nearest(tap(right),in:d,size:size,hidden:[],snap:.midpoint))
        XCTAssertLessThan(simd_distance(mid,right),1e-10)
        var length = Measurement(mode:.length,snap:.center)
        length.tap(tap(.zero),camera:camera,drawing:d,size:size,hidden:[])
        length.snap = .midpoint
        length.tap(tap(.init(0,-5,0)),camera:camera,drawing:d,size:size,hidden:[])
        XCTAssertEqual(length.vertices,[.zero,.init(0,-5,0)])
        XCTAssertTrue(length.label.hasPrefix("5 "))
        d.faces = [Face(layer:"cover",a:.init(-30,-20,1),b:.init(40,-20,1),c:.init(0,40,1))]
        XCTAssertNil(camera.curve(at:tap(right),in:d,size:size,hidden:[]))
        XCTAssertNil(camera.nearest(tap(.zero),in:d,size:size,hidden:[],snap:.center))
        XCTAssertEqual(camera.curve(at:tap(right),in:d,size:size,hidden:["cover"])?.id,arc.id)
        let poly = try Polyline.parse("PLINE 0,0,-1 10,0,1 20,0 30,0",layer:"path")
        let drawing = try Drawing().replay(History(done:[Edit(poly:PolyChange(remove:[],add:[poly]))]))
        XCTAssertEqual(drawing.curves.count,2)
        for p in [SIMD3<Double>(5,5,0),.init(15,-5,0)] {
            let pos = camera.screen(p,in:drawing,size:size)
            let part = try XCTUnwrap(camera.curve(at:pos,in:drawing,size:size,hidden:[]))
            XCTAssertEqual(part.length,5 * .pi,accuracy:1e-10)
            XCTAssertLessThan(simd_distance(part.point(0.5),p),1e-10)
            XCTAssertEqual(camera.nearest(pos,in:drawing,size:size,hidden:[],snap:.quadrant),p)
            XCTAssertNil(camera.nearest(pos,in:drawing,size:size,hidden:[],snap:.endpoint))
        }
    }

    func testConicIntersectionParameters() throws {
        func ellipse(_ a: Double,_ b: Double,_ sweep: Double = 2 * .pi) throws -> SnapGeometry {
            let conic = try XCTUnwrap(Conic(center:.zero,u:.init(a,0,0),v:.init(0,b,0),
                                           start:0,sweep:sweep,edges:1))
            let edge = Segment(id:1,layer:"test",kind:"ELLIPSE",a:conic.point(0),b:conic.point(1))
            return .curve(conic.feature(edge,at:0))
        }
        func intersections(_ a: SnapGeometry,_ b: SnapGeometry) -> [SIMD3<Double>] {
            var result = [SIMD3<Double>]()
            a.intersections(with:b) { result.append($0) }
            return result
        }
        let horizontal = try ellipse(5,3), vertical = try ellipse(3,5)
        let hits = intersections(horizontal,vertical)
        XCTAssertEqual(hits.count,4)
        let expected = 15/sqrt(34.0)
        for p in hits {
            XCTAssertEqual(abs(p.x),expected,accuracy:1e-10)
            XCTAssertEqual(abs(p.y),expected,accuracy:1e-10)
        }
        let circle = CircularFeature(id:2,layer:"test",range:0..<1,center:.init(2,0,0),radius:3,
                                     start:0,sweep:2 * .pi,closed:true)
        let three = intersections(.curve(circle),horizontal)
        XCTAssertEqual(three.count,3)
        XCTAssertEqual(three.filter { abs($0.x-5) < 1e-10 }.count,1)
        XCTAssertEqual(three.filter { abs($0.x-1.25) < 1e-10 }.count,2)
        XCTAssertTrue(intersections(horizontal,horizontal).isEmpty)
        let tangent = SnapGeometry.segment(.init(-9,3,0),.init(9,3,0))
        XCTAssertEqual(intersections(tangent,horizontal),[.init(0,3,0)])
        let mirror = try ellipse(5,-3,.pi/2)
        XCTAssertTrue(intersections(mirror,tangent).isEmpty)
        let one = intersections(vertical,mirror)
        XCTAssertEqual(one.count,1)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(one.first),.init(expected,-expected,0)),1e-10)
        let upper = try ellipse(5,-3,-Double.pi/2)
        XCTAssertEqual(intersections(upper,tangent),[.init(0,3,0)])
        XCTAssertTrue(intersections(upper,.segment(.init(-9,3,1),.init(9,3,1))).isEmpty)
    }

    func testBlockEllipseIntersectionPick() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Bearings",withExtension:"dxf"))
        let (_,original) = try await Library.shared.importFile(url)
        let line = Edit(create:try Primitive("LINE 80,-6 80,6",layer:"0"))
        let d = try original.replay(History(done:[line]))
        let size = CGSize(width:390,height:640)
        for base in [Camera(),StandardView.iso.camera] {
            for zoom in [6.0,2000.0] {
                var camera = base
                camera.zoom = zoom
                let position = SIMD3<Double>(80,3,0)
                let p = camera.screen(position,in:d,size:size)
                camera.offset = CGSize(width:size.width/2-p.x,height:size.height/2-p.y)
                let tap = CGPoint(x:size.width/2+1,y:size.height/2-1)
                let snap = try XCTUnwrap(camera.nearest(tap,in:d,size:size,hidden:[],snap:.intersection))
                XCTAssertLessThan(simd_distance(snap,position),1e-9)
                XCTAssertNil(camera.nearest(tap,in:d,size:size,hidden:["Assembly"],snap:.intersection))
                XCTAssertNil(camera.nearest(tap,in:d,size:size,hidden:["0"],snap:.intersection))
            }
        }
    }

    func testPlanarIntersectionSnaps() throws {
        let camera = Camera()
        let size = CGSize(width:390,height:610)
        let commands = ["CIRCLE 0,0 5","CIRCLE 6,0 5","LINE -10,0 10,0","LINE 0,-10 0,10"]
        let edits = try commands.enumerated().map { Edit(create:try Primitive($0.element,layer:String($0.offset))) }
        let d = try Drawing().replay(History(done:edits))
        func snap(_ point: SIMD3<Double>,_ hidden: Set<String> = []) -> SIMD3<Double>? {
            camera.nearest(camera.screen(point,in:d,size:size),in:d,size:size,hidden:hidden,snap:.intersection)
        }
        for p in [SIMD3<Double>.zero,.init(3,4,0),.init(3,-4,0),.init(-5,0,0),.init(0,5,0)] {
            XCTAssertLessThan(simd_distance(try XCTUnwrap(snap(p)),p),1e-10)
        }
        XCTAssertNil(snap(.init(3,4,0),["0"]))
        let segment = SnapGeometry.segment(.init(0,-5,0),.init(0,5,0))
        segment.intersections(with:.segment(.init(-5,0,2),.init(5,0,2))) { _ in XCTFail("Projected crossing") }
        segment.intersections(with:.segment(.init(1,0,0),.init(5,0,0))) { _ in XCTFail("Outside segment") }
        let arc = Edit(create:try Primitive("ARC 0,0 5 -45 45",layer:"a"))
        let result = try d.replay(History(done:[arc,edits[2]]))
        let feature = try XCTUnwrap(result.curves.first)
        var matches = [SIMD3<Double>]()
        SnapGeometry.curve(feature).intersections(with:.segment(.init(-10,0,0),.init(10,0,0))) { matches.append($0) }
        XCTAssertEqual(matches,[.init(5,0,0)])
    }

    func testIndexedPickingMatchesFullScan() throws {
        let d = Drawing()
        let size = CGSize(width:390,height:740)
        let origin = SIMD3<Double>(100000000,200000000,0)
        for i in 0..<400 {
            let base = origin + SIMD3(Double(i%20)*100,Double(i/20)*100,Double(i%3))
            let id = UInt64(10*i+1)
            let a = base + SIMD3(8,0,0)
            let b = base + SIMD3(8,12,0)
            d.lines.append(Segment(id:id,layer:"A",kind:"LINE",a:a,b:b))
            d.lines.append(Segment(id:id+1,layer:"B",kind:"LINE",a:a,b:b))
            d.lines.append(Segment(id:id+2,layer:"B",kind:"LINE",a:base+SIMD3(0,6,0),b:base+SIMD3(16,6,0)))
            let p = SIMD2(base.x,base.y)
            let path = Polyline(id:id+3,layer:"P",z:base.z,vertices:[
                PolyVertex(point:p+SIMD2(20,0),bulge:1),PolyVertex(point:p+SIMD2(40,0)),
                PolyVertex(point:p+SIMD2(40,20))])
            d.polylines[path.id] = path
            d.lines += try path.geometry().edges
            d.faces.append(Face(layer:"cover",a:base+SIMD3(0,-6,5),b:base+SIMD3(16,-6,5),
                                c:base+SIMD3(8,10,5)))
        }
        d.fit()
        XCTAssertNotNil(d.lineIndex)
        XCTAssertNotNil(d.vertexIndex)
        XCTAssertNotNil(d.faceIndex)
        XCTAssertNotNil(d.curveIndex)
        let reference = Drawing()
        reference.lines = d.lines
        reference.faces = d.faces
        reference.curves = d.curves
        reference.polylines = d.polylines
        reference.center = d.center
        reference.extent = d.extent
        let camera = Camera(zoom:80)
        let tap = camera.screen(origin+SIMD3(8,0,0),in:d,size:size)
        let window = camera.pickWindow(tap,in:d,size:size,reach:24)
        let hits = PickIndex.query(d.lineIndex,window,count:d.lines.count)
        XCTAssertLessThan(hits.count,d.lines.count/10)
        XCTAssertEqual(camera.pickLine(tap,in:d,size:size,hidden:[])?.id,1)
        XCTAssertEqual(camera.pickLine(tap,in:d,size:size,hidden:["A"])?.id,2)
        XCTAssertNil(camera.nearest(tap,in:d,size:size,hidden:[]))
        XCTAssertEqual(camera.nearest(tap,in:d,size:size,hidden:["cover"]),origin+SIMD3(8,0,0))
        let probes: [(SnapKind,SIMD3<Double>)] = [
            (.endpoint,.init(8,0,0)),(.intersection,.init(8,6,0)),(.midpoint,.init(40,10,0)),
            (.center,.init(30,0,0)),(.quadrant,.init(30,-10,0)),(.endpoint,.init(20,0,0))]
        for view in [camera,Camera(zoom:90,offset:.init(width:15,height:-70),yaw:-0.8,pitch:0.6)] {
            for i in [0,189,399] {
                let base = origin + SIMD3(Double(i%20)*100,Double(i/20)*100,Double(i%3))
                for (snap,delta) in probes {
                    let target = base+delta
                    let touch = view.screen(target,in:d,size:size)
                    let actual = view.nearest(touch,in:d,size:size,hidden:["cover"],snap:snap)
                    let expected = view.nearest(touch,in:reference,size:size,hidden:["cover"],snap:snap)
                    XCTAssertEqual(actual,expected)
                    XCTAssertEqual(try XCTUnwrap(actual),target)
                }
                let edge = view.screen(base+SIMD3(30,-10,0),in:d,size:size)
                XCTAssertEqual(view.curve(at:edge,in:d,size:size,hidden:[])?.id,UInt64(i*10+4))
            }
        }
        d.lines[0] = d.lines[1]
        XCTAssertNil(d.lineIndex)
        XCTAssertEqual(camera.pickLine(tap,in:d,size:size,hidden:[])?.id,2)
        d.fit()
        XCTAssertNotNil(d.lineIndex)
        XCTAssertEqual(camera.pickLine(tap,in:d,size:size,hidden:[])?.id,2)
    }

    func testVisibleSnapsAndSlopedArea() throws {
        let d = Drawing()
        let size = CGSize(width:390,height:600)
        let camera = Camera()
        let rear = Segment(id:1,layer:"back",kind:"LINE",a:.zero,b:.init(4,0,0))
        let front = Segment(id:2,layer:"front",kind:"BLOCK_LINE",a:.init(0,0,2),b:.init(4,0,2))
        d.lines = [rear,front]
        d.faces = [Face(layer:"cover",a:.init(-5,-5,1),b:.init(5,-5,1),c:.init(0,5,1))]
        d.fit()
        let tap = camera.screen(.zero,in:d,size:size)
        XCTAssertEqual(camera.nearest(tap,in:d,size:size,hidden:[]),front.a)
        XCTAssertNil(camera.nearest(tap,in:d,size:size,hidden:["front"]))
        let wire = Camera(wireframe:true)
        XCTAssertTrue(wire.fitted(d,hidden:[],size:size).wireframe)
        XCTAssertEqual(wire.nearest(tap,in:d,size:size,hidden:["front"]),rear.a)
        XCTAssertEqual(camera.nearest(tap,in:d,size:size,hidden:["front","cover"]),rear.a)
        let corner = camera.screen(d.faces[0].a,in:d,size:size)
        XCTAssertEqual(camera.nearest(corner,in:d,size:size,hidden:[]),d.faces[0].a)
        var rotated = Camera()
        rotated.pitch = Double.pi
        rotated.yaw = 0.3
        XCTAssertEqual(rotated.nearest(rotated.screen(.zero,in:d,size:size),in:d,size:size,hidden:[]),rear.a)
        var area = Measurement(mode:.area)
        for p in [SIMD3<Double>.zero,.init(3,0,4),.init(3,2,4),.init(0,2,0)] { area.select(p) }
        XCTAssertTrue(area.label.contains("平面面积 10"))
        XCTAssertTrue(area.label.contains("XY 投影 6"))
        area.vertices[3].z = 1
        XCTAssertTrue(area.label.contains("非共面"))
    }

    func testNestedDefinitionAndInstanceEdits() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertEqual(d.blocks.count,4)
        let leaf = try XCTUnwrap(d.lines[0].block)
        let root = try XCTUnwrap(d.blocks[leaf].parent)
        XCTAssertEqual(d.referencePath(leaf),[0x39,0x37])
        XCTAssertEqual(d.lines[0].kind,"BLOCK_LINE")
        let only = BlockEdit(definition:d.blocks[leaf].definition,path:d.referencePath(leaf),
                             member:d.lines[0].id,dx:1,dy:0,degrees:0,scale:1)
        let both = BlockEdit(definition:d.blocks[root].definition,path:nil,member:nil,
                             dx:2,dy:0,degrees:0,scale:1)
        var state = History()
        state.done.append(Edit(block:only))
        let single = try d.replay(state)
        XCTAssertEqual(single.lines[0].a.x,8,accuracy:1e-8)
        XCTAssertEqual(single.lines[1].a,d.lines[1].a)
        state.done.append(Edit(block:both))
        _ = try await Library.shared.save(state,item:item,source:single)
        let loaded = try await Library.shared.open(item)
        XCTAssertEqual(loaded.lines[0].a.x,8,accuracy:1e-8)
        XCTAssertEqual(loaded.lines[0].a.y,10,accuracy:1e-8)
        XCTAssertEqual(loaded.lines[1].a.x,30,accuracy:1e-8)
        XCTAssertEqual(loaded.lines[1].a.y,10,accuracy:1e-8)
        state.redo.append(state.done.removeLast())
        XCTAssertEqual(try loaded.replay(state).lines[0].a,single.lines[0].a)
        state.done.append(state.redo.removeLast())
        XCTAssertEqual(try loaded.replay(state).lines[1].a,loaded.lines[1].a)
        let output = try await Library.shared.export(item,scene:loaded,target:"dxf")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let check = try Drawing.load(temp)
        XCTAssertEqual(check.blocks.count,4)
        XCTAssertNotEqual(check.blocks[0].definition,d.blocks[0].definition)
        XCTAssertNotEqual(check.blocks[1].definition,d.blocks[1].definition)
        XCTAssertEqual(check.blocks[2].definition,d.blocks[2].definition)
        XCTAssertEqual(check.referencePath(3),d.referencePath(3))
        XCTAssertNotEqual(check.lines[0].id,check.lines[1].id)
        XCTAssertEqual(check.lines[1].id,d.lines[1].id)
        XCTAssertEqual(check.lines[0].a.x,8,accuracy:1e-8)
        XCTAssertEqual(check.lines[1].a.x,30,accuracy:1e-8)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        let bad = BlockEdit(definition:only.definition,path:[0x37],member:nil,dx:1,dy:0,degrees:0,scale:1)
        XCTAssertThrowsError(try d.targets(bad))
    }

    func testR2000PrivateAndSharedBlockEdits() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        let one = BlockEdit(definition:0x30,path:[0x39,0x37],member:0x33,dx:2,dy:1,degrees:45,scale:1)
        let all = BlockEdit(definition:0x30,path:nil,member:0x33,dx:0,dy:1,degrees:17,scale:2)
        let child = BlockEdit(definition:0x30,path:[0x39,0x37],member:nil,dx:3,dy:0,degrees:0,scale:1)
        let history = History(done:[Edit(block:one),Edit(block:all),Edit(block:child)])
        let scene = try d.replay(history)
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let (again,check) = try await Library.shared.importFile(temp)
        XCTAssertEqual(check.referencePath(3),[0x3b,0x37])
        XCTAssertNotEqual(check.lines[0].id,check.lines[1].id)
        for (a,b) in zip(scene.lines,check.lines) {
            XCTAssertLessThan(simd_distance(a.a,b.a),1e-9)
            XCTAssertLessThan(simd_distance(a.b,b.b),1e-9)
        }
        let next = BlockEdit(definition:check.blocks[1].definition,path:nil,
                             member:check.lines[0].id,dx:1,dy:0,degrees:0,scale:1)
        let updated = try check.replay(History(done:[Edit(block:next)]))
        let copy = try await Library.shared.export(again,scene:updated,target:"dwg")
        try copy.bytes.write(to:temp)
        let final = try Drawing.load(temp)
        XCTAssertNotEqual(final.lines[0].a,check.lines[0].a)
        XCTAssertEqual(final.lines[1].a,check.lines[1].a)
    }

    func testR2000SharedBlockLine() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        let privateLine = BlockEdit(definition:0x30,path:[0x39,0x37],member:0x33,dx:1,dy:0,degrees:0,scale:1)
        let local = try d.replay(History(done:[Edit(block:privateLine)]))
        let isolated = try await Library.shared.export(item,scene:local,target:"dwg")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:path) }
        try isolated.bytes.write(to:path)
        let independent = try Drawing.load(path)
        XCTAssertNotEqual(independent.blocks[0].definition,independent.blocks[2].definition)
        XCTAssertNotEqual(independent.blocks[1].definition,independent.blocks[3].definition)
        XCTAssertEqual(independent.lines[0].a.x,8,accuracy:1e-9)
        XCTAssertEqual(independent.lines[1].a,d.lines[1].a)
        XCTAssertEqual(independent.referencePath(3),d.referencePath(3))
        let member = BlockEdit(definition:0x30,path:nil,member:0x33,dx:1,dy:2,degrees:45,scale:sqrt(2.0))
        let outer = BlockEdit(definition:0x34,path:[0x39],member:nil,dx:3,dy:4,degrees:90,scale:2)
        let grid = try LinePattern(linked:false,count:2,rows:1,dx:20).prepared(previous:nil)
        let state = History(done:[Edit(block:member),Edit(block:outer),Edit(source:0x3b,pattern:grid)])
        let scene = try d.replay(state)
        let copy = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try copy.bytes.write(to:temp)
        let (again,check) = try await Library.shared.importFile(temp)
        XCTAssertEqual(check.lines.map { $0.id },[0x33,0x33,0x33])
        XCTAssertLessThan(simd_distance(check.lines[0].a,.init(4,4,0)),1e-9)
        XCTAssertLessThan(simd_distance(check.lines[0].b,.init(10,-8,0)),1e-9)
        XCTAssertEqual(check.referencePath(5),[0x41,0x37])
        let shift = BlockEdit(definition:0x30,path:nil,member:0x33,dx:2,dy:1,degrees:0,scale:1)
        let next = try check.replay(History(done:[Edit(block:shift),Edit(block:shift)]))
        let saved = try await Library.shared.export(again,scene:next,target:"dwg")
        try saved.bytes.write(to:temp)
        let final = try Drawing.load(temp)
        XCTAssertEqual(final.blocks.count,6)
        for (a,b) in zip(final.lines,next.lines) {
            XCTAssertLessThan(simd_distance(a.a,b.a),1e-9)
            XCTAssertLessThan(simd_distance(a.b,b.b),1e-9)
        }
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testR2000BlockArrayRoundTrip() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        let linked = try LinePattern(mode:.polar,count:3,sweep:180).prepared(previous:nil)
        var history = History(done:[Edit(source:0x39,pattern:linked)])
        let live = try d.replay(history)
        do {
            _ = try await Library.shared.export(item,scene:live,target:"dwg")
            XCTFail("Linked INSERTs cannot be exported as detached references")
        } catch is CADFailure {}
        var ordinary = linked
        ordinary.linked = false
        history.done.append(Edit(source:0x39,pattern:ordinary))
        let move = BlockEdit(definition:0x34,path:[ordinary.ids[0]],member:nil,dx:1,dy:0,degrees:0,scale:2)
        history.done.append(Edit(block:move))
        let scene = try live.replay(history)
        let copy = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try copy.bytes.write(to:temp)
        let (again,check) = try await Library.shared.importFile(temp)
        XCTAssertEqual(check.blocks.count,8)
        XCTAssertEqual(check.referencePath(5),[0x41,0x37])
        XCTAssertEqual(check.referencePath(7),[0x42,0x37])
        XCTAssertEqual(check.lines[0].a,d.lines[0].a)
        XCTAssertEqual(check.lines[1].a,d.lines[1].a)
        XCTAssertEqual(check.blocks[4].basis.determinant,4,accuracy:1e-9)
        let grid = try LinePattern(linked:false,count:2,rows:1,dx:100).prepared(previous:nil)
        let more = try check.replay(History(done:[Edit(source:0x41,pattern:grid)]))
        let output = try await Library.shared.export(again,scene:more,target:"dwg")
        try output.bytes.write(to:temp)
        let final = try Drawing.load(temp)
        XCTAssertEqual(final.blocks.count,10)
        XCTAssertEqual(final.referencePath(9),[0x43,0x37])
        XCTAssertLessThan(simd_distance(final.lines[4].a,check.lines[2].a + SIMD3<Double>(100,0,0)),1e-9)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testR2000SharedAndSingleInserts() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        let nested = BlockEdit(definition:0x30,path:nil,member:nil,dx:1,dy:2,degrees:0,scale:1)
        let single = BlockEdit(definition:0x34,path:[0x39],member:nil,dx:3,dy:4,degrees:90,scale:2)
        let state = History(done:[Edit(block:nested),Edit(block:single)])
        let scene = try d.replay(state)
        let output = try await Library.shared.export(item,scene:scene,target:"dwg")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let (again,check) = try await Library.shared.importFile(temp)
        XCTAssertEqual(check.blocks.count,4)
        XCTAssertEqual(check.referencePath(1),[0x39,0x37])
        XCTAssertEqual(check.referencePath(3),[0x3b,0x37])
        XCTAssertLessThan(simd_distance(check.lines[0].a,.init(4,4,0)),1e-9)
        XCTAssertLessThan(simd_distance(check.lines[0].b,.init(4,-8,0)),1e-9)
        XCTAssertLessThan(simd_distance(check.lines[1].a,scene.lines[1].a),1e-9)
        let further = BlockEdit(definition:0x34,path:nil,member:nil,dx:1,dy:0,degrees:0,scale:0.5)
        let resized = try check.replay(History(done:[Edit(block:further)]))
        let second = try await Library.shared.export(again,scene:resized,target:"dwg")
        try second.bytes.write(to:temp)
        let final = try Drawing.load(temp)
        XCTAssertLessThan(simd_distance(final.lines[1].b,resized.lines[1].b),1e-9)
        let split = BlockEdit(definition:0x30,path:[0x39,0x37],member:nil,dx:1,dy:0,degrees:0,scale:1)
        let local = try d.replay(History(done:[Edit(block:split)]))
        let privateCopy = try await Library.shared.export(item,scene:local,target:"dwg")
        try privateCopy.bytes.write(to:temp)
        let isolated = try Drawing.load(temp)
        XCTAssertNotEqual(isolated.blocks[0].definition,isolated.blocks[2].definition)
        XCTAssertEqual(isolated.blocks[1].definition,isolated.blocks[3].definition)
        XCTAssertEqual(isolated.lines[0].a.x,8,accuracy:1e-9)
        XCTAssertEqual(isolated.lines[1].a,d.lines[1].a)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testSharedAndPrivateDefinitionExport() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let leaf = d.blocks[1].definition
        let all = BlockEdit(definition:leaf,path:nil,member:d.lines[0].id,dx:2,dy:1,degrees:37,scale:0.8)
        let privateMove = BlockEdit(definition:leaf,path:d.referencePath(1),member:nil,dx:3,dy:0,degrees:0,scale:1)
        let both = BlockEdit(definition:leaf,path:nil,member:nil,dx:0,dy:1,degrees:0,scale:1)
        var state = History()
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        for change in [all,privateMove,both] {
            state.done.append(Edit(block:change))
            let scene = try d.replay(state)
            let output = try await Library.shared.export(item,scene:scene,target:"dxf")
            try output.bytes.write(to:temp)
            let check = try Drawing.load(temp)
            XCTAssertEqual(check.blocks.count,4)
            XCTAssertEqual(check.blocks[1].definition,leaf)
            XCTAssertEqual(check.blocks[3].definition,leaf)
            XCTAssertEqual(check.blocks[0].definition == check.blocks[2].definition,change == all)
            XCTAssertEqual(check.lines.map { $0.id },d.lines.map { $0.id })
            for (a,b) in zip(scene.lines,check.lines) {
                XCTAssertLessThan(simd_distance(a.a,b.a),1e-9)
                XCTAssertLessThan(simd_distance(a.b,b.b),1e-9)
            }
        }
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testNestedBlockArrayLifecycle() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let source = d.arrayObject(d.lines[0])
        let other = d.arrayObject(d.lines[1])
        XCTAssertNotEqual(source.id,other.id)
        XCTAssertEqual(d.arrayEdges([source]).count,1)
        let root = try XCTUnwrap(source.block)
        let move = BlockEdit(definition:d.blocks[root].definition,path:[source.id],
                             member:nil,dx:2,dy:0,degrees:0,scale:1)
        let spec = try LinePattern(count:2,rows:1,dx:100).prepared(previous:nil)
        let id = spec.ids[0]
        var state = History(done:[Edit(source:source.id,pattern:spec),Edit(block:move)])
        let linked = try d.replay(state)
        XCTAssertEqual(linked.blocks.count,6)
        let leaf = try XCTUnwrap(linked.lines.last?.block)
        XCTAssertEqual(linked.referencePath(leaf),[id,0x37])
        XCTAssertEqual(linked.owners[id],source.id)
        XCTAssertEqual(linked.lines.last?.a,linked.lines[0].a + SIMD3<Double>(100,0,0))
        var split = spec
        split.linked = false
        state.done.append(Edit(source:source.id,pattern:split))
        state.done.append(Edit(block:move))
        let detached = try linked.replay(state)
        XCTAssertEqual(detached.lines.last?.a,linked.lines.last?.a)
        XCTAssertNotEqual(detached.lines[0].a,linked.lines[0].a)
        XCTAssertNil(detached.owners[id])
        let shift = BlockEdit(definition:move.definition,path:[id],member:nil,dx:3,dy:0,degrees:0,scale:1)
        state.done.append(Edit(block:shift))
        _ = try await Library.shared.save(state,item:item,source:detached)
        let loaded = try await Library.shared.open(item)
        XCTAssertEqual(loaded.blocks.count,6)
        XCTAssertNotEqual(loaded.lines.last?.a,detached.lines.last?.a)
        XCTAssertEqual(loaded.lines[0].a,detached.lines[0].a)
        XCTAssertEqual(loaded.lines[1].a,d.lines[1].a)
        XCTAssertEqual(try loaded.replay(History()).blocks.count,4)
        let output = try await Library.shared.export(item,scene:loaded,target:"dxf")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let reread = try Drawing.load(temp)
        XCTAssertEqual(reread.blocks.count,6)
        XCTAssertEqual(reread.referencePath(leaf),[0x40,0x37])
        XCTAssertEqual(reread.blocks[4].definition,d.blocks[root].definition)
        XCTAssertLessThan(simd_distance(reread.lines[2].a,loaded.lines[2].a),1e-9)
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        do {
            _ = try await Library.shared.export(item,scene:linked,target:"dxf")
            XCTFail("Linked arrays cannot be written as independent inserts")
        } catch is CADFailure {}
    }

    func testDXFInsertRotationAndReflection() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Bearings",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        var spec = LinePattern(mode:.polar,linked:false,count:3,sweep:135)
        spec.additional = [0x41]
        spec = try spec.prepared(previous:nil)
        let scene = try d.replay(History(done:[Edit(source:0x3f,pattern:spec)]))
        let output = try await Library.shared.export(item,scene:scene,target:"dxf")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let reread = try Drawing.load(temp)
        XCTAssertEqual(reread.blocks.count,14)
        XCTAssertLessThan(reread.blocks[6].basis.determinant,0)
        XCTAssertEqual(reread.blocks[8].basis.determinant,2,accuracy:1e-10)
        XCTAssertEqual(reread.curves.count,scene.curves.count)
        for (a,b) in zip(reread.curves,scene.curves) {
            XCTAssertEqual(a.length,b.length,accuracy:1e-8)
            XCTAssertLessThan(simd_distance(a.point(0.35),b.point(0.35)),1e-8)
        }
        let shear = BlockEdit(definition:d.blocks[4].definition,path:[0x41],member:nil,
                              dx:0,dy:0,degrees:45,scale:1)
        let unsupported = try d.replay(History(done:[Edit(block:shear)]))
        do {
            _ = try await Library.shared.export(item,scene:unsupported,target:"dxf")
            XCTFail("Shear cannot be represented by one INSERT")
        } catch is CADFailure {}
    }

    func testDXFInsertUpdateWithoutCopies() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let change = BlockEdit(definition:d.blocks[0].definition,path:nil,member:nil,
                               dx:3,dy:2,degrees:37,scale:1.25)
        let scene = try d.replay(History(done:[Edit(block:change)]))
        let output = try await Library.shared.export(item,scene:scene,target:"dxf")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try output.bytes.write(to:temp)
        let check = try Drawing.load(temp)
        XCTAssertEqual(check.blocks.count,4)
        XCTAssertEqual(check.referencePath(1),[0x39,0x37])
        XCTAssertEqual(check.referencePath(3),[0x3b,0x37])
        for (a,b) in zip(scene.lines,check.lines) {
            XCTAssertLessThan(simd_distance(a.b,b.b),1e-9)
        }
    }

    func testBlockArrayRotatesTextFacesAndEdges() throws {
        let d = Drawing()
        d.blocks = [BlockInstance(parent:nil,reference:10,definition:11,
            basis:.init(columns:(.init(1,0,0),.init(0,1,0),.init(3,4,1))))]
        d.base = [Segment(id:12,layer:"A",kind:"BLOCK_LINE",a:.init(3,4,0),b:.init(4,4,0),block:0),
                  Segment(id:13,layer:"A",kind:"LINE",a:.init(4,4,0),b:.init(5,4,0))]
        d.baseLabels = [CADLabel(position:.init(4,4,0),layer:"B",text:"door",height:3,angle:0,block:0)]
        d.baseFaces = [Face(layer:"A",a:.init(3,4,0),b:.init(4,4,0),c:.init(3,5,0),block:0)]
        var spec = LinePattern(mode:.polar,count:2,sweep:90)
        spec.additional = [13]
        spec = try spec.prepared(previous:nil)
        let edit = Edit(source:10,pattern:spec)
        let scene = try d.replay(History(done:[edit]))
        XCTAssertEqual(scene.faces.count,2)
        XCTAssertEqual(scene.labels.count,2)
        let label = try XCTUnwrap(scene.labels.last)
        XCTAssertEqual(label.angle,Double.pi/2,accuracy:1e-8)
        XCTAssertEqual(label.position.x,-4,accuracy:1e-8)
        XCTAssertEqual(scene.lines[2].b,scene.lines[3].a)
        XCTAssertEqual(scene.arrayID(scene.lines[2]),spec.ids[0])
        scene.layerInfo["B"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
        XCTAssertThrowsError(try scene.checkLayers(edit))
    }

    func testBlockFacesAndLabelsReplay() throws {
        let d = Drawing()
        d.blocks = [BlockInstance(parent:nil,reference:1,definition:2,
            basis:.init(columns:(.init(1,0,0),.init(0,1,0),.init(3,4,1))))]
        d.baseLabels = [CADLabel(position:.init(4,4,2),layer:"A",text:"door",height:3,angle:0,block:0)]
        d.baseFaces = [Face(layer:"A",a:.init(3,4,2),b:.init(4,4,2),c:.init(3,5,2),block:0)]
        let change = BlockEdit(definition:2,path:nil,member:nil,dx:0,dy:0,degrees:90,scale:2)
        let history = History(done:[Edit(block:change)])
        let result = try d.replay(history).replay(history)
        let label = try XCTUnwrap(result.labels.first)
        XCTAssertEqual(label.height,6,accuracy:1e-8)
        XCTAssertEqual(label.angle,Double.pi/2,accuracy:1e-8)
        XCTAssertEqual(label.position.y,6,accuracy:1e-8)
        XCTAssertEqual(result.faces[0].c.x,1,accuracy:1e-8)
        XCTAssertEqual(result.faces[0].c.z,2)
        XCTAssertEqual(try result.replay(History()).labels[0].height,3)
    }

    func testPlainCopiesAndUnsafeTemplates() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let line = try XCTUnwrap(d.lines.first { $0.kind == "LINE" && $0.layer == "Walls" })
        var history = History()
        for command in ["COPY @10,20","OFFSET 5","MIRROR X"] {
            history.done.append(try Edit(id:line.id,command:command))
        }
        let edited = try d.replay(history)
        let output = try await Library.shared.export(item,scene:edited,target:"dxf")
        let original = try Data(contentsOf:url)
        XCTAssertGreaterThan(output.bytes.count,original.count)
        let text = String(decoding:original,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        let copy = try XCTUnwrap(edited.lines.last)
        for (before,after) in [("$HANDSEED\n  5\n49","$HANDSEED\n  5\n48"),
                               ("  8\nWalls\n100\nAcDbLine","  8\nWalls\n1001\nAPP\n100\nAcDbLine"),
                               ("  5\n3B\n330\n17","  5\n3B\n330\n18")] {
            let unsafe = text.replacingOccurrences(of:before,with:after)
            XCTAssertNotEqual(unsafe,text)
            XCTAssertThrowsError(try DXFAppend.write(Data(unsafe.utf8),additions:[copy],parents:[copy.id:line.id]))
        }
    }

    func testR2000MixedEraseAndRetainedCopy() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dwg"))
        let (item,d) = try await Library.shared.importFile(url)
        let ids: Set<UInt64> = [0x33,0x3a,0x3b,0x3f,0x40,0x43]
        let group = d.arrayObjects(ids).values.sorted { $0.id < $1.id }
        XCTAssertEqual(group.count,6)
        let erase = try GroupTransform.edit("ERASE",group:group,drawing:d)
        let history = History(done:[erase])
        _ = try await Library.shared.save(history,item:item,source:d)
        let saved = try await Library.shared.open(item)
        let copy = try await Library.shared.export(item,scene:saved,target:"dwg")
        // The same bytes are independently decoded by ACadSharp on Windows.
        let digest = SHA256.hash(data:copy.bytes).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(digest,"0bc6b2fc7ce6c03ea684a1f6e664ad0d516208e118963fc4ea6f50bc34e9b378")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dwg")
        defer { try? FileManager.default.removeItem(at:temp) }
        try copy.bytes.write(to:temp)
        let check = try Drawing.load(temp)
        XCTAssertTrue(check.omissions.isEmpty)
        XCTAssertEqual(check.lines.map { $0.id },d.lines.filter { !ids.contains($0.id) }.map { $0.id })
        XCTAssertEqual(check.lines.first?.id,0x34)
        XCTAssertEqual(check.labels,d.labels)
        let duplicate = try Edit(id:0x3b,command:"COPY @25,10")
        let mixed = try d.replay(History(done:[duplicate,erase]))
        let output = try await Library.shared.export(item,scene:mixed,target:"dwg")
        try output.bytes.write(to:temp)
        let withCopy = try Drawing.load(temp)
        XCTAssertEqual(withCopy.lines.last?.a,.init(55,10,0))
        XCTAssertEqual(withCopy.lines.last?.b,.init(55,70,0))
        XCTAssertFalse(withCopy.lines.contains { ids.contains($0.id) })
        let undo = try saved.replay(History())
        let restored = try await Library.shared.export(item,scene:undo,target:"dwg")
        XCTAssertEqual(restored.bytes,try Data(contentsOf:url))
        XCTAssertEqual(try Data(contentsOf:item.url),restored.bytes)
    }

    func testEraseSelectionAndKeepCopies() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dxf"))
        let original = try Data(contentsOf:url)
        let (item,d) = try await Library.shared.importFile(url)
        let ids: Set<UInt64> = [0x3a,0x3b,0x3f,0x40]
        let group = d.arrayObjects(ids).values.sorted { $0.id < $1.id }
        XCTAssertEqual(group.count,4)
        let erase = try GroupTransform.edit("ERASE",group:group,drawing:d)
        let history = History(done:[erase])
        _ = try await Library.shared.save(history,item:item,source:d)
        let saved = try await Library.shared.open(item)
        XCTAssertEqual(saved.history.done.count,1)
        XCTAssertFalse(saved.lines.contains { ids.contains($0.id) })
        XCTAssertNil(saved.polylines[0x3a])
        XCTAssertNil(saved.arcs[0x3f])
        XCTAssertNil(saved.circles[0x40])
        let copy = try await Library.shared.export(item,scene:saved,target:"dxf")
        try storeHatchProbe(copy.bytes,"erased")
        let undo = try saved.replay(History())
        let restored = try await Library.shared.export(item,scene:undo,target:"dxf")
        XCTAssertEqual(restored.bytes,original)
        let move = try GroupTransform.edit("MOVE @5,0",group:group,drawing:d)
        let moved = try d.replay(History(done:[move,erase]))
        let removed = try await Library.shared.export(item,scene:moved,target:"dxf")
        XCTAssertEqual(removed.bytes,copy.bytes)
        let duplicate = try Edit(id:0x3b,command:"COPY @25,10")
        let single = try d.replay(History(done:[duplicate,try Edit(id:0x3b,command:"ERASE")]))
        let output = try await Library.shared.export(item,scene:single,target:"dxf")
        try storeHatchProbe(output.bytes,"replaced")
        XCTAssertEqual(try Data(contentsOf:item.url),original)
        d.layerInfo["Symbols"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
        XCTAssertThrowsError(try d.checkLayers(erase))
        XCTAssertThrowsError(try GroupTransform.edit("ERASE",group:group,drawing:d))
    }

    func testEraseRejectsDanglingReferencesAndUnsafeOwners() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dxf"))
        let raw = String(decoding:try Data(contentsOf:url),as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        let targets: [UInt64:String] = [0x3b:"LINE",0x40:"CIRCLE"]
        let input = Data(raw.utf8)
        let valid = try DXFErase.patch(input,targets:targets)
        XCTAssertLessThan(valid.count,input.count)
        for field in ["330","340","360","390","480","1005"] {
            let corrupt = raw.replacingOccurrences(of:"  0\nEOF",with:field+"\n003b\n  0\nEOF")
            XCTAssertNotEqual(corrupt,raw)
            XCTAssertThrowsError(try DXFErase.patch(Data(corrupt.utf8),targets:targets))
        }
        for replacement in ["330\n1B","330\n17\n 67\n1","330\n17\n102\n{ACAD_REACTORS\n102\n}",
                            "330\n17\n1001\nCUSTOM","330\n17\n310\n0102"] {
            let corrupt = raw.replacingOccurrences(of:"\n3B\n330\n17\n",with:"\n3B\n"+replacement+"\n")
            XCTAssertNotEqual(corrupt,raw)
            XCTAssertThrowsError(try DXFErase.patch(Data(corrupt.utf8),targets:targets))
        }
        XCTAssertThrowsError(try DXFErase.patch(input,targets:[0x3b:"CIRCLE"]))
        XCTAssertThrowsError(try DXFErase.patch(input,targets:[0x3b:"LINE",0xfffe:"ARC"]))
        let d = try Drawing.load(url)
        let source = try XCTUnwrap(d.arrayObjects([0x3b])[0x3b])
        let link = Edit(dimension:DimensionChange(line:source.id,style:DimensionStyle(offset:5,height:1)))
        let linked = try d.replay(History(done:[link]))
        XCTAssertThrowsError(try GroupTransform.edit("ERASE",group:[source],drawing:linked))
        XCTAssertThrowsError(try d.replay(History(done:[link,Edit(removing:[source.id])])))
        XCTAssertThrowsError(try d.replay(History(done:[Edit(removing:[source.id,source.id])])))
    }

    func testJoinedOriginalPolylineExport() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        var a = try Polyline.parse("PLINE 200,0 210,0 210,10",layer:"Walls")
        let b = try Polyline.parse("PLINE 210,10 225,15 230,15",layer:"Walls")
        a.vertices[0].bulge = 0.5
        let create = Edit(poly:PolyChange(remove:[],add:[a,b]))
        let scene = try d.replay(History(done:[create]))
        let initial = try await Library.shared.export(item,scene:scene,target:"dxf")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:file) }
        try initial.bytes.write(to:file)
        let (fresh,base) = try await Library.shared.importFile(file)
        let first = try XCTUnwrap(base.polylines.values.first { $0.vertices == a.vertices })
        let second = try XCTUnwrap(base.polylines.values.first { $0.vertices == b.vertices })
        let combined = try first.joined(with:second)
        let join = Edit(poly:PolyChange(remove:[first.id,second.id],add:[combined]))
        let joined = try base.replay(History(done:[join]))
        let output = try await Library.shared.export(fresh,scene:joined,target:"dxf")
        try storeHatchProbe(output.bytes,"joined")
        XCTAssertEqual(try Data(contentsOf:fresh.url),initial.bytes)
        try output.bytes.write(to:file)
        let check = try Drawing.load(file)
        XCTAssertEqual(check.polylines[first.id],combined)
        XCTAssertNil(check.polylines[second.id])
    }

    func testAnalyticCutChoices() throws {
        let d = Drawing()
        func edge(_ id: UInt64,_ kind: String,_ x: Double,_ y: Double,_ u: Double,_ v: Double) -> Segment {
            Segment(id:id,layer:"A",kind:kind,a:.init(x,y,0),b:.init(u,v,0))
        }
        let circle = edge(1,"CIRCLE",5,0,0,5)
        let line = edge(2,"LINE",-10,0,10,0)
        d.circles[1] = CADCircle(center:.zero,radius:5)
        d.lines = [circle,line]
        let split = CurveCut(first:2,second:1,tool:.trim,choice:2,extra:3)
        try split.apply(to:d)
        XCTAssertEqual(d.lines[1].b.x,-5,accuracy:1e-10)
        XCTAssertEqual(d.lines[2].a.x,5,accuracy:1e-10)
        XCTAssertEqual(d.lines[2].id,3)
        let tangent = edge(4,"LINE",-10,5,10,5)
        XCTAssertThrowsError(try CurveCut.options(circle,tangent,in:d,tool:.trim))
        let short = edge(5,"LINE",-12,0,-9,0)
        let extensionChoices = try CurveCut.options(short,circle,in:d,tool:.extendLine)
        XCTAssertEqual(extensionChoices.count,1)
        XCTAssertEqual(extensionChoices[0].pieces[0].b.x,-5,accuracy:1e-10)
        let other = edge(6,"CIRCLE",11,0,6,5)
        d.circles[6] = CADCircle(center:.init(6,0,0),radius:5)
        let halves = try CurveCut.options(circle,other,in:d,tool:.trim)
        XCTAssertEqual(halves[0].pieces[0].a.x,3,accuracy:1e-10)
        XCTAssertEqual(halves[0].pieces[0].a.y,4,accuracy:1e-10)
        d.circles[6] = CADCircle(center:.init(6,0,1),radius:5)
        XCTAssertThrowsError(try CurveCut.options(circle,other,in:d,tool:.trim))
        let arc = edge(7,"ARC",0,-5,5,0)
        d.arcs[7] = try CADArc(center:.zero,radius:5,start:-Double.pi/2,end:0)
        let boundary = edge(8,"LINE",0,1,0,8)
        let choices = try CurveCut.options(arc,boundary,in:d,tool:.extendLine)
        XCTAssertEqual(choices.count,2)
        let extended = try XCTUnwrap(choices[1].pieces[0].arc)
        XCTAssertEqual(extended.sweep,Double.pi,accuracy:1e-10)
        XCTAssertThrowsError(try CurveCut.options(short,arc,in:d,tool:.trim))
    }

    func testCircleCutRoundTrip() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let line = Edit(create:try Primitive("LINE 65,70 85,70",layer:"Walls"))
            let trim = Edit(cut:CurveCut(first:0x40,second:line.id,tool:.trim,choice:0,extra:nil))
            let history = History(done:[line,trim])
            _ = try await Library.shared.save(history,item:item,source:d)
            let loaded = try await Library.shared.open(item)
            XCTAssertNil(loaded.circles[0x40])
            let arc = try XCTUnwrap(loaded.arcs[0x40])
            XCTAssertEqual(arc.sweep,Double.pi,accuracy:1e-10)
            XCTAssertEqual(arc.start,0,accuracy:1e-10)
            let undo = try loaded.replay(History(done:[line]))
            XCTAssertEqual(undo.circles,d.circles)
            let copy = try await Library.shared.export(item,scene:loaded,target:ext)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try copy.bytes.write(to:file)
            let reopened = try Drawing.load(file)
            XCTAssertEqual(reopened.arcs[0x40],arc)
            XCTAssertNil(reopened.circles[0x40])
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"trimmed") }
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testMixedGroupTransformRoundTrip() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let ids: Set<UInt64> = [0x3a,0x3b,0x3f,0x40]
            let group = d.arrayObjects(ids).values.sorted { $0.id < $1.id }
            XCTAssertEqual(group.count,4)
            let move = try GroupTransform.edit("MOVE @120,0",group:group,drawing:d)
            let history = History(done:[move])
            _ = try await Library.shared.save(history,item:item,source:d)
            let loaded = try await Library.shared.open(item)
            XCTAssertEqual(loaded.history.done.count,1)
            XCTAssertEqual(loaded.circles[0x40]?.center,.init(195,70,0))
            XCTAssertEqual(loaded.arcs[0x3f]?.center,.init(150,60,0))
            XCTAssertEqual(loaded.lines.first { $0.id == 0x3b }?.a,.init(150,0,0))
            let path = try XCTUnwrap(loaded.polylines[0x3a])
            let old = try XCTUnwrap(d.polylines[0x3a])
            for (p,q) in zip(path.vertices,old.vertices) { XCTAssertEqual(p.point,q.point+SIMD2(120,0)) }
            let undo = try loaded.replay(History())
            XCTAssertEqual(undo.polylines,d.polylines)
            XCTAssertEqual(undo.circles,d.circles)
            XCTAssertEqual(undo.arcs,d.arcs)
            let copy = try await Library.shared.export(item,scene:loaded,target:ext)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try copy.bytes.write(to:file)
            let reopened = try Drawing.load(file)
            XCTAssertEqual(reopened.polylines[0x3a],path)
            XCTAssertEqual(reopened.circles,loaded.circles)
            XCTAssertEqual(reopened.arcs[0x3f]?.center,.init(150,60,0))
            XCTAssertEqual(reopened.lines.first { $0.id == 0x3b }?.a,.init(150,0,0))
            if ext == "dxf" { try storeHatchProbe(copy.bytes,"group") }
            let rotate = try GroupTransform.edit("ROTATE 10,20 90",group:group,drawing:d)
            let scale = try GroupTransform.edit("SCALE 10,20 2",group:group,drawing:d)
            let turned = try d.replay(History(done:[rotate,scale]))
            XCTAssertEqual(turned.circles[0x40]?.center,.init(-90,150,0))
            XCTAssertEqual(turned.arcs[0x3f]?.center,.init(-70,60,0))
            XCTAssertEqual(turned.arcs[0x3f]?.radius,36)
            XCTAssertEqual(turned.lines.first { $0.id == 0x3b }?.a,.init(50,60,0))
            let duplicate = try GroupTransform.edit("COPY @-20,15",group:group,drawing:d)
            let duplicated = try d.replay(History(done:[duplicate]))
            XCTAssertEqual(duplicated.circles.count,d.circles.count+1)
            XCTAssertTrue(duplicated.circles.values.contains { $0.center == .init(55,85,0) })
            XCTAssertTrue(duplicated.owners.isEmpty)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
            for bad in ["ROTATE 0,0 360","SCALE 0","MOVE @0,0","ROTATE nan,0 45","ERASE 1"] {
                XCTAssertThrowsError(try GroupTransform.edit(bad,group:group,drawing:d))
            }
            d.layerInfo["Walls"] = LayerInfo(rgb:0,off:false,frozen:false,locked:true)
            XCTAssertThrowsError(try d.checkLayers(move))
        }
    }

    func testGroupBlockAndVariableWidths() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Nested",withExtension:"dxf"))
        let d = try Drawing.load(url)
        let block = d.arrayObject(d.lines[0])
        let path = Polyline(id:Polyline.newID,layer:"0",vertices:[
            PolyVertex(point:.init(1,2),bulge:0.5,start:1,end:3),PolyVertex(point:.init(4,6))])
        let add = Edit(poly:PolyChange(remove:[],add:[path]))
        let scene = try d.replay(History(done:[add]))
        let edge = try XCTUnwrap(scene.lines.first { $0.id == path.id })
        let group = [block,edge]
        let move = try GroupTransform.edit("MOVE @5,-3",group:group,drawing:scene)
        let scale = try GroupTransform.edit("SCALE 0,0 2",group:group,drawing:scene)
        let transformed = try d.replay(History(done:[add,move,scale]))
        let a = transformed.lines[0].a
        XCTAssertEqual(a.x,(d.lines[0].a.x+5)*2,accuracy:1e-8)
        XCTAssertEqual(a.y,(d.lines[0].a.y-3)*2,accuracy:1e-8)
        XCTAssertEqual(transformed.lines[1].a,d.lines[1].a)
        let vertex = try XCTUnwrap(transformed.polylines[path.id]?.vertices.first)
        XCTAssertEqual(vertex.point,.init(12,-2))
        XCTAssertEqual(vertex.bulge,0.5)
        XCTAssertEqual(vertex.start,2)
        XCTAssertEqual(vertex.end,6)
    }

    func testMixedArrayLinkedThenDetachedRoundTrip() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            var spec = LinePattern(count:2,rows:1,dx:200)
            spec.additional = [0x3f,0x3a,0x3b]
            spec = try spec.prepared(previous:nil)
            var circle = try XCTUnwrap(CurveEdit(in:d,id:0x40))
            circle.radius = 7
            var history = History(done:[Edit(source:0x40,pattern:spec),Edit(curve:circle)])
            _ = try await Library.shared.save(history,item:item,source:d)
            let linked = try await Library.shared.open(item)
            let ids = spec.ids
            XCTAssertEqual(linked.circles[ids[0]],CADCircle(center:.init(275,70,0),radius:7))
            XCTAssertEqual(linked.arcs[ids[1]]?.center,.init(230,60,0))
            XCTAssertTrue(try XCTUnwrap(linked.polylines[ids[2]]).closed)
            XCTAssertEqual(linked.arrayRoots[0x3a],0x40)
            XCTAssertEqual(linked.owners[ids[2]],0x40)
            XCTAssertEqual(linked.lines.last?.a,.init(230,0,0))
            do {
                _ = try await Library.shared.export(item,scene:linked,target:ext)
                XCTFail("Cannot silently discard array linkage")
            } catch is CADFailure {}
            spec.linked = false
            history.done.append(Edit(source:0x40,pattern:spec))
            var independent = try XCTUnwrap(CurveEdit(in:linked,id:ids[0]))
            independent.radius = 9
            history.done.append(Edit(curve:independent))
            var path = try XCTUnwrap(linked.polylines[ids[2]])
            path.vertices[0].bulge = 0.25
            path.vertices[0].start = 2
            path.vertices[0].end = 1
            history.done.append(Edit(poly:PolyChange(remove:[path.id],add:[path])))
            let detached = try d.replay(history)
            XCTAssertTrue(detached.owners.isEmpty)
            XCTAssertEqual(detached.circles[0x40]?.radius,7)
            let copy = try await Library.shared.export(item,scene:detached,target:ext)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try copy.bytes.write(to:file)
            let read = try Drawing.load(file)
            XCTAssertEqual(read.circles[0x40]?.radius,7)
            XCTAssertTrue(read.circles.values.contains(CADCircle(center:.init(275,70,0),radius:9)))
            let arc = try XCTUnwrap(read.arcs.values.first { $0.center == .init(230,60,0) })
            XCTAssertEqual(arc.radius,18)
            XCTAssertEqual(arc.sweep,Double.pi/2,accuracy:1e-9)
            let poly = try XCTUnwrap(read.polylines.values.first { $0.id != 0x3a })
            XCTAssertEqual(poly.vertices,path.vertices)
            XCTAssertTrue(poly.closed)
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testMixedArrayRotationsAndWholeObjectSelection() throws {
        let c = Edit(create:try Primitive("CIRCLE 10,0 2",layer:"C"))
        let a = Edit(create:try Primitive("ARC 14,0 3 315 45",layer:"A"))
        let p = try Polyline.parse("PLINE 10,0,0.5 12,0 12,1",layer:"P")
        var history = History(done:[c,a,Edit(poly:PolyChange(remove:[],add:[p]))])
        let original = try Drawing().replay(history)
        let size = CGSize(width:400,height:400)
        let camera = Camera()
        let source = try XCTUnwrap(original.lines.first)
        let center = camera.screen(.init(10,0,0),in:original,size:size)
        let selected = camera.sources(in:CGRect(x:center.x-90,y:center.y-90,width:180,height:180),
                                      drawing:original,primary:source,hidden:[],size:size)
        XCTAssertEqual(selected.filter { $0.id == c.id }.count,1)
        XCTAssertFalse(selected.contains { $0.id == a.id })
        let partial = camera.sources(in:CGRect(x:center.x,y:center.y-90,width:90,height:180),
                                     drawing:original,primary:source,hidden:[],size:size)
        XCTAssertFalse(partial.contains { $0.id == c.id })
        var spec = LinePattern(mode:.polar,count:2,sweep:90)
        spec.additional = [a.id,p.id]
        spec = try spec.prepared(previous:nil)
        history.done.append(Edit(source:c.id,pattern:spec))
        let scene = try original.replay(history)
        let circle = try XCTUnwrap(scene.circles[spec.ids[0]])
        XCTAssertLessThan(simd_distance(circle.center,.init(0,10,0)),1e-9)
        let arc = try XCTUnwrap(scene.arcs[spec.ids[1]])
        XCTAssertLessThan(simd_distance(arc.center,.init(0,14,0)),1e-9)
        XCTAssertEqual(arc.start,Double.pi/4,accuracy:1e-9)
        XCTAssertEqual(arc.end,3*Double.pi/4,accuracy:1e-9)
        let poly = try XCTUnwrap(scene.polylines[spec.ids[2]])
        XCTAssertEqual(poly.vertices[0].bulge,0.5)
        XCTAssertLessThan(simd_distance(poly.vertices[2].point,.init(-1,12)),1e-9)
        spec.rotate = false
        history.done.append(Edit(source:c.id,pattern:spec))
        let fixed = try original.replay(history)
        let fixedArc = try XCTUnwrap(fixed.arcs[spec.ids[1]])
        XCTAssertLessThan(simd_distance(fixedArc.center,.init(4,10,0)),1e-9)
        XCTAssertEqual(fixedArc.start,7*Double.pi/4,accuracy:1e-9)
        spec.mode = .path
        spec.vertices = [.init(10,0),.init(10,10)]
        spec.rotate = true
        history.done.append(Edit(source:c.id,pattern:spec))
        let path = try original.replay(history)
        let end = try XCTUnwrap(path.arcs[spec.ids[1]])
        XCTAssertLessThan(simd_distance(end.center,.init(20,14,0)),1e-9)
    }

    func testGroupedArrayGeometryAndIdentity() throws {
        let a = Segment(id:1,layer:"A",kind:"LINE",a:.init(2,0,5),b:.init(3,0,5))
        let b = Segment(id:2,layer:"B",kind:"LINE",a:a.b,b:.init(3,1,5),rgb:0x2288cc)
        var spec = LinePattern(mode:.polar)
        spec.additional = [2]
        let initial = try spec.prepared(previous:nil)
        let circle = try initial.copies(of:[a,b])
        XCTAssertEqual(circle.count,6)
        XCTAssertEqual(circle[0].b,circle[1].a)
        XCTAssertEqual(circle[1].b.x,-1,accuracy:1e-9)
        XCTAssertEqual(circle[1].b.y,3,accuracy:1e-9)
        XCTAssertEqual(circle[1].layer,"B")
        XCTAssertEqual(circle[1].rgb,b.rgb)
        spec.rotate = false
        let fixed = try spec.prepared(previous:initial).copies(of:[a,b])
        XCTAssertEqual(fixed[0].b,fixed[1].a)
        XCTAssertEqual(fixed[1].b.x,1,accuracy:1e-9)
        XCTAssertEqual(fixed[1].b.y,3,accuracy:1e-9)
        spec.mode = .path
        spec.rotate = true
        let path = try spec.prepared(previous:initial).copies(of:[a,b])
        XCTAssertEqual(path[4].b,path[5].a)
        XCTAssertEqual(path[5].b.x,101,accuracy:1e-9)
        XCTAssertEqual(path[5].b.y,51,accuracy:1e-9)
        spec.additional = [3,2]
        let expanded = try spec.prepared(previous:initial)
        for i in 0..<3 {
            XCTAssertEqual(expanded.ids[i*3],initial.ids[i*2])
            XCTAssertEqual(expanded.ids[i*3+2],initial.ids[i*2+1])
        }
        spec.additional = [2,2]
        XCTAssertThrowsError(try spec.prepared(previous:initial))
        spec.additional = [1]
        XCTAssertThrowsError(try spec.prepared(previous:nil).copies(of:[a,a]))
        let legacy = try LinePattern().prepared(previous:nil)
        let data = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("additional"))
        XCTAssertEqual(try JSONDecoder().decode(LinePattern.self,from:data).copies(of:a).count,7)
    }

    func testArrayWindowSelectionAndLocks() throws {
        let d = Drawing()
        let first = Segment(id:1,layer:"A",kind:"LINE",a:.zero,b:.init(1,1,0))
        let other = Segment(id:2,layer:"B",kind:"LINE",a:.zero,b:.init(2,1,0))
        let raised = Segment(id:3,layer:"B",kind:"LINE",a:.init(0,0,1),b:.init(2,1,1))
        let crossing = Segment(id:4,layer:"A",kind:"LINE",a:.zero,b:.init(9,1,0))
        d.lines = [first,other,raised,crossing]
        d.fit()
        let camera = Camera()
        let size = CGSize(width:400,height:600)
        let rect = CGRect(origin:camera.screen(.init(-0.1,2,0),in:d,size:size),size:CGSize(width:120,height:100))
        XCTAssertEqual(camera.sources(in:rect,drawing:d,primary:first,hidden:[],size:size).map { $0.id },[1,2])
        XCTAssertEqual(camera.sources(in:rect,drawing:d,primary:first,hidden:["B"],size:size).map { $0.id },[1])
        d.layerInfo["B"] = LayerInfo(rgb:0xffffff,off:false,frozen:false,locked:true)
        XCTAssertFalse(d.arraySource(other,primary:first,hidden:[]))
        var spec = LinePattern()
        spec.additional = [2]
        let edit = Edit(source:1,pattern:try spec.prepared(previous:nil))
        XCTAssertThrowsError(try d.checkLayers(edit))
    }

    func testGroupedArraySaveDetachAndExport() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let walls = try XCTUnwrap(d.lines.first { $0.kind == "LINE" && $0.layer == "Walls" })
            let grid = try XCTUnwrap(d.lines.first { $0.kind == "LINE" && $0.layer == "Grid" })
            var group = LinePattern(count:3,rows:1)
            group.additional = [grid.id]
            group = try group.prepared(previous:nil)
            var state = History(done:[Edit(source:walls.id,pattern:group),try Edit(id:grid.id,command:"MOVE @0,2")])
            _ = try await Library.shared.save(state,item:item,source:d)
            let saved = try await Library.shared.open(item)
            XCTAssertEqual(saved.arrayRoots[grid.id],walls.id)
            XCTAssertEqual(saved.owners[group.ids[3]],walls.id)
            let copies = Array(saved.lines.suffix(4))
            XCTAssertEqual(copies.map { $0.layer },["Walls","Grid","Walls","Grid"])
            XCTAssertEqual(copies[1].a,grid.a+SIMD3(10,2,0))
            XCTAssertEqual(copies[2].a,walls.a+SIMD3(20,0,0))
            var conflict = state
            conflict.done.append(Edit(source:grid.id,pattern:try LinePattern().prepared(previous:nil)))
            XCTAssertThrowsError(try d.replay(conflict))
            var erased = state
            erased.done.append(try Edit(id:grid.id,command:"ERASE"))
            XCTAssertThrowsError(try d.replay(erased))
            group.linked = false
            state.done.append(Edit(source:walls.id,pattern:group))
            state.done.append(try Edit(id:group.ids[1],command:"MOVE @5,0"))
            let detached = try d.replay(state)
            XCTAssertTrue(detached.arrayRoots.isEmpty && detached.owners.isEmpty)
            let output = try await Library.shared.export(item,scene:detached,target:ext)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try output.bytes.write(to:file)
            let reread = try Drawing.load(file)
            let final = Array(reread.lines.suffix(4))
            XCTAssertEqual(final.map { $0.layer },copies.map { $0.layer })
            XCTAssertEqual(final[1].a,grid.a+SIMD3(15,2,0))
            XCTAssertEqual(final[3].a,grid.a+SIMD3(20,2,0))
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testPatternGeometry() throws {
        let line = Segment(id:1,layer:"A",kind:"LINE",a:.init(2,0,5),b:.init(3,0,5))
        var p = LinePattern(mode:.polar)
        let circle = try p.prepared(previous:nil).copies(of:line)
        XCTAssertEqual(circle.count,3)
        XCTAssertEqual(circle[0].b.y,3,accuracy:1e-10)
        XCTAssertEqual(circle[2].a.y,-2,accuracy:1e-10)
        XCTAssertEqual(circle[2].a.z,5)
        p.rotate = false
        p.sweep = -90
        let partial = try p.prepared(previous:nil).copies(of:line)
        XCTAssertEqual(partial[2].b.x,1,accuracy:1e-10)
        XCTAssertEqual(partial[2].b.y,-2,accuracy:1e-10)
        p.mode = .path
        p.rotate = true
        let path = try p.prepared(previous:nil).copies(of:line)
        XCTAssertEqual(path[0].a.x,52,accuracy:1e-10)
        XCTAssertEqual(path[1].b.y,1,accuracy:1e-10)
        XCTAssertEqual(path[2].b.y,51,accuracy:1e-10)
        p.vertices = [.zero]
        XCTAssertThrowsError(try p.prepared(previous:nil).copies(of:line))
        p.count = Int.max
        XCTAssertThrowsError(try p.total())
    }

    func testLinkedArrayLifecycle() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let source = try XCTUnwrap(d.lines.first { $0.kind == "LINE" && $0.layer == "Walls" })
        let first = try LinePattern(count:5,rows:4).prepared(previous:nil)
        let next = try LinePattern(count:5,rows:5).prepared(previous:first)
        XCTAssertEqual(Array(next.ids.prefix(19)),first.ids)
        var state = History()
        state.done.append(Edit(source:source.id,pattern:first))
        state.done.append(Edit(source:source.id,pattern:next))
        state.redo.append(state.done.removeLast())
        XCTAssertEqual(try d.replay(state).lines.count,d.lines.count+19)
        state.done.append(state.redo.removeLast())
        state.done.append(try Edit(id:source.id,command:"MOVE @120,0"))
        _ = try await Library.shared.save(state,item:item,source:d)
        let loaded = try await Library.shared.open(item)
        XCTAssertEqual(loaded.lines.count,d.lines.count+24)
        XCTAssertEqual(loaded.owners[next.ids[23]],source.id)
        let last = try XCTUnwrap(loaded.lines.last)
        XCTAssertEqual(last.a.x,source.a.x+160,accuracy:1e-8)
        XCTAssertEqual(last.a.y,source.a.y+40,accuracy:1e-8)
        do {
            _ = try await Library.shared.export(item,scene:loaded,target:"dxf")
            XCTFail("Array export must be blocked")
        } catch is CADFailure {}
        var deleted = state
        deleted.done.append(try Edit(id:source.id,command:"ERASE"))
        XCTAssertThrowsError(try d.replay(deleted))
        var frozen = next
        frozen.linked = false
        state.done.append(Edit(source:source.id,pattern:frozen))
        state.done.append(try Edit(id:last.id,command:"MOVE @5,0"))
        let independent = try d.replay(state)
        XCTAssertTrue(independent.owners.isEmpty)
        XCTAssertEqual(try XCTUnwrap(independent.lines.last).a.x,last.a.x+5,accuracy:1e-8)
        let copy = try await Library.shared.export(item,scene:independent,target:"dxf")
        let text = String(decoding:copy.bytes,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        XCTAssertTrue(text.contains("$HANDSEED\n  5\n61\n"))
        XCTAssertTrue(text.contains("LINE\n  5\n60\n330\n17\n"))
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
    }

    func testTrimExtendAndCorners() throws {
        let horizontal = Segment(id:1,layer:"0",kind:"LINE",a:.init(-5,0,0),b:.init(2,0,0))
        let vertical = Segment(id:2,layer:"0",kind:"LINE",a:.init(0,5,0),b:.init(0,-1,0))
        func apply(_ op: PairTool, _ size: Double = 1, _ x: Segment, _ y: Segment) throws -> [Segment] {
            var lines = [x,y]
            let pair = LinePair(first:1,second:2,firstStart:false,secondStart:false,tool:op,amount:size)
            try pair.apply(to:&lines,newID:3)
            return lines
        }
        func checkPoint(_ actual: SIMD3<Double>, _ expected: SIMD3<Double>, line: UInt = #line) {
            for i in 0..<3 {
                XCTAssertEqual(actual[i],expected[i],accuracy:1e-12,line:line)
            }
        }
        let trimmed = try apply(.trim,1,horizontal,vertical)
        checkPoint(trimmed[0].b,.zero)
        let bevel = try apply(.bevel,1,horizontal,vertical)
        XCTAssertEqual(bevel.count,3)
        let edge = try XCTUnwrap(bevel.last)
        checkPoint(edge.a, SIMD3<Double>(-1,0,0))
        checkPoint(edge.b, SIMD3<Double>(0,1,0))
        let extended = try apply(.extendLine,1,bevel[0],vertical)
        checkPoint(extended[0].b,.zero)
        let arc = try apply(.round,1,horizontal,vertical)
        XCTAssertEqual(arc.count,50)
        XCTAssertEqual(arc[2].a.x,-1,accuracy:1e-8)
        XCTAssertEqual(arc.last!.b.y,1,accuracy:1e-8)
        XCTAssertThrowsError(try apply(.round,6,horizontal,vertical))
        let parallel = Segment(id:2,layer:"0",kind:"LINE",a:.init(0,2,0),b:.init(5,2,0))
        XCTAssertThrowsError(try apply(.trim,1,horizontal,parallel))
    }
    func testPlanWithChineseLabel() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Plan",withExtension:"dxf"))
        let (_,plan) = try await Library.shared.importFile(url)
        XCTAssertEqual(plan.faces.count,2)
        XCTAssertEqual(plan.lines.count,158)
        XCTAssertEqual(plan.polylines.values.first?.vertices.count,3)
        XCTAssertEqual(plan.labels.first?.text,"构件 甲")
        XCTAssertTrue(plan.omissions.isEmpty)
    }

    func testWeightedSplineAndFitPoints() async throws {
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Splines",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            XCTAssertTrue(d.omissions.isEmpty)
            let arc = d.lines.filter { $0.layer == "ArcNurbs" }
            XCTAssertEqual(arc.count,96)
            for line in arc {
                XCTAssertEqual(hypot(line.b.x,line.b.y),10,accuracy:1e-8)
            }
            let loop = d.lines.filter { $0.layer == "Loop" }
            XCTAssertEqual(loop.count,384)
            XCTAssertEqual(loop.first?.a,loop.last?.b)
            XCTAssertTrue(d.lines.contains { $0.layer == "Ribbon" && $0.b.z > 6 })
            XCTAssertTrue(d.lines.contains { $0.layer == "Fit" && $0.b == SIMD3<Double>(26,-4,3) })
            let camera = Camera(wireframe:true)
            let size = CGSize(width:390,height:690)
            let end = try XCTUnwrap(arc.last?.b)
            let tap = camera.screen(end,in:d,size:size)
            XCTAssertEqual(camera.nearest(tap,in:d,size:size,hidden:[]),end)
            let fill = try XCTUnwrap(d.hatches.first)
            XCTAssertEqual(fill.area,16 * Double.pi,accuracy:0.01)
            if ext == "dxf" {
                let src = try XCTUnwrap(fill.original)
                var spec = src.spec
                spec.style = .gradient
                spec.lastRGB = 0x33ddaa
                let edit = Edit(hatch:HatchChange(boundary:src.id,spec:spec))
                let scene = try d.replay(History(done:[edit]))
                let copy = try await Library.shared.export(item,scene:scene,target:ext)
                try storeHatchProbe(copy.bytes,"splines")
            }
            XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        }
    }

    func testConcaveAndVerticalMeshFaces() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Facets",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        XCTAssertTrue(d.omissions.isEmpty)
        XCTAssertEqual(d.lines.count,17)
        XCTAssertEqual(d.faces.count,11)
        for (layer,expected) in [("Bracket",120.0),("Wall",100.0),("Fold",42.0)] {
            var area = 0.0
            for face in d.faces where face.layer == layer {
                let normal = simd_cross(face.b-face.a,face.c-face.a)
                area += simd_length(normal)*0.5
                if layer == "Bracket" {
                    XCTAssertGreaterThan(normal.z,0)
                    let centroid = (face.a+face.b+face.c)/3
                    XCTAssertFalse(centroid.x > 4 && centroid.x < 8 && centroid.y > 4)
                }
            }
            XCTAssertEqual(area,expected,accuracy:1e-8)
        }
        let camera = Camera(wireframe:true)
        let size = CGSize(width:390,height:690)
        let corner = SIMD3<Double>(8,4,6)
        let tap = camera.screen(corner,in:d,size:size)
        XCTAssertEqual(camera.nearest(tap,in:d,size:size,hidden:[]),corner)
        let copy = try await Library.shared.export(item,scene:d,target:"dxf")
        XCTAssertEqual(copy.bytes,try Data(contentsOf:url))

        let text = String(decoding:copy.bytes,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        let broken = text.replacingOccurrences(of:" 90\n8\n 90\n0\n 90\n1\n 90\n2\n",
                                               with:" 90\n8\n 90\n0\n 90\n2\n 90\n1\n")
        XCTAssertNotEqual(text,broken)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".dxf")
        defer { try? FileManager.default.removeItem(at:temp) }
        try Data(broken.utf8).write(to:temp)
        let partial = try Drawing.load(temp)
        XCTAssertEqual(partial.lines.count,17)
        XCTAssertFalse(partial.omissions.isEmpty)
        XCTAssertEqual(partial.faces.count,5)
        XCTAssertFalse(partial.faces.contains { $0.layer == "Bracket" })
    }

    func testLegacyGridAndPolyface() async throws {
        for ext in ["dwg","dxf"] {
            let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Classic",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            XCTAssertTrue(d.omissions.isEmpty,"\(d.omissions)")
            XCTAssertEqual(d.faces.filter { $0.layer == "Shell" }.count,3)
            XCTAssertEqual(d.faces.filter { $0.layer == "Grid" }.count,12)
            XCTAssertEqual(d.lines.filter { $0.layer == "Grid" }.count,17)
            let shell = d.lines.filter { $0.layer == "Shell" }
            XCTAssertEqual(shell.count,6)
            XCTAssertFalse(shell.contains { $0.a == SIMD3<Double>(0,8,4) && $0.b == SIMD3<Double>(10,8,4) })
            let peak = SIMD3<Double>(5,12,2)
            XCTAssertTrue(shell.contains { $0.a == peak || $0.b == peak })
            let size = CGSize(width:390,height:690)
            let camera = Camera().fitted(d,hidden:[],size:size)
            let tap = camera.screen(peak,in:d,size:size)
            XCTAssertEqual(camera.nearest(tap,in:d,size:size,hidden:[]),peak)
            XCTAssertNil(camera.nearest(tap,in:d,size:size,hidden:["Shell"]))
            let copy = try await Library.shared.export(item,scene:d,target:ext)
            XCTAssertEqual(copy.bytes,try Data(contentsOf:url))
        }
    }

    func testBlockAndMesh() async throws {
        let bundle = Bundle(for:Self.self)
        let nestedURL = try XCTUnwrap(bundle.url(forResource:"Nested",withExtension:"dxf"))
        let (_,nested) = try await Library.shared.importFile(nestedURL)
        XCTAssertEqual(nested.lines.count,2)
        XCTAssertTrue(nested.layers.contains("Doors"))
        XCTAssertTrue(nested.lines.allSatisfy { $0.layer == "Doors" })
        let first = try XCTUnwrap(nested.lines.first)
        XCTAssertEqual(first.a.x,10,accuracy:1e-8)
        XCTAssertEqual(first.b.x,4,accuracy:1e-8)
        XCTAssertEqual(first.b.y,8,accuracy:1e-8)
        let meshURL = try XCTUnwrap(bundle.url(forResource:"Mesh",withExtension:"dxf"))
        let (_,mesh) = try await Library.shared.importFile(meshURL)
        XCTAssertEqual(mesh.lines.count,4)
        XCTAssertEqual(mesh.faces.count,2)
        XCTAssertTrue(mesh.omissions.isEmpty)
    }

    func testImportsAndRecovery() async throws {
        for ext in ["dwg", "dxf"] {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource:"Studio",withExtension:ext))
            let original = try Data(contentsOf:url)
            let (project,drawing) = try await Library.shared.importFile(url)
            XCTAssertEqual(drawing.lines.count,661)
            XCTAssertEqual(drawing.faces.count,1)
            XCTAssertTrue(drawing.labels.contains { $0.text == "OpenCAD" && $0.layer == "Symbols" })
            XCTAssertTrue(drawing.omissions.isEmpty)
            let line = try XCTUnwrap(drawing.lines.first { $0.kind == "LINE" && $0.layer == "Walls" })
            XCTAssertThrowsError(try Edit(id:line.id,command:"MOVE @nan,0"))
            let move = try Edit(id:line.id,command:"MOVE @120,0")
            var state = History()
            state.done.append(move)
            _ = try await Library.shared.save(state,item:project,source:drawing)
            let note = Mark(id:UUID(),tool:.label,points:[.init(12,18)],text:"核对墙线")
            try await Library.shared.persist([note],for:project)
            let loaded = try await Library.shared.open(project)
            let copy = try await Library.shared.export(project,scene:loaded,target:ext)
            XCTAssertNotEqual(copy.bytes,original)
            XCTAssertNil(copy.bytes.range(of:Data(note.text.utf8)))
            let after = try XCTUnwrap(loaded.lines.first { $0.id == line.id })
            XCTAssertEqual(after.a.x,line.a.x+120,accuracy:1e-8)
            XCTAssertEqual(after.b.y,line.b.y,accuracy:1e-8)
            let notes = try await Library.shared.notes(for:project)
            XCTAssertEqual(notes.first?.text,note.text)
            var undo = loaded.history
            undo.redo.append(undo.done.removeLast())
            let restored = try await Library.shared.save(undo,item:project,source:loaded)
            XCTAssertEqual(restored.lines.first { $0.id == line.id }?.a,line.a)
            let unchanged = try await Library.shared.export(project,scene:restored,target:ext)
            XCTAssertEqual(unchanged.bytes,original)
            XCTAssertEqual(try Data(contentsOf:project.url),original)
            XCTAssertEqual(try Data(contentsOf:url),original)
        }
    }

    func testArcCommandsAndExport() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Layers",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let short = Edit(create:try Primitive("ARC 0,0 10 -45 45",layer:"Walls"))
        let long = Edit(create:try Primitive("ARC 10,0 0,10 0,-10",layer:"Walls"))
        let state = History(done:[short,long])
        _ = try await Library.shared.save(state,item:item,source:d)
        let loaded = try await Library.shared.open(item)
        let first = try XCTUnwrap(loaded.arcs[short.id])
        let second = try XCTUnwrap(loaded.arcs[long.id])
        XCTAssertEqual(first.sweep,.pi/2,accuracy:1e-12)
        XCTAssertEqual(first.point(0.5).x,10,accuracy:1e-12)
        XCTAssertEqual(second.sweep,1.5 * .pi,accuracy:1e-12)
        XCTAssertEqual(second.point(1.0/3).y,10,accuracy:1e-12)
        let reversed = try XCTUnwrap(Primitive("ARC 0,-10 0,10 10,0",layer:"Walls").arc)
        XCTAssertTrue(second.matches(reversed))
        let copy = try await Library.shared.export(item,scene:loaded,target:"dxf")
        let text = String(decoding:copy.bytes,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        let digest = SHA256.hash(data:Data(text.utf8)).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(digest,"92e12997da8a7e613ab29068522df7c65b76cab3d77cd012387592d8979a6012")
        let undone = try loaded.replay(History(done:[short],redo:[long]))
        XCTAssertNil(undone.arcs[long.id])
        XCTAssertEqual(try undone.replay(state).arcs,loaded.arcs)
        for command in ["ARC 1,1 2,2 3,3","ARC 1,0 1,0 0,1","ARC 0,0 -1 0 90",
                        "ARC 0,0 10 0 360","ARC 0,0 1 nan 90","ARC 0,0 1 90"] {
            XCTAssertThrowsError(try Primitive(command,layer:"Walls"),command)
        }
    }

    func testFilletExportBothPickOrders() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Studio",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let h = Edit(create:try Primitive("LINE 0,0 10,0",layer:"Walls"))
        let v = Edit(create:try Primitive("LINE 10,0 10,10",layer:"Walls"))
        for swap in [false,true] {
            let pair = LinePair(first:swap ? v.id : h.id,second:swap ? h.id : v.id,
                                firstStart:swap,secondStart:!swap,tool:.round,amount:2)
            let corner = Edit(pair:pair)
            let edited = try d.replay(History(done:[h,v,corner]))
            let copy = try await Library.shared.export(item,scene:edited,target:"dxf")
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dxf")
            defer { try? FileManager.default.removeItem(at:file) }
            try copy.bytes.write(to:file)
            let read = try Drawing.load(file)
            let curve = try XCTUnwrap(read.arcs.first { d.arcs[$0.key] == nil }?.value)
            XCTAssertEqual(curve.sweep,.pi/2,accuracy:1e-12)
            XCTAssertEqual(curve.radius,2)
            XCTAssertEqual(curve.center.x,8,accuracy:1e-12)
            XCTAssertEqual(curve.center.y,2,accuracy:1e-12)
            let a = try XCTUnwrap(read.lines.first { $0.kind == "LINE" && $0.a == .zero && $0.layer == "Walls" && $0.id >= 0x49 })
            let b = try XCTUnwrap(read.lines.first { $0.kind == "LINE" && $0.b == .init(10,10,0) && $0.id >= 0x49 })
            XCTAssertLessThan(simd_distance(curve.point(0),a.b),1e-12)
            XCTAssertLessThan(simd_distance(curve.point(1),b.a),1e-12)
            XCTAssertEqual(simd_dot(a.b-curve.center,a.b-a.a),0,accuracy:1e-11)
            XCTAssertEqual(simd_dot(b.a-curve.center,b.b-b.a),0,accuracy:1e-11)
        }
    }

    func testNativeGeometryExport() async throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"Layers",withExtension:"dxf"))
        let (item,d) = try await Library.shared.importFile(url)
        let line = Edit(create:try Primitive("LINE 1,2 @3,4",layer:"Walls"))
        let circle = Edit(create:try Primitive("CIRCLE 12.5,20 0.1",layer:"Walls"))
        let rectangle = Edit(create:try Primitive("RECTANG 1,2 4,6",layer:"Walls"))
        var path = try Polyline.parse("PLINE 0,0,0.5 20,0 20,10",layer:"Walls")
        path.vertices[0].start = 1
        path.vertices[0].end = 2
        let edits = [line,circle,rectangle,Edit(poly:PolyChange(remove:[],add:[path])),
                     try Edit(id:line.id,command:"MOVE @2,3"),
                     Edit(properties:PropertyChange(object:circle.id,layer:"Walls",rgb:0x456789)),
                     try Edit(id:line.id,command:"COPY @10,0")]
        _ = try await Library.shared.save(History(done:edits),item:item,source:d)
        let loaded = try await Library.shared.open(item)
        let output = try await Library.shared.export(item,scene:loaded,target:"dxf")
        let normalized = String(decoding:output.bytes,as:UTF8.self).replacingOccurrences(of:"\r\n",with:"\n")
        // Independent reference decoded and audited with ezdxf.
        let digest = SHA256.hash(data:Data(normalized.utf8)).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(digest,"870bde275e4206b6201abd33c923f5360986231e1cfc120f4b647f2da637024c")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".dxf")
        defer { try? FileManager.default.removeItem(at:file) }
        try output.bytes.write(to:file)
        let check = try Drawing.load(file)
        XCTAssertEqual(check.circles[0x47],CADCircle(center:.init(12.5,20,0),radius:0.1))
        XCTAssertEqual(check.lines.first { $0.id == 0x47 }?.rgb,0x456789)
        XCTAssertEqual(check.polylines[0x48]?.closed,true)
        XCTAssertEqual(check.polylines[0x49]?.vertices,path.vertices)
        XCTAssertEqual(check.lines.first { $0.id == 0x4a }?.a,.init(13,5,0))
        XCTAssertEqual(try Data(contentsOf:item.url),try Data(contentsOf:url))
        let restored = try loaded.replay(History())
        XCTAssertEqual(restored.circles,d.circles)
        let untouched = try await Library.shared.export(item,scene:restored,target:"dxf")
        XCTAssertEqual(untouched.bytes,try Data(contentsOf:url))
    }

    func testNewGeometryWithEditsAndGuards() async throws {
        let bundle = Bundle(for:Self.self)
        let first = Edit(create:try Primitive("LINE 0,0 10,0",layer:"Walls"))
        let second = Edit(create:try Primitive("LINE 10,0 10,10",layer:"Walls"))
        let corner = Edit(pair:LinePair(first:first.id,second:second.id,firstStart:false,
                                      secondStart:true,tool:.bevel,amount:2))
        let poly = try Polyline.parse("PLINE 0,0 10,10 20,0",layer:"Walls")
        let split = try poly.broken(at:1)
        let history = History(done:[first,second,corner,Edit(poly:PolyChange(remove:[],add:[poly])),
                                    Edit(poly:PolyChange(remove:[poly.id],add:split))])
        for ext in ["dxf","dwg"] {
            let url = try XCTUnwrap(bundle.url(forResource:"Studio",withExtension:ext))
            let (item,d) = try await Library.shared.importFile(url)
            let result = try d.replay(history)
            let output = try await Library.shared.export(item,scene:result,target:ext)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            defer { try? FileManager.default.removeItem(at:file) }
            try output.bytes.write(to:file)
            let read = try Drawing.load(file)
            XCTAssertEqual(read.polylines.count,d.polylines.count+2)
            XCTAssertEqual(read.lines.count,d.lines.count+5)
            XCTAssertTrue(read.lines.contains { $0.a == .init(8,0,0) && $0.b == .init(10,2,0) })
            for part in split {
                XCTAssertTrue(read.polylines.values.contains {
                    $0.layer == part.layer && $0.closed == part.closed && $0.vertices == part.vertices
                })
            }
            let erased = try d.replay(History(done:[first,try Edit(id:first.id,command:"ERASE")]))
            let copy = try await Library.shared.export(item,scene:erased,target:ext)
            XCTAssertEqual(copy.bytes,try Data(contentsOf:url))
        }
    }

    func testDrawingCommands() throws {
        let d = Drawing()
        var state = History()
        for command in ["LINE 0,0 @3,4","RECTANG 1,2 4,6","CIRCLE 3,4 5"] {
            state.done.append(Edit(create:try Primitive(command,layer:"Plan")))
        }
        let output = try d.replay(state)
        XCTAssertEqual(output.lines.count,149)
        XCTAssertEqual(output.lines.first?.b, SIMD3<Double>(3,4,0))
        XCTAssertEqual(output.lines[5].a,output.lines.last?.b)
        XCTAssertThrowsError(try Primitive("CIRCLE 1,1 -1",layer:"0"))
        XCTAssertThrowsError(try Primitive("RECTANG 0,0 0,2",layer:"0"))
    }

    func testLineTransforms() throws {
        let input = Segment(id:12,layer:"0",kind:"LINE",a:.init(1,2,0),b:.init(4,6,0))
        let cases: [(String,Double,Double,Int)] = [
            ("ROTATE 90",-3.0,5.0,1), ("SCALE 2",7,10,1),
            ("OFFSET 5",0,9,2), ("MIRROR X",4,-2,2), ("COPY @-5,1",-1,7,2)
        ]
        for (command,x,y,count) in cases {
            var lines = [input]
            let edit = try Edit(id:12,command:command)
            let restored = try JSONDecoder().decode(Edit.self,from:JSONEncoder().encode(edit))
            try restored.apply(to:&lines)
            XCTAssertEqual(lines.count,count)
            let last = try XCTUnwrap(lines.last)
            XCTAssertEqual(last.b.x,x,accuracy:1e-8)
            XCTAssertEqual(last.b.y,y,accuracy:1e-8)
            if count == 2 { XCTAssertNotEqual(last.id,input.id) }
        }
        var lines = [input]
        try Edit(id:12,command:"ERASE").apply(to:&lines)
        XCTAssertTrue(lines.isEmpty)
    }

    func testMeasurementsAndProjection() throws {
        var measurement = Measurement(mode:.length)
        measurement.select(.zero)
        measurement.select(.init(3,0,4))
        XCTAssertTrue(measurement.label.hasPrefix("5 "))
        var camera = Camera()
        camera.offset = CGSize(width:31,height:-12)
        camera.zoom = 2.5
        let size = CGSize(width:390,height:620)
        let d = Drawing()
        d.center = .init(123,45,0)
        d.extent = 100
        let p = SIMD3<Double>(110,42,0)
        let screen = camera.screen(p,in:d,size:size)
        let recovered = camera.model(screen,in:d,size:size)
        XCTAssertEqual(recovered.x,p.x,accuracy:1e-9)
        XCTAssertEqual(recovered.y,p.y,accuracy:1e-9)
    }
}
