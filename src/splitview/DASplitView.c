// DASplitView.dll - split-screen view fixes for Dungeons & Dragons: Dark Alliance (Steam build).
// Loaded by the DATools UE4SS mod (package.loadlib). Wraps two ULocalPlayer virtual functions:
//   GetViewPoint      (vtable slot 77): clears the camera's "keep 16:9" flag, so each half of a
//                                       split screen fills its full height and the sides are cropped.
//   GetProjectionData (vtable slot 87): pans each half sideways (off-centre projection) so the hero
//                                       sits in the middle of their half.
// Both only act while a player has less than the full screen width (split screen); solo is untouched.
// Settings: DASplitView.ini next to this DLL (unbox=1, center_shift=0.3). Log: DASplitView.log.
// Couch join: while couch_listen.txt exists next to this DLL (the couch popup is open), a background
// thread reads the pads with XInput and appends "A <pad>" / "B <pad>" lines to couch_pads.txt for
// the Lua mod. (The game ignores a pad that has no player yet, so the mod can't see those presses.)
// Save backups: copies a save folder on request from the Lua mod, with no console window (see backupThread).
// Memory dump (read-only, for investigation): da_memdump, called directly by the Lua mod.
// Version fingerprint and open network ports (read-only): da_fingerprint, called directly by the Lua mod.
// WebRTC bridge: da_bridge_start / da_bridge_stop start and stop bridge\DABridge.exe hidden (23 Dec).
#include <winsock2.h>   // 22 Dec: before windows.h, for the LAN discovery
#include <ws2tcpip.h>
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define RVA_GETPROJECTIONDATA 0x28a1c80   // ULocalPlayer::GetProjectionData in this build
#define SLOT_GETVIEWPOINT     77          // 0x268 / 8
#define SLOT_GETPROJECTION    87
#define LP_SIZE_X             0x80        // ULocalPlayer::Size.X (fraction of screen width)
#define VIEW_FLAGS            0x30        // FMinimalViewInfo bitfield byte, bit 0 = bConstrainAspectRatio
#define VIEW_FOV              0x18
#define VIEW_ASPECT           0x2c
#define PROJ_M20              0x70        // FSceneViewProjectionData.ProjectionMatrix.M[2][0]
#define PROJ_M23              0x7c

typedef void (*GetViewPoint_t)(void *self, unsigned char *view, int pass);
typedef char (*GetProjectionData_t)(void *self, void *viewport, int pass, unsigned char *proj);

#define MAXVT 8
static void **g_vt[MAXVT]; static GetViewPoint_t g_gvp[MAXVT]; static GetProjectionData_t g_gpd[MAXVT];
static void dlog(const char *fmt, ...);
static int g_nvt = 0, g_unbox = 1, g_oneListener = 1; static float g_shift = 0.3f;

// ---- Sound: keep Wwise on one listener -------------------------------------------------------
// When player 2's camera becomes a second Wwise listener the game's mix gets stuck on a flat,
// inaudible value and all sound dies until restart. Keep only the first listener (player 1's
// camera): everyone hears the game from player 1's view, as in many couch co-op games.
// AK::SoundEngine::SetDefaultListeners in this build is "xor r8d,r8d; jmp <impl>", so we patch
// it to jump to our filter and call <impl> ourselves.
typedef int (*SetDefListenersImpl_t)(const unsigned long long *ids, unsigned int n, unsigned int extra);
static SetDefListenersImpl_t g_setDefImpl;
// 15 Dec: "the first listener" was sometimes player 2's camera, so player 1 heard everything from
// player 2's spot. The Lua mod now writes player 1's camera listener id (the AkComponent's address,
// which is its Wwise game object id) to listener_p1.txt; keep that one when it's in the list, else
// the first as before. The list the game last asked for is remembered, so when player 1's listener
// changes (level load) the choice is applied again (listenerWatch, in the backup thread's loop).
static char g_dir[MAX_PATH];
static unsigned long long g_lastIds[8]; static unsigned int g_lastN = 0;
static unsigned long long g_p1Listener = 0;
static CRITICAL_SECTION g_lsLock; static int g_lsLockReady = 0;
static unsigned long long readP1Listener(void) {
  char path[MAX_PATH]; snprintf(path, sizeof path, "%slistener_p1.txt", g_dir);
  FILE *f = fopen(path, "r"); if (!f) return 0;
  unsigned long long v = 0; if (fscanf(f, "%llu", &v) != 1) v = 0;
  fclose(f); return v;
}
static int applyListeners(const unsigned long long *ids, unsigned int n, int fromGame) {
  if (!(g_oneListener && ids && n > 1)) return g_setDefImpl(ids, n, 0);
  unsigned long long want = g_p1Listener;
  const unsigned long long *pick = &ids[0];
  for (unsigned int i = 0; i < n; i++) if (want && ids[i] == want) pick = &ids[i];
  char list[200] = ""; size_t len = 0;
  for (unsigned int i = 0; i < n && i < 8 && len < sizeof list - 24; i++) len += snprintf(list + len, sizeof list - len, " %llu", ids[i]);
  dlog("sound: %s listeners:%s -> keeping %llu (%s)", fromGame ? "game set" : "re-applied", list, *pick,
       (want && *pick == want) ? "player 1" : (want ? "first; player 1's not in the list" : "first; player 1's not known yet"));
  return g_setDefImpl(pick, 1, 0);
}
static int hk_SetDefaultListeners(const unsigned long long *ids, unsigned int n) {
  if (g_lsLockReady) EnterCriticalSection(&g_lsLock);
  g_lastN = 0;
  if (ids) for (unsigned int i = 0; i < n && i < 8; i++) g_lastIds[g_lastN++] = ids[i];
  int r = applyListeners(ids, n, 1);
  if (g_lsLockReady) LeaveCriticalSection(&g_lsLock);
  return r;
}
static void listenerWatch(void) {
  unsigned long long v = readP1Listener();
  if (v == g_p1Listener) return;
  g_p1Listener = v;
  dlog("sound: player 1's listener is now %llu", v);
  if (!g_setDefImpl || !g_lsLockReady) return;
  EnterCriticalSection(&g_lsLock);
  if (g_lastN > 1) applyListeners(g_lastIds, g_lastN, 0);
  LeaveCriticalSection(&g_lsLock);
}
static void hookListeners(void) {
  unsigned char *f = (unsigned char *)GetProcAddress(GetModuleHandleA(NULL), "?SetDefaultListeners@SoundEngine@AK@@YA?AW4AKRESULT@@PEB_KK@Z");
  if (!f) { dlog("sound fix: SetDefaultListeners not found"); return; }
  static const unsigned char want[] = { 0x45, 0x33, 0xC0, 0xE9 };
  if (memcmp(f, want, 4) || f[8] != 0xCC) { dlog("sound fix: SetDefaultListeners has unexpected code; left alone"); return; }
  for (int i = 8; i < 14; i++) if (f[i] != 0xCC) { dlog("sound fix: not enough room to patch; left alone"); return; }
  g_setDefImpl = (SetDefListenersImpl_t)(f + 8 + *(int *)(f + 4));
  unsigned char jmp[14] = { 0xFF, 0x25, 0, 0, 0, 0 };          // jmp [rip+0] ; <absolute address>
  *(void **)(jmp + 6) = (void *)hk_SetDefaultListeners;
  DWORD old; VirtualProtect(f, 14, PAGE_EXECUTE_READWRITE, &old);
  memcpy(f, jmp, 14);
  VirtualProtect(f, 14, old, &old);
  FlushInstructionCache(GetCurrentProcess(), f, 14);
  dlog("sound fix: one Wwise listener (player 1) - on");
}

