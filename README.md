# Dark Alliance Resurrection

**Co-op for *Dungeons & Dragons: Dark Alliance* (2021), brought back to life.**

The game's official servers were shut down on 24 February 2025, leaving it single-player only.
Dark Alliance Resurrection is a fan project that restores multiplayer. The mod itself is called
**DATools** - that's the name you'll see in the installer and in the game.

- **Online co-op** with friends, using a 4-letter game code - no port forwarding, no VPN, no accounts
- **Home network (LAN) play** - Quick Play finds a game on your network by itself
- **Couch co-op** - split-screen with a second controller on one PC, each player with their own save
- Joining players get the same XP as the host
- A version check, so mismatched installs tell you instead of failing

> Unofficial fan project. Not made by, endorsed by or connected with Wizards of the Coast, Tuque Games
> or the game's publishers. You need your own copy of the game (Steam version).

## Install

1. Download `DATools-Setup-<version>.exe` from [Releases](../../releases).
2. Close the game and run the installer. It finds the game on any drive (or use Browse),
   backs up your saves to `Documents\DATools Backups` first, and adds an uninstaller to Windows.
3. Start the game from Steam as usual. The main menu should say **MULTIPLAYER IS BACK!**

Windows may show "Windows protected your PC" because the installer isn't signed with a paid
certificate: click **More info**, then **Run anyway**. You can check your download against the
`.sha256` file next to it in the release.

Everyone you play with needs the same DATools version.

### Steam Deck (experimental)

Download `DATools-SteamDeck-<version>.zip` from Releases and follow `README-SteamDeck.txt` inside: in
Desktop Mode, extract it and double-click **Install DATools**, then add this to the game's Steam
**Properties > General > Launch Options** - the mod won't load without it:

```
WINEDLLOVERRIDES="dwmapi=n,b" %command%
```

Not yet tested on a real Steam Deck - reports (working or not) are very welcome. Steam Deck and Windows
players can play together on the same version.

**Updates:** at start-up DATools asks GitHub once for the newest release; if there is a newer version, the
main menu says so. (That one request to GitHub is all it sends.)

## How to play

| | |
|---|---|
| **Host** | In camp, open the session menu and choose **HOST GAME**. The card shows your 4-letter code. |
| **Join** | Main menu > **QUICK PLAY** > **JOIN GAME**, type the host's code, **CONNECT**. |
| **Same network** | Hosting is the same; the other PC's Quick Play finds it, or type the code. |
| **Couch co-op** | Plug in a second controller and use **COUCH CO-OP** on the main menu. |

Status: 2 players online and on LAN are tested; 3-4 player online and 3-4 player couch co-op are
built and waiting on tests. Steam version only for now (Windows, and Steam Deck / Linux through Proton - experimental).

## Troubleshooting

Testing a preview? See **[TESTING.md](TESTING.md)** for what to try and what to send.


Logs (inside `...\steamapps\common\DarkAlliance\WindowsNoEditor\CotH\Binaries\Win64`):
- `ue4ss\UE4SS.log` - the mod
- `ue4ss\Mods\DATools\bridge\DABridge.log` - online connections
- `Documents\DATools Backups\install.log` - the installer

Please attach these when you report a problem.

**Stuck on "Joining game"?** It's almost always Windows Firewall on the **host** PC. Run the latest installer
on the host with "Allow DATools through Windows Firewall" ticked. If it still happens, open *Windows Security >
Firewall & network protection > Allow an app through firewall*, find Dark Alliance, and tick both **Private**
and **Public** - an earlier "Cancel" on Windows' firewall question can leave a block rule that wins over ours.

## How it works

- **DATools** (`src/mod`) - a Lua mod for [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) that hooks the
  game's own menus, hosting, joining, couch co-op and results screens.
- **DASplitView.dll** (`src/splitview`) - the mod's native helper: split-screen view fixes, home-network
  announce/discovery, starts the online bridge.
- **DABridge.exe** (`src/bridge`) - connects players over the internet with WebRTC
  ([libdatachannel](https://github.com/paullouisageneau/libdatachannel)). PCs find each other through
  the free public PeerJS server, with public Nostr relays as a backup; the connection details are
  encrypted with the game code. Game traffic goes directly between the PCs.
- **Installer** (`installer`) - NSIS. `installer/build.sh` builds it.

## Building

See `src/bridge/BUILD.md` and `installer/build.sh`. Everything builds on Linux/WSL with mingw-w64
and NSIS. The UE4SS binaries are not in this repo; get them from the UE4SS v4.0.0 release.

## Licence

DATools is free software under the **GNU General Public License v3.0** (see `LICENSE`): if you share a
changed version, share its source too. Third-party components keep their own licences - see
`THIRD_PARTY_NOTICES.md`. No game files are included or distributed.
