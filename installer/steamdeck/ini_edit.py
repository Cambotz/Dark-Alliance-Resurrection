# DATools: add or remove the Engine.ini lines the mod needs.  python3 ini_edit.py <Engine.ini> add|remove
import sys, os, re
path, mode = sys.argv[1], sys.argv[2]
LINES = [("NetManager", "ManifestAddress", '"http://127.0.0.1:8080/manifest"'), ("NetManager", "ServiceAddress", '"http://127.0.0.1:8080/api"'), ("NetManager", "KeyServiceAddress", '"http://127.0.0.1:8080/keys"'), ("NetManager", "EntitlementAddress", '"http://127.0.0.1:8080/entitlements"'), ("NetManager", "LaunchAddress", '"http://127.0.0.1:8080/launch"'), ("NetManager", "Matchmaker", "quickplay"),
         ("ConsoleVariables", "tuqnet.ServersOutOfService", "0"), ("ConsoleVariables", "tuqnet.UseKeyService", "0"),
         ("ConsoleVariables", "net.AllowEncryption", "0"), ("ConsoleVariables", "n.VerifyPeer", "0"),
         ("ConsoleVariables", "OSS.SteamInitServerOnClient", "1"), ("OnlineSubsystemSteam", "bInitServerOnClient", "true"),
         ("/Script/Engine.NetworkSettings", "n.VerifyPeer", "False"),
         ("/Script/EngineSettings.GameMapsSettings", "TwoPlayerSplitscreenLayout", "Vertical"),
         ("/Script/EngineSettings.GameMapsSettings", "ThreePlayerSplitscreenLayout", "FavorTop")]
if not os.path.exists(path) and mode != "add": sys.exit(0)
text = open(path, encoding="utf-8", errors="replace").read() if os.path.exists(path) else ""
out, sec, ours = [], None, {(s, k) for s, k, v in LINES}
for ln in text.replace("\r\n", "\n").split("\n"):   # drop any earlier copy of our keys
    m = re.match(r"^\[(.+)\]\s*$", ln)
    if m: sec = m.group(1)
    elif "=" in ln and (sec, ln.split("=", 1)[0].strip()) in ours: continue
    out.append(ln)
if mode == "add":
    for s, k, v in LINES:
        hdr = "[" + s + "]"
        if hdr not in out:
            while out and out[-1] == "": out.pop()
            out += ["", hdr]
        h = out.index(hdr); i = h + 1
        while i < len(out) and not out[i].startswith("["): i += 1
        while i - 1 > h and out[i - 1] == "": i -= 1
        out.insert(i, k + "=" + v)
else:   # remove sections left empty by us
    clean, i = [], 0
    while i < len(out):
        m = re.match(r"^\[(.+)\]\s*$", out[i])
        if m and m.group(1) in {s for s, _, _ in LINES}:
            j = i + 1
            while j < len(out) and not out[j].startswith("["): j += 1
            if all(x.strip() == "" for x in out[i + 1:j]): i = j; continue
        clean.append(out[i]); i += 1
    out = clean
open(path, "w", encoding="utf-8", newline="\r\n").write("\n".join(out).rstrip("\n") + "\n")
