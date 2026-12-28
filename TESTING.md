# Tester guide - Dark Alliance Resurrection (DATools preview)

Thanks for helping test! This takes about 10 minutes to set up, then you just play.

## 1. Install

1. You need *Dungeons & Dragons: Dark Alliance* on **Steam**, and you should have started it at least once.
2. Download `DATools-Setup-<version>.exe` from the project's GitHub **Releases** page.
3. Close the game, then run the installer.
   - If Windows says **"Windows protected your PC"**: click **More info**, then **Run anyway**.
     (The installer isn't signed with a paid certificate - that's all the warning means.)
   - Check the game folder it found is right (it looks on every drive). If not, click **Browse** and pick
     your `DarkAlliance` folder - in Steam: right-click the game > Manage > Browse local files.
   - Leave "Allow DATools through Windows Firewall" ticked.
4. Start the game from Steam. The main menu box should say **MULTIPLAYER IS BACK!** with the version.
   If it does, the mod is running.

Your saves are copied to `Documents\DATools Backups` before anything changes, and you can uninstall
from Windows Settings > Apps at any time.

**Everyone in a game needs the same DATools version.** The main menu tells you when a newer one is out.

**Steam Deck:** use `DATools-SteamDeck-<version>.zip` instead and follow `README-SteamDeck.txt` inside it -
especially the Launch Options step. Tell us whether the main menu says MULTIPLAYER IS BACK!, and try the
same checklist below.

## 2. What to try

Tick off what you get through - anything that goes wrong is useful.

**Online (different houses)**
- [ ] Host: in camp, open the session menu > **HOST GAME**. Note your 4-letter code.
- [ ] Join: main menu > **QUICK PLAY** > **JOIN GAME**, type the host's code, **CONNECT**.
- [ ] Both of you in camp, can see each other moving.
- [ ] Start a dungeon together, play it through to the results screen, back to camp.
- [ ] Joiner's XP after the run: did your hero end up with the same total XP as the host's screen showed?
- [ ] Host returns to camp from the pause menu in the middle of a dungeon - does the joiner follow?
- [ ] **3 or 4 players:** a second and third friend join the same host. *(New - please try this!)*

**Same house (home network)**
- [ ] One PC hosts; the other presses **QUICK PLAY** and gets in by itself, or types the code.

**Couch co-op (one PC, second controller)**
- [ ] Main menu > **COUCH CO-OP**, press A on the second controller, each player picks their own save.
- [ ] Play a dungeon split-screen and back to camp.
- [ ] **3 or 4 controllers** on one PC, if you have them. *(New - HUD layout check)*

## 3. If something goes wrong

Please send:
1. What you were doing, and what happened (a screenshot or phone photo helps a lot).
2. These files - the host's **and** the joiner's if it was online:
   - `...\steamapps\common\DarkAlliance\WindowsNoEditor\CotH\Binaries\Win64\ue4ss\UE4SS.log`
   - `...\Win64\ue4ss\Mods\DATools\bridge\DABridge.log` (online problems)
   - `Documents\DATools Backups\install.log` (install problems)

UE4SS.log is overwritten each time the game starts, so grab it **before** you restart the game.

## Known limits in this preview

- Steam version only (not Microsoft Store / Game Pass yet). The Steam Deck build is untested so far; the "other" option may work, but is untested.
- The results screen shows other players' stats as 0 - cosmetic, XP is still right.
- 3-4 players (online and couch) are built but untested - that's what we need you for.
