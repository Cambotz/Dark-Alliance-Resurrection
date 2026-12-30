# Changelog

Versions are dates (`DATOOLS_VERSION` in `src/mod/Scripts/main.lua`). All PCs in a game need the same version.

## 2027.01.01 - hosting fix

- **Hosting never showed a code ("HOSTING ON YOUR NETWORK" forever) and nobody could join:** the game still
  looked for its shut-down online servers when you pressed HOST, decided online play was unavailable and
  refused to create a session. Our test PCs had extra Engine.ini settings from early development that the
  installer never added. The installer (Windows and Steam Deck) now adds them: a `[NetManager]` block that points
  the game's online-service lookups at this PC (nothing answers, which the game accepts), plus
  `OSS.SteamInitServerOnClient=1` and `bInitServerOnClient=true`. The startup check shows SETUP INCOMPLETE if
  they're missing. **Close the game and run the new installer on every PC and Deck.**
- Lore achievements: a read-only check writes `lore_report.txt` (in the DATools folder) listing exactly which lore
  pieces the game still counts as missing, and DATools logs every achievement counter the game raises.

## 2026.12.31 - setup check

- **Hosting silently did nothing on a Steam Deck:** the game never created a session, so no code appeared. This
  happens when the game's Engine.ini doesn't have DATools' online settings. DATools now checks Engine.ini when
  the game starts. If the settings are missing, the main menu says "SETUP INCOMPLETE" and asks you to run the
  installer again, and UE4SS.log shows which file it checked (`[ini]` lines).

## 2026.12.30 - hosting and joining fixes

- **Pressing HOST while a join was still trying:** the join kept retrying in the background with nothing to
  connect to, for up to 2 minutes. Pressing HOST now cancels the join first.
- **Pressing JOIN while hosting:** hosting cancelled the join 3 seconds later, so it never connected. Joining
  now stops hosting on that PC first.
- **Pressing Connect twice:** the second press showed `<MISSING STRING TABLE ENTRY>`. It now says
  "Still joining - please wait".
- Achievement logging (read-only): DATools logs when the game updates a Steam achievement, to help track down
  achievements that don't unlock. Achievements still unlock through the game itself; DATools never unlocks
  them.

## 2026.12.29 - fixes from the first testers

- **Joining stuck on "Joining game" on the same Wi-Fi or a VPN like Radmin:** the installer's firewall rule
  for hosting only covered networks Windows calls "private". Wi-Fi at someone else's house and VPN adapters are
  usually "public", so the host never heard the joiner. The rule now covers both. Run the new installer on the
  host PC.
- **Game not in English:** the game's "can't connect to online services" box no longer stays open over the
  Join Game page. Boxes are now recognised by when the game opens them, not by their English words.
- **Couch co-op, player 1 on a controller:** player 1 could only jump after a dash. Player 1's controller jump
  button now counts.

## 2026.12.25 - first preview

First build for friends to test.

**Multiplayer**
- Online co-op over the internet with a 4-letter game code (WebRTC bridge) - works through home routers and
  mobile hotspots without port forwarding
- The host keeps the same code between sessions
- Joining built into the game's own menus: Quick Play > Join Game, type the code
- A code for a game on the same network joins it directly; Quick Play finds home-network games
- Backup way to connect (public Nostr relays) if the main matchmaking server is down
- Version check: mismatched installs get a clear message instead of a failed join
- Joined players follow the host into dungeons, back to camp and after a return to the menu
- Dropped links are noticed in 5 seconds; returning players reconnect to the same seat
- Joining players now get the same XP as the host (they were missing the monster and quick-join XP)
- The camp's "Current Session" line shows Online / Local / Couch Co-op and the host's code

**Couch co-op**
- Split-screen with a second controller, from a COUCH CO-OP button on the main menu
- Each player uses their own saved hero; player 2 is remembered
- HUD layouts for 3 and 4 players (waiting on tests with real controllers)

**Steam Deck (added 28 Dec, experimental)**
- `DATools-SteamDeck-2026.12.25.zip`: the same mod for the Steam Deck / Linux (Proton), with a Desktop Mode
  installer and uninstaller. Needs the launch option `WINEDLLOVERRIDES="dwmapi=n,b" %command%`. Untested on a
  real Deck so far.

**Other**
- The main menu's "servers were shut down" notice now says multiplayer is back, and tells you when a newer
  DATools version is out on GitHub
- Windows installer: finds the game on any drive, backs up saves first, clean uninstall
