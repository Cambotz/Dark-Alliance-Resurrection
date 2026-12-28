#!/bin/bash
# DATools for Dark Alliance - Steam Deck / Linux installer (EXPERIMENTAL)
# Run in Desktop Mode: double-click "Install DATools", or in Konsole: bash install.sh
# Finds the game in any Steam library (internal or SD card), backs up saves and Engine.ini,
# copies the mod in, adds the Engine.ini lines and shows the Steam launch option to set.
# Undo with uninstall.sh. Log: ~/DATools Backups/install.log
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VER="$(cat "$HERE/VERSION" 2>/dev/null || echo "?")"
APPID=623280
EXE_REL="WindowsNoEditor/CotH/Binaries/Win64/DarkAlliance-Win64-Shipping.exe"
W64_REL="WindowsNoEditor/CotH/Binaries/Win64"
PFX_LOCAL="pfx/drive_c/users/steamuser/AppData/Local/CotH/Saved"
LAUNCH_OPT='WINEDLLOVERRIDES="dwmapi=n,b" %command%'
BK_ROOT="$HOME/DATools Backups"
STATE_DIR="$HOME/.local/share/DATools"
mkdir -p "$BK_ROOT" "$STATE_DIR"
LOG="$BK_ROOT/install.log"
log() { echo "$*" | tee -a "$LOG"; }

# ---- simple dialogs: zenity (SteamOS has it), else kdialog, else the terminal ----
have() { command -v "$1" >/dev/null 2>&1; }
game_running() {   # the game (Proton runs it as a Windows exe), or its online helper - not shells that merely mention it
  pgrep -a -f 'DarkAlliance-Win64-Shipping|DABridge\.exe' 2>/dev/null | grep -v -E '^[0-9]+ (/[^ ]*/)?(ba|z|da)?sh |grep|pgrep' | grep -q .
}
info()  { if have zenity; then zenity --info --width=520 --title="DATools $VER" --text="$1" 2>/dev/null; elif have kdialog; then kdialog --title "DATools $VER" --msgbox "$1"; else echo -e "\n$1\n"; read -r -p "Press Enter..." _; fi; }
error() { if have zenity; then zenity --error --width=520 --title="DATools $VER" --text="$1" 2>/dev/null; elif have kdialog; then kdialog --title "DATools $VER" --error "$1"; else echo -e "\nERROR: $1\n"; read -r -p "Press Enter..." _; fi; }
ask()   { if have zenity; then zenity --question --width=520 --title="DATools $VER" --text="$1" 2>/dev/null; elif have kdialog; then kdialog --title "DATools $VER" --yesno "$1"; else echo -e "\n$1"; read -r -p "[y/N] " a; [[ "$a" =~ ^[Yy] ]]; fi; }
pickdir() { if have zenity; then zenity --file-selection --directory --title="Pick your DarkAlliance game folder" 2>/dev/null; elif have kdialog; then kdialog --getexistingdirectory "$HOME"; else read -r -p "Path to the DarkAlliance folder: " p; echo "$p"; fi; }
fail() { log "STOPPED: $1"; error "$1\n\nNothing was changed. Details: ~/DATools Backups/install.log"; exit 1; }

log "==== DATools $VER Steam Deck install, $(date '+%Y-%m-%d %H:%M:%S')"

ask "<b>DATools for Dark Alliance $VER</b> - EXPERIMENTAL Steam Deck build\n\nAdds online co-op with game codes, home-network play and couch co-op.\n\nBefore changing anything, Setup copies your saves and game settings to ~/DATools Backups.\n\nPlease close the game first.\n\nUnofficial fan mod - not made by or connected with Wizards of the Coast or Tuque Games.\n\nContinue?" || exit 0

# ---- the game must be closed ----
while game_running; do
  ask "Dark Alliance is still running.\n\nClose the game, then choose Yes to try again." || exit 0
done

