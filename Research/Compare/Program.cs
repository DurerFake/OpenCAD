using ACadSharp;
using ACadSharp.IO;
using ACadSharp.Entities;
using System.Text;
using System.Text.Json;

Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
if (args.Length == 3 && (args[0] == "--verify-lines" || args[0] == "--verify-growth"))
{
    bool growth = args[0] == "--verify-growth";
    var baseline = DwgReader.Read(args[1]);
    var candidate = DwgReader.Read(args[2]);
    var before = baseline.Entities.ToDictionary(e => e.Handle);
    var after = candidate.Entities.ToDictionary(e => e.Handle);
    if (!before.Keys.Order().SequenceEqual(after.Keys.Order()))
        throw new InvalidDataException("Model-space handles changed");
    var checks = 0;
    foreach (var (id, old) in before)
    {
        var entity = after[id];
        if (old.GetType() != entity.GetType() || old.Layer.Name != entity.Layer.Name)
            throw new InvalidDataException("Entity type or layer changed");
        if (old is Circle original && entity is Circle circle)
        {
            var center = original.Center;
            double radius = original.Radius;
            if (id == 0x3f) { center.X = 32; center.Y = 62; radius = 20; checks++; }
            if (!growth && id == 0x40) { center.X = 76; center.Y = 72; radius = 8; checks++; }
            if (!circle.Center.Equals(center) || circle.Radius != radius)
                throw new InvalidDataException($"Incorrect curve geometry for {id:X}");
            if (original is Arc oldArc && circle is Arc arc &&
                (arc.StartAngle != (growth && id == 0x3f ? 0.5 : oldArc.StartAngle) || arc.EndAngle != (id == 0x3f ? Math.PI / 3 : oldArc.EndAngle)))
                throw new InvalidDataException($"Incorrect arc angles for {id:X}");
        }
        if (old is not Line source || entity is not Line line) continue;
        var a = source.StartPoint;
        var b = source.EndPoint;
        if (id == 0x3b) { if (growth) b.X = 36; else { a.X += 120; b.X += 120; } checks++; }
        if (!growth && id == 0x3e) { b.X = 120; b.Y = 90; checks++; }
        if (!a.Equals(line.StartPoint) || !b.Equals(line.EndPoint))
            throw new InvalidDataException($"Incorrect LINE endpoints for {id:X}");
    }
    if (checks != (growth ? 2 : 4)) throw new InvalidDataException("Missing fixture entities");
    Console.WriteLine($"ACadSharp verified {checks} edits, {after.Count} model-space entities");
    return;
}
if (args.Length != 2 || File.Exists(args[1]))
    throw new ArgumentException("Expected input path and a new output path");
var doc = Path.GetExtension(args[0]) == ".dwg" ? DwgReader.Read(args[0]) : DxfReader.Read(args[0]);
if (Path.GetExtension(args[1]) == ".dwg")
    DwgWriter.Write(args[1],doc);
else
    DxfWriter.Write(args[1],doc,false);
