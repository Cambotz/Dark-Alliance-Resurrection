#!/bin/bash
# DATools for Dark Alliance - Steam Deck / Linux uninstaller
# Removes the mod and its Engine.ini lines, puts back any UE4SS that was there before. Saves are not touched.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE="$HOME/.local/share/DATools/install.conf"
LOG="$HOME/DATools Backups/install.log"
mkdir -p "$HOME/DATools Backups"
have() { command -v "$1" >/dev/null 2>&1; }
game_running() {   # the game (Proton runs it as a Windows exe), or its online helper - not shells that merely mention it
  pgrep -a -f 'DarkAlliance-Win64-Shipping|DABridge\.exe' 2>/dev/null | grep -v -E '^[0-9]+ (/[^ ]*/)?(ba|z|da)?sh |grep|pgrep' | grep -q .
}
info()  { if have zenity; then zenity --info --width=520 --title="DATools" --text="$1" 2>/dev/null; elif have kdialog; then kdialog --title "DATools" --msgbox "$1"; else echo -e "\n$1\n"; fi; }
ask()   { if have zenity; then zenity --question --width=520 --title="DATools" --text="$1" 2>/dev/null; elif have kdialog; then kdialog --title "DATools" --yesno "$1"; else echo -e "\n$1"; read -r -p "[y/N] " a; [[ "$a" =~ ^[Yy] ]]; fi; }
log() { echo "$*" | tee -a "$LOG"; }

[ -f "$STATE" ] || { info "DATools doesn't look installed on this Steam Deck (no record in ~/.local/share/DATools). Nothing was changed."; exit 0; }
# shellcheck disable=SC1090
. "$STATE"
W64="$GAME_FOLDER/WindowsNoEditor/CotH/Binaries/Win64"
ask "Remove DATools from:\n\n$GAME_FOLDER\n\nYour saves are not touched." || exit 0
while game_running; do
  ask "Dark Alliance is still running.\n\nClose the game, then choose Yes to try again." || exit 0
done
log "==== DATools uninstall, $(date '+%Y-%m-%d %H:%M:%S'), from $GAME_FOLDER"

rm -rf "$W64/ue4ss/Mods/DATools"
log "Mod folder removed"
INI="$PROTON_FOLDER/pfx/drive_c/users/steamuser/AppData/Local/CotH/Saved/Config/WindowsNoEditor/Engine.ini"
EDIT="$HERE/ini_edit.py"; [ -f "$EDIT" ] || EDIT="$HOME/.local/share/DATools/ini_edit.py"
if [ -f "$INI" ] && [ -f "$EDIT" ]; then python3 "$EDIT" "$INI" remove && log "Engine.ini: DATools settings removed"; fi

if [ "${UE4SS_MODE:-}" = "replaced" ] && [ -f "${UE4SS_BACKUP:-/nonexistent}/UE4SS.dll" ]; then
  cp -f "$UE4SS_BACKUP/dwmapi.dll" "$W64/" 2>/dev/null
  cp -f "$UE4SS_BACKUP/UE4SS.dll" "$UE4SS_BACKUP/UE4SS-settings.ini" "$W64/ue4ss/" 2>/dev/null
  cp -f "$UE4SS_BACKUP/Mods/mods.txt" "$W64/ue4ss/Mods/" 2>/dev/null
  log "The UE4SS that was there before DATools was put back"
else
  rm -f "$W64/ue4ss/Mods/mods.txt"
  rm -rf "$W64/ue4ss/Mods/shared/UEHelpers"
  rmdir "$W64/ue4ss/Mods/shared" "$W64/ue4ss/Mods" 2>/dev/null
  if [ -d "$W64/ue4ss/Mods" ]; then
    log "Other UE4SS mods are installed - UE4SS itself was left in place"
  else
    rm -f "$W64/dwmapi.dll"; rm -rf "$W64/ue4ss"
    log "UE4SS removed"
  fi
fi
rm -f "$STATE"
log "Uninstall finished - saves were not touched"
info "DATools has been removed. Your saves were not touched.\n\nLast step: in Steam, open Dark Alliance > gear > Properties > General and delete the Launch Options line\n(WINEDLLOVERRIDES=\"dwmapi=n,b\" %command%)."
