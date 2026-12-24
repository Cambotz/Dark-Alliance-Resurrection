-- DATools seat register (step 1 of the player-aware UI plan). Loaded by main.lua with dofile.
-- Rollback: delete this file, or set SEATS_ENABLED = false in main.lua. Nothing else depends on it yet.
--
-- One authoritative answer to "who is seat N, and where is their part of the screen?", built only from
-- the engine's own list of local players (GameInstance.LocalPlayers), never from controllers found by
-- searching: a removed player's controller lingers and its .Player can point at freed memory.
--
-- Identity: a seat is the local player's ControllerId + 1. It does not depend on where the player's view
-- sits on screen; the screen rectangle (ULocalPlayer Origin/Size) is a property of the seat that follows
-- whatever split layout the engine applies. Only names, numbers and strings are kept between refreshes:
-- holding game objects for seconds has crashed the game before.
--
-- Step 1 is shadow mode: the register refreshes, logs joins / leaves / controller and hero changes and
-- layout changes, and compares itself with the mod's existing player lookups. Nothing calls it yet.
--
-- Keys: Ctrl+Shift+S = seat report (plus a comparison with the old lookups).
--       Ctrl+Shift+= / Ctrl+Shift+- = add / remove a test seat (main menu only), for 3- and 4-player tests
--       without enough pads.

local function log(fmt, ...) print(string.format("[DATools] " .. fmt .. "\n", ...)) end

DA_seats = DA_seats or {}
local S = DA_seats
S.snap = {}          -- [seat] = plain record (strings and numbers only)
S.events = 0
S.mismatchSig = ""
S.pending = false
S.testSeats = S.testSeats or {}

local function valid(o)
  local v = false
  pcall(function() v = o ~= nil and o:IsValid() end)
  return v
end
local function name(o)
  if not valid(o) then return nil end
  local n
  pcall(function() n = o:GetFName():ToString() end)
  return n
end
local function full(o)
  if not valid(o) then return nil end
  local n
  pcall(function() n = o:GetFullName() end)
  return n
end

-- read a numeric field from a struct the way UE4SS hands it over (plain number, wrapped value or
-- something printable); nil if it can't be read
function S.num(struct, field)
  if struct == nil then return nil end
  local v
  pcall(function() v = struct[field] end)
  if type(v) == "number" then return v end
  local out
  pcall(function() local g = v:get(); if type(g) == "number" then out = g end end)
  if out then return out end
  pcall(function() out = tonumber(tostring(v)) end)
  if out then return out end
  pcall(function() local t = struct:get(); local g = t[field]; if type(g) == "number" then out = g end end)
  return out
end

local function gameInstance()
  if valid(S.gi) then return S.gi end
  local gi
  pcall(function() gi = FindFirstOf("GameInstance") end)
  if valid(gi) then S.gi = gi end
  return S.gi
end

local function padOffset()
  if S.offset == nil then
    S.offset = false
    pcall(function() S.offset = StaticFindObject("/Script/EngineSettings.Default__GameMapsSettings").bOffsetPlayerGamepadIds == true end)
  end
  return S.offset
end