# ---- find the game in every Steam library (internal storage, SD card, other drives) ----
GAME=""
LIBS=()
for vdf in "$HOME/.local/share/Steam/steamapps/libraryfolders.vdf" "$HOME/.steam/steam/steamapps/libraryfolders.vdf"; do
  [ -f "$vdf" ] || continue
  while IFS= read -r p; do LIBS+=("$p"); done < <(grep -oP '"path"\s*"\K[^"]+' "$vdf")
done
LIBS+=("$HOME/.local/share/Steam" "$HOME/.steam/steam")
for m in /run/media/*/* /run/media/*; do [ -d "$m/steamapps" ] && LIBS+=("$m"); [ -d "$m/SteamLibrary/steamapps" ] && LIBS+=("$m/SteamLibrary"); done
for lib in "${LIBS[@]}"; do
  if [ -f "$lib/steamapps/common/DarkAlliance/$EXE_REL" ]; then GAME="$lib/steamapps/common/DarkAlliance"; break; fi
done
if [ -n "$GAME" ]; then
  ask "Found Dark Alliance here:\n\n$GAME\n\nInstall into this folder?" || GAME=""
fi
if [ -z "$GAME" ]; then
  info "Pick your <b>DarkAlliance</b> game folder (the one that contains WindowsNoEditor).\n\nIn Steam: Dark Alliance > gear > Manage > Browse local files shows it."
  GAME="$(pickdir)"; [ -n "$GAME" ] || exit 0
  [ -f "$GAME/$EXE_REL" ] || { [ -f "$GAME/DarkAlliance/$EXE_REL" ] && GAME="$GAME/DarkAlliance"; }
  [ -f "$GAME/$EXE_REL" ] || fail "That folder doesn't look like Dark Alliance. Pick the DarkAlliance folder - the one that contains WindowsNoEditor."
fi
GAME="$(cd "$GAME" && pwd)"
W64="$GAME/$W64_REL"
LIB="${GAME%/steamapps/common/DarkAlliance}"
log "Game folder: $GAME"

# ---- the game's Proton folder (saves and Engine.ini live inside it) ----
PFX=""
for c in "$LIB/steamapps/compatdata/$APPID" "$HOME/.local/share/Steam/steamapps/compatdata/$APPID" "$HOME/.steam/steam/steamapps/compatdata/$APPID"; do
  [ -d "$c/pfx" ] && { PFX="$c"; break; }
done
[ -n "$PFX" ] || fail "Dark Alliance hasn't been started on this Steam Deck yet, so its settings folder doesn't exist.\n\nStart the game once from Gaming Mode (to the main menu), quit, then run this installer again."
SAVED="$PFX/$PFX_LOCAL"
CFG="$SAVED/Config/WindowsNoEditor"
log "Proton folder: $PFX"

# ---- backup first ----
BK="$BK_ROOT/$(date '+%Y-%m-%d %H.%M.%S')"
mkdir -p "$BK" || fail "Couldn't create the backup folder $BK."
if [ -d "$SAVED/SaveGames" ]; then
  cp -a "$SAVED/SaveGames" "$BK/" || fail "Couldn't back up your saves."
  log "Saves backed up to $BK/SaveGames"
else
  log "No saves yet - nothing to back up"
fi
[ -f "$CFG/Engine.ini" ] && cp -a "$CFG/Engine.ini" "$BK/Engine.ini" && log "Engine.ini backed up"

UEMODE="installed"; UEBK=""
if [ -f "$STATE_DIR/install.conf" ]; then
  # an earlier DATools install: keep its record of what was there before
  # shellcheck disable=SC1091
  . "$STATE_DIR/install.conf"; UEMODE="${UE4SS_MODE:-installed}"; UEBK="${UE4SS_BACKUP:-}"
elif [ -f "$W64/dwmapi.dll" ] || [ -f "$W64/ue4ss/UE4SS.dll" ]; then
  UEMODE="replaced"; UEBK="$BK/ue4ss_before_DATools"
  mkdir -p "$UEBK/Mods"
  cp -a "$W64/dwmapi.dll" "$UEBK/" 2>/dev/null
  cp -a "$W64/ue4ss/UE4SS.dll" "$W64/ue4ss/UE4SS-settings.ini" "$UEBK/" 2>/dev/null
  cp -a "$W64/ue4ss/Mods/mods.txt" "$UEBK/Mods/" 2>/dev/null
  log "An existing UE4SS was found - copied to $UEBK (put back on uninstall)"
fi

# ---- install the files (the player's own DATools settings files are kept) ----
P="$HERE/files/Win64"
mkdir -p "$W64/ue4ss/Mods/DATools/Scripts" "$W64/ue4ss/Mods/DATools/bridge" "$W64/ue4ss/Mods/shared/UEHelpers" || fail "Can't write into the game folder."
cp -f "$P/dwmapi.dll" "$W64/" &&
cp -f "$P/ue4ss/UE4SS.dll" "$P/ue4ss/LICENSE" "$P/ue4ss/UE4SS-settings.ini" "$W64/ue4ss/" &&
{ [ -f "$W64/ue4ss/Mods/mods.txt" ] || cp "$P/ue4ss/Mods/mods.txt" "$W64/ue4ss/Mods/"; } &&
cp -f "$P/ue4ss/Mods/shared/UEHelpers/UEHelpers.lua" "$W64/ue4ss/Mods/shared/UEHelpers/" &&
cp -f "$P/ue4ss/Mods/DATools/DASplitView.dll" "$P/ue4ss/Mods/DATools/enabled.txt" "$HERE/README-SteamDeck.txt" "$HERE/THIRD_PARTY_NOTICES.txt" "$W64/ue4ss/Mods/DATools/" &&
{ [ -f "$W64/ue4ss/Mods/DATools/DASplitView.ini" ] || cp "$P/ue4ss/Mods/DATools/DASplitView.ini" "$W64/ue4ss/Mods/DATools/"; } &&
cp -f "$P/ue4ss/Mods/DATools/Scripts/main.lua" "$P/ue4ss/Mods/DATools/Scripts/seats.lua" "$W64/ue4ss/Mods/DATools/Scripts/" &&
cp -f "$P/ue4ss/Mods/DATools/bridge/DABridge.exe" "$W64/ue4ss/Mods/DATools/bridge/" ||
  fail "Copying the mod files failed part-way. Run uninstall.sh to clean up, or run the installer again."
log "Mod files installed in $W64"

# ---- Engine.ini: add only the lines DATools needs ----
mkdir -p "$CFG"
python3 "$HERE/ini_edit.py" "$CFG/Engine.ini" add || fail "Couldn't update Engine.ini."
log "Engine.ini: DATools settings added ($CFG/Engine.ini)"

# ---- remember what was done, for uninstall.sh ----
cat > "$STATE_DIR/install.conf" <<EOF
GAME_FOLDER="$GAME"
PROTON_FOLDER="$PFX"
UE4SS_MODE="$UEMODE"
UE4SS_BACKUP="$UEBK"
LAST_BACKUP="$BK"
VERSION="$VER"
EOF
cp -f "$HERE/uninstall.sh" "$HERE/ini_edit.py" "$STATE_DIR/" 2>/dev/null
log "Install finished"

printf '%s\n' "$LAUNCH_OPT" > "$HERE/LAUNCH OPTIONS - copy this line.txt"
info "<b>DATools is installed - one more step!</b>\n\nThe game needs this line in its Steam launch options, or the mod won't load:\n\n<tt>$LAUNCH_OPT</tt>\n\n(It's also in the file \"LAUNCH OPTIONS - copy this line.txt\" next to this installer.)\n\n1. In Steam, open Dark Alliance in your Library.\n2. Click the gear icon > Properties.\n3. On the General page, paste the line into Launch Options.\n4. Start the game. The main menu box should say <b>MULTIPLAYER IS BACK!</b>\n\nFull steps and troubleshooting: README-SteamDeck.txt"
exit 0
