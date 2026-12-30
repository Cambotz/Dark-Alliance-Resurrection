; DATools installer (NSIS 3) - 24 Dec 2026
; Build: makensis DATools.nsi   (payload\ = the files that get installed, tools\DAFind.exe = game finder)
Unicode true
SetCompressor /SOLID lzma

!ifndef VER
  !define VER "0.0.0"   ; build.sh passes /DVER=<DATOOLS_VERSION from main.lua>
!endif
!define NAME "DATools for Dark Alliance"
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\DATools"
!define EXE_REL "WindowsNoEditor\CotH\Binaries\Win64\DarkAlliance-Win64-Shipping.exe"
!define W64_REL "WindowsNoEditor\CotH\Binaries\Win64"
!define CFG "$LOCALAPPDATA\CotH\Saved\Config\WindowsNoEditor"

Name "${NAME}"
OutFile "DATools-Setup-${VER}.exe"
RequestExecutionLevel admin
InstallDir ""
BrandingText "DATools ${VER} - unofficial fan mod"
VIProductVersion "${VER}.0"
VIAddVersionKey "ProductName" "${NAME}"
VIAddVersionKey "FileDescription" "DATools installer"
VIAddVersionKey "FileVersion" "${VER}"
VIAddVersionKey "ProductVersion" "${VER}"
VIAddVersionKey "LegalCopyright" "Fan mod - not affiliated with Wizards of the Coast or Tuque Games"

!include MUI2.nsh
!include FileFunc.nsh
!include LogicLib.nsh

Var Win64
Var Backup
Var LogH
Var UEMode      ; "installed" (we put UE4SS there) or "replaced" (one was there; backed up)
Var UEBackup

; ---------------- the Engine.ini lines DATools needs (added on install, removed on uninstall) ----------------
!macro DA_INI_LINES MACRO
  !insertmacro ${MACRO} "NetManager" "ManifestAddress" "$\"http://127.0.0.1:8080/manifest$\""
  !insertmacro ${MACRO} "NetManager" "ServiceAddress" "$\"http://127.0.0.1:8080/api$\""
  !insertmacro ${MACRO} "NetManager" "KeyServiceAddress" "$\"http://127.0.0.1:8080/keys$\""
  !insertmacro ${MACRO} "NetManager" "EntitlementAddress" "$\"http://127.0.0.1:8080/entitlements$\""
  !insertmacro ${MACRO} "NetManager" "LaunchAddress" "$\"http://127.0.0.1:8080/launch$\""
  !insertmacro ${MACRO} "NetManager" "Matchmaker" "quickplay"
  !insertmacro ${MACRO} "ConsoleVariables" "tuqnet.ServersOutOfService" "0"
  !insertmacro ${MACRO} "ConsoleVariables" "tuqnet.UseKeyService" "0"
  !insertmacro ${MACRO} "ConsoleVariables" "net.AllowEncryption" "0"
  !insertmacro ${MACRO} "ConsoleVariables" "n.VerifyPeer" "0"
  !insertmacro ${MACRO} "ConsoleVariables" "OSS.SteamInitServerOnClient" "1"
  !insertmacro ${MACRO} "OnlineSubsystemSteam" "bInitServerOnClient" "true"
  !insertmacro ${MACRO} "/Script/Engine.NetworkSettings" "n.VerifyPeer" "False"
  !insertmacro ${MACRO} "/Script/EngineSettings.GameMapsSettings" "TwoPlayerSplitscreenLayout" "Vertical"
  !insertmacro ${MACRO} "/Script/EngineSettings.GameMapsSettings" "ThreePlayerSplitscreenLayout" "FavorTop"
!macroend
!macro DA_INI_WRITE SEC KEY VAL
  WriteINIStr "${CFG}\Engine.ini" "${SEC}" "${KEY}" "${VAL}"
!macroend
!macro DA_INI_DELETE SEC KEY VAL
  DeleteINIStr "${CFG}\Engine.ini" "${SEC}" "${KEY}"
!macroend

!macro LOG TEXT
  ${If} $LogH != ""
    FileWrite $LogH "${TEXT}$\r$\n"
  ${EndIf}
  DetailPrint "${TEXT}"