static void dlog(const char *fmt, ...) {
  char path[MAX_PATH]; snprintf(path, sizeof path, "%sDASplitView.log", g_dir);
  FILE *f = fopen(path, "a"); if (!f) return;
  SYSTEMTIME t; GetLocalTime(&t); fprintf(f, "[%02d:%02d:%02d] ", t.wHour, t.wMinute, t.wSecond);
  va_list a; va_start(a, fmt); vfprintf(f, fmt, a); va_end(a); fputc('\n', f); fclose(f);
}

static int slotOf(void *self) {
  void **vt = *(void ***)self;
  for (int i = 0; i < g_nvt; i++) if (g_vt[i] == vt) return i;
  return 0;
}
static int isSplit(void *self) { float sx = *(float *)((char *)self + LP_SIZE_X); return sx > 0.01f && sx < 0.99f; }

static void hk_GetViewPoint(void *self, unsigned char *view, int pass) {
  g_gvp[slotOf(self)](self, view, pass);
  if (!g_unbox || !view || !isSplit(self)) return;
  float fov = *(float *)(view + VIEW_FOV), asp = *(float *)(view + VIEW_ASPECT);
  if (fov > 5.f && fov < 170.f && asp > 0.2f && asp < 5.f) view[VIEW_FLAGS] &= 0xFE;
}

static char hk_GetProjectionData(void *self, void *viewport, int pass, unsigned char *proj) {
  char ok = g_gpd[slotOf(self)](self, viewport, pass, proj);
  if (ok && proj && g_shift != 0.f && isSplit(self) && *(float *)(proj + PROJ_M23) == 1.0f)
    *(float *)(proj + PROJ_M20) += g_shift;
  return ok;
}


// ---- Couch join: read pads while the couch popup is open -------------------------------------
typedef struct { DWORD packet; WORD buttons; BYTE lt, rt; SHORT lx, ly, rx, ry; } XPAD;
typedef DWORD (WINAPI *XInputGetState_t)(DWORD, XPAD *);
static DWORD WINAPI padThread(LPVOID unused) {
  (void)unused;
  HMODULE xi = LoadLibraryA("xinput1_4.dll");
  if (!xi) xi = LoadLibraryA("xinput1_3.dll");
  if (!xi) xi = LoadLibraryA("xinput9_1_0.dll");
  XInputGetState_t get = xi ? (XInputGetState_t)GetProcAddress(xi, "XInputGetState") : NULL;
  if (!get) { dlog("couch join: XInput not available"); return 0; }
  char listen[MAX_PATH], out[MAX_PATH];
  snprintf(listen, sizeof listen, "%scouch_listen.txt", g_dir);
  snprintf(out, sizeof out, "%scouch_pads.txt", g_dir);
  WORD prev[4] = { 0 }; int wasOn = 0, missing[4] = { 0 };
  dlog("couch join: pad reader ready");
  for (;;) {
    int on = GetFileAttributesA(listen) != INVALID_FILE_ATTRIBUTES;
    // Don't touch XInput at all while the popup is closed: polling empty pad slots is slow and
    // makes the game stutter.
    if (!on) { wasOn = 0; for (int k = 0; k < 4; k++) missing[k] = 0; Sleep(250); continue; }
    for (DWORD i = 0; i < 4; i++) {
      XPAD st; WORD b = 0;
      // an empty slot is only re-checked about once a second (those checks are the slow ones)
      if (missing[i] > 0) { missing[i]--; prev[i] = 0; continue; }
      if (get(i, &st) == 0) b = st.buttons; else missing[i] = 33;
      if (on && wasOn) {
        WORD down = (WORD)(b & ~prev[i]);
        if (down & (0x1000 | 0x2000)) {         // A, B
          FILE *f = fopen(out, "a");
          if (f) {
            if (down & 0x1000) fprintf(f, "A %lu\n", i);
            if (down & 0x2000) fprintf(f, "B %lu\n", i);
            fclose(f);
          }
        }
      }
      prev[i] = b;                              // buttons already held when listening starts don't count
    }
    wasOn = on;
    Sleep(on ? 30 : 250);
  }
}


// ---- Save backups without a console window ----------------------------------------------------
// The Lua mod used to back up the saves with robocopy via os.execute, which opens a console window
// for a moment; that takes focus from the full-screen game and Windows minimises it. Instead the mod
// writes backup_req.txt next to this DLL: line 1 = request id, line 2 = source folder, line 3 =
// destination folder. This thread copies the folder (with subfolders), then writes backup_done.txt:
// "<id> ok <files copied>" or "<id> fail <reason>". Files are written under .tmp names and renamed,
// so neither side ever reads half a file.
static int copyTree(const char *src, const char *dst, int *files) {
  if (!CreateDirectoryA(dst, NULL) && GetLastError() != ERROR_ALREADY_EXISTS) return 0;
  char pat[MAX_PATH * 2]; snprintf(pat, sizeof pat, "%s\\*", src);
  WIN32_FIND_DATAA fd; HANDLE h = FindFirstFileA(pat, &fd);
  if (h == INVALID_HANDLE_VALUE) return GetLastError() == ERROR_FILE_NOT_FOUND;
  int ok = 1;
  do {
    if (!strcmp(fd.cFileName, ".") || !strcmp(fd.cFileName, "..")) continue;
    char s2[MAX_PATH * 2], d2[MAX_PATH * 2];
    snprintf(s2, sizeof s2, "%s\\%s", src, fd.cFileName);
    snprintf(d2, sizeof d2, "%s\\%s", dst, fd.cFileName);
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) { if (!copyTree(s2, d2, files)) ok = 0; }
    else if (CopyFileA(s2, d2, FALSE)) (*files)++;
    else ok = 0;
  } while (FindNextFileA(h, &fd));
  FindClose(h);
  return ok;
}

static void trimLine(char *s) { size_t n = strlen(s); while (n && (s[n-1] == '\n' || s[n-1] == '\r' || s[n-1] == ' ')) s[--n] = 0; }