-- live read of every seat: { [seat] = { lp=, pc=, ...plain fields } }. Objects are only used inside this call.
function S.read()
  local out = {}
  local gi = gameInstance()
  if not gi then return out end
  pcall(function()
    gi.LocalPlayers:ForEach(function(i, el)
      local lp = el:get()
      if not valid(lp) then return end
      local cid
      pcall(function() cid = lp.ControllerId end)
      if type(cid) ~= "number" then return end
      local seat = cid + 1
      local r = { seat = seat, cid = cid, lp = lp }
      local pc
      pcall(function() pc = lp.PlayerController end)
      if valid(pc) then
        r.pc = pc
        r.pcName = full(pc)
        local ps, pawn
        pcall(function() ps = pc.PlayerState end)
        pcall(function() pawn = pc.Pawn end)
        r.psName = name(ps)
        r.pawnName = name(pawn)
        pcall(function() if valid(pawn) then r.hero = pawn:GetClass():GetFName():ToString() end end)
      end
      -- The view rectangle can't be read directly: UE4SS hands ULocalPlayer.Origin/Size (FVector2D) over as
      -- an unreadable TrivialObject. It is derived after the loop from the engine's own split-screen
      -- rules instead (S.engineRects): same settings, same order the engine uses.
      r.index = i
      -- input: with bOffsetPlayerGamepadIds, seat 1 is keyboard only and pad k drives seat k+1
      if padOffset() then
        r.input = seat == 1 and "keyboard" or ("pad " .. (seat - 1))
      else
        r.input = seat == 1 and "keyboard / pad 1" or ("pad " .. seat)
      end
      pcall(function() if DA_seatProfile then r.profile = DA_seatProfile(seat) end end)
      r.test = S.testSeats[seat] == true
      out[seat] = r
    end)
  end)
  -- view rectangles, by each player's position in the engine's local-player list
  local order = {}
  for seat, r in pairs(out) do order[#order + 1] = r end
  table.sort(order, function(a, b) return (a.index or 0) < (b.index or 0) end)
  local rects = S.engineRects(#order)
  for k, r in ipairs(order) do
    local q = rects[k]
    if q then r.x, r.y, r.w, r.h = q[1], q[2], q[3], q[4] end
  end
  return out
end

-- The engine's split-screen rules (UGameViewportClient::LayoutPlayers in UE 4.25), driven by
-- UGameMapsSettings: two players split vertically (side by side) or horizontally; three players favour
-- the top or the bottom; four players in a grid. bUseSplitscreen = false means one full view.
function S.engineRects(n)
  if S.layoutCfg == nil then
    S.layoutCfg = { two = 1, three = 0, use = true }   -- defaults: Vertical, FavorTop
    pcall(function()
      local gm = StaticFindObject("/Script/EngineSettings.Default__GameMapsSettings")
      local t2, t3, u = gm.TwoPlayerSplitscreenLayout, gm.ThreePlayerSplitscreenLayout, gm.bUseSplitscreen
      if type(t2) == "number" then S.layoutCfg.two = t2 end
      if type(t3) == "number" then S.layoutCfg.three = t3 end
      if type(u) == "boolean" then S.layoutCfg.use = u end
    end)
    log("[seats] engine split settings: two players %s, three players %s, split screen %s",
      S.layoutCfg.two == 0 and "horizontal (top/bottom)" or "vertical (side by side)",
      S.layoutCfg.three == 0 and "favour top (one top, two below)" or "favour bottom (two top, one below)",
      tostring(S.layoutCfg.use))
  end
  local c = S.layoutCfg
  if n <= 1 or not c.use then
    local all = {}
    for k = 1, math.max(n, 1) do all[k] = { 0, 0, 1, 1 } end
    return all
  end
  if n == 2 then
    if c.two == 0 then return { { 0, 0, 1, 0.5 }, { 0, 0.5, 1, 0.5 } } end
    return { { 0, 0, 0.5, 1 }, { 0.5, 0, 0.5, 1 } }
  end
  if n == 3 then
    if c.three == 0 then return { { 0, 0, 1, 0.5 }, { 0, 0.5, 0.5, 0.5 }, { 0.5, 0.5, 0.5, 0.5 } } end
    return { { 0, 0, 0.5, 0.5 }, { 0.5, 0, 0.5, 0.5 }, { 0, 0.5, 1, 0.5 } }
  end
  return { { 0, 0, 0.5, 0.5 }, { 0.5, 0, 0.5, 0.5 }, { 0, 0.5, 0.5, 0.5 }, { 0.5, 0.5, 0.5, 0.5 } }
end

local function rectStr(r)
  if not (type(r.x) == "number" and type(r.y) == "number" and type(r.w) == "number" and type(r.h) == "number") then return "unknown" end
  return string.format("x%.2f y%.2f w%.2f h%.2f", r.x, r.y, r.w, r.h)
end

local function shortPc(n)
  return n and (n:match("([%w_]+)$") or n) or "none"
end

-- events: compare the new read with the last snapshot (names only)
local function diff(new)
  for seat, r in pairs(new) do
    local o = S.snap[seat]
    if not o then
      log("[seats] seat %d joined: %s, controller %s, view %s", seat, r.input, shortPc(r.pcName), rectStr(r))
      S.events = S.events + 1
    else
      if o.pcName ~= r.pcName then
        log("[seats] seat %d controller replaced: %s -> %s (level change or re-add)", seat, shortPc(o.pcName), shortPc(r.pcName))
        S.events = S.events + 1
      end
      if o.pawnName ~= r.pawnName then
        log("[seats] seat %d hero: %s -> %s", seat, o.pawnName or "none", r.pawnName or "none")
      end
      if rectStr(o) ~= rectStr(r) then
        log("[seats] seat %d view moved: %s -> %s", seat, rectStr(o), rectStr(r))
      end
      if o.profile ~= r.profile then
        log("[seats] seat %d save: %s -> %s", seat, o.profile or "none", r.profile or "none")
      end
    end
  end
  for seat, o in pairs(S.snap) do
    if not new[seat] then
      log("[seats] seat %d left (%s)", seat, o.input or "?")
      S.events = S.events + 1
    end
  end
end

-- compare with the mod's existing lookups; log only when the set of disagreements changes
function S.validate(new, verbose)
  local issues = {}
  local function check(label, ok, detail)
    if not ok then issues[#issues + 1] = label .. (detail and (": " .. detail) or "") end
  end
  -- DA_livePCs / DA_localControllers (seat -> controller)
  local lists = {}
  pcall(function() lists.DA_livePCs = DA_livePCs() end)
  pcall(function() lists.DA_localControllers = DA_localControllers() end)
  for lname, list in pairs(lists) do
    for seat = 1, 4 do
      local a = new[seat] and new[seat].pcName
      local b = list[seat] and full(list[seat])
      check(lname .. " seat " .. seat, a == b, tostring(shortPc(b)) .. " vs register " .. tostring(shortPc(a)))
    end
  end
  -- findPlayers (players 1 and 2)
  if DA_findPlayers then
    local p1, p2
    pcall(function() p1, p2 = DA_findPlayers() end)
    check("findPlayers p1", full(p1) == (new[1] and new[1].pcName), nil)
    check("findPlayers p2", full(p2) == (new[2] and new[2].pcName), nil)
  end
  -- DA_cidOf (controller -> seat)
  for seat, r in pairs(new) do
    if r.pc then
      local okC, cid = pcall(DA_cidOf, r.pc)
      check("DA_cidOf seat " .. seat, okC and cid == seat - 1, okC and ("says seat " .. tostring((cid or -9) + 1)) or tostring(cid))
    end
  end
  -- couch list (LocalPlayers-based) - same source, should always agree
  if DA_couchSeatsExport then
    local cs
    pcall(function() cs = DA_couchSeatsExport() end)
    if cs then
      for seat = 1, 4 do check("couchSeats seat " .. seat, (cs[seat] ~= nil) == (new[seat] ~= nil), nil) end
    end
  end
  -- designed layout (DA_layout) vs the engine's actual view rectangles
  local n = 0
  for _ in pairs(new) do n = n + 1 end
  if DA_layout and n >= 1 then
    local areas = DA_layout(n)
    local i = 0
    for seat = 1, 4 do
      local r = new[seat]
      if r and type(r.w) == "number" then
        i = i + 1
        local a = areas[i]
        if a then
          local close = math.abs(a[1] - r.x) < 0.01 and math.abs(a[2] - r.y) < 0.01 and math.abs(a[3] - r.w) < 0.01 and math.abs(a[4] - r.h) < 0.01
          check("DA_layout seat " .. seat, close, string.format("designed x%.2f y%.2f w%.2f h%.2f vs engine %s", a[1], a[2], a[3], a[4], rectStr(r)))
        end
      end
    end
  end
  local sig = table.concat(issues, " | ")
  if verbose or sig ~= S.mismatchSig then
    if #issues == 0 then
      log("[seats] check: every existing lookup agrees with the register (%d seat(s))", n)
    else
      log("[seats] check: %d disagreement(s): %s", #issues, sig)
    end
    S.mismatchSig = sig
  end
  return issues
end

function S.refresh(verbose)
  -- test seats have no pad and no hero: never let them into camp or a dungeon (that crashed the load)
  if next(S.testSeats) and DA_missionStatus ~= 0 then S.removeTest(true, "left the main menu") end
  local c0 = os.clock()
  local new = S.read()
  local c1 = os.clock()
  diff(new)
  -- keep plain fields only
  local snap = {}
  for seat, r in pairs(new) do
    snap[seat] = { seat = seat, pcName = r.pcName, psName = r.psName, pawnName = r.pawnName, hero = r.hero,
                   x = r.x, y = r.y, w = r.w, h = r.h, input = r.input, profile = r.profile, test = r.test }
  end
  S.snap = snap
  local c2 = os.clock()
  S.validate(new, verbose)
  local c3 = os.clock()
  -- timing (16 Dec: this refresh took ~75 ms every 2 s); logged at most every 60 s when slow
  if c3 - c0 > 0.05 and os.clock() - (S.slowAt or -100) > 60 then
    S.slowAt = os.clock()
    log("[seats] refresh took %.0f ms: read %.0f, diff %.0f, check against old lookups %.0f",
      (c3 - c0) * 1000, (c1 - c0) * 1000, (c2 - c1) * 1000, (c3 - c2) * 1000)
  end
  return new
end

-- ---- Migration support (step 2) ---------------------------------------------------------------
-- Which parts of the mod read players from the register, and which still use the old lookups.
-- Each group has its own switch in main.lua (MIGRATE_G1, ...); with the switch off, or this file
-- missing, that group falls back to its old lookup.
S.migration = {
  { group = "G1", what = "roster refresh/report (DA_rosterRefresh, DA_rosterReport); couch popup player list (couchMessage)", switch = "MIGRATE_G1" },
  { group = "G2", what = "HUD placement (fitHuds: seat of each HUD and its area); prompt icon owners (DA_fixP2Prompts); HUD state check (DA_fixP2HudState)", switch = "MIGRATE_G2" },
  { group = "G3", what = "player 2's enemy bars (DA_eb.p2LocalPlayer, DA_eb.scan); save plan (DA_seatSavePlan); player 2's pick (applyP2Pick)", switch = "MIGRATE_G3" },
  { group = "G4", what = "couch join/leave (couchSeats, couchCount); player 2's select screen (openP2Select, guardTick); spawning and moving seats (spawnMissingPawns, moveP2ToP1)", switch = "MIGRATE_G4" },
}
S.migrationLegacy = "everything else: findPlayers (52 uses, incl. the p1/p2 pair in DA_fixP2Prompts), DA_localControllers (about 20), DA_cidOf/DA_isLiveLocalPC (about 16), couchSeats/couchCount logic, firstLocalPC, p2pc paths"

-- seats present right now (fresh read; no objects kept)
function S.present()
  local out = {}
  for seat in pairs(S.read()) do out[seat] = true end
  return out
end

-- compare a migrated caller's old answer with the register's. Every disagreement is logged (once per
-- distinct disagreement, so a lasting one doesn't flood the log) and counted; nothing is hidden.
S.disagreements = S.disagreements or 0
S.lastCmp = S.lastCmp or {}
function S.compare(label, legacySet, regSet)
  local diffs = {}
  for seat = 1, 4 do
    local a, b = legacySet[seat] ~= nil and legacySet[seat] ~= false, regSet[seat] ~= nil and regSet[seat] ~= false
    if a ~= b then diffs[#diffs + 1] = string.format("seat %d old=%s register=%s", seat, tostring(a), tostring(b)) end
  end
  local sig = table.concat(diffs, ", ")
  if sig ~= (S.lastCmp[label] or "") then
    if #diffs > 0 then
      S.disagreements = S.disagreements + 1
      log("[migrate] %s: DISAGREES with the old lookup: %s (register used)", label, sig)
    else
      log("[migrate] %s: agrees with the old lookup again", label)
    end
    S.lastCmp[label] = sig
  end
  return #diffs == 0
end

-- live controllers by seat, read fresh from the engine's local-player list (use at once, don't keep)
function S.controllers()
  local out = {}
  for seat, r in pairs(S.read()) do if r.pc then out[seat] = r.pc end end
  return out
end
-- the seat a controller belongs to (by name against a fresh read), or nil
function S.seatOf(pc)
  local n = full(pc)
  if not n then return nil end
  for seat, r in pairs(S.read()) do if r.pcName == n then return seat end end
  return nil
end
-- a seat's view area {x, y, w, h} (0-1), fresh
function S.rectOf(seat)
  local r = S.read()[seat]
  if r and type(r.w) == "number" then return { r.x, r.y, r.w, r.h } end
end
-- compare two seat -> controller maps by controller name
function S.compareControllers(label, legacy, reg)
  local a, b = {}, {}
  for seat = 1, 4 do
    a[seat] = legacy[seat] and full(legacy[seat]) or nil
    b[seat] = reg[seat] and full(reg[seat]) or nil
  end
  local diffs = {}
  for seat = 1, 4 do
    if a[seat] ~= b[seat] then
      diffs[#diffs + 1] = string.format("seat %d old=%s register=%s", seat, shortPc(a[seat]), shortPc(b[seat]))
    end
  end
  return S.noteDiff(label, diffs)
end
-- compare two single values (a seat number, an area string, ...)
function S.compareValue(label, old, new)
  local diffs = {}
  if tostring(old) ~= tostring(new) then diffs[1] = string.format("old=%s register=%s", tostring(old), tostring(new)) end
  return S.noteDiff(label, diffs)
end
function S.noteDiff(label, diffs)
  local sig = table.concat(diffs, ", ")
  if sig ~= (S.lastCmp[label] or "") then
    if #diffs > 0 then
      S.disagreements = S.disagreements + 1
      log("[migrate] %s: DISAGREES with the old lookup: %s (register used)", label, sig)
    else
      log("[migrate] %s: agrees with the old lookup again", label)
    end
    S.lastCmp[label] = sig
  end
  return #diffs == 0
end

-- public, read-only answers
function S.count() local n = 0; for _ in pairs(S.snap) do n = n + 1 end; return n end
function S.rect(seat) local r = S.snap[seat]; if r and r.w then return { r.x, r.y, r.w, r.h } end end
function S.info(seat) return S.snap[seat] end

function S.report()
  local new = S.refresh(true)
  log("[seats] ---- %d seat(s); pads offset for player 2: %s ----", S.count(), tostring(padOffset()))
  for _, m in ipairs(S.migration) do
    log("[seats] migrated %s (%s): %s", m.group, (_G[m.switch] and "on" or "OFF, old lookup"), m.what)
  end
  log("[seats] still on old lookups: %s", S.migrationLegacy)
  log("[seats] migration disagreements so far: %d", S.disagreements)
  for seat = 1, 4 do
    local r = new[seat]
    if r then
      log("[seats] seat %d%s: %s | controller %s | player state %s | hero %s | save %s | view %s",
        seat, r.test and " (test seat)" or "", r.input, shortPc(r.pcName), r.psName or "none",
        r.hero or "none", r.profile and (r.profile:gsub("_%x+$", "")) or "none", rectStr(r))
    end
  end
end

-- refresh every 2 s; never queue a second job while one is waiting (see the banner freeze, 14 Dec)
LoopAsync(2000, function()
  if S.pending then return false end
  S.pending = true
  ExecuteInGameThread(function()
    S.pending = false
    local ok, err = pcall(S.refresh, false)
    if not ok then log("[seats] refresh error: %s", tostring(err)) end
  end)
  return false
end)

RegisterKeyBind(Key.S, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(S.report)
    if not ok then log("[seats] report error: %s", tostring(err)) end
  end)
end)

-- test seats (main menu only): extra local players with no pad, to check 3- and 4-player mapping
local function onMainMenu() return DA_missionStatus == 0 end
RegisterKeyBind(Key.OEM_PLUS, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    if not onMainMenu() then log("[seats] test seats only on the main menu"); return end
    local now = S.read()
    local free
    for seat = 2, 4 do if not now[seat] then free = seat; break end end
    if not free or not now[1] then log("[seats] no free seat"); return end
    local ok, err = pcall(function()
      StaticFindObject("/Script/Engine.Default__GameplayStatics"):CreatePlayer(now[1].pc, free - 1, true)
    end)
    if ok then S.testSeats[free] = true end
    log("[seats] added test seat %d -> %s", free, ok and "ok" or tostring(err))
    ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(S.report) end) end)
  end)
end)
-- remove the highest test seat (all = true: every test seat). Real players are never touched.
function S.removeTest(all, why)
  local now = S.read()
  local removed = 0
  for seat = 4, 2, -1 do
    if now[seat] and S.testSeats[seat] then
      local ok, err = pcall(function()
        StaticFindObject("/Script/Engine.Default__GameplayStatics"):RemovePlayer(now[seat].pc, true)
      end)
      S.testSeats[seat] = nil
      removed = removed + 1
      log("[seats] removed test seat %d (%s) -> %s", seat, why, ok and "ok" or tostring(err))
      if not all then break end
    elseif S.testSeats[seat] and not now[seat] then
      S.testSeats[seat] = nil
    end
  end
  if removed == 0 and not all then log("[seats] no test seat to remove (real players are left alone)") end
  return removed
end
local function removeKey()
  ExecuteInGameThread(function()
    if not onMainMenu() then log("[seats] test seats only on the main menu"); return end
    S.removeTest(false, "key")
    ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(S.report) end) end)
  end)
end
pcall(RegisterKeyBind, Key.OEM_MINUS, { ModifierKey.CONTROL, ModifierKey.SHIFT }, removeKey)
pcall(RegisterKeyBind, Key.ZERO, { ModifierKey.CONTROL, ModifierKey.SHIFT }, removeKey)

log("[seats] seat register loaded (shadow mode). Ctrl+Shift+S = report; Ctrl+Shift+= add / Ctrl+Shift+0 remove a test seat (main menu only; removed automatically when you leave it)")