!macroend

; ---------------- pages ----------------
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TITLE "DATools for Dark Alliance ${VER}"
!define MUI_WELCOMEPAGE_TEXT "Co-op for Dungeons & Dragons: Dark Alliance (2021), back again:$\r$\n$\r$\n  - online play with friends using a 4-letter code$\r$\n  - play over your home network$\r$\n  - couch co-op split-screen on one PC$\r$\n$\r$\nBefore changing anything, Setup copies your saves and game settings to Documents\DATools Backups.$\r$\n$\r$\nPlease close the game and Steam's game window before you continue.$\r$\n$\r$\nAn unofficial fan mod - not made by or connected with Wizards of the Coast or Tuque Games."
!insertmacro MUI_PAGE_WELCOME
!define MUI_COMPONENTSPAGE_SMALLDESC
!insertmacro MUI_PAGE_COMPONENTS
!define MUI_DIRECTORYPAGE_TEXT_TOP "Setup found the folder below if Steam knows where the game is - on any drive.$\r$\n$\r$\nIf it is empty or wrong, click Browse and pick your DarkAlliance folder (the one that contains WindowsNoEditor). In Steam: right-click the game > Manage > Browse local files shows it."
!define MUI_DIRECTORYPAGE_TEXT_DESTINATION "Dark Alliance game folder"
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE DirLeave
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_TITLE "DATools is installed"
!define MUI_FINISHPAGE_TEXT "Start Dark Alliance as usual from Steam.$\r$\n$\r$\nHost: in camp, open the session menu and choose HOST GAME - the card shows your 4-letter code.$\r$\nJoin: main menu > QUICK PLAY > JOIN GAME, type the host's code, CONNECT.$\r$\nCouch co-op: plug in a second controller and use the couch co-op button on the main menu.$\r$\n$\r$\nEveryone you play with needs this same version of DATools."
!define MUI_FINISHPAGE_SHOWREADME "$Win64\ue4ss\Mods\DATools\README.txt"
!define MUI_FINISHPAGE_SHOWREADME_TEXT "Open the readme"
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

; ---------------- helpers ----------------
Function GameRunningCheck
  retry:
  nsExec::Exec '"$PLUGINSDIR\DAFind.exe" running'
  Pop $0
  ${If} $0 == 1
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "Dark Alliance (or its DATools helper) is still running.$\r$\n$\r$\nPlease close the game, then click Retry." IDRETRY retry
    Abort
  ${EndIf}
FunctionEnd

Function .onInit
  InitPluginsDir
  File /oname=$PLUGINSDIR\DAFind.exe "tools\DAFind.exe"
  ; a previous DATools install knows the folder; otherwise ask Steam (all libraries, any drive)
  ReadRegStr $0 HKLM "${UNKEY}" "GameFolder"
  ${If} $0 != ""
  ${AndIf} ${FileExists} "$0\${EXE_REL}"
    StrCpy $INSTDIR $0
  ${Else}
    nsExec::ExecToStack '"$PLUGINSDIR\DAFind.exe" find'
    Pop $0
    Pop $1
    ${If} $0 == 0
      StrCpy $INSTDIR $1
    ${EndIf}
  ${EndIf}
FunctionEnd

Function DirLeave
  ; accept the game folder, or a folder inside it / just above it, and tidy it to the game folder
  ${If} ${FileExists} "$INSTDIR\${EXE_REL}"
    ; fine
  ${ElseIf} ${FileExists} "$INSTDIR\DarkAlliance\${EXE_REL}"
    StrCpy $INSTDIR "$INSTDIR\DarkAlliance"
  ${ElseIf} ${FileExists} "$INSTDIR\CotH\Binaries\Win64\DarkAlliance-Win64-Shipping.exe"
    ${GetParent} "$INSTDIR" $INSTDIR
  ${ElseIf} ${FileExists} "$INSTDIR\DarkAlliance-Win64-Shipping.exe"
    ${GetParent} "$INSTDIR" $0
    ${GetParent} "$0" $0
    ${GetParent} "$0" $0
    ${GetParent} "$0" $INSTDIR
  ${Else}
    MessageBox MB_OK|MB_ICONEXCLAMATION "That folder doesn't look like Dark Alliance.$\r$\n$\r$\nPick the DarkAlliance folder - the one that contains WindowsNoEditor.$\r$\n(In Steam: right-click the game > Manage > Browse local files.)"
    Abort
  ${EndIf}
  StrCpy $Win64 "$INSTDIR\${W64_REL}"
  Call GameRunningCheck
