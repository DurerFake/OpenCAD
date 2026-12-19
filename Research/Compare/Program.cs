using ACadSharp;
using ACadSharp.IO;
using ACadSharp.Entities;
using System.Text;
using System.Text.Json;

Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
if (args.Length == 3 && args[0] == "--verify-lines")
{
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
        if (old is not Line source || entity is not Line line) continue;
        var a = source.StartPoint;
        var b = source.EndPoint;
        if (id == 0x3b) { a.X += 120; b.X += 120; checks++; }
        if (id == 0x3e) { b.X = 120; b.Y = 90; checks++; }
        if (!a.Equals(line.StartPoint) || !b.Equals(line.EndPoint))
            throw new InvalidDataException($"Incorrect LINE endpoints for {id:X}");
    }
    if (checks != 2) throw new InvalidDataException("Missing fixture lines");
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
