# Building DABridge.exe

A single, fully static Windows exe, cross-compiled with mingw-w64 (posix threads) on Linux/WSL.

## Dependencies (build these static for x86_64-w64-mingw32 first)

- libdatachannel (with its bundled libjuice, usrsctp and nlohmann/json), built with Mbed TLS
- Mbed TLS 3.x
- miniupnpc, libnatpmp
- libsecp256k1 - compile `src/secp256k1.c`, `src/precomputed_ecmult.c`, `src/precomputed_ecmult_gen.c` with
  `-DSECP256K1_STATIC -DENABLE_MODULE_SCHNORRSIG=1 -DENABLE_MODULE_EXTRAKEYS=1 -DECMULT_WINDOW_SIZE=15
  -DCOMB_BLOCKS=11 -DCOMB_TEETH=6` and archive them as `libsecp256k1.a`

## Build

With `L` = libdatachannel source, `P` = install prefix (Mbed TLS, miniupnpc), `N` = libnatpmp,
`S` = secp256k1 source, `SB` = where `libsecp256k1.a` is:

```
x86_64-w64-mingw32-g++-posix -std=c++17 -O2 -Wall -DSECP256K1_STATIC -DRTC_STATIC -DJUICE_STATIC \
  -DWIN32_LEAN_AND_MEAN -DNOMINMAX -I$L/include -I$L/deps/json/include -I$P/include -I$N -I$S/include \
  main.cpp -o DABridge.exe \
  $L/build/libdatachannel-static.a $L/build/deps/libjuice/libjuice-static.a \
  $L/build/deps/usrsctp/usrsctplib/libusrsctp.a $P/lib/libmbedtls.a $P/lib/libmbedx509.a \
  $P/lib/libmbedcrypto.a $P/lib/libeverest.a $P/lib/libp256m.a $P/lib/libminiupnpc.a \
  $N/build/libnatpmp.a $SB/libsecp256k1.a -lws2_32 -liphlpapi -lbcrypt \
  -static -static-libgcc -static-libstdc++ -s
```

Put the result in `build/DABridge.exe` for `installer/build.sh`.

## What it does

`DABridge.exe host <CODE>` / `DABridge.exe join <CODE>` - started by DASplitView.dll, never by hand.
It tunnels the game's UDP traffic over a WebRTC data channel. Introductions go through PeerJS
(`0.peerjs.com`) and, encrypted with a key made from the code, through public Nostr relays as a backup.
`backup_only.txt` next to the exe skips PeerJS (for testing the backup). Log: `DABridge.log`.
