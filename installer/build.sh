#!/bin/bash
# Builds DATools-Setup-<version>.exe from this repo (Linux or WSL, with mingw-w64 and NSIS).
#   apt install mingw-w64 nsis lua5.4
# Needs, not in the repo (see installer/README-build.md):
#   third_party/ue4ss/dwmapi.dll, third_party/ue4ss/UE4SS.dll, third_party/ue4ss/LICENSE,
#   third_party/ue4ss/UEHelpers.lua           - from the UE4SS v4.0.0 release
#   build/DABridge.exe                        - see src/bridge/BUILD.md
set -e
cd "$(dirname "$0")/.."
R=$PWD
VER=$(grep -m1 '^DATOOLS_VERSION = "' src/mod/Scripts/main.lua | sed 's/.*"\(.*\)".*/\1/')
[[ "$VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "bad DATOOLS_VERSION '$VER'"; exit 1; }
for f in dwmapi.dll UE4SS.dll LICENSE UEHelpers.lua; do [ -f third_party/ue4ss/$f ] || { echo "missing third_party/ue4ss/$f"; exit 1; }; done
[ -f build/DABridge.exe ] || { echo "missing build/DABridge.exe (src/bridge/BUILD.md)"; exit 1; }
mkdir -p build
x86_64-w64-mingw32-gcc -O2 -shared src/splitview/DASplitView.c -o build/DASplitView.dll -lws2_32 -liphlpapi -lversion -lwinhttp
x86_64-w64-mingw32-gcc -O2 -s installer/DAFind.c -o build/DAFind.exe
P=installer/payload/Win64; rm -rf installer/payload installer/tools
mkdir -p $P/ue4ss/Mods/DATools/Scripts $P/ue4ss/Mods/DATools/bridge $P/ue4ss/Mods/shared/UEHelpers installer/tools
cp third_party/ue4ss/dwmapi.dll $P/
cp third_party/ue4ss/UE4SS.dll third_party/ue4ss/LICENSE installer/ue4ss/UE4SS-settings.ini $P/ue4ss/
cp installer/ue4ss/mods.txt $P/ue4ss/Mods/
cp third_party/ue4ss/UEHelpers.lua $P/ue4ss/Mods/shared/UEHelpers/
cp src/mod/Scripts/main.lua src/mod/Scripts/seats.lua $P/ue4ss/Mods/DATools/Scripts/
cp src/mod/DASplitView.ini build/DASplitView.dll $P/ue4ss/Mods/DATools/
touch $P/ue4ss/Mods/DATools/enabled.txt
cp build/DABridge.exe $P/ue4ss/Mods/DATools/bridge/
cp build/DAFind.exe installer/tools/
cp installer/README.txt installer/payload/README.txt
cp THIRD_PARTY_NOTICES.md installer/payload/THIRD_PARTY_NOTICES.txt
luac5.4 -p $P/ue4ss/Mods/DATools/Scripts/main.lua
cd installer && makensis -V1 -DVER="$VER" DATools.nsi
sha256sum DATools-Setup-$VER.exe | awk '{print $1"  DATools-Setup-'"$VER"'.exe"}' > DATools-Setup-$VER.exe.sha256
echo "built installer/DATools-Setup-$VER.exe"; cat DATools-Setup-$VER.exe.sha256
