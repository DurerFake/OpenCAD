"""Original 16-unit Chinese stroke glyphs and a mixed-font offline sample."""
from pathlib import Path
from struct import pack
import ezdxf

folder = Path(__file__).resolve().parents[1] / "Fixtures"
strokes = {
    "工": [[(2,14),(14,14)],[(8,14),(8,2)],[(1,2),(15,2)]],
    "程": [[(6,16),(1,14)],[(1,11),(7,11)],[(4,15),(4,0)],[(4,11),(1,5)],
          [(4,10),(7,7)],[(8,15),(14,15),(14,11),(8,11),(8,15)],
          [(7,9),(15,9)],[(8,5),(14,5)],[(11,9),(11,1)],[(6,1),(16,1)]],
    "图": [[(1,0),(1,16),(15,16),(15,0)],[(1,1),(15,1)],[(7,15),(4,11)],
          [(6,13),(12,13),(9,10),(3,7)],[(5,12),(8,10),(13,8)],
          [(7,8),(10,6)],[(6,5),(10,3)]],
    "中": [[(2,4),(2,13),(14,13),(14,4)],[(2,5),(14,5)],[(8,16),(8,0)]],
    "心": [[(3,10),(1,4)],[(5,12),(5,3),(6,2),(12,2),(13,5)],
          [(7,16),(10,12)],[(12,11),(15,6)]],
}

def glyph(paths):
    code = bytearray([0,5])
    x = y = 0
    for path in paths:
        for i,(a,b) in enumerate(path):
            code.extend([2 if not i else 1,8,(a-x)%256,(b-y)%256])
            x,y = a,b
    code.extend([6,2,8,18,0,0])
    return code

def font(codec):
    entries = [(0,b"OpenHan\0\x10\x02\x00\x00")]
    entries += [(int.from_bytes(c.encode(codec),"big"),glyph(paths))
                for c,paths in strokes.items() if codec=="gbk" or c!="图"]
    header = b"AutoCAD-86 bigfont 1.0\r\n\x1a" + pack("<5H",8,len(entries)+1,1,0x81,0xfe)
    offset = len(header) + (len(entries)+1)*8
    payload = bytearray()
    table = bytearray(8)
    for index,content in entries:
        table += pack("<HHI",index,len(content),offset+len(payload))
        payload += content
    return header + table + payload

(folder/"OpenHan.shx").write_bytes(font("gbk"))
(folder/"OpenHanTW.shx").write_bytes(font("big5"))
doc = ezdxf.new("R2007")
doc.styles.add("OpenStroke",font="OpenStroke.shx",dxfattribs={"bigfont":"OpenHan.shx"})
space = doc.modelspace()
for i,s in enumerate(["工程图 CAD 01","中心 A-01","工程图","CAD","未收录"]):
    space.add_text(s,height=6,dxfattribs={"style":"OpenStroke"}).set_placement((0,48-12*i))
space.add_mtext(r"工程图 CAD\PA-01 中心",dxfattribs={
    "insert":(90,54),"char_height":6,"width":60,"style":"OpenStroke"})
doc.saveas(folder/"MixedHan.dxf")
