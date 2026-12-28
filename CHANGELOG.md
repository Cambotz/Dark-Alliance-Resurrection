# Changelog

Versions are dates (`DATOOLS_VERSION` in `src/mod/Scripts/main.lua`). All PCs in a game need the same version.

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
