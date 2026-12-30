param(
    [string]$Libre = ".local",
    [string]$Zig = ".local/compiler/ziglang/zig.exe",
    [string]$Python = "python",
    [switch]$Compare
)
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")
function Confirm-OpenCADStep {
    if ($LASTEXITCODE -ne 0) { throw "Test step failed with exit code $LASTEXITCODE" }
}
$inc = Join-Path $Libre include
$lib = Join-Path $Libre lib/libredwg.dll.a
$env:Path = "$(Resolve-Path $Libre);$env:Path"
New-Item -Force -ItemType Directory .build | Out-Null
& $Zig cc "-I$inc" -IBridge -c Formats/Reader.c -o .build/reader.o
Confirm-OpenCADStep
& $Zig c++ -O2 -fno-exceptions -std=c++17 -IBridge Core/Shell.cpp Tests/shell.cpp -o .build/shell.exe
Confirm-OpenCADStep
& .build/shell.exe
Confirm-OpenCADStep
& $Zig c++ -O2 -fno-exceptions -std=c++17 -IBridge Core/Spatial.cpp Tests/spatial.cpp -o .build/spatial.exe
Confirm-OpenCADStep
& .build/spatial.exe
Confirm-OpenCADStep
& $Zig c++ -O2 -fno-exceptions -std=c++17 -IBridge Core/PolylineOffset.cpp Tests/offset.cpp -o .build/offset.exe
Confirm-OpenCADStep
& .build/offset.exe
Confirm-OpenCADStep
& $Zig c++ -O2 -fno-exceptions -std=c++17 -IBridge Core/PolylineOffset.cpp Tests/fit.cpp -o .build/fit.exe
Confirm-OpenCADStep
& .build/fit.exe
Confirm-OpenCADStep
& "$Libre/dxf2dwg.exe" -y --as r2000 -o .build/Sheets.dwg Fixtures/Sheets.dxf
Confirm-OpenCADStep
& $Zig cc -IBridge Tests/layout.c .build/reader.o $lib -o .build/layout.exe
Confirm-OpenCADStep
& "$Libre/dxf2dwg.exe" -y --as r2000 -o .build/Views.dwg Fixtures/Views.dxf
Confirm-OpenCADStep
& $Python -c "import ezdxf; d=ezdxf.readfile('Fixtures/Views.dxf'); d.dxfversion='AC1015'; d.saveas('.build/LegacyViews.dxf')"
Confirm-OpenCADStep
& "$Libre/dxf2dwg.exe" -y --as r2000 -o .build/Clips.dwg Fixtures/Clips.dxf
Confirm-OpenCADStep
& .build/layout.exe Fixtures/Sheets.dxf .build/Sheets.dwg Fixtures/Views.dxf .build/Views.dwg .build/LegacyViews.dxf Fixtures/Clips.dxf .build/Clips.dwg Fixtures/PaperFills.dxf Fixtures/PaperFills.dwg
Confirm-OpenCADStep
& $Zig cc -IBridge -c Core/Geometry.cpp -o .build/geometry.o
Confirm-OpenCADStep
& $Zig cc -IBridge -c Core/ConicIntersections.cpp -o .build/conics.o
Confirm-OpenCADStep
& $Zig cc -IBridge Tests/conics.c .build/conics.o -o .build/conics.exe
Confirm-OpenCADStep
& .build/conics.exe
Confirm-OpenCADStep
& $Zig cc -IBridge Tests/read.c .build/reader.o .build/geometry.o $lib -o .build/read.exe
Confirm-OpenCADStep
& $Zig cc "-I$inc" -IBridge Tests/move.c .build/geometry.o $lib -o .build/move.exe
Confirm-OpenCADStep
$d = "Vendor/libredwg/test/test-data"
& .build/read.exe "$d/2000/Line.dwg" "$d/2018/Arc.dwg" "$d/example_2000.dxf" "$d/example_2018.dwg" "$d/example_2000.dxfb" "$d/2000/PolyLine3D.dwg" Fixtures/Studio.dxf Fixtures/Studio.dwg Fixtures/Notes.dxf Fixtures/Notes.dwg Fixtures/Alignment.dxf Fixtures/Alignment.dwg Fixtures/Stroke.dxf Fixtures/Stroke.dwg Fixtures/Paragraph.dxf Fixtures/Paragraph.dwg Fixtures/Nested.dxf Fixtures/Mesh.dxf Fixtures/Shell.dxf Fixtures/Shell.dwg Fixtures/Plan.dxf Fixtures/Gradients.dxf Fixtures/Islands.dxf Fixtures/Islands.dwg Fixtures/MixedHan.dxf Fixtures/MixedHan.dwg Fixtures/Vertical.dxf Fixtures/Vertical.dwg Fixtures/BlockColors.dxf Fixtures/BlockColors.dwg Fixtures/BlockPaint.dxf Fixtures/Hatch.dxf Fixtures/Gasket.dxf Fixtures/Gasket.dwg
Confirm-OpenCADStep
& "$Libre/dxf2dwg.exe" -y --as r2000 -o .build/Dimensions.dwg Fixtures/Dimensions.dxf
Confirm-OpenCADStep
& .build/read.exe Fixtures/Dimensions.dxf .build/Dimensions.dwg
Confirm-OpenCADStep
& "$Libre/dxf2dwg.exe" -y --as r2000 -o .build/Bearings.dwg Fixtures/Bearings.dxf
Confirm-OpenCADStep
& .build/read.exe Fixtures/Profiles.dxf Fixtures/Profiles.dwg Fixtures/Tiles.dxf Fixtures/Tiles.dwg Fixtures/Surfaces.dxf Fixtures/Surfaces.dwg Fixtures/Facets.dxf Fixtures/Classic.dwg Fixtures/Splines.dwg Fixtures/Bends.dxf Fixtures/Bends.dwg
Confirm-OpenCADStep
& .build/read.exe Fixtures/Bearings.dxf .build/Bearings.dwg Fixtures/Attributes.dxf Fixtures/Attributes.dwg
Confirm-OpenCADStep
& "$Libre/dxf2dwg.exe" -y --as r2000 -o .build/Layers.dwg Fixtures/Layers.dxf
Confirm-OpenCADStep
& .build/read.exe Fixtures/Layers.dxf .build/Layers.dwg
Confirm-OpenCADStep
& $Zig cc "-I$inc" -IBridge Tests/patch.c Formats/DWGPatch.c $lib -o .build/patch.exe
Confirm-OpenCADStep
$candidate = Join-Path .build ("patched-" + [Guid]::NewGuid().ToString() + ".dwg")
$originalHash = (Get-FileHash Fixtures/Studio.dwg).Hash
$expanded = Join-Path .build ("expanded-" + [Guid]::NewGuid().ToString() + ".dwg")
$appended = Join-Path .build ("appended-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe Fixtures/Studio.dwg $candidate .build/Dimensions.dwg $expanded $appended
Confirm-OpenCADStep
if ((Get-FileHash Fixtures/Studio.dwg).Hash -ne $originalHash) { throw "Source DWG changed" }
$paths = Join-Path .build ("paths-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --paths Fixtures/Studio.dwg $paths
Confirm-OpenCADStep
& .build/read.exe $candidate $expanded $appended $paths
Confirm-OpenCADStep
$inserts = Join-Path .build ("inserts-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --inserts Fixtures/Nested.dwg $inserts
Confirm-OpenCADStep
& .build/read.exe $inserts
Confirm-OpenCADStep
$arrayOne = Join-Path .build ("array-" + [Guid]::NewGuid().ToString() + ".dwg")
$arrayTwo = Join-Path .build ("array-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --block-array Fixtures/Nested.dwg $arrayOne
Confirm-OpenCADStep
& .build/patch.exe --block-array $arrayOne $arrayTwo
Confirm-OpenCADStep
& .build/read.exe $arrayTwo
Confirm-OpenCADStep
$member = Join-Path .build ("member-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --member Fixtures/Nested.dwg $member
Confirm-OpenCADStep
& .build/read.exe $member
Confirm-OpenCADStep
$outerClone = Join-Path .build ("outer-" + [Guid]::NewGuid().ToString() + ".dwg")
$innerClone = Join-Path .build ("inner-" + [Guid]::NewGuid().ToString() + ".dwg")
$privateLine = Join-Path .build ("isolated-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --clone Fixtures/Nested.dwg $outerClone 39 34
Confirm-OpenCADStep
& .build/patch.exe --clone $outerClone $innerClone 44 30
Confirm-OpenCADStep
& .build/patch.exe --private-line $innerClone $privateLine
Confirm-OpenCADStep
& .build/read.exe $privateLine
Confirm-OpenCADStep
$fillLabels = Join-Path .build ("labels-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --fill-labels Fixtures/Attributes.dwg $fillLabels
Confirm-OpenCADStep
if ((Get-FileHash "$fillLabels.base.dwg").Hash -ne (Get-FileHash Fixtures/AttributeFill.dwg).Hash) {
    throw "Synthetic attribute and fill input changed"
}
$attributes = Join-Path .build ("attribute-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --attributes Fixtures/Attributes.dwg $attributes
Confirm-OpenCADStep
$unicodeGB = Join-Path .build ("gb-" + [Guid]::NewGuid().ToString() + ".dwg")
$unicodeEsc = Join-Path .build ("esc-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --unicode Fixtures/AttributesGB.dwg $unicodeGB
Confirm-OpenCADStep
& .build/patch.exe --unicode Fixtures/Attributes.dwg $unicodeEsc
Confirm-OpenCADStep
$editedProfiles = Join-Path .build ("profiles-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --profiles Fixtures/Profiles.dwg $editedProfiles
Confirm-OpenCADStep
$mixedHatch = Join-Path .build ("mixed-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --mixed-fill Fixtures/Gasket.dwg $mixedHatch
if ($LASTEXITCODE -ne 0) { throw "Mixed DWG hatch and geometry failed" }
$editedHatch = Join-Path .build ("fill-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --hatch Fixtures/Gasket.dwg $editedHatch
Confirm-OpenCADStep
$layerHatch = Join-Path .build ("layer-" + [Guid]::NewGuid().ToString() + ".dwg")
$fixedHatch = Join-Path .build ("fixed-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --hatch-color Fixtures/Gasket.dwg $layerHatch
Confirm-OpenCADStep
& .build/patch.exe --hatch-fixed $layerHatch $fixedHatch
Confirm-OpenCADStep
$newFill = Join-Path .build ("assoc-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --new-fill Fixtures/Studio.dwg $newFill
Confirm-OpenCADStep
& .build/read.exe $newFill "$newFill.revised.dwg" "$newFill.more.dwg"
Confirm-OpenCADStep
$blockColorDrawing = Join-Path .build ("byblock-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --block-colors Fixtures/BlockColors.dwg $blockColorDrawing
Confirm-OpenCADStep
& .build/read.exe $blockColorDrawing
Confirm-OpenCADStep
$layerDrawing = Join-Path .build ("new-layers-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --layers Fixtures/Studio.dwg $layerDrawing
Confirm-OpenCADStep
& .build/read.exe "$layerDrawing.final.dwg"
Confirm-OpenCADStep
$styledDrawing = Join-Path .build ("styles-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --styles Fixtures/Studio.dwg $styledDrawing
Confirm-OpenCADStep
& .build/read.exe $styledDrawing
Confirm-OpenCADStep
$loopSpline = Join-Path .build ("loops-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --loops Fixtures/Studio.dwg $loopSpline
Confirm-OpenCADStep
& .build/read.exe $loopSpline "$loopSpline.revised.dwg"
Confirm-OpenCADStep
$newSpline = Join-Path .build ("nurbs-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --spline Fixtures/Studio.dwg $newSpline
Confirm-OpenCADStep
& .build/read.exe $newSpline
Confirm-OpenCADStep
$editedNotes = Join-Path .build ("notes-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --mtext Fixtures/Notes.dwg $editedNotes
Confirm-OpenCADStep
$editedText = Join-Path .build ("text-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --text Fixtures/Studio.dwg $editedText
Confirm-OpenCADStep
$trimmed = Join-Path .build ("trimmed-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --circle-cut Fixtures/Studio.dwg $trimmed
Confirm-OpenCADStep
& .build/read.exe $trimmed
Confirm-OpenCADStep
$erased = Join-Path .build ("erased-" + [Guid]::NewGuid().ToString() + ".dwg")
& .build/patch.exe --erase Fixtures/Studio.dwg $erased
Confirm-OpenCADStep
& .build/read.exe $erased
Confirm-OpenCADStep
$batchArgs = @()
$extra = @()
if ($Compare) {
    dotnet build Research/Compare -c Release
    Confirm-OpenCADStep
    $extra = @("--compare", "Research/Compare/bin/Release/net8.0/Compare.dll")
    & dotnet $extra[1] --verify-unicode Fixtures/AttributesGB.dwg $unicodeGB
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-unicode Fixtures/Attributes.dwg $unicodeEsc
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-fill-labels Fixtures/AttributeFill.dwg $fillLabels
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-attributes Fixtures/Attributes.dwg $attributes
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-private Fixtures/Nested.dwg $privateLine
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-member Fixtures/Nested.dwg $member
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-block-array Fixtures/Nested.dwg $arrayTwo
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-inserts Fixtures/Nested.dwg $inserts
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-mixed Fixtures/Gasket.dwg $mixedHatch
    if ($LASTEXITCODE -ne 0) { throw "Independent mixed DWG check failed" }
    & dotnet $extra[1] --verify-fill-layers $mixedHatch "$mixedHatch.paint.dwg"
    if ($LASTEXITCODE -ne 0) { throw "DWG boundary style check failed" }
    & dotnet $extra[1] --verify-cut-fill $mixedHatch "$mixedHatch.cut.dwg"
    if ($LASTEXITCODE -ne 0) { throw "DWG hatch survival check failed" }
    & dotnet $extra[1] --verify-copies $mixedHatch "$mixedHatch.copies.dwg"
    if ($LASTEXITCODE -ne 0) { throw "DWG boundary copy check failed" }
    & dotnet $extra[1] --verify-moved $mixedHatch "$mixedHatch.moved.dwg"
    if ($LASTEXITCODE -ne 0) { throw "Mixed DWG movement check failed" }
    & dotnet $extra[1] --verify-hatch Fixtures/Gasket.dwg $editedHatch
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-fixed $layerHatch $fixedHatch
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-new-fill Fixtures/Studio.dwg $newFill
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-block-colors Fixtures/BlockColors.dwg $blockColorDrawing
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-layers Fixtures/Studio.dwg "$layerDrawing.final.dwg"
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-styles Fixtures/Studio.dwg $styledDrawing
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-loops Fixtures/Studio.dwg $loopSpline
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-spline Fixtures/Studio.dwg $newSpline
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-mtext Fixtures/Notes.dwg $editedNotes
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-text Fixtures/Studio.dwg $editedText
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-circle-cut Fixtures/Studio.dwg $trimmed
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-erase Fixtures/Studio.dwg $erased
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-paths Fixtures/Studio.dwg $paths
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-lines Fixtures/Studio.dwg $candidate
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-append Fixtures/Studio.dwg $appended
    Confirm-OpenCADStep
    & dotnet $extra[1] --verify-growth Fixtures/Studio.dwg $expanded
    Confirm-OpenCADStep
}
if ($Compare) { $batchArgs = @($extra[1]) }
& $Python Tests/pages.py $Libre .build/patch.exe .build/read.exe @batchArgs
Confirm-OpenCADStep
& $Python Research/probe.py --bin $Libre --move .build/move.exe @extra | Set-Content -Encoding utf8 .build/results.json
Confirm-OpenCADStep
$rows = Get-Content .build/results.json -Raw | ConvertFrom-Json
$rows | Group-Object engine,result | Select-Object Count,Name
$basic = @($rows | Where-Object { $_.engine -eq "LibreDWG" -and $_.input.StartsWith("basic") -and $_.result -eq "subset_match" })
if ($basic.Count -ne 4) { throw "Basic conversion regression" }
