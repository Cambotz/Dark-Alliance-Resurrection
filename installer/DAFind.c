// DAFind - tiny helper for the DATools installer.
//   DAFind find     prints the Dark Alliance game folder (...\steamapps\common\DarkAlliance) if Steam knows it
//   DAFind running  exit code 1 if the game is running, 0 if not
// Looks in every Steam library listed in libraryfolders.vdf (games on any drive), then common spots.
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <string.h>

static const char *EXE_REL = "\\WindowsNoEditor\\CotH\\Binaries\\Win64\\DarkAlliance-Win64-Shipping.exe";
static int isGame(const char *root) {
  char p[MAX_PATH * 2]; snprintf(p, sizeof p, "%s%s", root, EXE_REL);
  return GetFileAttributesA(p) != INVALID_FILE_ATTRIBUTES;
}
static int tryLib(const char *lib) {   // lib = a Steam library folder
  char root[MAX_PATH * 2];
  snprintf(root, sizeof root, "%s\\steamapps\\common\\DarkAlliance", lib);
  if (isGame(root)) { printf("%s", root); return 1; }
  return 0;
}
static int steamPath(char *out, DWORD n) {
  HKEY k; DWORD t, sz = n;
  if (RegOpenKeyExA(HKEY_CURRENT_USER, "Software\\Valve\\Steam", 0, KEY_READ, &k) == ERROR_SUCCESS) {
    if (RegQueryValueExA(k, "SteamPath", NULL, &t, (BYTE *)out, &sz) == ERROR_SUCCESS) { RegCloseKey(k); return 1; }
    RegCloseKey(k);
  }
  sz = n;
  if (RegOpenKeyExA(HKEY_LOCAL_MACHINE, "SOFTWARE\\WOW6432Node\\Valve\\Steam", 0, KEY_READ, &k) == ERROR_SUCCESS) {
    if (RegQueryValueExA(k, "InstallPath", NULL, &t, (BYTE *)out, &sz) == ERROR_SUCCESS) { RegCloseKey(k); return 1; }
    RegCloseKey(k);
  }
  return 0;
}
static int findGame(void) {
  char sp[MAX_PATH] = "";
  if (steamPath(sp, sizeof sp)) {
    for (char *c = sp; *c; c++) if (*c == '/') *c = '\\';
    if (tryLib(sp)) return 1;
    char vdf[MAX_PATH * 2]; snprintf(vdf, sizeof vdf, "%s\\steamapps\\libraryfolders.vdf", sp);
    FILE *f = fopen(vdf, "r");
    if (f) {
      char line[1024];
      while (fgets(line, sizeof line, f)) {
        char *q = strstr(line, "\"path\"");
        if (!q) continue;
        q = strchr(q + 6, '"'); if (!q) continue; q++;
        char lib[MAX_PATH * 2]; int j = 0;
        for (; *q && *q != '"' && j < (int)sizeof lib - 1; q++) {
          if (*q == '\\' && q[1] == '\\') { lib[j++] = '\\'; q++; } else lib[j++] = *q;
        }
        lib[j] = 0;
        if (tryLib(lib)) { fclose(f); return 1; }
      }
      fclose(f);
    }
  }
  // not in Steam's list: the usual library spots on every drive
  for (char d = 'C'; d <= 'Z'; d++) {
    char lib[64];
    const char *spots[] = { "%c:\\SteamLibrary", "%c:\\Steam", "%c:\\Program Files (x86)\\Steam", "%c:\\Games\\Steam", "%c:\\Games\\SteamLibrary" };
    for (int i = 0; i < 5; i++) { snprintf(lib, sizeof lib, spots[i], d); if (tryLib(lib)) return 1; }
  }
  return 0;
}
static int gameRunning(void) {
  HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (s == INVALID_HANDLE_VALUE) return 0;
  PROCESSENTRY32 e; e.dwSize = sizeof e; int hit = 0;
  if (Process32First(s, &e)) do {
    if (!_stricmp(e.szExeFile, "DarkAlliance-Win64-Shipping.exe") || !_stricmp(e.szExeFile, "DABridge.exe")) hit = 1;
  } while (!hit && Process32Next(s, &e));
  CloseHandle(s);
  return hit;
}
int main(int argc, char **argv) {
  if (argc > 1 && !strcmp(argv[1], "running")) return gameRunning();
  return findGame() ? 0 : 2;
}
