DATools for Dark Alliance - STEAM DECK BUILD (EXPERIMENTAL)
==========================================================

This is the same mod as the Windows version, packaged for the Steam Deck (and other Linux PCs running
the Steam version of the game through Proton). It hasn't been tested on a Steam Deck yet - if you try it,
please report back, working or not (see "Reporting" at the bottom).

You need: the Steam version of Dungeons & Dragons: Dark Alliance, started at least once on this Deck.
Everyone you play with needs the same DATools version (Windows and Steam Deck players can play together).


INSTALL (about 5 minutes)
-------------------------
1. Switch to Desktop Mode: press the STEAM button > Power > Switch to Desktop.

2. Download DATools-SteamDeck-<version>.zip from the GitHub Releases page into Downloads.
   Open Downloads in the file manager (Dolphin), right-click the zip > Extract > Extract archive here.

3. Close the game if it's running. Open the extracted folder and double-click "Install DATools".
   - If it asks how to open it, or nothing happens: right-click "install.sh" > Run In Konsole
     (or open Konsole in this folder and type:  bash install.sh )
   - It finds the game on internal storage or your SD card. If not, it lets you pick the folder.
   - It backs up your saves and settings to  ~/DATools Backups  before changing anything.

4. SET THE LAUNCH OPTION - the mod will NOT load without this:
   a. Open Steam > Library > Dungeons & Dragons: Dark Alliance.
   b. Click the gear icon (or right-click the game) > Properties.
   c. On the General page, find "Launch Options" and paste exactly this line:

          WINEDLLOVERRIDES="dwmapi=n,b" %command%

      It's also saved in "LAUNCH OPTIONS - copy this line.txt" in the extracted folder, so you can open
      that file, select the line and copy it (Ctrl+C), then paste it in Steam (Ctrl+V).
   d. Close the Properties window. (You can do this step in Gaming Mode too: select the game, press the
      gear > Properties > General > Launch Options, and type the line with the on-screen keyboard.)

5. Switch back to Gaming Mode (double-click "Return to Gaming Mode" on the desktop) and start the game.
   The main menu box should say MULTIPLAYER IS BACK! with the version. If it does, the mod is running.

Leave the Proton version on the default (Steam picks it). If the mod doesn't load, try Properties >
Compatibility > "Force the use of a specific Steam Play compatibility tool" > Proton Experimental.


PLAYING
-------
Host:  in camp, open the session menu > HOST GAME. The card shows your 4-letter code.
Join:  main menu > QUICK PLAY > JOIN GAME, type the host's code (on-screen keyboard: STEAM + X), CONNECT.
Same home network: the other PC's or Deck's QUICK PLAY finds your game by itself, or type the code.
Couch co-op: connect a second controller (Bluetooth or USB-C dock) and use COUCH CO-OP on the main menu.
  The Deck's own controls are player 1. On the Deck's small screen split-screen is cramped - a TV through
  a dock works best.


IF IT DOESN'T WORK
------------------
- No "MULTIPLAYER IS BACK!" on the main menu: the launch option is missing or mistyped. Check it's exactly
    WINEDLLOVERRIDES="dwmapi=n,b" %command%
  with straight quotes, then restart the game. Still nothing? Try Proton Experimental (see above).
- "Dark Alliance hasn't been started on this Steam Deck yet": start the game once to the main menu, quit,
  then run the installer again.
- The game won't start at all: remove the launch option to play without the mod, and report it.


UNINSTALL
---------
Desktop Mode: double-click "Uninstall DATools" in the extracted folder (or run  bash uninstall.sh ).
A copy is also kept at  ~/.local/share/DATools/uninstall.sh .
Then delete the Launch Options line in the game's Steam Properties. Your saves are not touched.


REPORTING
---------
Please tell us what you tried and what happened, and send these files (Desktop Mode, Dolphin):
  <game folder>/WindowsNoEditor/CotH/Binaries/Win64/ue4ss/UE4SS.log
  <game folder>/WindowsNoEditor/CotH/Binaries/Win64/ue4ss/Mods/DATools/bridge/DABridge.log
  ~/DATools Backups/install.log
The game folder is usually
  ~/.local/share/Steam/steamapps/common/DarkAlliance            (internal storage)
  /run/media/<card name>/steamapps/common/DarkAlliance            (SD card)
UE4SS.log is overwritten each time the game starts, so grab it before restarting.

Unofficial fan project - not made by, endorsed by or affiliated with Wizards of the Coast, Hasbro or
Tuque Games. No game files are included. Free, GPL-3.0, use at your own risk.