FunctionEnd

; ---------------- install ----------------
Section "-Backup" SecBackup
  ${GetTime} "" "L" $0 $1 $2 $3 $4 $5 $6
  StrCpy $Backup "$DOCUMENTS\DATools Backups\$2-$1-$0 $4.$5.$6"
  CreateDirectory "$Backup"
  FileOpen $LogH "$DOCUMENTS\DATools Backups\install.log" a
  FileSeek $LogH 0 END
  !insertmacro LOG "==== DATools ${VER} install, $2-$1-$0 $4:$5:$6"
  !insertmacro LOG "Game folder: $INSTDIR"
  !insertmacro LOG "Backup folder: $Backup"
  ClearErrors
  ${If} ${FileExists} "$LOCALAPPDATA\CotH\Saved\SaveGames\*.*"
    CopyFiles /SILENT "$LOCALAPPDATA\CotH\Saved\SaveGames" "$Backup"
    ${If} ${Errors}
      !insertmacro LOG "Saves could not be backed up - stopping, nothing was changed"
      MessageBox MB_OK|MB_ICONSTOP "Setup could not back up your saves, so it stopped without changing anything.$\r$\n$\r$\nSee Documents\DATools Backups\install.log."
      FileClose $LogH
      Abort
    ${EndIf}
    !insertmacro LOG "Saves backed up"
  ${Else}
    !insertmacro LOG "No saves yet (the game hasn't been played on this account) - nothing to back up"
  ${EndIf}
  ${If} ${FileExists} "${CFG}\Engine.ini"
    CopyFiles /SILENT "${CFG}\Engine.ini" "$Backup\Engine.ini"
    !insertmacro LOG "Engine.ini backed up"
  ${EndIf}
  ; a mod loader that wasn't put there by DATools: keep a copy so uninstall can put it back
  ReadRegStr $UEMode HKLM "${UNKEY}" "UE4SSMode"
  ReadRegStr $UEBackup HKLM "${UNKEY}" "UE4SSBackup"
  ${If} $UEMode == ""
    ${If} ${FileExists} "$Win64\dwmapi.dll"
    ${OrIf} ${FileExists} "$Win64\ue4ss\UE4SS.dll"
      StrCpy $UEMode "replaced"
      StrCpy $UEBackup "$Backup\ue4ss_before_DATools"
      CreateDirectory "$UEBackup\Mods"
      CopyFiles /SILENT "$Win64\dwmapi.dll" "$UEBackup"
      CopyFiles /SILENT "$Win64\ue4ss\UE4SS.dll" "$UEBackup"
      CopyFiles /SILENT "$Win64\ue4ss\UE4SS-settings.ini" "$UEBackup"
      CopyFiles /SILENT "$Win64\ue4ss\Mods\mods.txt" "$UEBackup\Mods"
      !insertmacro LOG "An existing UE4SS was found - copied to $UEBackup (put back on uninstall)"
    ${Else}
      StrCpy $UEMode "installed"
    ${EndIf}
  ${EndIf}
SectionEnd