static DWORD WINAPI backupThread(LPVOID unused) {
  (void)unused;
  char req[MAX_PATH], done[MAX_PATH], doneTmp[MAX_PATH];
  snprintf(req, sizeof req, "%sbackup_req.txt", g_dir);
  snprintf(done, sizeof done, "%sbackup_done.txt", g_dir);
  snprintf(doneTmp, sizeof doneTmp, "%sbackup_done.tmp", g_dir);
  dlog("save backup helper ready");
  int tick = 0;
  for (;;) {
    if (++tick % 5 == 0) listenerWatch();         // every ~0.5 s: has player 1's listener changed?
    if (GetFileAttributesA(req) == INVALID_FILE_ATTRIBUTES) { Sleep(100); continue; }
    char id[64] = "", src[MAX_PATH] = "", dst[MAX_PATH] = "";
    FILE *f = fopen(req, "r");
    if (!f) { Sleep(100); continue; }
    if (!fgets(id, sizeof id, f) || !fgets(src, sizeof src, f) || !fgets(dst, sizeof dst, f)) { fclose(f); DeleteFileA(req); continue; }
    fclose(f);
    DeleteFileA(req);
    trimLine(id); trimLine(src); trimLine(dst);
    int files = 0, ok = 0;
    char reason[64] = "";
    if (GetFileAttributesA(src) == INVALID_FILE_ATTRIBUTES) snprintf(reason, sizeof reason, "no source folder");
    else { ok = copyTree(src, dst, &files); if (!ok) snprintf(reason, sizeof reason, "copy error %lu", GetLastError()); }
    FILE *o = fopen(doneTmp, "w");
    if (o) {
      if (ok) fprintf(o, "%s ok %d\n", id, files); else fprintf(o, "%s fail %s\n", id, reason);
      fclose(o);
      MoveFileExA(doneTmp, done, MOVEFILE_REPLACE_EXISTING);
    }
    dlog("save backup %s: %s -> %s: %s (%d files)", id, src, dst, ok ? "ok" : reason, files);
  }
}

// ---- Read-only memory dump, called directly by the Lua mod (20 Dec) ------------------------------
// For the results-screen investigation: the stats message (PartyManagement Request_UpdatePlayerStats)
// lives only for the moment its hook runs, so the background thread is too late. The mod writes
// dump_req.txt (one line per region: "<label> <hex address> <length>") and then calls da_memdump,
// which it gets with package.loadlib(dll, "da_memdump"). It runs at once, on the calling thread.
// For each region it writes a hex dump to memdump.txt, then follows every 8-byte value inside it that
// points to readable memory and dumps 128 bytes there too (one level), to see the stats set's elements.
// Reads only, through ReadProcessMemory, so a bad address gives "unreadable" instead of a crash.
// It never writes game memory. The function ignores its Lua argument and returns 0 results.
static int safeRead(const void *addr, void *buf, size_t n) {
  SIZE_T got = 0;
  return ReadProcessMemory(GetCurrentProcess(), addr, buf, n, &got) && got == n;
}
static void hexdump(FILE *o, const char *label, unsigned long long addr, size_t len) {
  unsigned char buf[1024];
  if (len > sizeof buf) len = sizeof buf;
  if (!safeRead((const void *)addr, buf, len)) { fprintf(o, "%s @%llx: unreadable\n", label, addr); return; }
  fprintf(o, "%s @%llx (%zu bytes):\n", label, addr, len);
  for (size_t i = 0; i < len; i += 16) {
    fprintf(o, "  +%03zx:", i);
    for (size_t j = i; j < i + 16 && j < len; j++) fprintf(o, " %02x", buf[j]);
    fprintf(o, "\n");
  }
}
// 20 Dec 13:51: lines may carry a 4th number, depth (default 1): pointers are followed that many levels.
// Pointers into the game's own image (code, vtables, static data) are not followed, each address is
// dumped once, and at most 400 regions are written per call.
static unsigned long long g_imgLo, g_imgHi;
static unsigned long long g_seen[400]; static int g_nseen;
static void dumpRegion(FILE *o, const char *label, unsigned long long addr, unsigned int len, int depth) {
  for (int i = 0; i < g_nseen; i++) if (g_seen[i] == addr) { fprintf(o, "%s @%llx: (dumped above)\n", label, addr); return; }
  if (g_nseen >= 400) return;
  g_seen[g_nseen++] = addr;
  hexdump(o, label, addr, len);
  if (depth <= 0) return;
  unsigned char buf[512];
  if (len > sizeof buf) len = sizeof buf;
  if (!safeRead((const void *)addr, buf, len)) return;
  for (unsigned int k = 0; k + 8 <= len; k += 8) {
    unsigned long long p = *(unsigned long long *)(buf + k), probe;
    if (p < 0x10000 || p > 0x7fffffffffffULL || (p & 7)) continue;
    if (p >= g_imgLo && p < g_imgHi) continue;
    if (!safeRead((const void *)p, &probe, 8)) continue;
    char sub[160]; snprintf(sub, sizeof sub, "%s+%03x", label, k);
    dumpRegion(o, sub, p, depth > 1 ? 512 : 128, depth - 1);
  }
}
__declspec(dllexport) int da_memdump(void *L) {
  (void)L;
  char req[MAX_PATH], out[MAX_PATH], line[256];
  snprintf(req, sizeof req, "%sdump_req.txt", g_dir);
  snprintf(out, sizeof out, "%smemdump.txt", g_dir);
  FILE *f = fopen(req, "r");
  if (!f) return 0;
  FILE *o = fopen(out, "a");
  if (!o) { fclose(f); return 0; }
  if (!g_imgHi) {
    unsigned char *base = (unsigned char *)GetModuleHandleA(NULL);
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    g_imgLo = (unsigned long long)base; g_imgHi = g_imgLo + nt->OptionalHeader.SizeOfImage;
  }
  g_nseen = 0;
  SYSTEMTIME t; GetLocalTime(&t);
  fprintf(o, "==== %02d:%02d:%02d (game image %llx-%llx)\n", t.wHour, t.wMinute, t.wSecond, g_imgLo, g_imgHi);
  while (fgets(line, sizeof line, f)) {
    char label[96]; unsigned long long addr = 0; unsigned int len = 0; int depth = 1;
    int n = sscanf(line, "%95s %llx %u %d", label, &addr, &len, &depth);
    if (n < 3 || !addr || !len) continue;
    if (len > 512) len = 512;
    if (depth < 0) depth = 0;
    if (depth > 4) depth = 4;
    dumpRegion(o, label, addr, len, depth);
  }
  fclose(o);
  fclose(f);
  DeleteFileA(req);
  return 0;
}

