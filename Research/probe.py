"""Local compatibility probe. Never overwrite samples or infer lossless export."""
import argparse, json, subprocess, tempfile, collections
from pathlib import Path
import ezdxf
import hashlib

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--bin", type=Path, required=True)
parser.add_argument("--compare", type=Path, help="Path to built Compare.dll")
parser.add_argument("--move", type=Path, help="Native fixture editor")
args = parser.parse_args()
tools = args.bin.resolve()
samples = root / "Vendor/libredwg/test/test-data"

def fixture(path, binary=False):
    doc = ezdxf.new("R2000")
    doc.header["$DIMSTYLE"] = "Standard"
    doc.layers.add("Walls")
    m = doc.modelspace()
    m.add_line((0, 0), (3, 4), dxfattribs={"layer":"Walls"})
    m.add_circle((6, 4), 1)
    m.add_arc((1, 1), 2, 30, 160)
    m.add_3dface([(0,0,0),(3,0,4),(0,2,0)])
    m.add_lwpolyline([(0,0),(3,0),(3,4),(0,4)], close=True)
    doc.saveas(path, fmt="bin" if binary else "asc")

def run(cmd, *options):
    r = subprocess.run([str(tools / cmd), *map(str, options)], cwd=work,
                        capture_output=True, timeout=60)
    if r.returncode:
        raise ValueError(f"{cmd} exit {r.returncode}: {r.stderr.decode(errors='replace')[-120:]}")

def convert(src, dst):
    if dst.suffix == ".dxf":
        run("dxfwrite", "-I", "DWG" if src.suffix==".dwg" else "DXF", "-o", dst, src)
    elif src.suffix == ".dwg":
        run("dwgrewrite", "--as", "r2000", "-o", dst, src)
    else:
        run("dxf2dwg", "--as", "r2000", "-o", dst, src)

def inspect(src):
    if src.suffix == ".dwg":
        dst = work / (src.stem+"-view.dxf")
        run("dwg2dxf", "-y", "-o", dst, src)
        src = dst
    doc = ezdxf.readfile(src)
    def coords(v):
        return tuple(round(x,6) for x in v)
    def entity(e):
        values = [e.dxftype(), e.dxf.layer]
        for key in ("start","end","center","insert","vtx0","vtx1","vtx2","vtx3"):
            if e.dxf.hasattr(key):
                values.append(coords(e.dxf.get(key)))
        for key in ("radius","start_angle","end_angle","text","name"):
            if e.dxf.hasattr(key):
                v=e.dxf.get(key)
                values.append(round(v,6) if isinstance(v,float) else v)
        if e.dxftype()=="LWPOLYLINE":
            values.extend([e.closed,tuple(map(coords,e.get_points()))])
        return e.dxftype(),repr(values)
    return collections.Counter(entity(e) for e in doc.modelspace())

results=[]
with tempfile.TemporaryDirectory() as tmp:
    work=Path(tmp)
    fixture(work/"basic.dxf")
    fixture(work/"binary.dxf",True)
    convert(work/"basic.dxf", work/"basic.dwg")
    if args.move:
        for ext in (".dwg", ".dxf"):
            src=work/("basic"+ext)
            digest=hashlib.sha256(src.read_bytes()).digest()
            moved=work/("moved-"+ext[1:]+".dwg")
            run(str(args.move.resolve()),src,moved)
            reference=ezdxf.readfile(work/"basic.dxf")
            reference.modelspace().query("LINE").first.translate(120,0,0)
            reference.saveas(work/"expected.dxf")
            expected=inspect(work/"expected.dxf")
            assert inspect(moved)==expected
            target=moved.with_suffix(".dxf")
            run(str(args.move.resolve()),src,target)
            assert inspect(target)==expected
            assert hashlib.sha256(src.read_bytes()).digest()==digest
    for src in [work/"basic.dxf",work/"binary.dxf",work/"basic.dwg",
                samples/"2000/Line.dwg",samples/"2018/Arc.dwg",
                samples/"example_2018.dwg", samples/"example_2000.dxf"]:
        for ext in (".dwg",".dxf"):
          for engine in (["LibreDWG","ACadSharp"] if args.compare else ["LibreDWG"]):
            row={"engine":engine,"input":src.name,"output":ext}
            try:
                before=inspect(src)
                dst=work/f"output{len(results)}{ext}"
                if engine=="ACadSharp":
                    r=subprocess.run(["dotnet",args.compare.resolve(),src,dst],cwd=work,capture_output=True,timeout=60)
                    if r.returncode:
                        raise ValueError(r.stderr.decode(errors="replace").splitlines()[0])
                else:
                    convert(src,dst)
                after=inspect(dst)
                row.update(count=sum(before.values()),missing=sum((before-after).values()),
                           extra=sum((after-before).values()),
                           result="subset_match" if before==after and before else "mismatch")
                if before!=after:
                    changes = {}
                    for side,group in (("missing",before-after),("extra",after-before)):
                        for (kind,signature),count in group.items():
                            fields = changes.setdefault(kind,{"missing":0,"extra":0})
                            fields[side] += count
                            fields.setdefault(side+"_example",signature[:160])
                    row["differences"] = dict(sorted(changes.items()))
                    row["examples"] = [next((s[:160] for _,s in group),"")
                                       for group in (before-after,after-before)]
            except Exception as error:
                row.update(result="error",detail=str(error).replace(tmp,"<temp>")[:180])
            results.append(row)
print(json.dumps(results,indent=2,ensure_ascii=False))
