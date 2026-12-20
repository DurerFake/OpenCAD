#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
git submodule update --init Vendor/libredwg
# LibreDWG 0.15 recognizes the polyface vertex marker, but skips the
# standard polygon-grid vertex marker. Patch a build copy, never the submodule.
src=".build/redwg-source"
prepared=0
for platform in iphoneos iphonesimulator; do
  sdk=$(xcrun --sdk "$platform" --show-sdk-path)
  arch=arm64
  if [[ "$platform" == iphonesimulator ]]; then arch=$(uname -m); fi
  dir=".build/$platform"
  if [[ -n "${GITHUB_ACTIONS:-}" && -s "$dir/libredwg.a" ]]; then continue; fi
  if [[ $prepared == 0 ]]; then
    mkdir -p "$src"
    rsync -a --exclude=.git Vendor/libredwg/ "$src/"
    printf '0.15\n' > "$src/.version"
    sed '/if (strEQc (subclass, "AcDb3dPolylineVertex"))/i\
                  if (strEQc (subclass, "AcDbPolygonMeshVertex")) strcpy (subclass, "AcDbPolyFaceMeshVertex");
' Vendor/libredwg/src/in_dxf.c > "$src/src/in_dxf.c"
    grep -q 'strEQc (subclass, "AcDbPolygonMeshVertex")' "$src/src/in_dxf.c"
    prepared=1
  fi
  # Darwin's endian.h lacks the glibc helpers. Select LibreDWG's OSByteOrder path.
  cmake -S "$src" -B "$dir/cmake" -G Ninja \
    -DHAVE_ENDIAN_H=OFF -DHAVE_SYS_ENDIAN_H=OFF -DHAVE_MACHINE_ENDIAN_H=ON \
    -DCMAKE_C_FLAGS=-D_DARWIN_C_SOURCE -DHAVE_MEMMEM=OFF \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" \
    -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
    -DCMAKE_BUILD_TYPE=Release -DLIBREDWG_LIBONLY=ON -DBUILD_SHARED_LIBS=OFF \
    -DLIBREDWG_DISABLE_JSON=ON -DENABLE_LTO=OFF -DDISABLE_WERROR=ON
  cmake --build "$dir/cmake" --target redwg --parallel 3
  cp "$dir/cmake/libredwg.a" "$dir/libredwg.a"
  test -s "$dir/libredwg.a"
done
xcodegen generate