Section "DATools mod (required)" SecMain
  SectionIn RO
  SetOverwrite on
  SetOutPath "$Win64"
  File "payload\Win64\dwmapi.dll"
  SetOutPath "$Win64\ue4ss"
  File "payload\Win64\ue4ss\UE4SS.dll"
  File "payload\Win64\ue4ss\LICENSE"
  File "payload\Win64\ue4ss\UE4SS-settings.ini"
  SetOutPath "$Win64\ue4ss\Mods"
  ${IfNot} ${FileExists} "$Win64\ue4ss\Mods\mods.txt"
    File "payload\Win64\ue4ss\Mods\mods.txt"
  ${EndIf}
  SetOutPath "$Win64\ue4ss\Mods\shared\UEHelpers"
  File "payload\Win64\ue4ss\Mods\shared\UEHelpers\UEHelpers.lua"
  SetOutPath "$Win64\ue4ss\Mods\DATools"
  File "payload\Win64\ue4ss\Mods\DATools\DASplitView.dll"
  ${IfNot} ${FileExists} "$Win64\ue4ss\Mods\DATools\DASplitView.ini"
    File "payload\Win64\ue4ss\Mods\DATools\DASplitView.ini"
  ${EndIf}
  File "payload\Win64\ue4ss\Mods\DATools\enabled.txt"
  File "payload\README.txt"
  File "payload\THIRD_PARTY_NOTICES.txt"
  SetOutPath "$Win64\ue4ss\Mods\DATools\Scripts"
  File "payload\Win64\ue4ss\Mods\DATools\Scripts\main.lua"
  File "payload\Win64\ue4ss\Mods\DATools\Scripts\seats.lua"
  SetOutPath "$Win64\ue4ss\Mods\DATools\bridge"
  File "payload\Win64\ue4ss\Mods\DATools\bridge\DABridge.exe"
  !insertmacro LOG "Mod files installed in $Win64"

  CreateDirectory "${CFG}"
  !insertmacro DA_INI_LINES DA_INI_WRITE
  !insertmacro LOG "Engine.ini: DATools settings added (${CFG}\Engine.ini)"

  WriteUninstaller "$Win64\ue4ss\Mods\DATools\Uninstall DATools.exe"
  WriteRegStr HKLM "${UNKEY}" "DisplayName" "${NAME}"
  WriteRegStr HKLM "${UNKEY}" "DisplayVersion" "${VER}"
  WriteRegStr HKLM "${UNKEY}" "Publisher" "DATools (fan mod)"
  WriteRegStr HKLM "${UNKEY}" "DisplayIcon" "$INSTDIR\${EXE_REL}"
  WriteRegStr HKLM "${UNKEY}" "InstallLocation" "$Win64\ue4ss\Mods\DATools"
  WriteRegStr HKLM "${UNKEY}" "UninstallString" '"$Win64\ue4ss\Mods\DATools\Uninstall DATools.exe"'
  WriteRegDWORD HKLM "${UNKEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNKEY}" "NoRepair" 1
  WriteRegDWORD HKLM "${UNKEY}" "EstimatedSize" 27000
  WriteRegStr HKLM "${UNKEY}" "GameFolder" "$INSTDIR"
  WriteRegStr HKLM "${UNKEY}" "UE4SSMode" "$UEMode"
  WriteRegStr HKLM "${UNKEY}" "UE4SSBackup" "$UEBackup"
  WriteRegStr HKLM "${UNKEY}" "LastBackup" "$Backup"
  !insertmacro LOG "Uninstaller added to Windows' installed apps"
SectionEnd

Section "Allow DATools through Windows Firewall (recommended)" SecFirewall
  nsExec::Exec 'netsh advfirewall firewall delete rule name="DATools - online helper"'
  nsExec::Exec 'netsh advfirewall firewall delete rule name="DATools - Dark Alliance LAN host"'
  nsExec::Exec 'netsh advfirewall firewall add rule name="DATools - online helper" dir=in action=allow protocol=UDP profile=private,public program="$Win64\ue4ss\Mods\DATools\bridge\DABridge.exe" enable=yes'
  Pop $0
  nsExec::Exec 'netsh advfirewall firewall add rule name="DATools - Dark Alliance LAN host" dir=in action=allow protocol=UDP profile=private,public program="$INSTDIR\${EXE_REL}" enable=yes'
  Pop $1
  WriteRegDWORD HKLM "${UNKEY}" "Firewall" 1
  !insertmacro LOG "Firewall rules added (online helper: $0, LAN host: $1; 0 = ok)"
SectionEnd

