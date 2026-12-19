using ACadSharp;
using ACadSharp.IO;
using ACadSharp.Entities;
using System.Text;
using System.Text.Json;

Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
if (args.Length != 2 || File.Exists(args[1]))
    throw new ArgumentException("Expected input path and a new output path");
var doc = Path.GetExtension(args[0]) == ".dwg" ? DwgReader.Read(args[0]) : DxfReader.Read(args[0]);
if (Path.GetExtension(args[1]) == ".dwg")
    DwgWriter.Write(args[1],doc);
else
    DxfWriter.Write(args[1],doc,false);
