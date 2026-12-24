#!/bin/bash
# DASplitView.dll - the mod's native helper (split-screen view fixes, LAN announce/discovery, starts DABridge)
x86_64-w64-mingw32-gcc -O2 -shared "$(dirname "$0")/DASplitView.c" -o DASplitView.dll -lws2_32 -liphlpapi -lversion -lwinhttp