Section "-Finish"
  !insertmacro LOG "Install finished"
  FileClose $LogH
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecMain} "The co-op mod, the UE4SS mod loader it runs on, and the online helper. Adds a few network and split-screen lines to the game's Engine.ini."
  !insertmacro MUI_DESCRIPTION_TEXT ${SecFirewall} "Lets friends reach your game when you host, so Windows doesn't ask the first time. Allows incoming UDP for the DATools online helper and for Dark Alliance itself, on home and public networks (Windows often marks Wi-Fi and VPNs such as Radmin as 'public'). Removed again on uninstall."
!insertmacro MUI_FUNCTION_DESCRIPTION_END

; ---------------- uninstall ----------------
Function un.onInit
  InitPluginsDir
  File /oname=$PLUGINSDIR\DAFind.exe "tools\DAFind.exe"
  retry:
  nsExec::Exec '"$PLUGINSDIR\DAFind.exe" running'
  Pop $0
  ${If} $0 == 1
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "Dark Alliance (or its DATools helper) is still running.$\r$\n$\r$\nPlease close the game, then click Retry." IDRETRY retry
    Abort
  ${EndIf}
FunctionEnd

Section "Uninstall"
  ReadRegStr $INSTDIR HKLM "${UNKEY}" "GameFolder"
  ReadRegStr $UEMode HKLM "${UNKEY}" "UE4SSMode"
  ReadRegStr $UEBackup HKLM "${UNKEY}" "UE4SSBackup"
  ReadRegDWORD $0 HKLM "${UNKEY}" "Firewall"
  ${If} $INSTDIR == ""
    MessageBox MB_OK|MB_ICONSTOP "DATools can't find where it was installed (its record in Windows is missing). Nothing was removed."
    Abort
  ${EndIf}
  StrCpy $Win64 "$INSTDIR\${W64_REL}"
  FileOpen $LogH "$DOCUMENTS\DATools Backups\install.log" a
  FileSeek $LogH 0 END
  !insertmacro LOG "==== DATools uninstall from $INSTDIR"

  RMDir /r "$Win64\ue4ss\Mods\DATools"
  !insertmacro LOG "Mod folder removed"
  !insertmacro DA_INI_LINES DA_INI_DELETE
  !insertmacro LOG "Engine.ini: DATools settings removed"
  ${If} $0 == 1
    nsExec::Exec 'netsh advfirewall firewall delete rule name="DATools - online helper"'
    nsExec::Exec 'netsh advfirewall firewall delete rule name="DATools - Dark Alliance LAN host"'
    !insertmacro LOG "Firewall rules removed"
  ${EndIf}

  ${If} $UEMode == "replaced"
  ${AndIf} ${FileExists} "$UEBackup\UE4SS.dll"
    CopyFiles /SILENT "$UEBackup\dwmapi.dll" "$Win64"
    CopyFiles /SILENT "$UEBackup\UE4SS.dll" "$Win64\ue4ss"
    CopyFiles /SILENT "$UEBackup\UE4SS-settings.ini" "$Win64\ue4ss"
    CopyFiles /SILENT "$UEBackup\Mods\mods.txt" "$Win64\ue4ss\Mods"
    !insertmacro LOG "The UE4SS that was there before DATools was put back"
  ${Else}
    ; UE4SS was installed by DATools: remove it, unless other mods were added to it since
    Delete "$Win64\ue4ss\Mods\mods.txt"
    RMDir /r "$Win64\ue4ss\Mods\shared\UEHelpers"
    RMDir "$Win64\ue4ss\Mods\shared"
    RMDir "$Win64\ue4ss\Mods"
    ${If} ${FileExists} "$Win64\ue4ss\Mods\*.*"
      !insertmacro LOG "Other UE4SS mods are installed - UE4SS itself was left in place"
    ${Else}
      Delete "$Win64\dwmapi.dll"
      RMDir /r "$Win64\ue4ss"
      !insertmacro LOG "UE4SS removed"
    ${EndIf}
  ${EndIf}
  DeleteRegKey HKLM "${UNKEY}"
  !insertmacro LOG "Uninstall finished - your saves were not touched"
  FileClose $LogH
SectionEnd
