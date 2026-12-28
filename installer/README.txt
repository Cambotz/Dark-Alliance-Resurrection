DATools for Dungeons & Dragons: Dark Alliance (2021) - version 2026.12.29
=========================================================================

An unofficial fan mod. It brings back co-op the game no longer offers:
  * Online play with friends, using a 4-letter game code
  * Play over your home network (LAN)
  * Couch co-op: split-screen with a second controller on one PC

Not made by, or connected with, Wizards of the Coast, Tuque Games or the
game's publishers. You need your own copy of the game (Steam version).


PLAYING ONLINE
--------------
Host:  in camp, open the session menu and choose HOST GAME. The card shows
       your 4-letter code (for example KXTR). Tell it to your friends.
       Your code stays the same next time you host.
Join:  on the main menu press QUICK PLAY, then JOIN GAME, type the host's
       code and press CONNECT.
Both PCs need the same DATools version. If they differ, the join page says so.

ON THE SAME HOME NETWORK
------------------------
Host as above. The other PC's QUICK PLAY finds your game by itself, or type
the code - a game on the same network is found and joined directly.

COUCH CO-OP (one PC)
--------------------
Plug in a controller for player 2 and use the couch co-op button on the
main menu. Each player picks their own saved hero. Player 2 never uses
player 1's save.
Three and four players on one PC are still being tested.


IF WINDOWS WARNS YOU
--------------------
The installer and the mod's online helper (DABridge.exe) are not signed with
a paid certificate, so Windows SmartScreen may say "Windows protected your
PC". Click "More info", then "Run anyway". Some antivirus programs also flag
mod loaders like UE4SS (dwmapi.dll) - it is a false alarm, but only install
DATools from the person who gave it to you.

The first time you host, Windows Firewall may ask about Dark Alliance or
DABridge. Allow it (the installer can add these rules for you).

STUCK ON "JOINING GAME"? It's almost always Windows Firewall on the HOST PC.
Run the installer on the host with the firewall option ticked. If it still
happens: Windows Security > Firewall & network protection > Allow an app
through firewall > Dark Alliance > tick both Private and Public. (Wi-Fi at
someone else's house and VPNs like Radmin count as "Public" networks.)


YOUR SAVES
----------
The installer copies your saves and Engine.ini to
  Documents\DATools Backups\<date and time>
before it changes anything. Uninstalling leaves your saves alone.

UNINSTALL
---------
Windows Settings > Apps > Installed apps > "DATools for Dark Alliance" >
Uninstall. It removes the mod, the settings it added to Engine.ini and the
firewall rules, and puts back any mod loader that was there before.


WHAT GETS INSTALLED (in ...\DarkAlliance\WindowsNoEditor\CotH\Binaries\Win64)
  dwmapi.dll, ue4ss\       UE4SS mod loader (MIT licence, see ue4ss\LICENSE)
  ue4ss\Mods\DATools\      the mod, the split-screen helper and DABridge.exe
And a few lines in %LOCALAPPDATA%\CotH\Saved\Config\WindowsNoEditor\Engine.ini
(network encryption off between players, split-screen layout).

Logs, if something goes wrong:
  ...\Win64\ue4ss\UE4SS.log
  ...\Win64\ue4ss\Mods\DATools\bridge\DABridge.log
  Documents\DATools Backups\install.log