// ---- Read-only version fingerprint and network ports (20 Dec 15:36) ----------------------------
// For the online-play investigation. da_fingerprint (called directly by the Lua mod) appends to
// fingerprint.txt next to this DLL: the game exe's file version, PE build timestamp and size; the UDP and
// TCP ports this game process has open right now (iphlpapi, filtered to our own process id); and the
// lines of the game's own log (%LOCALAPPDATA%\CotH\Saved\Logs\CotH.log) that name its build, network
// version or net driver. Reads only. Ignores its Lua argument, returns 0 results.
#include <iphlpapi.h>
static void fpPorts(FILE *o) {
  DWORD pid = GetCurrentProcessId(), size = 0;
  GetExtendedUdpTable(NULL, &size, FALSE, AF_INET, UDP_TABLE_OWNER_PID, 0);
  MIB_UDPTABLE_OWNER_PID *u = (MIB_UDPTABLE_OWNER_PID *)malloc(size + 64);
  if (u && GetExtendedUdpTable(u, &size, FALSE, AF_INET, UDP_TABLE_OWNER_PID, 0) == NO_ERROR) {
    int n = 0;
    for (DWORD i = 0; i < u->dwNumEntries; i++) if (u->table[i].dwOwningPid == pid) {
      unsigned char *a = (unsigned char *)&u->table[i].dwLocalAddr;
      fprintf(o, "udp open: %u.%u.%u.%u:%u\n", a[0], a[1], a[2], a[3], ntohs((unsigned short)u->table[i].dwLocalPort)); n++;
    }
    if (!n) fprintf(o, "udp open: none\n");
  } else fprintf(o, "udp table: unavailable\n");
  free(u);
  size = 0;
  GetExtendedTcpTable(NULL, &size, FALSE, AF_INET, TCP_TABLE_OWNER_PID_LISTENER, 0);
  MIB_TCPTABLE_OWNER_PID *t = (MIB_TCPTABLE_OWNER_PID *)malloc(size + 64);
  if (t && GetExtendedTcpTable(t, &size, FALSE, AF_INET, TCP_TABLE_OWNER_PID_LISTENER, 0) == NO_ERROR) {
    for (DWORD i = 0; i < t->dwNumEntries; i++) if (t->table[i].dwOwningPid == pid) {
      unsigned char *a = (unsigned char *)&t->table[i].dwLocalAddr;
      fprintf(o, "tcp listening: %u.%u.%u.%u:%u\n", a[0], a[1], a[2], a[3], ntohs((unsigned short)t->table[i].dwLocalPort));
    }
  }
  free(t);
}
static void fpExe(FILE *o) {
  char exe[MAX_PATH]; GetModuleFileNameA(NULL, exe, MAX_PATH);
  fprintf(o, "exe: %s\n", exe);
  WIN32_FILE_ATTRIBUTE_DATA fa;
  if (GetFileAttributesExA(exe, GetFileExInfoStandard, &fa))
    fprintf(o, "exe size: %llu bytes\n", ((unsigned long long)fa.nFileSizeHigh << 32) | fa.nFileSizeLow);
  unsigned char *base = (unsigned char *)GetModuleHandleA(NULL);
  IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
  fprintf(o, "exe build timestamp (PE): 0x%08lx\n", (unsigned long)nt->FileHeader.TimeDateStamp);
  DWORD h = 0, vs = GetFileVersionInfoSizeA(exe, &h);
  if (vs) {
    void *vb = malloc(vs);
    if (vb && GetFileVersionInfoA(exe, 0, vs, vb)) {
      VS_FIXEDFILEINFO *fi; UINT fl;
      if (VerQueryValueA(vb, "\\", (void **)&fi, &fl) && fi)
        fprintf(o, "exe file version: %u.%u.%u.%u, product version %u.%u.%u.%u\n",
          HIWORD(fi->dwFileVersionMS), LOWORD(fi->dwFileVersionMS), HIWORD(fi->dwFileVersionLS), LOWORD(fi->dwFileVersionLS),
          HIWORD(fi->dwProductVersionMS), LOWORD(fi->dwProductVersionMS), HIWORD(fi->dwProductVersionLS), LOWORD(fi->dwProductVersionLS));
      char *sv; UINT sl;
      const char *keys[] = { "ProductVersion", "FileVersion", "ProductName", "CompanyName" };
      for (int k = 0; k < 4; k++) {
        char q[128]; snprintf(q, sizeof q, "\\StringFileInfo\\040904b0\\%s", keys[k]);
        if (VerQueryValueA(vb, q, (void **)&sv, &sl) && sl) fprintf(o, "exe %s: %s\n", keys[k], sv);
      }
    }
    free(vb);
  } else fprintf(o, "exe version info: none\n");
}
static void fpGameLog(FILE *o) {
  char path[MAX_PATH]; DWORD n = GetEnvironmentVariableA("LOCALAPPDATA", path, MAX_PATH);
  if (!n || n >= MAX_PATH - 40) { fprintf(o, "game log: no LOCALAPPDATA\n"); return; }
  strcat(path, "\\CotH\\Saved\\Logs\\CotH.log");
  FILE *g = fopen(path, "r");
  if (!g) { fprintf(o, "game log: not found (%s)\n", path); return; }
  char line[1024]; int hits = 0;
  const char *keys[] = { "Net CL", "Engine Version", "Compatible Engine", "Build:", "NetDriver", "NetVersion",
                         "Network version", "LogNet", "Listen", "GameNetDriver", "OnlineSubsystem" };
  while (fgets(line, sizeof line, g) && hits < 60) {
    for (int k = 0; k < 11; k++) if (strstr(line, keys[k])) { fprintf(o, "game log: %s", line); hits++; break; }
  }
  if (!hits) fprintf(o, "game log: found, but no build or network lines (%s)\n", path);
  fclose(g);
}
__declspec(dllexport) int da_fingerprint(void *L) {
  (void)L;
  char out[MAX_PATH]; snprintf(out, sizeof out, "%sfingerprint.txt", g_dir);
  FILE *o = fopen(out, "a");
  if (!o) return 0;
  SYSTEMTIME t; GetLocalTime(&t);
  fprintf(o, "==== %04d-%02d-%02d %02d:%02d:%02d\n", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
  fpExe(o); fpPorts(o); fpGameLog(o);
  fclose(o);
  return 0;
}

static void readIni(void) {
  char path[MAX_PATH], line[256]; snprintf(path, sizeof path, "%sDASplitView.ini", g_dir);
  FILE *f = fopen(path, "r");
  if (!f) {
    f = fopen(path, "w");
    if (f) { fputs("; DASplitView settings (restart the game after editing)\n"
                   "; unbox=1 fills each split-screen half top to bottom (crops the sides instead)\n"
                   "unbox=1\n"
                   "; center_shift pans each half sideways to centre the hero. 0 = game's own framing.\n"
                   "center_shift=0.3\n"
                   "; one_listener=1 keeps the sound working with two players (heard from player 1's view)\n"
                   "one_listener=1\n", f); fclose(f); }
    return;
  }
  while (fgets(line, sizeof line, f)) {
    if (!strncmp(line, "unbox=", 6)) g_unbox = atoi(line + 6);
    else if (!strncmp(line, "one_listener=", 13)) g_oneListener = atoi(line + 13);
    else if (!strncmp(line, "center_shift=", 13)) g_shift = (float)atof(line + 13);
  }
  fclose(f);
}

static void install(void) {
  HMODULE exe = GetModuleHandleA(NULL);
  unsigned char *base = (unsigned char *)exe;
  IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
  size_t imgSize = nt->OptionalHeader.SizeOfImage;
  void *target = base + RVA_GETPROJECTIONDATA;
  // sanity: the function must start the way this build's does (push rbp; push rbx; push rsi; push rdi)
  static const unsigned char head[] = { 0x40, 0x55, 0x53, 0x56, 0x57 };
  if (memcmp(target, head, sizeof head)) { dlog("game build not recognised; nothing changed"); return; }
  IMAGE_SECTION_HEADER *sec = IMAGE_FIRST_SECTION(nt);
  for (int s = 0; s < nt->FileHeader.NumberOfSections; s++, sec++) {
    if (!(sec->Characteristics & IMAGE_SCN_MEM_READ) || (sec->Characteristics & IMAGE_SCN_MEM_EXECUTE)) continue;
    void **p = (void **)(base + sec->VirtualAddress), **end = (void **)(base + sec->VirtualAddress + sec->Misc.VirtualSize);
    for (; p < end && g_nvt < MAXVT; p++) {
      if (*p != target) continue;
      void **vt = p - SLOT_GETPROJECTION;
      unsigned char *gvp = (unsigned char *)vt[SLOT_GETVIEWPOINT];
      if (gvp < base || gvp >= base + imgSize) continue;      // not a real vtable
      int i = g_nvt++;
      g_vt[i] = vt; g_gvp[i] = (GetViewPoint_t)vt[SLOT_GETVIEWPOINT]; g_gpd[i] = (GetProjectionData_t)vt[SLOT_GETPROJECTION];
      DWORD old; VirtualProtect(&vt[SLOT_GETVIEWPOINT], 8 * (SLOT_GETPROJECTION - SLOT_GETVIEWPOINT + 1), PAGE_READWRITE, &old);
      vt[SLOT_GETVIEWPOINT] = (void *)hk_GetViewPoint;
      vt[SLOT_GETPROJECTION] = (void *)hk_GetProjectionData;
      VirtualProtect(&vt[SLOT_GETVIEWPOINT], 8 * (SLOT_GETPROJECTION - SLOT_GETVIEWPOINT + 1), old, &old);
      dlog("hooked LocalPlayer vtable at rva 0x%llx", (unsigned long long)((unsigned char *)vt - base));
    }
  }
  dlog("ready: %d vtable(s), unbox=%d, center_shift=%.3f", g_nvt, g_unbox, g_shift);
}

// ---- End a leftover online session (21 Dec 21:50, approved) -----------------------------------
// After a mission the host returns to camp offline but the engine keeps its "GameSession", so the
// game refuses to create a new one (F8 does nothing) until the main menu ends it. da_endsession runs
// the game's own end-session step - the same call the main menu makes: if the network manager has a
// session, NetMgr::EndSession(mgr, false). Called directly by the Lua mod (package.loadlib), on the
// game thread (inside ExecuteInGameThread). Before calling anything it checks the game's code bytes
// at the three functions it uses; if they differ (another build or a game update) it calls nothing.
// It writes one word to endsession.txt next to this DLL for the mod (ended / none / refused / error)
// and a line to DASplitView.log. Ignores its Lua argument, returns 0 results.
#define RVA_GETNETMGR   0xc53230   // ArctosHelperLib::GetNetworkManager (no arguments)
#define RVA_HASSESSION  0x1190010  // NetMgr::HasSession(this)  -> bool
#define RVA_ENDSESSION  0x118c3f0  // NetMgr::EndSession(this, bool) - what the main menu calls (with false)
static const unsigned char SIG_GETNETMGR[]  = {0x40,0x53,0x48,0x83,0xEC,0x20,0x33,0xC9,0xE8};
static const unsigned char SIG_HASSESSION[] = {0x40,0x57,0x48,0x83,0xEC,0x20,0x48,0x8B,0xB9,0x68,0x01,0x00,0x00};
static const unsigned char SIG_ENDSESSION[] = {0x48,0x89,0x5C,0x24,0x10,0x55,0x56,0x57,0x41,0x56,0x41,0x57};
static void endResult(const char *word) {
  char path[MAX_PATH]; snprintf(path, sizeof path, "%sendsession.txt", g_dir);
  FILE *f = fopen(path, "w"); if (f) { fputs(word, f); fclose(f); }
}
static int sigOk(unsigned char *base, unsigned int rva, const unsigned char *sig, size_t n, const char *name) {
  unsigned char buf[16];
  if (n > sizeof buf || !safeRead(base + rva, buf, n)) { dlog("[endsession] %s: code unreadable", name); return 0; }
  if (memcmp(buf, sig, n) == 0) return 1;
  char hex[64] = ""; for (size_t i = 0; i < n; i++) snprintf(hex + i * 3, sizeof hex - i * 3, "%02x ", buf[i]);
  dlog("[endsession] %s: code bytes differ (%s) - different game build? not calling anything", name, hex);
  return 0;
}
__declspec(dllexport) int da_endsession(void *L) {
  (void)L;
  unsigned char *base = (unsigned char *)GetModuleHandleA(NULL);
  if (!sigOk(base, RVA_GETNETMGR, SIG_GETNETMGR, sizeof SIG_GETNETMGR, "GetNetworkManager") ||
      !sigOk(base, RVA_HASSESSION, SIG_HASSESSION, sizeof SIG_HASSESSION, "HasSession") ||
      !sigOk(base, RVA_ENDSESSION, SIG_ENDSESSION, sizeof SIG_ENDSESSION, "EndSession")) {
    endResult("refused"); return 0;
  }
  void *mgr = ((void *(*)(void))(base + RVA_GETNETMGR))();
  if (!mgr) { dlog("[endsession] no network manager"); endResult("error"); return 0; }
  char has = ((char (*)(void *))(base + RVA_HASSESSION))(mgr);
  if (!has) { dlog("[endsession] no leftover session - nothing to end"); endResult("none"); return 0; }
  ((void (*)(void *, char))(base + RVA_ENDSESSION))(mgr, 0);
  dlog("[endsession] leftover session ended (the main menu's own step)");
  endResult("ended");
  return 0;
}

// ---- Follow the host: redirect the joined PC's own camp load to the host (21 Dec 23:37, approved) --
// When the host leaves the results screen it tells joined PCs it is transitioning; the joined PC's
// gameflow then loads the same level LOCALLY (NetGameflow step -> rva 0xc8c560, which builds a local
// FURL at rva 0xc8c679 and Browses to it), ends up offline, and shows the main menu + "session lost".
// The Lua mod calls da_follow_arm on a joined PC when that message arrives on the results screen. The
// next local URL built at that call site (within 20 s, once) gets the join address's host and port, so
// the PC's own loading screen covers the host's re-host while the mod retries the connection.
// How: the call at rva 0xc8c679 (call FURL::FURL(const TCHAR*)) is pointed - in memory only - at a
// small jump near the game image that leads to follow_urlctor below, which calls the real constructor
// first. Code bytes at the call site, the constructor and the game's allocator are checked before
// anything is changed; any mismatch -> nothing is patched. Result word in followarm.txt (armed /
// refused / error), lines in DASplitView.log.
#define RVA_URLCTOR_CALL 0xc8c679  // call FURL::FURL(const TCHAR*) inside the gameflow's local level load
#define RVA_URLCTOR      0x2bb0510 // FURL::FURL(const TCHAR* LocalFilename)
#define RVA_GMALLOC      0xc46500  // FMemory::Malloc(size, alignment) wrapper (xor edx,edx; jmp)
static const unsigned char SIG_URLCTOR[] = {0x48,0x89,0x5C,0x24,0x08};
static const unsigned char SIG_GMALLOC[] = {0x33,0xD2,0xE9};
typedef void *(*UrlCtor_t)(void *url, const wchar_t *text);
typedef void *(*GMalloc_t)(unsigned long long size, unsigned int align);
static UrlCtor_t g_urlCtor; static GMalloc_t g_gmalloc;
static int g_followPatched = 0, g_followUsed = 0;
static unsigned long long g_followArmedAt = 0;
static wchar_t g_followHost[64]; static int g_followPort = 7777;
static void followResult(const char *word) {
  char path[MAX_PATH]; snprintf(path, sizeof path, "%sfollowarm.txt", g_dir);
  FILE *f = fopen(path, "w"); if (f) { fputs(word, f); fclose(f); }
}
static void *follow_urlctor(void *url, const wchar_t *text) {
  void *r = g_urlCtor(url, text);
  if (g_followArmedAt && !g_followUsed) {
    if (GetTickCount64() - g_followArmedAt > 20000) { g_followArmedAt = 0; dlog("[follow] armed too long ago - not redirecting"); return r; }
    g_followUsed = 1; g_followArmedAt = 0;
    size_t n = wcslen(g_followHost) + 1;
    wchar_t *buf = (wchar_t *)g_gmalloc(n * sizeof(wchar_t), 0);
    if (!buf) { dlog("[follow] allocation failed - not redirecting"); return r; }
    memcpy(buf, g_followHost, n * sizeof(wchar_t));
    unsigned char *u = (unsigned char *)url;
    *(wchar_t **)(u + 0x10) = buf;            // FURL.Host (FString data) - the old one, if any, is left (tiny leak)
    *(int *)(u + 0x18) = (int)n; *(int *)(u + 0x1c) = (int)n;
    *(int *)(u + 0x20) = g_followPort;        // FURL.Port
    dlog("[follow] own camp load redirected to %ls:%d", g_followHost, g_followPort);
  }
  return r;
}
static void *nearAlloc(unsigned char *base) {
  SYSTEM_INFO si; GetSystemInfo(&si);
  unsigned long long gran = si.dwAllocationGranularity;
  unsigned long long start = ((unsigned long long)base & ~(gran - 1)) - gran;
  for (unsigned long long a = start; a > (unsigned long long)base - 0x70000000ULL; a -= gran) {
    void *p = VirtualAlloc((void *)a, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    if (p) return p;
  }
  return NULL;
}
static int followPatch(void) {
  if (g_followPatched) return 1;
  unsigned char *base = (unsigned char *)GetModuleHandleA(NULL);
  unsigned char site[8];
  if (!safeRead(base + RVA_URLCTOR_CALL, site, sizeof site)) { dlog("[follow] call site unreadable"); return 0; }
  int rel = *(int *)(site + 1);
  unsigned char *target = base + RVA_URLCTOR_CALL + 5 + rel;
  if (site[0] != 0xE8 || site[5] != 0x48 || site[6] != 0x8B || site[7] != 0x0D || target != base + RVA_URLCTOR) {
    char hex[40] = ""; for (int i = 0; i < 8; i++) snprintf(hex + i * 3, sizeof hex - i * 3, "%02x ", site[i]);
    dlog("[follow] call site differs (%s) - different game build? not patching", hex); return 0;
  }
  if (!sigOk(base, RVA_URLCTOR, SIG_URLCTOR, sizeof SIG_URLCTOR, "FURL ctor") ||
      !sigOk(base, RVA_GMALLOC, SIG_GMALLOC, sizeof SIG_GMALLOC, "Malloc")) return 0;
  unsigned char *tramp = (unsigned char *)nearAlloc(base);
  if (!tramp) { dlog("[follow] no memory near the game image - not patching"); return 0; }
  long long dist = (long long)(tramp - (base + RVA_URLCTOR_CALL + 5));
  if (dist > 0x7fffffffLL || dist < -0x80000000LL) { dlog("[follow] jump too far - not patching"); return 0; }
  tramp[0] = 0xFF; tramp[1] = 0x25; *(int *)(tramp + 2) = 0;             // jmp [rip+0]
  *(void **)(tramp + 6) = (void *)follow_urlctor;
  FlushInstructionCache(GetCurrentProcess(), tramp, 14);
  g_urlCtor = (UrlCtor_t)(base + RVA_URLCTOR);
  g_gmalloc = (GMalloc_t)(base + RVA_GMALLOC);
  DWORD old;
  if (!VirtualProtect(base + RVA_URLCTOR_CALL + 1, 4, PAGE_EXECUTE_READWRITE, &old)) { dlog("[follow] can't unprotect the call site"); return 0; }
  *(int *)(base + RVA_URLCTOR_CALL + 1) = (int)dist;
  VirtualProtect(base + RVA_URLCTOR_CALL + 1, 4, old, &old);
  FlushInstructionCache(GetCurrentProcess(), base + RVA_URLCTOR_CALL, 5);
  g_followPatched = 1;
  dlog("[follow] call site patched (rva 0x%x -> jump at %p)", RVA_URLCTOR_CALL, tramp);
  return 1;
}
__declspec(dllexport) int da_follow_arm(void *L) {
  (void)L;
  char path[MAX_PATH], line[128] = "";
  snprintf(path, sizeof path, "%sjoin_address.txt", g_dir);
  FILE *f = fopen(path, "r");
  if (!f || !fgets(line, sizeof line, f)) { if (f) fclose(f); dlog("[follow] join_address.txt missing"); followResult("error"); return 0; }
  fclose(f);
  char host[64] = ""; int port = 7777;
  char *c = line; while (*c == ' ' || *c == '\t') c++;
  int i = 0; while (*c && *c != ':' && *c != '\r' && *c != '\n' && *c != ' ' && i < 63) host[i++] = *c++;
  host[i] = 0;
  if (*c == ':') port = atoi(c + 1);
  if (!host[0] || port <= 0 || port > 65535) { dlog("[follow] bad join address '%s'", line); followResult("error"); return 0; }
  if (!followPatch()) { followResult("refused"); return 0; }
  MultiByteToWideChar(CP_ACP, 0, host, -1, g_followHost, 64);
  g_followPort = port; g_followUsed = 0; g_followArmedAt = GetTickCount64();
  dlog("[follow] armed: the next own camp load (within 20 s) goes to %s:%d", host, port);
  followResult("armed");
  return 0;
}

// ---- LAN discovery (22 Dec 00:29, approved) ------------------------------------------------------
// Host side: while beacon.txt exists next to this DLL (the Lua mod writes it while this PC hosts a
// public game in camp, and deletes it otherwise), a background thread broadcasts its one line
// ("DATOOLS1|<port>|<name>") on UDP port 7787 every 2 s - to 255.255.255.255 and to each network
// adapter's own broadcast address. Joiner side: da_discover starts a short listener (3 s) on UDP 7787
// that writes every distinct host heard to lan_hosts.txt as "<ip>|<port>|<name>" lines, then
// "done". Nothing here touches the game; plain sockets only. Store-independent.
#define DISCOVERY_PORT 7787
static volatile LONG g_beaconRunning = 0, g_discoverRunning = 0;
static void sendBeacon(SOCKET s, const char *msg) {
  struct sockaddr_in to; memset(&to, 0, sizeof to);
  to.sin_family = AF_INET; to.sin_port = htons(DISCOVERY_PORT);
  to.sin_addr.s_addr = INADDR_BROADCAST;
  sendto(s, msg, (int)strlen(msg), 0, (struct sockaddr *)&to, sizeof to);
  ULONG size = 0;
  if (GetAdaptersInfo(NULL, &size) != ERROR_BUFFER_OVERFLOW || !size) return;
  IP_ADAPTER_INFO *ai = (IP_ADAPTER_INFO *)malloc(size);
  if (ai && GetAdaptersInfo(ai, &size) == NO_ERROR) {
    for (IP_ADAPTER_INFO *a = ai; a; a = a->Next) {
      for (IP_ADDR_STRING *ip = &a->IpAddressList; ip; ip = ip->Next) {
        unsigned long addr = inet_addr(ip->IpAddress.String), mask = inet_addr(ip->IpMask.String);
        if (!addr || addr == INADDR_NONE || !mask) continue;
        to.sin_addr.s_addr = addr | ~mask;
        sendto(s, msg, (int)strlen(msg), 0, (struct sockaddr *)&to, sizeof to);
      }
    }
  }
  free(ai);
}
static DWORD WINAPI beaconThread(LPVOID p) {
  (void)p;
  WSADATA w; WSAStartup(MAKEWORD(2, 2), &w);
  SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  BOOL on = TRUE; setsockopt(s, SOL_SOCKET, SO_BROADCAST, (const char *)&on, sizeof on);
  char path[MAX_PATH]; snprintf(path, sizeof path, "%sbeacon.txt", g_dir);
  int wasOn = -1;
  for (;;) {
    char line[200] = "";
    FILE *f = fopen(path, "r");
    if (f) { if (!fgets(line, sizeof line, f)) line[0] = 0; fclose(f); }
    size_t n = strlen(line); while (n && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0;
    int nowOn = n > 0 && strncmp(line, "DATOOLS1|", 9) == 0;
    if (nowOn != wasOn) { dlog("[lan] announcing this game on the network: %s%s", nowOn ? "on - " : "off", nowOn ? line : ""); wasOn = nowOn; }
    if (nowOn && s != INVALID_SOCKET) sendBeacon(s, line);
    Sleep(2000);
  }
  return 0;
}
static DWORD WINAPI discoverThread(LPVOID p) {
  int ms = (int)(INT_PTR)p;
  char path[MAX_PATH]; snprintf(path, sizeof path, "%slan_hosts.txt", g_dir);
  FILE *o = fopen(path, "w");
  WSADATA w; WSAStartup(MAKEWORD(2, 2), &w);
  SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  BOOL on = TRUE; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char *)&on, sizeof on);
  struct sockaddr_in me; memset(&me, 0, sizeof me);
  me.sin_family = AF_INET; me.sin_port = htons(DISCOVERY_PORT); me.sin_addr.s_addr = INADDR_ANY;
  int found = 0;
  if (s == INVALID_SOCKET || bind(s, (struct sockaddr *)&me, sizeof me) != 0) {
    dlog("[lan] can't listen on UDP %d (error %d)", DISCOVERY_PORT, WSAGetLastError());
    if (o) fputs("error\n", o);
  } else {
    DWORD timeout = 250; setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, (const char *)&timeout, sizeof timeout);
    char seen[16][32]; int nseen = 0;
    ULONGLONG end = GetTickCount64() + (ULONGLONG)ms;
    while (GetTickCount64() < end) {
      char buf[256]; struct sockaddr_in from; int fl = sizeof from;
      int r = recvfrom(s, buf, sizeof buf - 1, 0, (struct sockaddr *)&from, &fl);
      if (r <= 9) continue;
      buf[r] = 0;
      if (strncmp(buf, "DATOOLS1|", 9) != 0) continue;
      char ip[32]; snprintf(ip, sizeof ip, "%s", inet_ntoa(from.sin_addr));
      int dup = 0; for (int i = 0; i < nseen; i++) if (!strcmp(seen[i], ip)) dup = 1;
      if (dup || nseen >= 16) continue;
      snprintf(seen[nseen++], 32, "%s", ip);
      int port = atoi(buf + 9);
      const char *name = strchr(buf + 9, '|'); name = name ? name + 1 : "?";
      if (o) { fprintf(o, "%s|%d|%s\n", ip, port, name); fflush(o); }
      dlog("[lan] found a game: %s:%d '%s'", ip, port, name);
      found++;
    }
    closesocket(s);
  }
  if (o) { fputs("done\n", o); fclose(o); }
  dlog("[lan] look for games finished: %d found", found);
  InterlockedExchange(&g_discoverRunning, 0);
  return 0;
}
__declspec(dllexport) int da_beacon_on(void *L) {   // start the announcer thread once; beacon.txt decides on/off
  (void)L;
  if (InterlockedCompareExchange(&g_beaconRunning, 1, 0) == 0) {
    HANDLE t = CreateThread(NULL, 0, beaconThread, NULL, 0, NULL); if (t) CloseHandle(t);
    dlog("[lan] announcer ready (follows beacon.txt)");
  }
  return 0;
}
__declspec(dllexport) int da_discover(void *L) {    // look for games for 3 s in the background
  (void)L;
  if (InterlockedCompareExchange(&g_discoverRunning, 1, 0) != 0) return 0;
  char path[MAX_PATH]; snprintf(path, sizeof path, "%slan_hosts.txt", g_dir); DeleteFileA(path);
  HANDLE t = CreateThread(NULL, 0, discoverThread, (LPVOID)(INT_PTR)3000, 0, NULL); if (t) CloseHandle(t);
  return 0;
}

