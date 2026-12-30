using ACadSharp;
using ACadSharp.IO;
using ACadSharp.Entities;
using System.Text;
using System.Text.Json;

Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
if (args.Length == 3 && (args[0] == "--verify-fill-labels" || args[0] == "--verify-attributes" || args[0] == "--verify-unicode"))
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    var expected = new Dictionary<ulong, string> { [0x40]="PUMP-A-1001", [0x48]="B2" };
    if (args[0] == "--verify-unicode")
    {
        // ACadSharp exposes CAD escape sequences literally for Western code pages.
        var page = File.ReadAllBytes(args[1])[19];
        if (page != File.ReadAllBytes(args[2])[19]) throw new InvalidDataException("Code page changed");
        expected[0x40] = page == 39 ? "泵组-A1" : @"\U+6CF5\U+7EC4-A1";
        expected[0x48] = page == 39 ? "阀-2" : @"\U+9600-2";
    }
    if (args[0] == "--verify-fill-labels")
    {
        var hatch = after.Entities.OfType<Hatch>().Single();
        var source = after.Entities.OfType<Circle>().Single();
        var arc = (Hatch.BoundaryPath.Arc)hatch.Paths.Single().Edges.Single();
        if (!before.Entities.Select(e => e.Handle).SequenceEqual(after.Entities.Select(e => e.Handle)) ||
            !hatch.IsAssociative || hatch.Color.Index != 3 || source.Reactors.Single().Handle != hatch.Handle ||
            source.Center.X != 232 || source.Center.Y != 25 || source.Radius != 8 ||
            arc.Center.X != 232 || arc.Center.Y != 25 || arc.Radius != 8)
            throw new InvalidDataException("Attribute edits lost linked hatch data");
        Console.WriteLine("ACadSharp verified attributes, linked circle, fill and entity order");
    }
    var seen = 0;
    foreach (var insert in after.Entities.OfType<Insert>().Concat(after.Entities.OfType<Insert>()
                 .SelectMany(i => i.Block.Entities.OfType<Insert>())))
    {
        foreach (var attribute in insert.Attributes)
        {
            var old = before.GetCadObject<ACadSharp.Entities.AttributeEntity>(attribute.Handle);
            if (old == null || old.Tag != attribute.Tag || !old.InsertPoint.Equals(attribute.InsertPoint) ||
                attribute.Value != expected.GetValueOrDefault(attribute.Handle,old.Value))
                throw new InvalidDataException("Incorrect attribute value or placement");
            seen++;
        }
    }
    if (seen != 6) throw new InvalidDataException("Missing attributes");
    Console.WriteLine("ACadSharp verified six attributes including hidden fields");
    return;
}
if (args.Length == 3 && (args[0] == "--verify-fill-layers" || args[0] == "--verify-cut-fill" || args[0] == "--verify-copies" || args[0] == "--verify-moved" || args[0] == "--verify-mixed" || args[0] == "--verify-hatch" || args[0] == "--verify-fixed"))
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    var fill = after.Entities.OfType<Hatch>().Single();
    var old = before.Entities.OfType<Hatch>().Single();
    bool recolor = args[0] == "--verify-fixed";
    if (recolor && (!old.IsSolid || old.Color.Index != 256 || !old.IsAssociative))
        throw new InvalidDataException("Expected BYLAYER source fill");
    var originals = before.Entities.Select(e => e.Handle).ToArray();
    var extra = after.Entities.Skip(originals.Length).ToArray();
    if (args[0] == "--verify-fill-layers")
    {
        var table = after.Layers.ToDictionary(e => e.Name);
        var outline = table["Outline"];
        var hole = after.Entities.Single(e => e.Handle == 0x30);
        var path = after.Entities.Single(e => e.Handle == 0x34);
        if (table.Count != before.Layers.Count() + 1 || table["0"].Color.Index != 2 ||
            outline.Color.Index != 3 || ((int)outline.Flags & 4) == 0 ||
            hole.Layer.Handle != outline.Handle || hole.Color.Index != 5 ||
            path.Layer.Handle != outline.Handle || path.Color.Index != 1 || extra.Length != 0 ||
            fill.Layer.Name != "0" || hole.Reactors.Single().Handle != fill.Handle)
            throw new InvalidDataException("Layer edits changed hatch ownership or object properties");
        Console.WriteLine("ACadSharp verified layer creation, locking and boundary colors with HATCH links");
    }
    else if (args[0] == "--verify-cut-fill")
    {
        if (originals.Length != 8 || !after.Entities.Select(e => e.Handle).SequenceEqual(new ulong[] { 0x2f, 0x30, 0x31 }))
            throw new InvalidDataException("Unexpected survivors after removing independent objects");
        originals = originals.Take(3).ToArray();
        Console.WriteLine("ACadSharp verified five removals and surviving HATCH at model tail");
    }
    else if (args[0] == "--verify-copies")
    {
        if (extra.Length != 2 || extra[0] is not Line copy || extra[1] is not Circle circleCopy ||
            copy.StartPoint.X != 140 || copy.StartPoint.Y != 2 || copy.EndPoint.X != 148 || copy.EndPoint.Y != 7 ||
            circleCopy.Center.X != 103 || circleCopy.Center.Y != 0 || circleCopy.Radius != 7 ||
            circleCopy.Layer.Name != "0" || copy.Layer.Name != "0" || circleCopy.Reactors.Any() ||
            copy.Reactors.Any() || circleCopy.Handle != copy.Handle + 1)
            throw new InvalidDataException("Copied geometry inherited a reactor or lost its properties");
        Console.WriteLine("ACadSharp verified detached copies of a hatch boundary and an independent line");
    }
    else if (args[0] == "--verify-moved")
    {
        var movedLine = after.Entities.OfType<Line>().Single();
        var movedArc = after.Entities.OfType<Arc>().Single();
        var movedCircle = (Circle)after.Entities.Single(e => e.Handle == 0x32);
        if (movedLine.StartPoint.X != 43 || movedLine.StartPoint.Y != 6 ||
            movedLine.EndPoint.X != 51 || movedLine.EndPoint.Y != 11 ||
            movedArc.Center.X != 65 || movedArc.Center.Y != 9 || movedArc.Radius != 4 ||
            movedArc.StartAngle != 0 || movedArc.EndAngle != 1.5 ||
            movedCircle.Center.X != 81 || movedCircle.Center.Y != 9 || movedCircle.Radius != 11 ||
            movedCircle.Reactors.Any() || extra.Length != 0)
            throw new InvalidDataException("Independent geometry changes diverged");
        Console.WriteLine("ACadSharp verified independent LINE, ARC and CIRCLE edits alongside HATCH");
    }
    else if (args[0] == "--verify-mixed")
    {
        if (extra.Length != 2 || extra[0] is not Line line || extra[1] is not Arc addedArc ||
            line.StartPoint.X != 40 || line.StartPoint.Y != 2 || line.EndPoint.X != 48 || line.EndPoint.Y != 7 ||
            addedArc.Center.X != 60 || addedArc.Center.Y != 8 || addedArc.Radius != 3 ||
            addedArc.StartAngle != 0 || addedArc.EndAngle != 1.5 || addedArc.Handle != line.Handle + 1)
            throw new InvalidDataException("Independent additions diverged");
        Console.WriteLine("ACadSharp verified LINE and ARC appended with HATCH edits");
    }
    else if (extra.Length != 0) throw new InvalidDataException("Unexpected entities");
    if (!originals.SequenceEqual(after.Entities.Take(originals.Length).Select(e => e.Handle)) ||
        fill.Handle != old.Handle || fill.Layer.Name != old.Layer.Name || fill.Color.Index != (recolor ? 30 : old.Color.Index) ||
        !fill.IsAssociative || fill.IsSolid || fill.Pattern.Name != "OPENCAD" || fill.Paths.Count != 2 ||
        fill.Pattern.Lines.Count != 2) throw new InvalidDataException("Modified hatch properties");
    var row = fill.Pattern.Lines.Last();
    if (row.Angle != Math.PI / 2 || !row.DashLengths.SequenceEqual(new double[] { 3, -2 }))
        throw new InvalidDataException("Dash pattern not preserved");
    int loop = 0;
    foreach (var path in fill.Paths)
    {
        ulong id = loop++ == 0 ? 0x2ful : 0x30ul;
        var c = (Circle)after.Entities.Single(e => e.Handle == id);
        var prev = (Circle)before.Entities.Single(e => e.Handle == id);
        var prior = old.Paths.ElementAt(loop - 1);
        // ACadSharp does not expose the outbound DWG path handles on this
        // fixture. LibreDWG checks those separately in Tests/patch.c.
        if (c.Reactors.Single().Handle != fill.Handle || !prior.Entities.Select(e => e.Handle).SequenceEqual(path.Entities.Select(e => e.Handle)) ||
            !prev.Reactors.Select(e => e.Handle).SequenceEqual(c.Reactors.Select(e => e.Handle)))
            throw new InvalidDataException("Circle linkage changed");
        var arc = (Hatch.BoundaryPath.Arc)path.Edges.Single();
        if (c.Handle != 0x2f && c.Handle != 0x30 || c.Radius != (c.Handle == 0x30 ? 7 : 25) ||
            c.Center.X != (c.Handle == 0x30 ? 3 : 0) || c.Center.Y != 0 ||
            arc.Radius != c.Radius || arc.Center.X != c.Center.X || arc.Center.Y != c.Center.Y)
            throw new InvalidDataException("Hatch loop diverges from linked circle");
    }
    Console.WriteLine("ACadSharp verified associative DWG HATCH, circle edges and dash pattern");
    return;
}
if (args.Length == 3 && args[0] == "--verify-new-fill")
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    var fills = after.Entities.OfType<Hatch>().OrderBy(h => h.Handle).ToArray();
    if (fills.Length != 2 || !before.Entities.Select(e => e.Handle).SequenceEqual(after.Entities.Where(e => e.Handle < 0x4a).Select(e => e.Handle)) ||
        fills.Any(h => !h.IsAssociative) || fills[0].IsSolid || !fills[1].IsSolid ||
        fills[0].Color.Index != 30 || fills[1].Color.Index != 256 ||
        fills[0].Layer.Name != "Walls" || fills[1].Layer.Name != "Symbols" ||
        fills[0].Paths.Count != 2 || fills[1].Paths.Count != 1 ||
        !fills[0].Pattern.Lines.Single().DashLengths.SequenceEqual(new double[]{3,-2}))
        throw new InvalidDataException("New HATCH properties mismatch");
    var hole = (Hatch.BoundaryPath.Arc)fills[0].Paths.Last().Edges.Single();
    if (hole.Radius != 6 || hole.Center.X != 230 || hole.Center.Y != 25)
        throw new InvalidDataException("New HATCH hole changed");
    foreach (ulong id in new ulong[]{0x4a,0x4b,0x40})
        if (after.Entities.Single(e => e.Handle == id).Reactors.Single().Handle != fills[id==0x40 ? 1 : 0].Handle)
            throw new InvalidDataException("Missing boundary reactor");
    var revised = DwgReader.Read(args[2]+".revised.dwg");
    var edited = (Hatch)revised.Entities.Single(e => e.Handle == fills[0].Handle);
    var border = (Hatch.BoundaryPath.Polyline)edited.Paths.First().Edges.Single();
    var revisedHole = (Hatch.BoundaryPath.Arc)edited.Paths.Last().Edges.Single();
    var outline = (LwPolyline)revised.Entities.Single(e => e.Handle == 0x4a);
    var circle = (Circle)revised.Entities.Single(e => e.Handle == 0x4b);
    if (border.Vertices.ElementAt(1).X != 265 || border.Bulges.First() != -.1 ||
        outline.Vertices[1].Location.X != 265 || outline.Vertices[0].Bulge != -.1 ||
        revisedHole.Radius != 7 || revisedHole.Center.X != 231 || circle.Radius != 7 ||
        circle.Center.X != 231 || !edited.IsAssociative ||
        circle.Reactors.Single().Handle != edited.Handle || outline.Reactors.Single().Handle != edited.Handle)
        throw new InvalidDataException("Edited HATCH geometry and references diverge");
    var expanded = DwgReader.Read(args[2]+".more.dwg");
    if (expanded.Entities.OfType<Hatch>().Count()!=3 ||
        expanded.Entities.Single(e => e.Handle==0x4e).Reactors.Single().Handle!=0x4f ||
        expanded.Entities.Single(e => e.Handle==0x4b).Reactors.Single().Handle!=edited.Handle ||
        expanded.Entities.Single(e => e.Handle==0x40).Reactors.Single().Handle!=fills[1].Handle)
        throw new InvalidDataException("Re-append changed old HATCH links");
    Console.WriteLine("ACadSharp verified two new associative DWG fills, revised boundaries and a third fill");
    return;
}
if (args.Length == 3 && args[0] == "--verify-block-colors")
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    var roots = after.Entities.OfType<Insert>().OrderBy(i => i.Handle).ToArray();
    var children = roots[0].Block.Entities.OfType<Insert>().OrderBy(i => i.Handle).ToArray();
    var lines = children[0].Block.Entities.OfType<Line>().OrderBy(e => e.Handle).ToArray();
    if (!before.Entities.Select(e => e.Handle).SequenceEqual(after.Entities.Select(e => e.Handle)) ||
        roots.Length != 3 || roots[0].Layer.Color.Index != 5 || roots[0].Color.Index != 256 ||
        roots[1].Layer.Color.Index != 3 || roots[2].Color.Index != 4 ||
        roots.Any(i => i.Block.Handle != roots[0].Block.Handle) ||
        children.Length != 2 || children[0].Color.Index != 0 || children[1].Color.Index != 256 ||
        children[1].Layer.Color.Index != 1 || lines.Length != 4 || lines[0].Layer.Color.Index != 3 ||
        !lines.Select(e => (int)e.Color.Index).SequenceEqual(new int[]{0,256,0,2}))
        throw new InvalidDataException("Nested BYBLOCK inheritance lost");
    Console.WriteLine("ACadSharp verified shared nested INSERTs and BYBLOCK, BYLAYER and fixed colors");
    return;
}
if (args.Length == 3 && args[0] == "--verify-layers")
{
    var original = DwgReader.Read(args[1]);
    var copy = DwgReader.Read(args[2]);
    var layers = copy.Layers.ToDictionary(layer => layer.Name);
    if (layers.Count != 258 || !copy.Entities.Take(original.Entities.Count()).Select(e => e.Handle)
            .SequenceEqual(original.Entities.Select(e => e.Handle)))
        throw new InvalidDataException("Layer table or original handles changed");
    foreach (var old in original.Layers)
    {
        var layer = layers[old.Name];
        if (old.Handle != layer.Handle || old.Color.Index != layer.Color.Index || old.Flags != layer.Flags)
            throw new InvalidDataException("Original layer changed");
    }
    for (int i=0; i<252; i++)
    {
        var layer = layers[$"Review-{i:000}"];
        if (layer.Color.Index != i+1 || ((int)layer.Flags & 4) != 4*(i%2))
            throw new InvalidDataException("New layer attributes lost");
    }
    var lines = copy.Entities.OfType<Line>().Where(e => e.Layer.Name == "Review-250").ToArray();
    if (lines.Length != 2 || lines[0].Handle != 0x33 || lines[1].StartPoint.X != 2 || lines[1].EndPoint.Y != 7)
        throw new InvalidDataException("Lost reference to new layer");
    Console.WriteLine("ACadSharp verified 258 layers, original handles and two lines on Review-250");
    return;
}
if (args.Length == 3 && args[0] == "--verify-styles")
{
    var original = DwgReader.Read(args[1]);
    var copy = DwgReader.Read(args[2]);
    var entities = copy.Entities.ToDictionary(e => e.Handle);
    var walls = entities[0x33].Layer;
    if (!original.Entities.Select(e => e.Handle).SequenceEqual(copy.Entities.Select(e => e.Handle)) ||
        walls.Name != "Walls" || walls.Color.Index != 3 || ((int)walls.Flags & 4) == 0 ||
        entities[0x33].Color.Index != 30 || entities[0x3a].Layer.Name != "Grid" ||
        entities[0x3a].Color.Index != 1 || entities[0x40].Layer.Name != "Grid" ||
        entities[0x40].Color.Index != 256 || entities[0x3f].Layer.Name != "Grid" ||
        entities[0x3f].Color.Index != 5)
        throw new InvalidDataException("Layer or entity properties mismatch");
    foreach (var e in original.Entities)
    {
        var changed = entities[e.Handle];
        if (e.ObjectType != changed.ObjectType || !e.GetBoundingBox().Equals(changed.GetBoundingBox()))
            throw new InvalidDataException("Unexpected geometry change");
    }
    Console.WriteLine("ACadSharp verified R2000 layer lock, colors, references, handles and extents");
    return;
}
if (args.Length == 3 && args[0] == "--verify-loops")
{
    var original = DwgReader.Read(args[1]);
    foreach (var revised in new[]{false,true})
    {
        var copy = DwgReader.Read(args[2]+(revised ? ".revised.dwg" : ""));
        var curves = copy.Entities.OfType<Spline>().OrderBy(s => s.Handle).ToArray();
        if (!original.Entities.Select(e => e.Handle).SequenceEqual(copy.Entities.Where(e => e is not Spline).Select(e => e.Handle)) ||
            curves.Length != 2 || curves.Any(s => !s.IsClosed || s.Layer.Name != "Walls") ||
            curves[0].IsPeriodic || !curves[1].IsPeriodic ||
            curves[0].ControlPoints.Count != 5 || curves[1].ControlPoints.Count != 7 ||
            curves[0].ControlPoints[0].X != (revised ? -2 : 0) ||
            curves[1].ControlPoints[1].Y != (revised ? -5 : 0) ||
            !curves[0].ControlPoints.First().Equals(curves[0].ControlPoints.Last()) ||
            !curves[1].ControlPoints.Take(3).SequenceEqual(curves[1].ControlPoints.Skip(4)) ||
            !curves[1].Weights.SequenceEqual(new double[]{1,2,1,1,1,2,1}) ||
            !curves[1].Knots.SequenceEqual(new double[]{0,1,2,3,4,5,6,7,8,9,10}))
            throw new InvalidDataException("Closed or periodic spline definition mismatch");
    }
    Console.WriteLine("ACadSharp verified closed and periodic DWG spline seams and revisions");
    return;
}
if (args.Length == 3 && args[0] == "--verify-spline")
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    var curves = after.Entities.OfType<Spline>().OrderBy(s => s.Handle).ToArray();
    if (curves.Length != 2 || curves.Any(s => s.IsClosed || s.IsPeriodic || s.Layer.Name != "Walls") ||
        !before.Entities.Select(e => e.Handle).SequenceEqual(after.Entities.Where(e => e is not Spline).Select(e => e.Handle)) ||
        curves[0].Degree != 2 || curves[1].Degree != 3 ||
        curves[0].ControlPoints.Count != 3 || curves[1].ControlPoints.Count != 5 ||
        !curves[0].Weights.SequenceEqual(new double[]{1, Math.Sqrt(0.5), 1}) ||
        !curves[0].Knots.SequenceEqual(new double[]{0,0,0,1,1,1}) ||
        !curves[1].Knots.SequenceEqual(new double[]{0,0,0,0,1,2,2,2,2}) ||
        curves[0].ControlPoints[1].X != 10 || curves[0].ControlPoints[1].Y != 10 ||
        curves[1].ControlPoints[4].X != 40 || curves[1].ControlPoints[4].Y != 5)
        throw new InvalidDataException("Spline definition mismatch");
    var revised = DwgReader.Read(args[2]+".revised.dwg");
    var edited = revised.Entities.OfType<Spline>().OrderBy(s => s.Handle).ToArray();
    if (edited.Length != 3 || !edited.Take(2).Select(s => s.Handle).SequenceEqual(curves.Select(s => s.Handle)) ||
        edited[0].ControlPoints[1].X != 13 || edited[2].ControlPoints[1].X != 13 ||
        !edited[0].Weights.SequenceEqual(curves[0].Weights) || !edited[2].Weights.SequenceEqual(curves[0].Weights) ||
        !edited[1].Weights.SequenceEqual(new double[]{1,2,1,1,1}) ||
        !edited[1].Knots.SequenceEqual(curves[1].Knots))
        throw new InvalidDataException("Revised spline definition mismatch");
    Console.WriteLine("ACadSharp verified weighted and polynomial DWG SPLINE definitions, replacements and copy");
    return;
}
if (args.Length == 3 && args[0] == "--verify-mtext")
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    var old = (MText)before.Entities.Single(e => e.Handle == 0x45);
    var label = (MText)after.Entities.Single(e => e.Handle == 0x45);
    if (!before.Entities.Select(e => e.Handle).SequenceEqual(after.Entities.Select(e => e.Handle)) ||
        old.Value != @"LEVEL 01\PScale 1:100" || label.Value != @"NOTES\P" + new string('A',593) ||
        !old.InsertPoint.Equals(label.InsertPoint) || old.Height != label.Height ||
        old.Layer.Name != label.Layer.Name || old.Style.Name != label.Style.Name)
        throw new InvalidDataException("Modified DWG MTEXT properties");
    Console.WriteLine("ACadSharp verified long MTEXT changes and style");
    return;
}
if (args.Length == 3 && args[0] == "--verify-text")
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    var old = (TextEntity)before.Entities.Single(e => e.Handle == 0x45);
    var label = (TextEntity)after.Entities.Single(e => e.Handle == 0x45);
    if (!before.Entities.Select(e => e.Handle).SequenceEqual(after.Entities.Select(e => e.Handle)) ||
        old.Value != "OpenCAD" || label.Value != "Label-2026" || !old.InsertPoint.Equals(label.InsertPoint) ||
        old.Height != label.Height || old.Rotation != label.Rotation || old.Layer.Name != label.Layer.Name ||
        old.Style.Name != label.Style.Name) throw new InvalidDataException("Modified DWG text properties");
    Console.WriteLine("ACadSharp verified TEXT changes, placement and style");
    return;
}
if (args.Length == 3 && args[0] == "--verify-circle-cut")
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    var source = (Circle)before.Entities.Single(e => e.Handle == 0x40);
    var cut = (Arc)after.Entities.Single(e => e.Handle == 0x40);
    if (!before.Entities.Select(e => e.Handle).SequenceEqual(after.Entities.Select(e => e.Handle)) ||
        source.Layer.Name != cut.Layer.Name || !source.Center.Equals(cut.Center) ||
        source.Radius != cut.Radius || cut.StartAngle != 0 || cut.EndAngle != Math.PI)
        throw new InvalidDataException("Incorrect trimmed DWG circle");
    Console.WriteLine("ACadSharp verified circle cut and ordered DWG handles");
    return;
}
if (args.Length == 3 && args[0] == "--verify-erase")
{
    var before = DwgReader.Read(args[1]);
    var after = DwgReader.Read(args[2]);
    ulong[] removed = [0x33, 0x3a, 0x3b, 0x3f, 0x40, 0x43];
    var survivors = before.Entities.Where(e => !removed.Contains(e.Handle)).ToList();
    if (survivors.Count != 13 || !survivors.Select(e => e.Handle).SequenceEqual(after.Entities.Select(e => e.Handle)))
        throw new InvalidDataException("Missing or reordered DWG survivor");
    foreach (var (old, next) in survivors.Zip(after.Entities))
    {
        if (old.GetType() != next.GetType() || old.Layer.Name != next.Layer.Name ||
            (old is Line a && next is Line b && (!a.StartPoint.Equals(b.StartPoint) || !a.EndPoint.Equals(b.EndPoint))) ||
            (old is Circle c && next is Circle d && (!c.Center.Equals(d.Center) || c.Radius != d.Radius)) ||
            (old is TextEntity t && next is TextEntity u && (t.Value != u.Value || !t.InsertPoint.Equals(u.InsertPoint))) ||
            (old is Face3D f && next is Face3D g &&
             (!f.FirstCorner.Equals(g.FirstCorner) || !f.SecondCorner.Equals(g.SecondCorner) ||
              !f.ThirdCorner.Equals(g.ThirdCorner) || !f.FourthCorner.Equals(g.FourthCorner))))
            throw new InvalidDataException($"Changed surviving entity {old.Handle:X}");
    }
    Console.WriteLine("ACadSharp verified six removals and thirteen ordered DWG survivors");
    return;
}
if (args.Length == 3 && args[0] == "--verify-private")
{
    var before = DwgReader.Read(args[1]).Entities.Cast<Insert>().ToDictionary(e => e.Handle);
    var after = DwgReader.Read(args[2]).Entities.Cast<Insert>().ToDictionary(e => e.Handle);
    if (after.Count != 2 || before.Count != 2) throw new InvalidDataException("Wrong clone count");
    foreach (var (id, instance) in after)
    {
        var inner = instance.Block.Entities.OfType<Insert>().Single();
        var line = inner.Block.Entities.OfType<Line>().Single();
        bool changed = id == 0x39;
        if (!instance.InsertPoint.Equals(before[id].InsertPoint) || instance.Rotation != before[id].Rotation ||
            instance.Block.Handle != (changed ? 0x41UL : 0x34UL) ||
            inner.Handle != (changed ? 0x44UL : 0x37UL) ||
            inner.Block.Handle != (changed ? 0x45UL : 0x30UL) ||
            line.Handle != (changed ? 0x48UL : 0x33UL) ||
            line.StartPoint.X != (changed ? 3 : 2) || line.EndPoint.X != (changed ? 6 : 5) ||
            line.StartPoint.Y != 1 || line.EndPoint.Y != 1)
            throw new InvalidDataException("Private definition was not isolated");
    }
    Console.WriteLine("ACadSharp verified private nested definitions and unchanged sibling");
    return;
}
if (args.Length == 3 && args[0] == "--verify-member")
{
    var before = DwgReader.Read(args[1]).Entities.Cast<Insert>().ToDictionary(e => e.Handle);
    var after = DwgReader.Read(args[2]).Entities.Cast<Insert>().ToDictionary(e => e.Handle);
    if (after.Count != 3 || before.Count != 2 ||
        !before[0x3b].InsertPoint.Equals(after[0x3b].InsertPoint) ||
        after[0x39].InsertPoint.X != 6 || after[0x41].InsertPoint.X != 50)
        throw new InvalidDataException("Wrong shared LINE instance positions");
    foreach (var instance in after.Values)
    {
        var child = instance.Block.Entities.OfType<Insert>().Single();
        var line = child.Block.Entities.OfType<Line>().Single();
        if (instance.Block.Handle != 0x34 || child.Handle != 0x37 || child.Block.Handle != 0x30 ||
            line.Handle != 0x33 || line.Layer.Name != "0" || line.StartPoint.X != 3 || line.StartPoint.Y != 3 ||
            line.EndPoint.X != 6 || line.EndPoint.Y != 6)
            throw new InvalidDataException("Incorrect shared LINE data");
    }
    Console.WriteLine("ACadSharp verified shared LINE endpoints and three nested references");
    return;
}
if (args.Length == 3 && args[0] == "--verify-block-array")
{
    var before = DwgReader.Read(args[1]).Entities.Cast<Insert>().ToDictionary(e => e.Handle);
    var after = DwgReader.Read(args[2]).Entities.Cast<Insert>().ToDictionary(e => e.Handle);
    if (after.Count != 6 || before.Count != 2) throw new InvalidDataException("Incorrect array count");
    foreach (var (id, e) in after)
    {
        var child = e.Block.Entities.OfType<Insert>().Single();
        if (e.Layer.Name != "Doors" || e.Block.Handle != 0x34 || child.Handle != 0x37 ||
            child.Block.Handle != 0x30 || e.XScale != 1 || e.YScale != 1 || e.ZScale != 1)
            throw new InvalidDataException("Incorrect array definition");
        if (before.TryGetValue(id, out var old))
        {
            if (!e.InsertPoint.Equals(old.InsertPoint) || e.Rotation != old.Rotation)
                throw new InvalidDataException("Original INSERT changed");
        }
        else if (id < 0x41 || id > 0x44 || e.InsertPoint.X != (id%2 == 1 ? 50 : 70) ||
                 e.InsertPoint.Y != 5 || Math.Abs(e.Rotation - (id%2 == 1 ? Math.PI/2 : Math.PI)) > 1e-10)
            throw new InvalidDataException("Incorrect array transform");
    }
    Console.WriteLine("ACadSharp verified six INSERTs after two array exports");
    return;
}
if (args.Length == 3 && args[0] == "--verify-inserts")
{
    var before = DwgReader.Read(args[1]).Entities.Cast<Insert>().ToDictionary(e => e.Handle);
    var after = DwgReader.Read(args[2]).Entities.Cast<Insert>().ToDictionary(e => e.Handle);
    var left = after[0x39];
    var right = after[0x3b];
    var nested = left.Block.Entities.OfType<Insert>().Single();
    if (before.Count != 2 || after.Count != 2 || left.Block.Handle != 0x34 ||
        right.Block.Handle != left.Block.Handle || left.Layer.Name != "Doors" ||
        !right.InsertPoint.Equals(before[0x3b].InsertPoint) || right.Rotation != before[0x3b].Rotation ||
        left.InsertPoint.X != 6 || left.InsertPoint.Y != 8 || left.XScale != 2 || left.YScale != 2 ||
        left.ZScale != 1 || Math.Abs(left.Rotation-Math.PI) > 1e-10 ||
        nested.Handle != 0x37 || nested.Block.Handle != 0x30 ||
        Math.Abs(nested.InsertPoint.X-2) > 1e-10 || nested.InsertPoint.Y != 3 ||
        nested.XScale != 2 || nested.YScale != 1 || nested.Block.Entities.OfType<Line>().Single().Handle != 0x33)
        throw new InvalidDataException("Incorrect INSERT transform or definition");
    Console.WriteLine("ACadSharp verified nested INSERT transforms, sharing, layer and handles");
    return;
}
if (args.Length == 3 && args[0] == "--verify-paths")
{
    var before = DwgReader.Read(args[1]).Entities.ToDictionary(e => e.Handle);
    var after = DwgReader.Read(args[2]).Entities.ToDictionary(e => e.Handle);
    if (after.Count != before.Count + 1) throw new InvalidDataException("Incorrect path count");
    foreach (var (id, old) in before)
    {
        var e = after[id];
        if (e.GetType() != old.GetType() || e.Layer.Name != old.Layer.Name)
            throw new InvalidDataException($"Changed original entity {id:X}");
    }
    foreach (ulong id in new ulong[] { 0x3a, 0x4a })
    {
        bool closed = id == 0x3a;
        if (after[id] is not LwPolyline p || p.Layer.Name != "Walls" || p.IsClosed != closed ||
            p.Elevation != (closed ? 0 : 5) || p.Vertices.Count != (closed ? 4 : 3))
            throw new InvalidDataException($"Unexpected polyline {id:X}");
        var expected = new[] { (10,20,0.5,1,2), (30,20,-0.25,2,0), (30,40,0.0,0,0), (10,40,0.0,0,0) };
        for (int i = 0; i < p.Vertices.Count; i++)
        {
            var (x,y,b,start,end) = expected[i];
            var v = p.Vertices[i];
            if (v.Location.X != x || v.Location.Y != y || v.Bulge != b || v.StartWidth != start || v.EndWidth != end)
                throw new InvalidDataException($"Incorrect polyline vertex {id:X}/{i}");
        }
    }
    Console.WriteLine("ACadSharp verified open and closed paths, coordinates, elevations, bulges, widths");
    return;
}
if (args.Length == 6 && args[0] == "--verify-batch")
{
    var before = DwgReader.Read(args[1]).Entities.ToDictionary(e => e.Handle);
    var after = DwgReader.Read(args[2]).Entities.ToDictionary(e => e.Handle);
    int count = int.Parse(args[3]);
    ulong seed = ulong.Parse(args[5]);
    if (after.Count != before.Count + count) throw new InvalidDataException("Incorrect batch count");
    foreach (var (id, old) in before)
    {
        var e = after[id];
        if (e.GetType() != old.GetType() || e.Layer.Name != old.Layer.Name ||
            (old is Line a && e is Line b && (!a.StartPoint.Equals(b.StartPoint) || !a.EndPoint.Equals(b.EndPoint))))
            throw new InvalidDataException($"Changed original entity {id:X}");
    }
    for (int i = 0; i < count; i++)
    {
        if (after[seed + (ulong)i] is not Line e || e.Layer.Name != args[4] ||
            e.StartPoint.X != i || e.EndPoint.X != i || e.StartPoint.Y != -10 || e.EndPoint.Y != -20 ||
            e.StartPoint.Z != 0 || e.EndPoint.Z != 0)
            throw new InvalidDataException($"Wrong new entity at {i}");
    }
    Console.WriteLine($"ACadSharp verified {count} additions from {seed:X} and {before.Count} original objects");
    return;
}
if (args.Length == 3 && (args[0] == "--verify-append" || args[0] == "--verify-lines" || args[0] == "--verify-growth"))
{
    bool append = args[0] == "--verify-append";
    bool growth = append || args[0] == "--verify-growth";
    var baseline = DwgReader.Read(args[1]);
    var candidate = DwgReader.Read(args[2]);
    var before = baseline.Entities.ToDictionary(e => e.Handle);
    var after = candidate.Entities.ToDictionary(e => e.Handle);
    if (append)
    {
        if (!after.Remove(0x4a, out var one) || one is not Line copy ||
            copy.StartPoint.X != 31 || copy.StartPoint.Y != 2 || copy.EndPoint.X != 31 || copy.EndPoint.Y != 62 ||
            !after.Remove(0x4b, out var two) || two is not Circle ring || ring is Arc ||
            ring.Center.X != 10 || ring.Center.Y != 20 || ring.Radius != 5 ||
            !after.Remove(0x4c, out var three) || three is not Arc bend ||
            bend.Center.X != 10 || bend.Center.Y != 20 || bend.Radius != 9 ||
            bend.StartAngle != 0.25 || bend.EndAngle != 2 ||
            new[] { one, two, three }.Any(e => e.Layer.Name != "Walls"))
            throw new InvalidDataException("Incorrect appended geometry or layer");
        Console.WriteLine("ACadSharp verified appended LINE, CIRCLE, ARC");
    }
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