// ---- WebRTC bridge launcher (23 Dec 2026) -------------------------------------------------------
// da_bridge_start: reads one line from bridge_cmd.txt next to this DLL ("host ABCD" / "join ABCD") and starts
// bridge\DABridge.exe with those arguments plus --parent <this game's pid>, hidden (no console window). The
// bridge exits by itself when the game closes. If a bridge this DLL started is still running with the same
// line, nothing happens; with a different line, the old one is stopped first. da_bridge_stop ends it.
static HANDLE g_bridgeProc = NULL;
static char g_bridgeLine[128] = "";
static void bridgeStop(const char *why) {
  if (g_bridgeProc) {
    if (WaitForSingleObject(g_bridgeProc, 0) == WAIT_TIMEOUT) { TerminateProcess(g_bridgeProc, 0); dlog("[bridge] stopped (%s)", why); }
    CloseHandle(g_bridgeProc); g_bridgeProc = NULL;
  }
  g_bridgeLine[0] = 0;
}
__declspec(dllexport) int da_bridge_start(void *L) {
  (void)L;
  char cmdFile[MAX_PATH], line[128] = "";
  snprintf(cmdFile, sizeof cmdFile, "%sbridge_cmd.txt", g_dir);
  FILE *f = fopen(cmdFile, "r");
  if (!f) { dlog("[bridge] no bridge_cmd.txt"); return 0; }
  if (!fgets(line, sizeof line, f)) line[0] = 0;
  fclose(f);
  trimLine(line);
  for (char *c = line; *c; c++) if (!((*c >= 'A' && *c <= 'Z') || (*c >= 'a' && *c <= 'z') || *c == ' ')) { dlog("[bridge] refused odd command line"); return 0; }
  if (g_bridgeProc && WaitForSingleObject(g_bridgeProc, 0) == WAIT_TIMEOUT && strcmp(line, g_bridgeLine) == 0) return 0;  // already running
  bridgeStop("new command");
  char exe[MAX_PATH], wd[MAX_PATH], cmd[512];
  snprintf(wd, sizeof wd, "%sbridge", g_dir);
  snprintf(exe, sizeof exe, "%sbridge\\DABridge.exe", g_dir);
  if (GetFileAttributesA(exe) == INVALID_FILE_ATTRIBUTES) { dlog("[bridge] %s is missing", exe); return 0; }
  snprintf(cmd, sizeof cmd, "\"%s\" %s --parent %lu", exe, line, GetCurrentProcessId());
  STARTUPINFOA si; PROCESS_INFORMATION pi;
  ZeroMemory(&si, sizeof si); si.cb = sizeof si; ZeroMemory(&pi, sizeof pi);
  if (!CreateProcessA(exe, cmd, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, wd, &si, &pi)) {
    dlog("[bridge] could not start it: error %lu", GetLastError()); return 0;
  }
  CloseHandle(pi.hThread);
  g_bridgeProc = pi.hProcess;
  snprintf(g_bridgeLine, sizeof g_bridgeLine, "%s", line);
  dlog("[bridge] started: %s (process %lu)", line, pi.dwProcessId);
  return 0;
}
__declspec(dllexport) int da_bridge_stop(void *L) { (void)L; bridgeStop("asked by the mod"); return 0; }

// 25 Dec 09:23 (approved): UPDATE CHECK. One HTTPS request to GitHub's public API for the newest release
// of the project (pre-releases included), in the background. Writes "tag|ok" or "|error <n>" to
// update_latest.txt for the mod to compare with its own version. No data is sent beyond the request itself.
#include <winhttp.h>
static DWORD WINAPI updateThread(LPVOID p) {
  (void)p;
  char out[MAX_PATH]; snprintf(out, sizeof out, "%supdate_latest.txt", g_dir);
  char tag[64] = ""; DWORD err = 0;
  HINTERNET s = WinHttpOpen(L"DATools-update-check", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
  HINTERNET c = NULL, r = NULL;
  if (s) { WinHttpSetTimeouts(s, 5000, 5000, 8000, 8000); c = WinHttpConnect(s, L"api.github.com", INTERNET_DEFAULT_HTTPS_PORT, 0); }
  if (c) r = WinHttpOpenRequest(c, L"GET", L"/repos/Cambotz/Dark-Alliance-Resurrection/releases?per_page=1", NULL,
                                WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
  if (r && WinHttpAddRequestHeaders(r, L"Accept: application/vnd.github+json\r\n", (DWORD)-1, WINHTTP_ADDREQ_FLAG_ADD)
        && WinHttpSendRequest(r, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0)
        && WinHttpReceiveResponse(r, NULL)) {
    static char body[65536]; DWORD total = 0, got = 0;
    while (total < sizeof body - 1 && WinHttpReadData(r, body + total, (DWORD)(sizeof body - 1 - total), &got) && got > 0) total += got;
    body[total] = 0;
    char *t = strstr(body, "\"tag_name\"");
    if (t) { t = strchr(t + 10, '"'); if (t) { t++; int i = 0; while (*t && *t != '"' && i < (int)sizeof tag - 1) tag[i++] = *t++; tag[i] = 0; } }
    if (!tag[0]) err = 1;   // no releases yet, or an unexpected answer
  } else err = GetLastError() ? GetLastError() : 2;
  if (r) WinHttpCloseHandle(r);
  if (c) WinHttpCloseHandle(c);
  if (s) WinHttpCloseHandle(s);
  for (char *q = tag; *q; q++) if (!((*q >= '0' && *q <= '9') || (*q >= 'a' && *q <= 'z') || (*q >= 'A' && *q <= 'Z') || *q == '.' || *q == '-' || *q == '_')) *q = '_';
  FILE *f = fopen(out, "w");
  if (f) { if (tag[0]) fprintf(f, "%s|ok\n", tag); else fprintf(f, "|error %lu\n", err); fclose(f); }
  dlog("[update] newest release on GitHub: %s", tag[0] ? tag : "(none)");
  return 0;
}
__declspec(dllexport) int da_update_check(void *L) {
  (void)L;
  static volatile LONG started = 0;
  if (InterlockedExchange(&started, 1)) return 0;   // once per game start
  HANDLE h = CreateThread(NULL, 0, updateThread, NULL, 0, NULL);
  if (h) CloseHandle(h);
  return 0;
}

// 29 Dec: a later retry when the first check failed (no network yet at start-up)
__declspec(dllexport) int da_update_check_again(void *L) {
  (void)L;
  HANDLE h = CreateThread(NULL, 0, updateThread, NULL, 0, NULL);
  if (h) CloseHandle(h);
  return 0;
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD reason, LPVOID r) {
  (void)r;
  if (reason == DLL_PROCESS_ATTACH) {
    DisableThreadLibraryCalls(h);
    // Pin ourselves in memory: the game's vtables will point into this DLL, and UE4SS's Lua frees
    // libraries it loaded when the mod is reloaded (Ctrl+R), which would leave them dangling.
    HMODULE pinned;
    GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_PIN | GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, (LPCSTR)&DllMain, &pinned);
    GetModuleFileNameA(h, g_dir, MAX_PATH);
    char *slash = strrchr(g_dir, '\\'); if (slash) slash[1] = 0; else g_dir[0] = 0;
    readIni();
    install();
    InitializeCriticalSection(&g_lsLock); g_lsLockReady = 1;
    if (g_oneListener) hookListeners();
    HANDLE th = CreateThread(NULL, 0, padThread, NULL, 0, NULL);
    if (th) CloseHandle(th);
    HANDLE tb = CreateThread(NULL, 0, backupThread, NULL, 0, NULL);
    if (tb) CloseHandle(tb);
  }
  return TRUE;
}
