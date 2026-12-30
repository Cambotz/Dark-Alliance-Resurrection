-- DATools: helpers for the Dark Alliance revival.
--   F7  = dump the signatures of the game's multiplayer/session functions to UE4SS.log
local WANT = {
  CreateMultiplayerSession = true, StartMultiplayerSession = true, SetHostMultiplayer = true,
  HasMultiplayerSession = true, IsNetworkingEnabled = true, RequestTransitionToJoinSession = true,
  RequestTransitionToQuickJoin = true, RequestTransitionToCustomGame = true,
  Set_StartupJoinSession = true, Get_IsStartAtJoinSession = true, IsStartingAtJoin = true,
  Get_IsDebugJoining = true, Get_HasQuickJoined = true, GetNetworkManager = true,
  Server_SetPlatformSession = true, Server_UpdateSessionPrivacy = true, Server_RequestReservation = true,
  CreateLocalPlayers = true, RemoveLocalPlayers = true, LockLocalPlayerCreation = true, GetNumberOfLocalPlayers = true,
  Request_SpawnAllMemberPawns = true, Request_SetMemberSignedState = true, Request_SetMemberControllerState = true,
  Get_NumberOfUnclaimedControllers = true, Get_Members = true, Get_LocalPlayerUniqueNetID = true,
  Get_SelectedCharacterProfileInfo = true, Request_SetSelectedCharacter = true,
  Request_CopyToCharacter = true, Request_CopyFromCharacter = true, Request_CopyPlayerState = true,
  Request_CreateCharacterProfile = true, Request_ReloadUserProfile = true, Get_UserProfile = true,
  Get_IsSelectedCharacterValid = true, GetAllCharacterProfileInfo = true, GetCharacterProfileEquippedItems = true,
  GetAllUserProfileInfo = true, Get_UniqueNetIdFromPlayerController = true,
}
local WANT_FIELDS = { AutoHost = true, ConnectionString = true, StartAtJoinSession = true, GameSessionId = true, PlayerSession = true }

autoState_forceRefit = false
-- Back to the 22:10 known-good behaviour: features added after it are switched off here
-- and will be re-enabled one at a time.
AUTO_JOIN = false        -- Ctrl+Y opens player 2's select by itself / auto-respawn / re-add after level load
-- 24 Dec 22:21 (approved): VERSION CHECK. Change this with every release you hand out. Two PCs only play
-- together on the same version: the online bridge compares it (mod_version.txt) and the home-network
-- announcement carries it (|mv=). Rollback: VERSION_CHECK = false.
DATOOLS_VERSION = "2027.01.01"
VERSION_CHECK = true
HUD_STATE_REPAIR = false -- restoreHuds (panel-stack HUD state)
FORCE_HUD_VISIBLE = false
HUD_QUARTER_SCALE = true -- 24 Dec 22:07: 3-4 players: shrink each HUD into its quarter (see fitHuds)
HUD_CENTER_FIX = true   -- move each HUD's centre area (interact prompts) to the middle of its half
MARK_P2_READY = false
local function log(fmt, ...) print(string.format("[DATools] " .. fmt .. "\n", ...)) end

-- Player 2's chosen save (set only when player 2 picks a hero on the game's select screen).
-- Kept in p2_current.txt so it survives a mod reload or a game restart.
local DA_modDir = (debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\]Scripts[/\\]")) or "."

-- ===== Stored game objects: always checked before use (crash fix, 15 Dec 20:20 / 20:35) =====
-- The 20:20 crash: the mod called a function on a select screen the game had already freed (it asked
-- "are you visible?" before "are you still valid?"). Stored objects now go through DA_pathOf/DA_resolve:
-- DA_resolve hands an object back only after IsValid() says it's still alive, and forgets it otherwise.
-- (A first version looked objects up again by name with StaticFindObject; for these objects that
-- search took ~50 ms each and froze player 2's select screen, 20:24 and 20:35.)
DA_objCache = {}
function DA_pathOf(o)
  local p
  pcall(function() p = o:GetFullName():match("^%S+%s+(.+)$") end)
  if p then DA_objCache[p] = o end
  return p
end
function DA_resolve(path)
  if not path then return nil end
  local o = DA_objCache[path]
  if o == nil then return nil end
  local ok = false
  pcall(function() ok = o:IsValid() end)
  -- the memory of a freed object can be reused by a new one: still valid, but a different object.
  -- Only a valid object's name is read (safe), and it must still be the one we stored.
  if ok then
    local p2
    pcall(function() p2 = o:GetFullName():match("^%S+%s+(.+)$") end)
    ok = (p2 == path)
  end
  if not ok then DA_objCache[path] = nil; return nil end
  return o
end

-- ===== Cached object searches (lag fix, 16 Dec) =====
-- FindAllOf walks every object in the game; this game has so many that each call takes ~70 ms, and the
-- mod made several every few seconds (spikes of up to 600 ms). For objects that rarely change (the
-- HUDs, the menu handler) keep the search result for a few seconds as paths; DA_resolve checks each is
-- still the same live object. Anything missing, or the time up, and it searches again.
DA_fcache = {}
DA_FC_AGE = { W_CotH_UI_HUD_C = 5, W_PanelStack_Handler_Tuq_UI_ECS_C = 30 }
function DA_findCached(cls, maxAge)
  maxAge = maxAge or DA_FC_AGE[cls] or 5
  local c, now = DA_fcache[cls], os.clock()
  if c and now - c.at < maxAge then
    local out, ok = {}, true
    for _, p in ipairs(c.paths) do
      local o = DA_resolve(p)
      if o then out[#out + 1] = o else ok = false; break end
    end
    if ok then return out end
  end
  local out, paths = {}, {}
  for _, o in pairs(FindAllOf(cls) or {}) do
    local p
    pcall(function() if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then p = DA_pathOf(o) end end)
    if p then paths[#paths + 1] = p; out[#out + 1] = o end
  end
  DA_fcache[cls] = { at = now, paths = paths }
  return out
end
function DA_findForget(cls) DA_fcache[cls] = nil end

-- ===== Crash breadcrumbs (diagnostic only, 15 Dec) =====
-- Every mod callback (repeating loops, game-thread jobs, delayed jobs, hooks, key binds)
-- writes "in <name>" before it runs and "out <name>" after, to crumbs.txt in the mod folder.
-- After a crash, the last lines show what the mod was doing. Behaviour is otherwise unchanged:
-- the callback runs exactly as before and its return values are passed through.
-- Rollback: set CRUMBS_ENABLED = false.
CRUMBS_ENABLED = true
CRUMBS_FLUSH_EACH_LINE = false
-- 22 Dec 20:55 (approved): the [slow] line only shows jobs over 50 ms. This adds up the time of EVERY
-- job, loop, delay, hook and key, and logs the top 10 once a minute ([perf]). Measures only.
-- Rollback: PERF_TALLY = false.
PERF_TALLY = false   -- 24 Dec 22:37 clean-up
PERF_TALLY_EVERY_S = 60
DA_perf = { t = {}, since = os.time() }
if CRUMBS_ENABLED then
  DA_crumb = { path = DA_modDir .. "/crumbs.txt", seq = 0, bytes = 0, depth = 0 }
  function DA_crumb.open(mode)
    if DA_crumb.f then pcall(function() DA_crumb.f:close() end) end
    DA_crumb.f = io.open(DA_crumb.path, mode or "w")
    DA_crumb.bytes = 0
  end
  function DA_crumb.write(what, name)
    if not DA_crumb.f then return end
    if DA_idle and DA_idle.paused and (what == "in " or what == "out") then return end
    DA_crumb.seq = DA_crumb.seq + 1
    local line = string.format("%s #%d %s%s %s\n", os.date("%H:%M:%S"), DA_crumb.seq,
      string.rep(" ", DA_crumb.depth * 2), what, name)
    DA_crumb.f:write(line)
    -- 22 Dec 18:10: flushing every line meant millions of disk writes overnight. Now at most once a
    -- second, plus at once for errors, slow jobs and markers. Rollback: CRUMBS_FLUSH_EACH_LINE = true.
    local now = os.time()
    if CRUMBS_FLUSH_EACH_LINE or what ~= "in " and what ~= "out" or now ~= DA_crumb.lastFlush then
      DA_crumb.f:flush(); DA_crumb.lastFlush = now
    end
    DA_crumb.bytes = DA_crumb.bytes + #line
    if DA_crumb.bytes > 400000 then          -- keep the file small: previous chunk goes to crumbs_old.txt
      DA_crumb.f:close(); DA_crumb.f = nil
      pcall(os.remove, DA_modDir .. "/crumbs_old.txt")
      pcall(os.rename, DA_crumb.path, DA_modDir .. "/crumbs_old.txt")
      DA_crumb.open("w")
    end
  end
  function DA_crumb.nameOf(fn, kind)
    local i = debug.getinfo(fn, "S")
    local src = (i and i.short_src or "?"):match("([^/\\]+)$") or "?"
    return string.format("%s %s:%d", kind, src, i and i.linedefined or 0)
  end
  -- 23 Dec 18:16 (approved): the game runs these checks every frame (~180 calls a second); logging each one
  -- made crumbs.txt ~480 lines a second and rotate every 8 s. They are still timed, just not written.
  -- Rollback: CRUMBS_QUIET = {}.
  CRUMBS_QUIET = { "DoIsTrue", "IsActorLocallyOwned" }
  function DA_crumb.wrap(fn, name)
    if type(fn) ~= "function" then return fn end
    local quiet = false
    for _, q in ipairs(CRUMBS_QUIET or {}) do if tostring(name):find(q, 1, true) then quiet = true end end
    return function(...)
      if not quiet then pcall(DA_crumb.write, "in ", name) end
      DA_crumb.depth = DA_crumb.depth + 1
      local c0 = os.clock()
      local r = table.pack(pcall(fn, ...))
      local took = os.clock() - c0
      DA_crumb.depth = math.max(0, DA_crumb.depth - 1)
      if PERF_TALLY then
        local e = DA_perf.t[name]
        if not e then e = { ms = 0, n = 0, max = 0 }; DA_perf.t[name] = e end
        local ms = took * 1000
        e.ms = e.ms + ms; e.n = e.n + 1; if ms > e.max then e.max = ms end
      end
      -- slow-job finder (20:26 select-screen lag): anything over 50 ms of CPU goes in the log
      if took > 0.05 then
        pcall(DA_crumb.write, "SLOW", string.format("%s took %.0f ms", name, took * 1000))
        print(string.format("[DATools] [slow] %s took %.0f ms\n", name, took * 1000))
      end
      if not r[1] then
        pcall(DA_crumb.write, "ERR", name .. ": " .. tostring(r[2]))
        error(r[2], 0)                       -- pass the error on exactly as before
      end
      if not quiet then pcall(DA_crumb.write, "out", name) end
      return table.unpack(r, 2, r.n)
    end
  end
  pcall(DA_crumb.open, "w")
  pcall(DA_crumb.write, "---", "mod loaded")
  DA_crumb.raw = { LoopAsync = LoopAsync, ExecuteInGameThread = ExecuteInGameThread,
    ExecuteWithDelay = ExecuteWithDelay, RegisterHook = RegisterHook, RegisterKeyBind = RegisterKeyBind }
  LoopAsync = function(ms, fn) return DA_crumb.raw.LoopAsync(ms, DA_crumb.wrap(fn, DA_crumb.nameOf(fn, "loop"))) end
  ExecuteInGameThread = function(fn) return DA_crumb.raw.ExecuteInGameThread(DA_crumb.wrap(fn, DA_crumb.nameOf(fn, "job"))) end
  ExecuteWithDelay = function(ms, fn) return DA_crumb.raw.ExecuteWithDelay(ms, DA_crumb.wrap(fn, DA_crumb.nameOf(fn, "delay"))) end
  DA_crumb.wrapKeys = true
end

-- ===== Game-thread timers (crash fix, 15 Dec) =====
-- The breadcrumbs caught the 19:46 crash: the game thread was running a mod job while UE4SS's
-- separate timer thread started a LoopAsync callback, and the script engine itself crashed. Every
-- earlier crash had the same signature (inside the script engine). Two threads running mod code at
-- once can corrupt the script engine. This UE4SS has game-thread timers, so all repeating loops,
-- delayed jobs and key binds now run on the game thread, one at a time. Nothing else changes:
-- a loop still stops when its callback returns true.
-- Rollback: GAME_THREAD_TIMERS = false.
GAME_THREAD_TIMERS = true
if GAME_THREAD_TIMERS and LoopInGameThreadWithDelay and ExecuteInGameThreadWithDelay and CancelDelayedAction then
  DA_gt = { LoopAsync = LoopAsync, ExecuteWithDelay = ExecuteWithDelay, RegisterKeyBind = RegisterKeyBind,
            ExecuteInGameThread = ExecuteInGameThread }
  DA_gt.tag = function(fn, kind) return DA_crumb and DA_crumb.wrap(fn, DA_crumb.nameOf(fn, kind)) or fn end
  LoopAsync = function(ms, fn0)
    local fn = DA_gt.tag(fn0, "loop")
    local handle
    handle = LoopInGameThreadWithDelay(math.max(1, ms), function()
      if DA_idle and DA_idle.paused then return end      -- idle pause: skip this round, keep the loop
      local stop = fn()
      if stop == true and handle then pcall(CancelDelayedAction, handle) end
    end)
    return handle
  end
  ExecuteWithDelay = function(ms, fn) return ExecuteInGameThreadWithDelay(math.max(1, ms), DA_gt.tag(fn, "delay")) end
  RegisterKeyBind = function(key, a, b, ...)
    if type(a) == "function" then
      local f = a
      return DA_gt.RegisterKeyBind(key, function(...) DA_gt.ExecuteInGameThread(f) end, b, ...)
    end
    local f = b
    return DA_gt.RegisterKeyBind(key, a, function(...) DA_gt.ExecuteInGameThread(f) end, ...)
  end
  print("[DATools] game-thread timers ON: loops, delays and key binds run on the game thread\n")
elseif GAME_THREAD_TIMERS then
  print("[DATools] game-thread timers NOT available in this UE4SS - still using LoopAsync\n")
end
if DA_crumb and DA_crumb.wrapKeys then
  RegisterHook = function(path, pre, post, ...)
    local short = tostring(path):match("([^:%.]+:[^:]+)$") or tostring(path)
    return DA_crumb.raw.RegisterHook(path, DA_crumb.wrap(pre, "hook " .. short),
      post and DA_crumb.wrap(post, "hook-post " .. short) or nil, ...)
  end
  if not DA_gt then          -- with game-thread timers, key binds already get a crumb as a game-thread job
    RegisterKeyBind = function(key, a, b, ...)
      if type(a) == "function" then return DA_crumb.raw.RegisterKeyBind(key, DA_crumb.wrap(a, DA_crumb.nameOf(a, "key")), b, ...) end
      return DA_crumb.raw.RegisterKeyBind(key, a, DA_crumb.wrap(b, DA_crumb.nameOf(b, "key")), ...)
    end
  end
end
-- ===== Debug keys off (22 Dec 20:55, approved) =====
-- About 75 key binds are old test/debug tools, many on Ctrl+letter where a keyboard player can hit them
-- mid-game. With DEBUG_KEYS = false only the keys in DA_PLAYER_KEYS are registered; the rest are skipped
-- (their code stays, and the features they toggle keep their defaults). Rollback: DEBUG_KEYS = true.
DEBUG_KEYS = false
DA_keysSkipped = 0
do
  local function keyId(key, mods)
    local m = {}
    if type(mods) == "table" then for _, v in ipairs(mods) do m[#m + 1] = tostring(v) end end
    table.sort(m)
    return tostring(key) .. "|" .. table.concat(m, ",")
  end
  DA_PLAYER_KEYS = {
    [keyId(Key.BACKSPACE, { ModifierKey.CONTROL, ModifierKey.SHIFT })] = "close a stuck couch popup",
    [keyId(Key.F6, { ModifierKey.CONTROL, ModifierKey.SHIFT })] = "joined PC: create my hero by hand",
  }
  local inner = RegisterKeyBind
  RegisterKeyBind = function(key, a, ...)
    if not DEBUG_KEYS then
      local mods = (type(a) == "table") and a or nil
      if not DA_PLAYER_KEYS[keyId(key, mods)] then DA_keysSkipped = DA_keysSkipped + 1; return nil end
    end
    return inner(key, a, ...)
  end
end
-- ===== Save backups without a console window (15 Dec) =====
-- robocopy via os.execute opened a console window for a moment, which took focus from the
-- full-screen game and minimised it. DASplitView.dll now copies the folder for us: write a request
-- file, then wait (at most 3 s) for its answer. If the helper isn't loaded or doesn't answer, fall
-- back to robocopy, so a backup is never skipped. Returns a short result for the log.
-- Rollback: SAVE_BACKUP_VIA_HELPER = false.
SAVE_BACKUP_VIA_HELPER = true
DA_backupSeq = 0
function DA_copyTree(src, dst)
  if SAVE_BACKUP_VIA_HELPER and DA_helperLoaded then
    DA_backupSeq = DA_backupSeq + 1
    local id = os.date("%H%M%S") .. "_" .. DA_backupSeq
    local req, reqTmp = DA_modDir .. "/backup_req.txt", DA_modDir .. "/backup_req.tmp"
    local done = DA_modDir .. "/backup_done.txt"
    pcall(os.remove, done)
    local f = io.open(reqTmp, "w")
    if f then
      f:write(id, "\n", src, "\n", dst, "\n"); f:close()
      pcall(os.remove, req)
      os.rename(reqTmp, req)
      local t0 = os.clock()
      while os.clock() - t0 < 3 do
        local d = io.open(done, "r")
        if d then
          local line = d:read("*l") or ""; d:close()
          if line:sub(1, #id + 1) == id .. " " then
            pcall(os.remove, done)
            return "helper: " .. line:sub(#id + 2)
          end
        end
      end
      pcall(os.remove, req)
      log("[backup] the helper didn't answer in 3 s - using robocopy instead")
    end
  end
  local rc = os.execute(string.format('robocopy "%s" "%s" /E /NFL /NDL /NJH /NJS /NP >nul 2>&1', src, dst))
  return "robocopy: " .. tostring(rc)
end
function DA_rememberP2Profile(pname)
  local f = io.open(DA_modDir .. "/p2_current.txt", "w")
  if f then f:write(pname, "\n"); f:close() end
  -- keep roster.txt in step (seat 2)
  if DA_rosterRefresh and DA_rosterSave then pcall(DA_rosterRefresh); pcall(DA_rosterSave) end
end
do
  local f = io.open(DA_modDir .. "/p2_current.txt", "r")
  if f then
    local v = (f:read("*l") or ""):gsub("^%s+", ""):gsub("%s+$", "")
    f:close()
    if v ~= "" then p2CurrentProfile = v; log("player 2's save (remembered): %s", v) end
  end
end

-- Which live hero player 2's save was loaded onto. Kept in p2_loaded.txt so a mod reload (Ctrl+R)
-- mid-mission doesn't stop player 2's progress from being saved. A name from an older game session
-- never matches a live hero, so a stale file can't cause a wrong save.
function DA_setP2LoadedPawn(name)
  DA_p2LoadedPawn = name
  if DA_setSeatLoaded then pcall(DA_setSeatLoaded, 2, name) end
  local f = io.open(DA_modDir .. "/p2_loaded.txt", "w")
  if f then f:write(tostring(name), "|", tostring(p2CurrentProfile), "\n"); f:close() end
end
do
  local f = io.open(DA_modDir .. "/p2_loaded.txt", "r")
  if f then
    local line = f:read("*l") or ""
    f:close()
    local pawnName, prof = line:match("^([^|]*)|(.*)$")
    if pawnName and pawnName ~= "" and prof == p2CurrentProfile then
      DA_p2LoadedPawn = pawnName
      log("player 2's save was loaded onto %s (remembered)", pawnName)
    end
  end
end

-- Is any menu open in the game's shared menu handler? (The game takes the HUDs off while one is.)
function DA_menuOpen()
  local open = false
  pcall(function()
    for _, h in pairs(DA_findCached("W_PanelStack_Handler_Tuq_UI_ECS_C") or {}) do
      if h:IsValid() and not h:GetFullName():find("Default__", 1, true) then
        for _, ov in ipairs({ "Background", "Main" }) do
          local o = h[ov]
          if o and o:IsValid() and o:GetChildrenCount() > 0 then open = true end
        end
      end
    end
  end)
  return open
end

-- Hide every HUD while a menu is open (menus cover the whole screen), and show the ones we hid
-- once it's closed.
local hudsHiddenByUs = {}
function DA_syncHudsWithMenus()
  local open = DA_menuOpen()
  for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C") or {}) do
    pcall(function()
      if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then
        local n = w:GetFName():ToString()
        if open then
          if w:GetVisibility() ~= 2 then w:SetVisibility(2); hudsHiddenByUs[n] = true end   -- 2 = Hidden
        elseif hudsHiddenByUs[n] or w:GetVisibility() == 2 then
          -- (also any HUD left hidden by an earlier copy of the mod: a reload forgets what it hid)
          w:SetVisibility(0); hudsHiddenByUs[n] = nil                                       -- 0 = Visible
        end
      end
    end)
  end
end

local function describeStruct(st, depth)
  if depth > 2 or not st then return "" end
  local fields = {}
  pcall(function()
    st:ForEachProperty(function(p)
      local cls = "?"
      pcall(function() cls = p:GetClass():GetFName():ToString() end)
      local s = p:GetFName():ToString() .. ":" .. cls
      if cls == "StructProperty" then
        pcall(function() s = s .. "<" .. p:GetStruct():GetFName():ToString() .. describeStruct(p:GetStruct(), depth + 1) .. ">" end)
      end
      fields[#fields + 1] = s
    end)
  end)
  if #fields == 0 then return "" end
  return " {" .. table.concat(fields, ", ") .. "}"
end

local function describeFn(fn)
  local params = {}
  pcall(function()
    fn:ForEachProperty(function(p)
      local cls = "?"
      pcall(function() cls = p:GetClass():GetFName():ToString() end)
      local s = p:GetFName():ToString() .. ":" .. cls
      if cls == "StructProperty" then
        pcall(function() s = s .. "<" .. p:GetStruct():GetFName():ToString() .. describeStruct(p:GetStruct(), 1) .. ">" end)
      end
      params[#params + 1] = s
    end)
  end)
  return table.concat(params, ", ")
end

local function dump()
  local found = 0
  ForEachUObject(function(obj)
    local ok, name = pcall(function() return obj:GetFName():ToString() end)
    if not ok then return end
    if WANT[name] or WANT_FIELDS[name] then
      local full = "?"
      pcall(function() full = obj:GetFullName() end)
      if full:find("^Function ") then
        local addr = "?"
        pcall(function() addr = string.format("0x%X", obj:GetAddress()) end)
        log("FUNC %s @%s (%s)", full, addr, describeFn(obj))
        found = found + 1
      elseif WANT_FIELDS[name] and not full:find("^Default__") then
        log("FIELD %s", full)
        found = found + 1
      end
    end
  end)
  log("dump done, %d matches", found)
end

RegisterKeyBind(Key.F7, function()
  log("F7 pressed: dumping multiplayer functions...")
  ExecuteInGameThread(function()
    local ok, err = pcall(dump)
    if not ok then log("dump error: %s", tostring(err)) end
  end)
end)
log("loaded. F7 = dump multiplayer function signatures")

-- ---------------------------------------------------------------------------
-- Hosting / joining through the game's own (developer) multiplayer helpers.
-- ---------------------------------------------------------------------------
local function helper()
  local cdo = StaticFindObject("/Script/CotH.Default__ArctosHelperLib")
  if not (cdo and cdo:IsValid()) then log("ArctosHelperLib not found"); return nil end
  return cdo
end

local function try(label, f)
  local ok, res = pcall(f)
  log("%s -> %s", label, ok and tostring(res) or ("ERROR " .. tostring(res)))
  return ok, res
end

local function status()
  local h = helper(); if not h then return end
  try("HasMultiplayerSession", function() return h:HasMultiplayerSession() end)
  try("IsNetworkingEnabled", function() return h:IsNetworkingEnabled() end)
  try("IsStartingAtJoin", function() return h:IsStartingAtJoin() end)
  local KSL = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
  local pc = FindFirstOf("PlayerController")
  if KSL and KSL:IsValid() and pc and pc:IsValid() then
    try("IsServer", function() return KSL:IsServer(pc) end)
    try("IsStandalone", function() return KSL:IsStandalone(pc) end)
    try("World", function() return pc:GetWorld():GetFullName() end)
  end
end

local function readAddress()
  local dir = debug.getinfo(1, "S").source:match("^@(.*)[/\\]Scripts[/\\]")
  local addr = "127.0.0.1:7777"
  if dir then
    local f = io.open(dir .. "/join_address.txt", "r")
    if f then
      local line = (f:read("*l") or ""):gsub("%s+", "")
      f:close()
      if line ~= "" then addr = line end
    end
  end
  return addr
end

-- ===== NET_TRACE (20 Dec 21:07, approved, read-only) =====
-- After F8 (host) or Ctrl+J (join), polls the game's own online state once a second for 90 s and logs only
-- changes: TuqNet manager session/service state, the in-game session object (state, privacy, connection,
-- client count) and the net driver's connections. Also log-only pre-hooks on the leave/error/session
-- functions, to see what sends the host back to the main menu. Calls only no-input getters. Rollback: NET_TRACE = false.
NET_TRACE = false   -- 24 Dec 22:37 clean-up: investigation done (logging only)
DA_ntr = DA_ntr or { hooked = false, run = 0 }
DA_NTR_SESS = { [0]="Invalid","Idle","CreatingSession","FindingSession","JoiningSession","StartingSession","EndingSession","Placing","Searching","StartingMatchmaking","Pinging","RequestingKey" }
DA_NTR_SVC = { [0]="Normal","NotConnected","Connected","ConnectionDropped","NoNetworkConnection","ServiceUnavailable","UpdateRequired","ServersTooBusy","DuplicateLoginDetected","InvalidUser","NotAuthorized","InvalidSession" }
DA_NTR_ECS = { [0]="Invalid","Lobby","MissionSelected","MissionCountdown","MissionStarting","MissionIntro","InMission","MissionOutro","TallyScreen" }
DA_NTR_PRIV = { [0]="Local","InviteOnly","FriendsOnly","Public","Unknown" }
DA_NTR_CONN = { [0]="Invalid","WaitingForSync","Synced","LateJoined" }
function DA_ntrName(t, v) local n = tonumber(v); if n and t[n] then return string.format("%d (%s)", n, t[n]) end return tostring(v) end
function DA_ntrField(st, f)
  local v
  pcall(function() v = st[f] end)
  if v == nil then pcall(function() v = st:get()[f] end) end
  return v
end
function DA_ntrHooks()
  if DA_ntr.hooked then return end
  DA_ntr.hooked = true
  local list = {
    "/Script/tuqNet.Tuq_Net_Manager_UE:LeaveMultiplayerToMainMenu",
    "/Script/tuqNet.Tuq_Net_Manager_UE:ShowServiceConnectionError",
    "/Script/tuqNet.Tuq_Net_Manager_UE:JoinSession",
    "/Script/tuqNet.Tuq_Net_Manager_UE:CleanUpMatchmaking",
    "/Script/tuqNet.Tuq_Net_Manager_UE:OnErrorPromptResponse",
    "/Script/tuqNet.Tuq_Net_Manager_UE:OnErrorPromptClosed",
    "/Script/tuqNet.Tuq_Net_Manager_UE:FindSessions",
    "/Script/tuqNet.Tuq_Net_ECS_Session_UE:Request_ChangeState",
    "/Script/tuqNet.Tuq_Net_ECS_Session_UE:Request_ChangePrivacy",
    -- 20 Dec 21:47: the game's hero-spawn steps (log only, each capped at 40 lines)
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Request_SpawnAllMemberPawns",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Request_SetMemberPawnState",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Request_LockPlayerPawnCreation",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Request_RemoveAllMemberPawns",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_PartyManagement_UE:Request_SyncData",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_PlayerSpawn_UE:Request_SetSpawnInfo",
    "/Script/tuqECS.Tuq_ECS_Actor_UE:Request_SpawnActor_OnHost",
    -- 20 Dec 22:41 (approved): the game's own join handshake (log only)
    "/Script/CotH.ArctosPlayerController:Server_Request_JoinGame",
    "/Script/CotH.ArctosPlayerController:Server_Request_JoinMatch",
    "/Script/CotH.ArctosPlayerController:Server_Request_HandleStartEnteringLevel",
    "/Script/CotH.ArctosPlayerController:Server_Request_UpdatePlayerPawnType",
    "/Script/CotH.ArctosPlayerController:Client_DoUpdate_LevelLoadInfo",
    "/Script/CotH.ArctosPlayerController:Client_DoRequest_StartQuests",
    "/Script/CotH.ArctosPlayerController:Client_ApplyTransferSettings",
    "/Script/CotH.ArctosPlayerState:Server_Set_IsReadyToPlay",
    -- 20 Dec 22:48 (read-only): where a hero's gear/stats come from
    "/Script/tuqGame.Tuq_Game_ECS_SaveGame_UE:Request_SetSelectedCharacter",
    "/Script/tuqGame.Tuq_Game_ECS_SaveGame_UE:Request_ReloadUserProfile",
    "/Script/tuqGame.Tuq_Game_ECS_SaveGame_UE:Request_CopyToCharacter",
    "/Script/tuqGame.Tuq_Game_ECS_SaveGame_UE:Request_CopyPlayerState",
    "/Script/tuqGame.Tuq_Game_ECS_SaveGame_UE:Request_CopyFromCharacter",
    "/Script/tuqGame.Tuq_Game_ECS_SaveGame_UE:Request_SaveUserProfile",
    "/Script/tuqCharacter.Tuq_Character_ECS_CharacterAttributes_UE:Request_SyncProgression",
    -- 20 Dec 23:33 (approved, log only): who writes consumables (bag and equipped slots)
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Storage_UE:Request_Add",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Storage_UE:Request_ClearStorage",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Storage_UE:Request_ChangeQuantity",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Storage_UE:Request_MoveStorage",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Storage_UE:Request_MoveItemToStorage",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Outfit_UE:Request_ChangeOutfit",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Outfit_UE:Request_ChangeConsumableSlot",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Outfit_UE:Request_ChangeSelectedConsumable",
    "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Outfit_UE:Request_UnlockConsumableIndex",
    -- 21 Dec 18:42 (approved, log only): how the host returns to camp after a mission
    "/Script/CotH.ArctosHelperLib:RequestTransitionToLevel",
    "/Script/CotH.ArctosHelperLib:RequestTransitionToMainMenu",
    "/Script/CotH.ArctosHelperLib:RequestTransitionToQuest",
    "/Script/CotH.ArctosHelperLib:RequestTransitionToQuestAtCheckpoint",
    "/Script/CotH.ArctosHelperLib:RequestTransitionToCheckpoint",
    "/Script/CotH.ArctosHelperLib:RequestTransitionToJoinSession",
    "/Script/CotH.ArctosPlayerController:RequestTransitionToLevel",
    "/Script/CotH.ArctosPlayerController:RequestTransitionToQuest",
    "/Script/CotH.ArctosGameState:Multicast_ServerReturningToBaseCamp",
    "/Script/CotH.ArctosPlayerState:Client_OnStartServerTransition",
    "/Script/CotH.ArctosPlayerState:Server_Set_IsTransitioning",
    "/Script/Engine.GameplayStatics:OpenLevel",
    "/Script/Engine.PlayerController:ClientTravel",
    -- 21 Dec 19:34 (approved, log only): what makes the game go online by itself after a character pick
    "/Script/CotH.ArctosHelperLib:SetHostMultiplayer",
    "/Script/CotH.ArctosHelperLib:CreateMultiplayerSession",
    "/Script/CotH.ArctosHelperLib:StartMultiplayerSession",
    "/Script/CotH.ArctosHelperLib:Set_StartupJoinSession",
  }
  DA_ntr.hookCount = DA_ntr.hookCount or {}
  for _, path in ipairs(list) do
    local short = path:match(":(.+)$")
    local ok, err = pcall(function()
      RegisterHook(path, function(ctx, a1, a2, a3, a4)
        local extra = ""
        if path:find("Transition", 1, true) or path:find("Multiplayer", 1, true) or short == "Request_ChangeState" or short == "Set_StartupJoinSession" or short == "OpenLevel" or short == "ClientTravel" or short == "Multicast_ServerReturningToBaseCamp" then
          for i, a in ipairs({ a1, a2, a3, a4 }) do
            pcall(function()
              local v = a:get()
              local t = tostring(v)
              pcall(function() if v.ToString then t = v:ToString() end end)
              pcall(function() if v.IsValid and v:IsValid() then t = v:GetFName():ToString() end end)
              extra = extra .. " arg" .. i .. "=" .. t
            end)
          end
          pcall(function()
            local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
            local pcx = FindFirstOf("PlayerController")
            extra = extra .. " [standalone=" .. tostring(ksl:IsStandalone(pcx)) .. " server=" .. tostring(ksl:IsServer(pcx)) .. "]"
          end)
        end
        if short == "LeaveMultiplayerToMainMenu" then pcall(function() extra = " ErrorType=" .. tostring(a1:get()) end) end
        if short == "CleanUpMatchmaking" then pcall(function() extra = " ok=" .. tostring(a1:get()) end) end
        if short == "Request_SetMemberPawnState" then
          pcall(function() local r = a1:get(); extra = " user=" .. tostring(r._UserID and (r._UserID._Value or r._UserID.Value or r._UserID)) .. " pawnState=" .. tostring(r._MemberPawnState) end)
        end
        if short:find("Copy", 1, true) or short == "Request_ReloadUserProfile" or short == "Request_SetSelectedCharacter" or short == "Request_SyncProgression" or short == "Request_SaveUserProfile" then
          pcall(function()
            local r = a1:get()
            pcall(function() local ps = r._PlayerState; if ps and ps.Get then ps = ps:Get() end; if ps and ps:IsValid() then extra = extra .. " playerState=" .. ps:GetFName():ToString() end end)
            pcall(function() extra = extra .. " op=" .. tostring(r._Operation) end)
          end)
          pcall(function() local c = a2:get(); if c and c:IsValid() then extra = extra .. " context=" .. c:GetFName():ToString() end end)
        end
        if path:find("_Item_", 1, true) then
          pcall(function() local o = ctx:get(); local ow = o:GetOwner(); if ow and ow:IsValid() then extra = extra .. " owner=" .. ow:GetFName():ToString() end end)
          pcall(function() local o = ctx:get(); extra = extra .. " outer=" .. o:GetOuter():GetFName():ToString() end)
          pcall(function() local c = a2:get(); if c and c:IsValid() then extra = extra .. " context=" .. c:GetFName():ToString() end end)
          pcall(function() local ow = ctx:get():GetOwner(); extra = extra .. (ow:HasAuthority() and " [this PC owns it]" or " [host owns it]") end)
        end
        if short == "Request_LockPlayerPawnCreation" then
          pcall(function() local r = a1:get(); extra = " lock=" .. tostring(r._LockPlayerPawnCreation) end)
        end
        DA_ntr.hookCount[short] = (DA_ntr.hookCount[short] or 0) + 1
        local c = DA_ntr.hookCount[short]
        if c > 40 then return end
        local who = "?"
        pcall(function() local o = ctx:get(); who = o:GetFName():ToString() end)
        log("[nettrace] CALLED %s #%d on %s%s%s", short, c, who, extra, c == 40 and " (no more lines for this one)" or "")
      end)
    end)
    log("[nettrace] hook %s -> %s", short, ok and "ok" or tostring(err))
  end
end
function DA_netTraceSnap(prev, why)
  local out = {}
  -- 20 Dec 21:25: object searches cached for 10 s (searching every second caused 100-150 ms hitches)
  local fresh = (os.clock() - (DA_ntr.objAt or -100)) > 10
  if fresh or not (DA_ntr.nm and DA_ntr.nm:IsValid()) then DA_ntr.nm = FindFirstOf("Tuq_Net_Manager_UE") end
  if fresh or not (DA_ntr.nd and DA_ntr.nd:IsValid()) then DA_ntr.nd = FindFirstOf("Tuq_GNet_IpNetDriver_UE") end
  if fresh then DA_ntr.objAt = os.clock() end
  local nm = DA_ntr.nm
  if nm and nm:IsValid() then
    pcall(function() out["session state"] = DA_ntrName(DA_NTR_SESS, nm:GetNetworkSessionState()) end)
    pcall(function() out["service connection"] = DA_ntrName(DA_NTR_SVC, nm:GetCurrentServiceConnectionState()) end)
    pcall(function() out["connected to services"] = tostring(nm:IsConnectedToServices()) end)
    pcall(function() out["servers out of service"] = tostring(nm:Get_ServersOutOfService()) end)
    pcall(function() out["network version override"] = tostring(nm:GetLocalNetworkVersionOverride()) end)
  else out["manager"] = "not found" end
  if (not DA_ntr.sess) or (os.clock() - (DA_ntr.sessAt or -100) > 10) then
    DA_ntr.sess = FindAllOf("Tuq_Net_ECS_Session_UE") or {}
    DA_ntr.sessAt = os.clock()
  end
  local i = 0
  for _, se in pairs(DA_ntr.sess) do
    if se and se:IsValid() then
      i = i + 1
      local k = "game session " .. i
      pcall(function() out[k .. " state"] = DA_ntrName(DA_NTR_ECS, DA_ntrField(se:Get_State(), "_Status")) end)
      pcall(function() out[k .. " privacy"] = DA_ntrName(DA_NTR_PRIV, DA_ntrField(se:Get_Privacy(), "_Level")) end)
      pcall(function() out[k .. " connection"] = DA_ntrName(DA_NTR_CONN, DA_ntrField(se:Get_Connection(), "_Status")) end)
      pcall(function() out[k .. " clients"] = tostring(se:Get_ClientsCount()) end)
    end
  end
  out["game sessions"] = tostring(i)
  local nd = DA_ntr.nd
  if nd and nd:IsValid() then
    pcall(function() out["net driver"] = nd:GetFName():ToString() end)
    pcall(function()
      local cc = nd.ClientConnections
      local n = cc:GetArrayNum()
      out["host: joining connections"] = tostring(n)
      for j = 1, n do
        local c = cc[j]
        local pcOk = false
        pcall(function() pcOk = c.PlayerController and c.PlayerController:IsValid() end)
        out["host: connection " .. j] = (c and c:IsValid() and c:GetFName():ToString() or "?") .. (pcOk and " has player" or " no player yet")
      end
    end)
    pcall(function()
      local sc = nd.ServerConnection
      out["client: connection to host"] = (sc and sc:IsValid()) and sc:GetFName():ToString() or "none"
    end)
  else out["net driver"] = "none" end
  -- 20 Dec 21:36: every player controller this game can see, with its hero (pawn) and view target.
  -- Cached search (10 s) to keep it cheap. Read-only.
  if fresh or not DA_ntr.pcs then DA_ntr.pcs = FindAllOf("PlayerController") or {} end
  local pi = 0
  for _, pc in pairs(DA_ntr.pcs) do
    if pc and pc:IsValid() then
      pi = pi + 1
      local d = pc:GetFName():ToString()
      pcall(function() d = d .. (pc:IsLocalController() and " local" or " remote") end)
      pcall(function() local pw = pc.Pawn; d = d .. ", hero " .. ((pw and pw:IsValid()) and pw:GetFName():ToString() or "none") end)
      pcall(function() local ps = pc.PlayerState; d = d .. ", state " .. ((ps and ps:IsValid()) and (ps:GetFName():ToString() .. " '" .. ps:GetPlayerName():ToString() .. "'") or "none") end)
      pcall(function() local vt = pc:GetViewTarget(); d = d .. ", view " .. ((vt and vt:IsValid()) and vt:GetFName():ToString() or "none") end)
      out["player " .. pi] = d
    end
  end
  out["players"] = tostring(pi)
  -- 20 Dec 21:45: the game's party list (same call Ctrl+F11 uses), so we can see whether the
  -- joining player became a party member, and how. Read-only; party manager cached with the rest.
  if fresh or not (DA_ntr.pm and DA_ntr.pm:IsValid()) then
    DA_ntr.pm = nil
    for _, o in pairs(FindAllOf("PartyManagement_BP_Tuq_Gameplay_ECS_C") or {}) do
      if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then DA_ntr.pm = o; break end
    end
  end
  local lpc
  for _, pc in pairs(DA_ntr.pcs) do
    local okL, isL = pcall(function() return pc:IsValid() and pc:IsLocalController() end)
    if okL and isL then lpc = pc; break end
  end
  if DA_ntr.pm and lpc then
    local okP, list = pcall(function() return DA_ntr.pm:Get_PartyMembers(lpc) end)
    if okP and type(list) == "table" then
      out["party members"] = tostring(#list)
      for mi, m in ipairs(list) do
        local d = "?"
        pcall(function()
          if type(m) == "userdata" and m.get then m = m:get() end
          local ps = m._Actor._PlayerState
          if type(ps) == "userdata" and ps.Get then ps = ps:Get() end
          d = ps:GetFName():ToString() .. " '" .. ps:GetPlayerName():ToString() .. "'"
        end)
        pcall(function() local t = m._MemberType; if type(t) == "userdata" and t.get then t = t:get() end; d = d .. ", type " .. tostring(t) end)
        pcall(function() local t = m._IsLeader; if type(t) == "userdata" and t.get then t = t:get() end; d = d .. ", leader " .. tostring(t) end)
        out["party member " .. mi] = d
      end
    else
      out["party members"] = "couldn't read: " .. tostring(list)
    end
  else
    out["party members"] = DA_ntr.pm and "no local player" or "no party manager"
  end
  local keys = {}
  for k in pairs(out) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    if prev[k] ~= out[k] then log("[nettrace] %s: %s = %s", why, k, out[k]) end
  end
  for k in pairs(prev) do if out[k] == nil then log("[nettrace] %s: %s gone", why, k) end end
  return out
end
-- Blueprint join step: its class only exists once the game has loaded it, so hook it when tracing starts.
function DA_ntrBPHooks()
  if DA_ntr.bpHooked then return end
  local path = "/Game/_Character/Player/CothPlayerControllerBP.CothPlayerControllerBP_C:Server_DoJoinMatch"
  local ok, err = pcall(function()
    RegisterHook(path, function(ctx, atSpawn)
      local v = "?"
      pcall(function() v = tostring(atSpawn:get()) end)
      local who = "?"
      pcall(function() who = ctx:get():GetFName():ToString() end)
      log("[nettrace] CALLED Server_DoJoinMatch on %s atSpawnpoint=%s", who, v)
    end)
  end)
  if ok then DA_ntr.bpHooked = true end
  log("[nettrace] hook Server_DoJoinMatch -> %s", ok and "ok" or tostring(err))
end
NET_TRACE_SECONDS = 20
NET_TRACE_SPARSE = true
DA_NTR_AT = { [1] = true, [2] = true, [4] = true, [13] = true, [21] = true }
function DA_netTrace(tag)
  if not NET_TRACE then return end
  ExecuteInGameThread(function() pcall(DA_ntrBPHooks) end)
  DA_ntr.run = DA_ntr.run + 1
  local run, prev, t0 = DA_ntr.run, {}, os.clock()
  log("[nettrace] ---- start: %s (run %d, %d s)", tag, run, NET_TRACE_SECONDS or 120)
  ExecuteInGameThread(function() pcall(DA_ntrHooks) end)
  local n = 0
  local function step()
    if DA_ntr.run ~= run then return end
    n = n + 1
    -- 22 Dec 21:15 (approved): snapshots cost 290-380 ms each; take them at +0, +1, +3, +12 and +20 s only.
    -- Rollback: NET_TRACE_SPARSE = false (one every second).
    if not NET_TRACE_SPARSE or DA_NTR_AT[n] then ExecuteInGameThread(function()
      local ok, res = pcall(DA_netTraceSnap, prev, string.format("%s +%ds", tag, n - 1))
      if ok then prev = res else log("[nettrace] snapshot error: %s", tostring(res)) end
      if (n == 4 or n == 13) and DA_streamReport then pcall(DA_streamReport, string.format("%s +%ds", tag, n - 1)) end
    end) end
    -- 19:40: each snapshot costs 85-350 ms; 120 of them caused visible stutter after every re-host.
    if n < (NET_TRACE_SECONDS or 120) + 1 then ExecuteWithDelay(1000, step) else log("[nettrace] ---- end: %s", tag) end
  end
  step()
end
-- 20 Dec 21:59 (approved): spawn-step watchers on from game start, log-only, capped at 40 lines each,
-- so a normal camp load shows how the game creates the player's hero. Rollback: SPAWN_WATCH_AT_LOAD = false.
SPAWN_WATCH_AT_LOAD = true
if SPAWN_WATCH_AT_LOAD and NET_TRACE then
  local okH, errH = pcall(DA_ntrHooks)
  log("[nettrace] spawn-step watchers on from game start -> %s", okH and "ok" or tostring(errH))
end
log("[nettrace] online state trace is on (120 s after F8 or Ctrl+J)")

-- 20 Dec 22:07 (approved): host side. When a joined (remote) player's hero appears, move it once next to
-- the host's hero (it otherwise spawns at the map's default spot, in the void). Runs only on the host,
-- checks once a second for 10 minutes after F8 (player list refreshed every 5 s), each hero moved once.
-- Never touches local heroes. Rollback: JOIN_HERO_PLACE = false.
JOIN_HERO_PLACE = true
FACE_LIKE_HOST = true   -- 22 Dec 20:25: placed heroes also face the way the host's hero faces. Rollback: false
DA_jp = DA_jp or { run = 0, placed = {} }
-- 22 Dec 21:15 (approved): the controller search ran every 5 s for 10 min after each camp load (~70 ms
-- each). Now it runs when the game creates a player controller, with a backup every 30 s.
-- Rollback: JOINPLACE_ON_NEW_PC = false (back to every 5 s).
JOINPLACE_ON_NEW_PC = true
if JOINPLACE_ON_NEW_PC and not DA_jpNotify then
  DA_jpNotify = true
  local ok, err = pcall(NotifyOnNewObject, "/Script/Engine.PlayerController", function() if DA_jp then DA_jp.pcsDirty = true end end)
  if not ok then JOINPLACE_ON_NEW_PC = false; print("[DATools] [joinplace] new-controller notice not available - searching every 5 s\n") end
end
function DA_joinPlaceStep()
  local every = JOINPLACE_ON_NEW_PC and 30 or 5
  if (not DA_jp.pcs) or DA_jp.pcsDirty or (os.clock() - (DA_jp.pcsAt or -100) > every) then
    DA_jp.pcsDirty = false
    DA_jp.pcs = FindAllOf("PlayerController") or {}
    DA_jp.pcsAt = os.clock()
  end
  local hostHero, remotes = nil, {}
  for _, pc in pairs(DA_jp.pcs) do
    if pc and pc:IsValid() then
      local isLocal = false
      pcall(function() isLocal = pc:IsLocalController() end)
      local pw
      pcall(function() pw = pc.Pawn; if not (pw and pw:IsValid()) then pw = nil end end)
      if isLocal then
        if pw and not hostHero then hostHero = pw end
      elseif pw then
        remotes[#remotes + 1] = { pc = pc, hero = pw }
      end
    end
  end
  if not hostHero then return end
  for i, r in ipairs(remotes) do
    local key = r.hero:GetFName():ToString()
    if not DA_jp.placed[key] then
      DA_jp.placed[key] = true
      local ok, err = pcall(function()
        local hl = hostHero:K2_GetActorLocation()
        local rv = hostHero:GetActorRightVector()
        local rot = hostHero:K2_GetActorRotation()
        local before = r.hero:K2_GetActorLocation()
        local side = (i % 2 == 1) and 1 or -1
        local dest = { X = hl.X + rv.X * 150 * side, Y = hl.Y + rv.Y * 150 * side, Z = hl.Z + 60 }
        local moved = r.hero:K2_TeleportTo(dest, rot)
        -- 22 Dec 20:25: joined players faced the wrong way after a camp return - the hero was turned but its
        -- controller wasn't, and the controller's facing wins. Turn the controller too (and tell the joined PC).
        if FACE_LIKE_HOST then
          local yaw = { Pitch = 0, Yaw = rot.Yaw, Roll = 0 }
          pcall(function() r.pc:SetControlRotation(yaw) end)
          pcall(function() r.pc:ClientSetRotation(yaw, true) end)
        end
        local after = r.hero:K2_GetActorLocation()
        log("[joinplace] %s (%s): from %.0f %.0f %.0f -> %.0f %.0f %.0f (teleport %s), host hero at %.0f %.0f %.0f",
            key, r.pc:GetFName():ToString(), before.X, before.Y, before.Z, after.X, after.Y, after.Z,
            tostring(moved), hl.X, hl.Y, hl.Z)
      end)
      if not ok then log("[joinplace] %s: couldn't move: %s", key, tostring(err)) end
      pcall(DA_heroCompare, r.hero, hostHero, "host")
    end
  end
end
function DA_joinPlaceStart()
  if not JOIN_HERO_PLACE then return end
  DA_jp.run = DA_jp.run + 1
  local run, n = DA_jp.run, 0
  log("[joinplace] watching for joined players' heroes (10 min)")
  local function step()
    if DA_jp.run ~= run then return end
    n = n + 1
    ExecuteInGameThread(function()
      local ok, e = pcall(DA_joinPlaceStep)
      if not ok then log("[joinplace] error: %s", tostring(e)) end
    end)
    if n < 600 then ExecuteWithDelay(1000, step) end
  end
  step()
end

-- 20 Dec 22:16 (read-only): compare a joined hero with a normal one - collision, capsule, movement mode,
-- height - every 0.5 s for 5 s. Used by the host placement and by Ctrl+Shift+F6 on the joined PC.
function DA_heroDesc(h)
  local d = h:GetFName():ToString()
  pcall(function() d = d .. " coll=" .. tostring(h:GetActorEnableCollision()) end)
  pcall(function() d = d .. " capsule=" .. tostring(h.CapsuleComponent:GetCollisionEnabled()) end)
  pcall(function() d = d .. " profile=" .. h.CapsuleComponent:GetCollisionProfileName():ToString() end)
  pcall(function() d = d .. " move=" .. tostring(h.CharacterMovement.MovementMode) end)
  pcall(function() d = d .. " gravity=" .. tostring(h.CharacterMovement.GravityScale) end)
  pcall(function() d = d .. " hidden=" .. tostring(h.bHidden) end)
  pcall(function() d = d .. " role=" .. tostring(h.Role) end)
  pcall(function() local l = h:K2_GetActorLocation(); d = d .. string.format(" z=%.0f", l.Z) end)
  -- 20 Dec 22:21 (read-only): why nothing stops a falling hero
  pcall(function() local c = h.CapsuleComponent; d = d .. string.format(" capsuleSize=%.0fx%.0f", c:GetScaledCapsuleRadius(), c:GetScaledCapsuleHalfHeight()) end)
  pcall(function() d = d .. " capsuleRegistered=" .. tostring(h.CapsuleComponent:IsRegistered()) end)
  pcall(function() d = d .. " capsuleVsWorldStatic=" .. tostring(h.CapsuleComponent:GetCollisionResponseToChannel(0)) end)
  pcall(function() local u = h.CharacterMovement.UpdatedComponent; d = d .. " moveDrives=" .. ((u and u:IsValid()) and u:GetFName():ToString() or "none") end)
  pcall(function() d = d .. " moveActive=" .. tostring(h.CharacterMovement:IsActive()) end)
  pcall(function() d = d .. " moveTick=" .. tostring(h.CharacterMovement:IsComponentTickEnabled()) end)
  pcall(function()
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local l = h:K2_GetActorLocation()
    local hit = {}
    local got = ksl:LineTraceSingle(h, l, { X = l.X, Y = l.Y, Z = l.Z - 5000 }, 0, false, {}, 0, hit, true, { R = 0, G = 0, B = 0, A = 0 }, { R = 0, G = 0, B = 0, A = 0 }, 0)
    local who = "nothing"
    pcall(function() local a = hit.Actor and hit.Actor:Get() or hit.Actor; if a and a:IsValid() then who = a:GetFName():ToString() end end)
    d = d .. " groundBelow=" .. tostring(got) .. "(" .. who .. ")"
  end)
  return d
end
function DA_heroCompare(newHero, refHero, tag)
  for i = 1, 10 do
    ExecuteWithDelay(i * 500, function() ExecuteInGameThread(function()
      pcall(function() if newHero:IsValid() then log("[herocmp] %s +%.1fs joined: %s", tag, i / 2, DA_heroDesc(newHero)) end end)
      pcall(function() if refHero and refHero:IsValid() and (i == 1 or i == 10) then log("[herocmp] %s +%.1fs normal: %s", tag, i / 2, DA_heroDesc(refHero)) end end)
    end) end)
  end
end

-- 20 Dec 22:28 (read-only): which sections of the current map are loaded/visible on this PC.
function DA_streamReport(tag)
  local pc
  for _, c in pairs(FindAllOf("PlayerController") or {}) do
    local okL, isL = pcall(function() return c:IsValid() and c:IsLocalController() end)
    if okL and isL then pc = c; break end
  end
  if not pc then log("[stream] %s: no local player controller", tag); return end
  local world
  pcall(function() world = pc:GetWorld() end)
  if not (world and world:IsValid()) then log("[stream] %s: no world", tag); return end
  local list
  pcall(function() list = world.StreamingLevels end)
  local n = 0
  pcall(function() n = list:GetArrayNum() end)
  local loaded, visible, wanted = 0, 0, 0
  local lines = {}
  for i = 1, n do
    local ls
    pcall(function() ls = list[i] end)
    if ls and ls:IsValid() then
      local name, L, V, SL, SV, P = "?", "?", "?", "?", "?", "?"
      pcall(function() name = ls:GetWorldAssetPackageFName():ToString() end)
      if name == "?" then pcall(function() name = ls:GetFName():ToString() end) end
      pcall(function() L = tostring(ls:IsLevelLoaded()) end)
      pcall(function() V = tostring(ls:IsLevelVisible()) end)
      pcall(function() SL = tostring(ls:ShouldBeLoaded()) end)
      pcall(function() SV = tostring(ls.bShouldBeVisible) end)
      pcall(function() P = tostring(ls:IsStreamingStatePending()) end)
      if L == "true" then loaded = loaded + 1 end
      if V == "true" then visible = visible + 1 end
      if SL == "true" then wanted = wanted + 1 end
      -- 22:33: only list sections that are loaded or marked to load (the full list is 726 long)
      if L == "true" or SL == "true" or V == "true" or P == "true" then
        lines[#lines + 1] = string.format("%s loaded=%s visible=%s shouldLoad=%s shouldShow=%s pending=%s", name, L, V, SL, SV, P)
      end
    end
  end
  local wn = "?"
  pcall(function() wn = world:GetFullName() end)
  log("[stream] %s: world %s, %d sections, %d should load, %d loaded, %d visible", tag, wn, n, wanted, loaded, visible)
  for i, l in ipairs(lines) do
    if i <= 80 then log("[stream]   %s", l) end
  end
  if #lines > 80 then log("[stream]   ... %d more not shown", #lines - 80) end
end

-- 21 Dec 18:42 (approved): hosting steps in one function, used by F8 and by the automatic re-host after
-- a mission (the host reloads camp offline when a mission ends, which drops joined players). Kept as a
-- function so the future room-code / menu flow can call it too. Rollback: AUTO_REHOST = false.
AUTO_REHOST = false   -- 21 Dec 19:34: off - "create session" does nothing after a mission return
DA_hosting = false
-- 21 Dec 19:02 (approved): after camp reloads, the game keeps its old session record, so "create session"
-- does nothing. When we've hosted before, clear it first with the game's own matchmaking clean-up.
HOST_CLEANUP_FIRST = true
function DA_hostSessionState()
  local st = "?"
  pcall(function() st = tostring(FindFirstOf("Tuq_Net_Manager_UE"):GetNetworkSessionState()) end)
  local sa = "?"
  pcall(function() sa = tostring(StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(FindFirstOf("PlayerController"))) end)
  return st, sa
end
function DA_hostStart(why)
  log("[host] start hosting (%s)", tostring(why))
  if RETURN_WATCH then
    pcall(DA_rwHooks)
    pcall(DA_sessSnap, "F8 pressed (before hosting)")
    ExecuteWithDelay(8000, function() ExecuteInGameThread(function() pcall(DA_sessSnap, "hosting (F8) +8s") end) end)
  end
  local cleanFirst = HOST_CLEANUP_FIRST and DA_hostedBefore
  DA_hosting = true
  DA_hostedBefore = true
  local function startCalls()
    local h = helper(); if not h then return end
    try("SetHostMultiplayer(true)", function() return h:SetHostMultiplayer(true) end)
    try("CreateMultiplayerSession(true)", function() return h:CreateMultiplayerSession(true) end)
    try("StartMultiplayerSession()", function() return h:StartMultiplayerSession() end)
    status()
    for _, ms in ipairs({ 500, 2500, 6000 }) do
      ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
        local st, sa = DA_hostSessionState()
        log("[host] %d ms after hosting calls: session state %s (2 = creating), offline=%s", ms, st, sa)
      end) end)
    end
  end
  if cleanFirst then
    ExecuteInGameThread(function()
      local st, sa = DA_hostSessionState()
      log("[host] hosted before - clearing the old session first (session state %s, offline=%s)", st, sa)
      local nm = FindFirstOf("Tuq_Net_Manager_UE")
      local ok, err = pcall(function() nm:CleanUpMatchmaking(true) end)
      log("[host] CleanUpMatchmaking(true) -> %s", ok and "called" or tostring(err))
      ExecuteWithDelay(1500, function() ExecuteInGameThread(function()
        local st2, sa2 = DA_hostSessionState()
        log("[host] 1.5 s after clean-up: session state %s, offline=%s - now hosting", st2, sa2)
        startCalls()
      end) end)
    end)
  else
    ExecuteInGameThread(startCalls)
  end
  -- 20 Dec 15:36: read-only network check 5 s after hosting (driver in use, ports open)
  ExecuteWithDelay(5000, function() ExecuteInGameThread(function()
    if DA_netCheck then pcall(DA_netCheck, "5 s after hosting") end
    if DA_joinCheck then pcall(DA_joinCheck, "5 s after hosting") end
  end) end)
  -- 20 Dec 21:04 (approved): switch the game's own "joining allowed" on when hosting (1 s and 4 s after).
  if DA_netTrace then pcall(DA_netTrace, "host " .. tostring(why)) end
  if DA_joinPlaceStart then pcall(DA_joinPlaceStart) end
  if HOST_ALLOW_JOIN then
    for _, ms in ipairs({ 1000, 4000 }) do
      ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
        local nm = FindFirstOf("Tuq_Net_Manager_UE")
        if not (nm and nm:IsValid()) then log("[host] TuqNet manager not found - joining not switched on") return end
        local ok, err = pcall(function() nm:Set_IsJoiningAllowed(true) end)
        log("[host] Set_IsJoiningAllowed(true) %d ms after hosting -> %s", ms, ok and "ok" or tostring(err))
      end) end)
    end
  end
end
function DA_autoRehostCheck()
  if not (AUTO_REHOST and DA_hosting) then return end
  local ok, standalone = pcall(function()
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    return ksl:IsStandalone(FindFirstOf("PlayerController"))
  end)
  log("[host] back in camp while hosting: offline=%s", tostring(ok and standalone))
  if ok and standalone == true then DA_hostStart("back in camp after a mission - camp reloaded offline") end
end

HOST_ALLOW_JOIN = true
RegisterKeyBind(Key.F8, function()
  log("F8 pressed: HOST")
  if HOST_JOIN_EXCLUSIVE then pcall(DA_cancelJoin, "F8 pressed") end
  DA_hostStart("F8")
end)

RegisterKeyBind(Key.F9, function()
  local addr = readAddress()
  log("F9 pressed: JOIN %s", addr)
  ExecuteInGameThread(function()
    local h = helper(); if not h then return end
    try("RequestTransitionToJoinSession(" .. addr .. ")", function() return h:RequestTransitionToJoinSession(addr) end)
  end)
end)

-- Ctrl+J: direct join. The game's own join-by-address (F9) is really a Steam server-list
-- search filtered on "Address", so it fails whenever Steam doesn't list the host.
-- This skips Steam entirely and asks the engine to connect straight to the IP.
local function firstLocalPC()
  if DA_livePCs then local live = DA_livePCs(); if live[1] then return live[1] end end
  for _, pc in pairs(FindAllOf("PlayerController") or {}) do
    if pc:IsValid() then
      local okc, cid = pcall(function() return DA_cidOf(pc) end)
      if okc and cid == 0 then return pc end
    end
  end
end

-- 21 Dec 18:08 (approved): before joining, save this PC's hero in camp into its own slot (the same save the
-- game makes when you leave camp), so it becomes "last played" - the joined PC builds the hero from the
-- last-played character. Backs up first; joins only if the selected save then reads as last played.
JOIN_PRESAVE = true
-- 22 Dec 22:10 (approved): LAN test of the WebRTC bridge (DABridge.exe). On the JOINING PC only, while a file
-- named bridge_test.txt sits in the mod folder, the game's connect goes to the local bridge
-- (127.0.0.1:7790) instead of the host's address. LAN discovery, the beacon, follow-the-host timing and the
-- host PC are unchanged. Rollback: delete bridge_test.txt.
BRIDGE_PORT = 7790
-- 23 Dec 18:16 (approved): stage 5 - the mod starts the bridge itself, hidden, through DASplitView.dll
-- (da_bridge_start), and the bridge closes when the game does. Host: when this PC starts hosting, a host bridge
-- with a random 4-letter code; the code shows in camp after Current Session. Join (test switch until the menus
-- exist): put the host's code in bridge_join.txt in the mod folder. Rollback: BRIDGE_AUTO = false.
BRIDGE_AUTO = true
DA_br = DA_br or { role = nil, code = nil, status = nil, statusAt = 0, peers = 0 }
do
  local f = io.open(DA_modDir .. "/bridge_test.txt", "r")   -- 22 Dec test switch: bridge started by hand
  BRIDGE_TEST = f ~= nil
  if f then f:close() end
  local j = io.open(DA_modDir .. "/bridge_join.txt", "r")
  if j then
    local c = (j:read("l") or ""):upper():match("^%s*(%a%a%a%a)%s*$"); j:close()
    if c then DA_br.joinCode = c; BRIDGE_TEST = true end
  end
  if BRIDGE_TEST then print(string.format("[DATools] [bridge] joins go through the bridge on 127.0.0.1:7790%s\n",
    DA_br.joinCode and (" (code " .. DA_br.joinCode .. ", started by the mod)") or " (bridge started by hand)")) end
end
function DA_bridgeRun(role, code)
  if not BRIDGE_AUTO then return false end
  local f = io.open(DA_modDir .. "/bridge_cmd.txt", "w")
  if not f then return false end
  f:write(role .. " " .. code .. "\n"); f:close()
  local ok, err = DA_dllCall("da_bridge_start")
  if not ok then log("[bridge] could not start the bridge: %s", tostring(err)); return false end
  DA_br.role, DA_br.code, DA_br.statusAt = role, code, 0
  log("[bridge] %s bridge started, code %s", role, code)
  return true
end
function DA_bridgeNewCode()
  local abc, c = "ABCDEFGHJKLMNPQRSTUVWXYZ", ""
  for _ = 1, 4 do local i = math.random(1, #abc); c = c .. abc:sub(i, i) end
  return c
end
-- 24 Dec 13:24 (approved, stage 6a): the host keeps one code across launches (host_code.txt), so friends
-- can reuse it. A new code is only made if the server says the code is taken twice in a row.
-- Rollback: ONLINE_CODE_KEEP = false (a new random code every launch, as before).
ONLINE_CODE_KEEP = true
function DA_hostCode(fresh)
  if not ONLINE_CODE_KEEP then return DA_bridgeNewCode() end
  local path = DA_modDir .. "/host_code.txt"
  if not fresh then
    local f = io.open(path, "r")
    if f then
      local c = (f:read("l") or ""):upper():match("^%s*([A-HJ-NP-Z][A-HJ-NP-Z][A-HJ-NP-Z][A-HJ-NP-Z])%s*$"); f:close()
      if c then return c end
    end
  end
  local c = DA_bridgeNewCode()
  local f = io.open(path, "w"); if f then f:write(c .. "\n"); f:close() end
  log("[bridge] new host code %s saved for next time", c)
  return c
end
function DA_bridgeStatus()   -- the bridge's own state, read at most every 3 s
  if not DA_br.role then return nil end
  if os.time() - (DA_br.statusAt or 0) < 3 then return DA_br.status end
  DA_br.statusAt = os.time()
  local st
  local f = io.open(DA_modDir .. "/bridge/bridge_status.txt", "r")
  if f then
    local l = f:read("l") or ""; f:close()
    st = l:match("|state=(%a+)")
    DA_br.detail = l:match("|detail=(.*)$")
    DA_br.peers = tonumber(l:match("|peers=(%d+)") or "0") or 0
  end
  if st ~= DA_br.status then log("[bridge] status: %s (peers %d)", tostring(st), DA_br.peers or 0) end
  DA_br.status = st
  return st
end
-- 24 Dec 15:16: with joining in Manage Session, the join bridge starts when Connect is pressed - not at
-- start-up from a code left over from last time (which also blocked hosting).
if BRIDGE_AUTO and DA_br.joinCode then
  os.remove(DA_modDir .. "/bridge_join.txt")
  print(string.format("[DATools] [bridge] leftover join code %s cleared at start-up (it is still offered in the join box)\n", DA_br.joinCode))
  DA_br.joinCode = nil
  local t = io.open(DA_modDir .. "/bridge_test.txt", "r"); BRIDGE_TEST = t ~= nil; if t then t:close() end
end
-- the join code is read again at every connect, so it can be typed into bridge_join.txt while the game runs
function DA_bridgeJoinCode()
  local j = io.open(DA_modDir .. "/bridge_join.txt", "r")
  if not j then return nil end
  local c = (j:read("l") or ""):upper():match("^%s*(%a%a%a%a)%s*$"); j:close()
  return c
end
function DA_bridgeAddr(addr)
  local code = BRIDGE_AUTO and DA_bridgeJoinCode()
  if code then
    DA_br.joinCode = code; BRIDGE_TEST = true
    if DA_br.role ~= "join" or DA_br.code ~= code then pcall(DA_bridgeRun, "join", code) end
  end
  if not BRIDGE_TEST then return addr end
  local b = "127.0.0.1:" .. tostring(BRIDGE_PORT)
  log("[bridge] test: %s -> %s (through the bridge)", tostring(addr), b)
  return b
end
function DA_joinTravel(addr)
  addr = DA_bridgeAddr(addr)
  if DA_follow and DA_follow.active and not DA_follow.viaPresave then DA_follow.active = false; log("[follow] cancelled by a manual join"); pcall(DA_waitOverlayHide, "manual join") end
  if DA_netTrace then pcall(DA_netTrace, "join Ctrl+J") end
  local pc = firstLocalPC()
  if not pc then log("no local player controller"); return end
  local ok, err = pcall(function()
    pc:ClientTravel(addr, 0, false, { A = 0, B = 0, C = 0, D = 0 })
  end)
  log("ClientTravel(%s) -> %s", addr, ok and "called" or ("ERROR " .. tostring(err)))
  if not ok then
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local ok2, err2 = pcall(function() ksl:ExecuteConsoleCommand(pc, "open " .. addr, pc) end)
    log("console 'open %s' -> %s", addr, ok2 and "called" or ("ERROR " .. tostring(err2)))
  end
end
function DA_joinLastPlayed(sg)
  local name, flag
  pcall(function()
    local info = sg:Get_SelectedCharacterProfileInfo({ _ID = 0 })
    name = tostring(DA_profileField(info, "_CharacterProfileName"))
    flag = DA_profileField(info, "_IsLastPlayedCharacter")
  end)
  return name, flag
end
function DA_joinPreSave(addr)
  local pc = firstLocalPC()
  if not (pc and pc:IsValid()) then log("[presave] no local player controller - not joining"); return end
  local isHost = false
  pcall(function() isHost = pc:HasAuthority() end)
  if not isHost then log("[presave] already joined to someone - not joining again"); return end
  local sg
  for _, o in pairs(FindAllOf("Tuq_Game_ECS_SaveGame_UE") or {}) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then sg = o; break end
  end
  if not sg then log("[presave] save system not found - not joining"); return end
  local profile, flag = DA_joinLastPlayed(sg)
  log("[presave] selected save %s, last-played flag %s", tostring(profile), tostring(flag))
  -- 21 Dec 18:17: the in-memory flag already reads "last played" as soon as you pick a character, but the
  -- joined game reloads the profile from disk, where the old character is still last played. So always save.
  if not profile or profile == "nil" or profile == "" then log("[presave] no selected save - not joining"); return end
  local hero
  pcall(function() local pw = pc.Pawn; if pw and pw:IsValid() then hero = pw end end)
  if not hero then log("[presave] no hero in camp - pick your character first, then Ctrl+J"); return end
  local heroName = hero:GetFName():ToString():lower()
  local kind = (profile:match("^([^_]+)_") or profile):lower()
  if not (heroName:find(kind, 1, true) or (kind:find("catti", 1, true) and heroName:find("catti", 1, true))) then
    log("[presave] hero in camp (%s) doesn't match the selected save (%s) - not saving, not joining", heroName, profile)
    return
  end
  local la = os.getenv("LOCALAPPDATA")
  if not la then log("[presave] save folder not found - not saving without a backup"); return end
  local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeJoinSave"
  local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
  log("[presave] backup -> %s (%s)", dst, tostring(rc))
  if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then
    log("[presave] backup failed - not saving, not joining"); return
  end
  local req = { _Character = hero, _CharacterHandle = { _CharacterName = profile, _UserID = { _ID = 0 } } }
  local ok, err = pcall(function() sg:Request_CopyFromCharacter(req, pc) end)
  log("[presave] save hero %s -> %s: %s", hero:GetFName():ToString(), profile, ok and "requested" or tostring(err))
  if not ok then log("[presave] save failed - not joining"); return end
  ExecuteWithDelay(700, function() ExecuteInGameThread(function()
    local ok2, err2 = pcall(function() sg:Request_SaveUserProfile({}, pc) end)
    log("[presave] write save file -> %s", ok2 and "requested" or tostring(err2))
    ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
      local p2, f2 = DA_joinLastPlayed(sg)
      log("[presave] after saving: selected %s, last-played flag %s", tostring(p2), tostring(f2))
      if p2 == profile then
        pcall(DA_lastPlayedLog, "after presave")
        DA_joinPresaved = profile
        DA_joinTravel(addr)
      else
        log("[presave] selected save changed to %s - NOT joining. Go back to character select, pick %s again, then Ctrl+J", tostring(p2), profile)
      end
    end) end)
  end) end)
end

RegisterKeyBind(Key.J, {ModifierKey.CONTROL}, function()
  local addr = readAddress()
  -- 21 Dec 19:02: ignore Ctrl+J while a join is already under way (20 s)
  if DA_joinBusyUntil and os.time() < DA_joinBusyUntil then
    log("Ctrl+J pressed again while a join is in progress - ignored")
    return
  end
  DA_joinBusyUntil = os.time() + 20
  log("Ctrl+J pressed: DIRECT JOIN %s (no Steam lookup)", addr)
  -- 20 Dec 23:06: remember which save this PC has selected before joining (after joining, the save
  -- system reports the host's selection). Ctrl+Shift+F8 uses this.
  ExecuteInGameThread(function()
    pcall(function() if DA_joinRememberProfile then DA_joinRememberProfile() end end)
    if JOIN_PRESAVE then
      local ok, e = pcall(DA_joinPreSave, addr)
      if not ok then log("[presave] error: %s - not joining", tostring(e)) end
    else
      DA_joinTravel(addr)
    end
  end)
end)

RegisterKeyBind(Key.F6, function()
  log("F6 pressed: STATUS")
  ExecuteInGameThread(status)
end)

log("hosting keys: F8 = host, F9 = join via Steam lookup, Ctrl+J = direct join (no Steam), F6 = status")

-- ---------------------------------------------------------------------------
-- Split-screen helper: F5 = ask the game mode to spawn a hero for every
-- local player that has none (players created with Ctrl+Y have no hero).
-- ---------------------------------------------------------------------------
local function spawnMissingPawns()
  local gm = FindFirstOf("GameModeBase")
  if not (gm and gm:IsValid()) then log("no GameMode found (are you the host / in solo?)"); return end
  log("GameMode: %s", gm:GetFullName())
  local pcs = FindAllOf("PlayerController") or {}
  -- The game's own duplicate-hero switch: without it, player 2 spawning as player 1's hero
  -- sends player 1 back to character select.
  for _, pc in pairs(pcs) do
    if pc:IsValid() and not pc:GetFullName():find("Default__", 1, true) then
      local ok = pcall(function() pc._SkipUniqueCharacterCheck = true end)
      local now = "?"
      pcall(function() now = tostring(pc._SkipUniqueCharacterCheck) end)
      log("%s: _SkipUniqueCharacterCheck -> %s (%s)", pc:GetFName():ToString(), now, ok and "set" or "not settable")
    end
  end
  local n = 0
  -- group 4: the controllers to give heroes come from the register (compared with the old filter)
  local spawnList = pcs
  if DA_g4() then
    local legacy, seatN = {}, 0
    for _, pc in pairs(pcs) do
      local okL = false
      pcall(function() okL = pc:IsValid() and (not DA_isLiveLocalPC or DA_isLiveLocalPC(pc)) end)
      if okL then local c; pcall(function() c = DA_cidOf(pc) end); if type(c) == "number" then legacy[c + 1] = pc end end
    end
    local reg = DA_seats.controllers()
    DA_seats.compareControllers("G4 spawn pass", legacy, reg)
    spawnList = {}
    for _, pc in pairs(reg) do spawnList[#spawnList + 1] = pc end
  end
  for _, pc in pairs(spawnList) do
    if pc:IsValid() and (not DA_isLiveLocalPC or DA_isLiveLocalPC(pc)) then
      local idx, hasPawn = "?", false
      pcall(function() idx = tostring(DA_cidOf(pc)) end)
      pcall(function() hasPawn = pc.Pawn:IsValid() end)
      log("controller %s (local id %s) pawn=%s", pc:GetFullName(), idx, tostring(hasPawn))
      if not hasPawn then
        local ok, err = pcall(function() gm:RestartPlayer(pc) end)
        log("  RestartPlayer -> %s", ok and "called" or ("ERROR " .. tostring(err)))
        local after = false
        pcall(function() after = pc.Pawn:IsValid() end)
        log("  pawn now: %s%s", tostring(after), after and (" " .. pc.Pawn:GetFullName()) or "")
        n = n + 1
      end
    end
  end
  log("spawn pass done, %d controller(s) without a hero", n)
end

-- Spawning player 2's hero leaves the game's master volume muted (it behaves as if the
-- window lost focus). Alt-Tab fixes it, so do what the game does on regaining focus.
local function restoreAudio()
  for _, pc in pairs(FindAllOf("CothPlayerControllerBP_C") or {}) do
    if pc:IsValid() and not pc:GetFullName():find("Default__", 1, true) then
      local ok, err = pcall(function() pc:OnWindowFocusChanged(true) end)
      log("restore audio via %s OnWindowFocusChanged(true) -> %s",
          pc:GetFullName():match("([^%.]+)$") or "?", ok and "ok" or tostring(err))
    end
  end
end

RegisterKeyBind(Key.F5, function()
  log("F5 pressed: spawn heroes for local players without one")
  ExecuteInGameThread(function()
    local ok, err = pcall(spawnMissingPawns)
    if not ok then log("spawn error: %s", tostring(err)) end
    -- (moveP2ToP1 is defined further down; reach it through a global set there)
    if DA_moveP2ToP1 then pcall(DA_moveP2ToP1); ExecuteWithDelay(250, function() ExecuteInGameThread(function() pcall(DA_moveP2ToP1) end) end) end
  end)
  -- give the game a moment to finish setting the hero up, then bring the sound back
  ExecuteWithDelay(1500, function() ExecuteInGameThread(function() pcall(restoreAudio) end) end)
  ExecuteWithDelay(4000, function() ExecuteInGameThread(function() pcall(restoreAudio) end) end)
end)
log("split-screen key: F5 = spawn heroes for extra local players")

-- ---------------------------------------------------------------------------
-- F4 = broad dump: every function on the local-player / party / save classes,
-- plus live state of the local players (controller id, unique net id, hero).
-- ---------------------------------------------------------------------------
local CLASS_PATTERNS = { "LocalPlayer", "PartyManagement", "LocalPlayersManager", "SaveGame", "Save_", "Profile", "CharacterSelect", "HeroSelect", "Loadout" }

local function wantClass(full)
  for _, p in ipairs(CLASS_PATTERNS) do if full:find(p, 1, true) then return true end end
  return false
end

local function broadDump()
  local count = 0
  ForEachUObject(function(obj)
    local ok, full = pcall(function() return obj:GetFullName() end)
    if not ok or not full:find("^Function ") then return end
    local path = full:sub(10)
    local cls = path:match("^(.-):") or ""
    if wantClass(cls) then
      log("FN %s (%s)", path, describeFn(obj))
      count = count + 1
    end
  end)
  log("broad dump: %d functions", count)

  -- live local players (each step checked; never chain through a possibly-null object)
  for _, lp in pairs(FindAllOf("LocalPlayer") or {}) do
    if lp:IsValid() then
      local line = lp:GetFullName()
      local okc, cid = pcall(function() return lp.ControllerId end)
      line = line .. " controllerId=" .. tostring(okc and cid or "?")
      local okp, pc = pcall(function() return lp.PlayerController end)
      if okp and pc and pc:IsValid() then
        line = line .. " pc=" .. pc:GetFName():ToString()
        local okn, pawn = pcall(function() return pc.Pawn end)
        if okn and pawn and pawn:IsValid() then line = line .. " pawn=" .. pawn:GetFName():ToString() else line = line .. " pawn=none" end
      else
        line = line .. " pc=none"
      end
      log("LOCALPLAYER %s", line)
    end
  end
  for _, sys in pairs(FindAllOf("Tuq_Gameplay_ECS_LocalPlayer_System_UE") or {}) do
    if sys:IsValid() then log("LOCALPLAYER SYSTEM %s", sys:GetFullName()) end
  end
  for _, c in pairs(FindAllOf("Tuq_Gameplay_ECS_LocalPlayer_UE") or {}) do
    if c:IsValid() then log("LOCALPLAYER COMPONENT %s", c:GetFullName()) end
  end
end

RegisterKeyBind(Key.F4, function()
  log("F4 pressed: broad dump")
  ExecuteInGameThread(function()
    local ok, err = pcall(broadDump)
    if not ok then log("broad dump error: %s", tostring(err)) end
  end)
end)
log("F4 = broad dump of local-player/party/save functions")

-- ---------------------------------------------------------------------------
-- Tuque's own local-player path.
--   F3 = LocalPlayersManager.CreateLocalPlayers(), then report
--   F2 = report only
-- ---------------------------------------------------------------------------
local function count(v)
  if v == nil then return "nil" end
  local ok, n = pcall(function() return #v end)
  if ok then return tostring(n) end
  ok, n = pcall(function() return v:GetArrayNum() end)
  if ok then return tostring(n) end
  return tostring(v)
end

local function anyContext()
  local pc = FindFirstOf("PlayerController")
  if pc and pc:IsValid() then return pc end
  return nil
end

local function localPlayerReport()
  local ctx = anyContext()
  local mgr = FindFirstOf("Tuq_Gameplay_LocalPlayers_LocalPlayersManager_UE")
  if mgr and mgr:IsValid() then
    log("manager: %s", mgr:GetFullName())
    try("GetNumberOfLocalPlayers", function() return mgr:GetNumberOfLocalPlayers() end)
    try("GetSecondaryLocalPlayers (count)", function() return count(mgr:GetSecondaryLocalPlayers()) end)
  else
    log("LocalPlayersManager instance not found")
  end
  local comp = FindFirstOf("Tuq_Gameplay_ECS_LocalPlayer_UE")
  if comp and comp:IsValid() and ctx then
    try("Members (count)", function() return count(comp:Get_Members(ctx)) end)
    try("SignedInMembers (count)", function() return count(comp:Get_SignedInMembers(ctx)) end)
    try("PawnCreatedMembers (count)", function() return count(comp:Get_PawnCreatedMembers(ctx)) end)
    try("ControllerClaimedMembers (count)", function() return count(comp:Get_ControllerClaimedMembers(ctx)) end)
    try("NumberOfUnclaimedControllers", function() return comp:Get_NumberOfUnclaimedControllers(ctx) end)
  else
    log("LocalPlayer ECS component not found")
  end
  local n = 0
  for _, lp in pairs(FindAllOf("LocalPlayer") or {}) do if lp:IsValid() then n = n + 1 end end
  log("engine LocalPlayer objects: %d", n)
end

RegisterKeyBind(Key.F3, function()
  log("F3 pressed: Tuque CreateLocalPlayers")
  ExecuteInGameThread(function()
    local mgr = FindFirstOf("Tuq_Gameplay_LocalPlayers_LocalPlayersManager_UE")
    if mgr and mgr:IsValid() then
      try("LockLocalPlayerCreation(false)", function() return mgr:LockLocalPlayerCreation(false) end)
      try("CreateLocalPlayers()", function() return mgr:CreateLocalPlayers() end)
    else
      log("LocalPlayersManager instance not found")
    end
    local ok, err = pcall(localPlayerReport)
    if not ok then log("report error: %s", tostring(err)) end
  end)
end)

RegisterKeyBind(Key.F2, function()
  log("F2 pressed: local player report")
  ExecuteInGameThread(function()
    local ok, err = pcall(localPlayerReport)
    if not ok then log("report error: %s", tostring(err)) end
  end)
end)
log("F3 = Tuque CreateLocalPlayers + report, F2 = report")

-- ---------------------------------------------------------------------------
-- F1 = compare each local player's hero: actor hidden?, mesh components,
--      which skeletal mesh asset each uses, and whether each is visible.
-- ---------------------------------------------------------------------------
local function heroReport()
  for _, pc in pairs(FindAllOf("PlayerController") or {}) do
    if pc:IsValid() then
      local okp, pawn = pcall(function() return pc.Pawn end)
      local idx = "?"
      pcall(function() idx = tostring(DA_cidOf(pc)) end)
      if not (okp and pawn and pawn:IsValid()) then
        log("PC %s (controller %s): no hero", pc:GetFName():ToString(), idx)
      else
        local hidden = "?"
        pcall(function() hidden = tostring(pawn.bHidden) end)
        log("PC %s (controller %s): hero %s  actorHidden=%s", pc:GetFName():ToString(), idx, pawn:GetFName():ToString(), hidden)
        local pawnName = pawn:GetFullName()
        local n = 0
        for _, cls in ipairs({ "SkeletalMeshComponent", "PoseableMeshComponent" }) do
          for _, c in pairs(FindAllOf(cls) or {}) do
            if c:IsValid() then
              local okO, owner = pcall(function() return c:GetOwner() end)
              if okO and owner and owner:IsValid() and owner:GetFullName() == pawnName then
                n = n + 1
                local meshName, vis, hig, ons, oos = "none", "?", "?", "?", "?"
                pcall(function() local m = c.SkeletalMesh; if m and m:IsValid() then meshName = m:GetFName():ToString() end end)
                pcall(function() vis = tostring(c:IsVisible()) end)
                pcall(function() hig = tostring(c.bHiddenInGame) end)
                pcall(function() ons = tostring(c.bOwnerNoSee) end)
                pcall(function() oos = tostring(c.bOnlyOwnerSee) end)
                log("   %s %s  asset=%s  visible=%s hiddenInGame=%s ownerNoSee=%s onlyOwnerSee=%s",
                    cls, c:GetFName():ToString(), meshName, vis, hig, ons, oos)
              end
            end
          end
        end
        log("   %d mesh component(s)", n)
      end
    end
  end
end

RegisterKeyBind(Key.F1, function()
  log("F1 pressed: hero report")
  ExecuteInGameThread(function()
    local ok, err = pcall(heroReport)
    if not ok then log("hero report error: %s", tostring(err)) end
  end)
end)
log("F1 = hero/mesh report for every local player")

-- ---------------------------------------------------------------------------
-- F11 = dress player 2's hero from YOUR saved character of the same class.
--   lists every saved character profile, picks the one matching player 2's
--   hero, calls SaveGame.Request_CopyToCharacter on player 2's hero, then
--   re-runs the hero report.
-- ---------------------------------------------------------------------------
local HEROES = { "Drizzt", "Bruenor", "Wulfgar", "Cattie", "Catti", "Auralla", "Artemis" }

local function heroClassOf(pawn)
  local n = pawn:GetFName():ToString()
  for _, h in ipairs(HEROES) do if n:find(h, 1, true) then return h end end
  return nil
end

local function unwrap(x)
  if type(x) ~= "userdata" then return x end
  local ok, inner = pcall(function() return x:get() end)
  if ok and inner ~= nil then return inner end
  return x
end

local function profileField(info, field)
  info = unwrap(info)
  local ok, v = pcall(function() return info[field] end)
  if (not ok or v == nil) and type(info) == "table" then
    for k, val in pairs(info) do
      if tostring(k):lower():find(field:lower():gsub("^_", ""), 1, true) then v = val; ok = true; break end
    end
  end
  if not ok or v == nil then return nil end
  v = unwrap(v)
  if type(v) == "userdata" then
    local ok2, s = pcall(function() return v:ToString() end)
    if ok2 then return s end
  end
  return v
end
DA_profileField = profileField   -- 21 Dec: global alias for code placed earlier in the file

-- Which saved profile is player 1 using right now? Player 2 must never use the same one,
-- or both players would write to one save. Asks the game first, then falls back to
-- the "last played" flag in the profile list.
local function p1ProfileName(sg, ctx, infos)
  for _, args in ipairs({ {}, { ctx } }) do
    local ok, info = pcall(function() return sg:Get_SelectedCharacterProfileInfo(table.unpack(args)) end)
    if ok and info ~= nil then
      local n = profileField(info, "_CharacterProfileName")
      if n and tostring(n) ~= "" then return tostring(n), "selected" end
    end
  end
  for _, info in ipairs(infos or {}) do
    local last = profileField(info, "_IsLastPlayedCharacter")
    if last == true or tostring(last) == "true" then
      return tostring(profileField(info, "_CharacterProfileName")), "last played"
    end
  end
  return nil, "unknown"
end

-- 20 Dec 23:00 (approved): Ctrl+Shift+F8 on a joined PC = load this PC's own selected save onto its own
-- joined hero, with the game's own "copy save to character" (the call Ctrl+D uses for couch player 2).
-- Reads the save, doesn't write it. Only on a joined PC, only onto this PC's own hero. Rollback: JOIN_DRESS_KEY = false.
JOIN_DRESS_KEY = true
DA_joinProfile = DA_joinProfile or nil
-- 21 Dec 00:06 (approved, read-only): which character this PC treats as "last played" (consumables follow it)
function DA_lastPlayedLog(tag)
  local sg
  for _, o in pairs(FindAllOf("Tuq_Game_ECS_SaveGame_UE") or {}) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then sg = o; break end
  end
  if not sg then log("[lastplayed %s] save system not found", tag); return end
  local ok, up = pcall(function() return sg:Get_UserProfile() end)
  if not (ok and up and up:IsValid()) then log("[lastplayed %s] no user profile", tag); return end
  local function ticks(dt)
    local t = "?"
    pcall(function() t = tostring(dt.Ticks) end)
    if t == "?" or t == "nil" then pcall(function() t = tostring(dt) end) end
    return t
  end
  local sel = "?"
  pcall(function() local info = sg:Get_SelectedCharacterProfileInfo({ _ID = 0 }); sel = tostring(profileField(info, "_CharacterProfileName")) .. " lastPlayedFlag=" .. tostring(info._IsLastPlayedCharacter) end)
  log("[lastplayed %s] selected now: %s", tag, sel)
  local n = 0
  pcall(function()
    up._CharacterProfiles:ForEach(function(i, el)
      local cp = el:get()
      n = n + 1
      local name, lp, sv, ld = "?", "?", "?", "?"
      pcall(function() name = cp._CharacterName:ToString() end)
      pcall(function() lp = ticks(cp._LastPlayedTimestampUtc) end)
      pcall(function() sv = ticks(cp._SaveTimestampUtc) end)
      pcall(function() ld = ticks(cp._LoadToActor_TimestampUtc) end)
      log("[lastplayed %s] %s: lastPlayed=%s saved=%s loadedToHero=%s", tag, name, lp, sv, ld)
    end)
  end)
  log("[lastplayed %s] %d character saves on this PC", tag, n)
  if tag == "hero +15s" and DA_joinProfile then
    local now = sel:match("^(%S+)") or sel
    log("[lastplayed] after joining this PC built its hero from %s; you picked %s -> %s", now, DA_joinProfile, now == DA_joinProfile and "MATCH" or "WRONG CHARACTER (don't save; Alt+F4)")
  end
end
function DA_joinRememberProfile()
  local pc = firstLocalPC()
  local sg
  for _, o in pairs(FindAllOf("Tuq_Game_ECS_SaveGame_UE") or {}) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then sg = o; break end
  end
  if not sg then log("[joindress] save system not found before joining - nothing remembered"); return end
  local profile, how
  local okI, info = pcall(function() return sg:Get_SelectedCharacterProfileInfo({ _ID = 0 }) end)
  if okI and info ~= nil then
    local n = profileField(info, "_CharacterProfileName")
    if n and tostring(n) ~= "" then profile, how = tostring(n), "selected (user 0)" end
  end
  if not profile then profile, how = p1ProfileName(sg, pc, nil) end
  DA_joinProfile = profile
  pcall(DA_lastPlayedLog, "at Ctrl+J")
  log("[joindress] before joining, this PC has save '%s' selected (%s) - Ctrl+Shift+F8 will use it", tostring(profile), tostring(how))
end
-- 20 Dec 23:33 (approved, read-only): every hero's equipped consumables and bag size, to compare the PCs
function DA_itemDesc(e)
  local parts = {}
  pcall(function() if e.GetFName and e:IsValid() then parts[#parts + 1] = e:GetFName():ToString() end end)
  for _, f in ipairs({ "_ID", "_Handle", "_ItemID", "_Item", "_Piece", "_PieceID", "_Quantity", "_Name", "_Value" }) do
    pcall(function()
      local v = e[f]
      if v ~= nil then
        local t = tostring(v)
        pcall(function() if v.GetFName and v:IsValid() then t = v:GetFName():ToString() end end)
        pcall(function() if type(v) == "userdata" and v._ID ~= nil then t = tostring(v._ID) end end)
        parts[#parts + 1] = f .. "=" .. t
      end
    end)
  end
  return #parts > 0 and table.concat(parts, " ") or tostring(e)
end
function DA_consumableSnap(tag)
  local n = 0
  for _, o in pairs(FindAllOf("Tuq_Gameplay_ECS_Item_Outfit_UE") or {}) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then
      n = n + 1
      local owner = "?"
      pcall(function() owner = o:GetOwner():GetFName():ToString() end)
      if owner == "?" then pcall(function() owner = "outer " .. o:GetOuter():GetFName():ToString() end) end
      local ok, u = pcall(function() return o:Get_ConsumableUsables() end)
      if not ok or u == nil then
        log("[consumables %s] %s: couldn't read equipped consumables (%s)", tag, owner, tostring(u))
      else
        local list, cur = {}, "?"
        pcall(function() cur = tostring(u._CurrentIndex) .. "/" .. tostring(u._MaxIndex) end)
        pcall(function() u._Usables:ForEach(function(i, el) local e = el:get(); list[#list + 1] = tostring(i) .. ":" .. DA_itemDesc(e) end) end)
        log("[consumables %s] %s: selected %s, %d equipped: %s", tag, owner, cur, #list, table.concat(list, " | "))
      end
    end
  end
  for _, o in pairs(FindAllOf("Tuq_Gameplay_ECS_Item_Storage_UE") or {}) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then
      local owner = "?"
      pcall(function() owner = o:GetOwner():GetFName():ToString() end)
      if owner == "?" then pcall(function() owner = "outer " .. o:GetOuter():GetFName():ToString() end) end
      local cnt, shown = 0, {}
      pcall(function()
        local cur = o:Get_Current()
        cur._StorageMap:ForEach(function(k, v)
          cnt = cnt + 1
          if #shown < 12 then
            local kd, vd = "?", "?"
            pcall(function() kd = DA_itemDesc(k:get()) end)
            pcall(function() vd = DA_itemDesc(v:get()) end)
            shown[#shown + 1] = kd .. "=>" .. vd
          end
        end)
      end)
      log("[consumables %s] bag of %s: %d entries; first: %s", tag, owner, cnt, table.concat(shown, " | "))
    end
  end
  log("[consumables %s] %d outfit components seen", tag, n)
  -- 20 Dec 23:43 (approved, read-only): the consumable items themselves - full name shows whose they are
  for _, o in pairs(FindAllOf("Tuq_Gameplay_ECS_Item_Outfit_UE") or {}) do
    pcall(function() if o:IsValid() then log("[consumables %s] slot record: %s", tag, o:GetFullName()) end end)
  end
  local pieces, c = FindAllOf("Tuq_Gameplay_ECS_Item_Piece_Consumable_UE") or {}, 0
  for _, o in pairs(pieces) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then
      c = c + 1
      if c <= 40 then
        local slot, owner = "?", "?"
        pcall(function() slot = tostring(o:Get_Current()._RadialIndex) end)
        pcall(function() local ow = o:GetOwner(); if ow and ow:IsValid() then owner = ow:GetFName():ToString() end end)
        log("[consumables %s] item %d: slot %s, owner %s, %s", tag, c, slot, owner, o:GetFullName())
      end
    end
  end
  log("[consumables %s] %d consumable items in this game", tag, c)
end
function DA_joinDress()
  if not JOIN_DRESS_KEY then log("[joindress] off"); return end
  local pc = firstLocalPC()
  if not (pc and pc:IsValid()) then log("[joindress] no local player controller"); return end
  local isServer = true
  pcall(function() isServer = pc:HasAuthority() end)
  if isServer then
    log("[joindress] this PC is the host - not loading anything, just logging every hero's consumables")
    DA_consumableSnap("host")
    pcall(DA_lastPlayedLog, "host")
    return
  end
  local hero
  pcall(function() local pw = pc.Pawn; if pw and pw:IsValid() then hero = pw end end)
  if not hero then log("[joindress] no hero yet - press Ctrl+Shift+F6 first"); return end
  local sg
  for _, o in pairs(FindAllOf("Tuq_Game_ECS_SaveGame_UE") or {}) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then sg = o; break end
  end
  if not sg then log("[joindress] save system not found"); return end
  local profile, how = DA_joinProfile, "remembered at Ctrl+J"
  if not profile then log("[joindress] no save was remembered when you pressed Ctrl+J - not loading anything"); return end
  log("[joindress] hero %s, loading this PC's selected save '%s' (%s)", hero:GetFName():ToString(), profile, how)
  -- 20 Dec 23:18 (approved): 1) back up this PC's saves (stop if that fails), 2) select this PC's own save
  -- on the save system it has after joining (it reports the host's selection otherwise, so saves could land
  -- in the wrong slot), 3) copy save to character, 4) copy player state from the save (consumables etc.).
  if not DA_joinDressBackedUp then
    local la = os.getenv("LOCALAPPDATA")
    if not la then log("[joindress] no save folder found - not continuing without a backup"); return end
    local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeJoinDress"
    local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
    log("[joindress] backup -> %s (%s)", dst, tostring(rc))
    if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then
      log("[joindress] backup failed - not continuing"); return
    end
    DA_joinDressBackedUp = true
  end
  local handle = { _CharacterName = profile, _UserID = { _ID = 0 } }
  local okS, errS = pcall(function() sg:Request_SetSelectedCharacter({ _CharacterHandle = handle }, pc) end)
  log("[joindress] select save '%s' -> %s", profile, okS and "requested" or tostring(errS))
  local req = { _Character = hero, _CharacterHandle = handle }
  local ok, err = pcall(function() sg:Request_CopyToCharacter(req, pc) end)
  log("[joindress] copy save to character -> %s", ok and "requested" or tostring(err))
  local ps
  pcall(function() ps = pc.PlayerState end)
  if ps and ps:IsValid() then
    local okP, errP = pcall(function() sg:Request_CopyPlayerState({ _PlayerState = ps, _Operation = 1 }, pc) end)
    log("[joindress] copy player state from save (load) -> %s", okP and "requested" or tostring(errP))
  else
    log("[joindress] no player state - consumables not loaded")
  end
  ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
    local okI, info = pcall(function() return sg:Get_SelectedCharacterProfileInfo({ _ID = 0 }) end)
    local now = "?"
    if okI and info ~= nil then now = tostring(profileField(info, "_CharacterProfileName")) end
    log("[joindress] save now selected on this PC: %s (%s)", now, now == profile and "correct" or "NOT the remembered save - don't let this PC save")
  end) end)
  ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(DA_consumableSnap, "joined +2s") end) end)
  ExecuteWithDelay(10000, function() ExecuteInGameThread(function() pcall(DA_consumableSnap, "joined +10s") end) end)
end
RegisterKeyBind(Key.F8, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  log("Ctrl+Shift+F8 pressed: load my own save onto my joined hero")
  ExecuteInGameThread(function() local ok, e = pcall(DA_joinDress); if not ok then log("[joindress] error: %s", tostring(e)) end end)
end)

local function dressPlayer2()
  local sg = FindFirstOf("Tuq_Game_ECS_SaveGame_UE")
  local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
  if not (sg and sg:IsValid()) then log("SaveGame component not found"); return end
  if not (lib and lib:IsValid()) then log("SaveGame lib not found"); return end

  -- find player 1 (controller 0) and player 2 (controller 1) heroes
  local p1pc, p2pawn
  for _, pc in pairs(FindAllOf("PlayerController") or {}) do
    if pc:IsValid() and (not DA_isLiveLocalPC or DA_isLiveLocalPC(pc)) then
      local okc, cid = pcall(function() return DA_cidOf(pc) end)
      local okp, pawn = pcall(function() return pc.Pawn end)
      if okc and cid == 0 then p1pc = pc end
      if okc and cid == 1 and okp and pawn and pawn:IsValid() then p2pawn = pawn end
    end
  end
  if not p1pc then log("player 1 controller not found"); return end
  if not p2pawn then log("player 2 has no hero yet - press Ctrl+Y then F5 first"); return end
  -- Use player 1's own live save component (it has your profiles loaded). FindFirstOf can
  -- return the blank template instead, which is why this used to do nothing.
  local p1Short = p1pc:GetFullName():match("([^%.]+)$")
  for _, o in pairs(FindAllOf("Tuq_Game_ECS_SaveGame_UE") or {}) do
    if o:IsValid() and o:GetFullName():find(p1Short .. ".", 1, true) then sg = o end
  end
  log("using save component: %s", sg:GetFullName())
  local wanted = heroClassOf(p2pawn)
  log("player 2 hero: %s (class %s)", p2pawn:GetFName():ToString(), tostring(wanted))

  local okU, userProfile = pcall(function() return sg:Get_UserProfile() end)
  if not (okU and userProfile and userProfile:IsValid()) then log("Get_UserProfile failed"); return end
  log("user profile: %s", userProfile:GetFullName())

  local okL, list = pcall(function() return lib:GetAllCharacterProfileInfo(userProfile, p1pc) end)
  if not okL then log("GetAllCharacterProfileInfo error: %s", tostring(list)); return end
  local chosen
  local infos = {}
  log("profile list type: %s", type(list))
  if type(list) == "table" then
    for _, v in pairs(list) do infos[#infos + 1] = v end
  else
    local okF, errF = pcall(function() list:ForEach(function(_, elem) infos[#infos + 1] = elem:get() end) end)
    if not okF then log("ForEach failed: %s", tostring(errF)) end
    if #infos == 0 then
      local okN, n = pcall(function() return list:GetArrayNum() end)
      log("array reports %s element(s)", okN and tostring(n) or "?")
      if okN and n and n > 0 then
        for i = 1, n do
          local okE, e = pcall(function() return list[i] end)
          if okE and e ~= nil then infos[#infos + 1] = e end
        end
      end
    end
  end
  log("found %d saved character profile(s)", #infos)

  -- optional override: first line of p2_profile.txt next to join_address.txt
  local override
  local dir = debug.getinfo(1, "S").source:match("^@(.*)[/\\]Scripts[/\\]")
  if dir then
    local f = io.open(dir .. "/p2_profile.txt", "r")
    if f then override = (f:read("*l") or ""):gsub("^%s+", ""):gsub("%s+$", ""); f:close() end
    if override == "" then override = nil end
  end

  if infos[1] ~= nil then
    local first = unwrap(infos[1])
    local keys = {}
    if type(first) == "table" then for k, _ in pairs(first) do keys[#keys + 1] = tostring(k) end end
    log("first profile: lua type=%s keys=[%s]", type(first), table.concat(keys, ","))
  end
  local p1Profile, how = p1ProfileName(sg, p1pc, infos)
  log("player 1 is using profile %s (%s) - player 2 may not use it", tostring(p1Profile), how)
  if not p1Profile then log("can't tell which profile player 1 uses - refusing, to protect your save"); return end
  for i, info in ipairs(infos) do
    local pname = tostring(profileField(info, "_CharacterProfileName") or "?")
    local cname = tostring(profileField(info, "_CharacterName"))
    local lvl = tostring(profileField(info, "_CharacterLevel"))
    local last = tostring(profileField(info, "_IsLastPlayedCharacter"))
    log("  profile %d: name=%s class=%s level=%s lastPlayed=%s%s", i, pname, cname, lvl, last,
        pname == p1Profile and "  <- player 1" or "")
    if pname == p1Profile then
      -- never hand player 1's own save to player 2
    elseif override then
      if pname == override or tostring(i) == override then chosen = pname end
    elseif not chosen and wanted and (pname:lower():find(wanted:lower(), 1, true) or cname:lower():find(wanted:lower(), 1, true)) then
      chosen = pname
    end
  end
  if override and not chosen then log("p2_profile.txt names '%s' but no profile has that name", override) end
  if not chosen then
    log("no usable profile for player 2 (class '%s', excluding player 1's %s). Pick one in p2_profile.txt.",
        tostring(wanted), tostring(p1Profile))
    return
  end
  log("using profile '%s' for player 2", chosen)

  local req = { _Character = p2pawn, _CharacterHandle = { _CharacterName = chosen, _UserID = { _ID = 0 } } }
  local okR, errR = pcall(function() sg:Request_CopyToCharacter(req, p1pc) end)
  log("Request_CopyToCharacter -> %s", okR and "called" or ("ERROR " .. tostring(errR)))
end

RegisterKeyBind(Key.D, {ModifierKey.CONTROL}, function()
  log("Ctrl+D pressed: dress player 2 from save")
  ExecuteInGameThread(function()
    local ok, err = pcall(dressPlayer2)
    if not ok then log("dress error: %s", tostring(err)) end
  end)
  -- give the game a moment to attach gear, then report
  ExecuteWithDelay(1500, function()
    ExecuteInGameThread(function() pcall(heroReport) end)
  end)
end)
log("Ctrl+D = dress player 2's hero from your saved character")

-- ---------------------------------------------------------------------------
-- Ctrl+H = RECORD: hook save / inventory / equipment / cosmetic / loadout /
-- character-select functions and log every call (in order) from now on.
-- Use it, then go through character select as player 1; the log shows the
-- exact sequence the game uses to spawn and dress a hero.
-- ---------------------------------------------------------------------------
-- Now aimed at the mission launch pad: what runs when players stand on it.
local RECORD_PATTERNS = { "PartyManagement", "LocalPlayer", "GameFlow", "Mission", "Launch", "Travel", "Ready",
                          "Expedition", "Pad", "Portal", "Teleport", "Countdown", "Gate", "Condition", "Quest",
                          "LevelSelect", "Level_Select", "WorldMap", "World_Map", "Map_", "Lobby" }
local recordSeen = {}
local recording = false
local recordCount = 0

local function matchesRecord(path)
  for _, p in ipairs(RECORD_PATTERNS) do if path:find(p, 1, true) then return true end end
  return false
end

local function startRecording()
  if recording then log("already recording (%d hooks)", recordCount); return end
  recording = true
  local seen = {}
  ForEachUObject(function(obj)
    local ok, full = pcall(function() return obj:GetFullName() end)
    if not ok or not full:find("^Function ") then return end
    local path = full:sub(10)
    local cls, fname = path:match("^(.-):(.+)$")
    if not cls or not matchesRecord(cls) then return end
    if fname:find("^Get") or fname:find("^Is") or fname:find("Tick") or fname:find("ExecuteUbergraph")
       or fname:find("__DelegateSignature") then return end
    if seen[path] then return end
    seen[path] = true
    local short = (cls:match("([^%.]+)$") or cls) .. ":" .. fname
    if pcall(RegisterHook, path, function(ctx, ...)
      local who, args = "?", {}
      pcall(function() who = ctx:get():GetFName():ToString() end)
      for k, a in ipairs({ ... }) do
        if k > 5 then break end
        local s = "?"
        pcall(function()
          local v = a:get()
          if type(v) == "userdata" then
            local okN, n = pcall(function() return v:ToString() end)
            if okN and type(n) == "string" then s = n
            else
              local okF, f = pcall(function() return v:GetFName():ToString() end)
              if okF then s = f else
                -- struct: show a few likely fields
                local parts = {}
                for _, fld in ipairs({ "_CharacterName", "_CharacterProfileName", "_CharacterHandle", "_ID", "_UserID", "_Character" }) do
                  local okX, x = pcall(function() return v[fld] end)
                  if okX and x ~= nil then
                    local okS, xs = pcall(function() return x:ToString() end)
                    parts[#parts + 1] = fld .. "=" .. (okS and tostring(xs) or tostring(x))
                  end
                end
                s = #parts > 0 and ("{" .. table.concat(parts, " ") .. "}") or "(struct)"
              end
            end
          else
            s = tostring(v)
          end
        end)
        args[#args + 1] = s
      end
      local key = short .. "|" .. who
      recordSeen[key] = (recordSeen[key] or 0) + 1
      if recordSeen[key] <= 3 then
        log("REC %s (on %s) args: %s", short, who, table.concat(args, " | "))
      elseif recordSeen[key] == 4 then
        log("REC %s (on %s) ... repeating, not logging further", short, who)
      end
    end) then recordCount = recordCount + 1 end
  end)
  log("recording: hooked %d functions", recordCount)
end

RegisterKeyBind(Key.H, {ModifierKey.CONTROL}, function()
  log("Ctrl+H pressed: start recording")
  ExecuteInGameThread(function()
    local ok, err = pcall(startRecording)
    if not ok then log("record error: %s", tostring(err)) end
  end)
end)
log("Ctrl+H = record launch-pad / party / mission calls with their arguments")

-- ---------------------------------------------------------------------------
-- Ctrl+L = load player 2's PlayerState from the save (LoadToActor only - never
-- SaveFromActor), then load the chosen character profile onto player 2's hero.
-- Profile: first line of p2_profile.txt (name or list number), else the
-- highest-level saved profile matching player 2's hero class.
-- ---------------------------------------------------------------------------
local OP_LOAD_TO_ACTOR = 1

-- Find a live (non-template) instance of a class; logs every candidate.
local function findLive(className)
  local found
  for _, o in pairs(FindAllOf(className) or {}) do
    if o:IsValid() then
      local full = o:GetFullName()
      if not full:find("Default__", 1, true) then
        log("  %s instance: %s", className, full)
        found = found or o
      end
    end
  end
  return found
end

-- A removed player's controller lingers for a while, and its Player pointer can point at freed
-- memory: reading pc.Player on it crashed the game. So never ask a controller about its player.
-- Start from the game instance's list of local players (always live) and take their controllers.
local livePCsMemo = { t = -1, out = {}, gi = nil }
function DA_livePCs()
  -- remembered for a quarter of a second: this is called many times a second, and looking things
  -- up every time made the game unplayably slow
  local now = os.clock()
  if now - livePCsMemo.t < 0.25 then
    local still = true
    for _, pc in pairs(livePCsMemo.out) do
      local ok, v = pcall(function() return pc:IsValid() end)
      if not (ok and v) then still = false end
    end
    if still then return livePCsMemo.out end
  end
  local out = {}   -- [seat] = controller
  pcall(function()
    local gi = livePCsMemo.gi
    local okG, validG = pcall(function() return gi:IsValid() end)
    if not (gi and okG and validG) then gi = FindFirstOf("GameInstance"); livePCsMemo.gi = gi end
    gi.LocalPlayers:ForEach(function(i, el)
      local lp = el:get()
      if lp and lp:IsValid() then
        local cid = lp.ControllerId
        local pc = lp.PlayerController
        if type(cid) == "number" and pc and pc:IsValid() then out[cid + 1] = pc end
      end
    end)
  end)
  livePCsMemo.t = now
  livePCsMemo.out = out
  return out
end
local livePCCache = { t = -1, list = {}, names = {} }
local function livePCsCached()
  local now = os.clock()
  if now - livePCCache.t > 0.5 then
    livePCCache.t = now
    livePCCache.list = DA_livePCs()
    livePCCache.names = {}
    for seat, pc in pairs(livePCCache.list) do
      pcall(function() livePCCache.names[pc:GetFullName()] = seat end)
    end
  end
  return livePCCache
end
-- controller id (0-based) of a live local controller; errors for anything else (use inside pcall)
function DA_cidOf(pc)
  if not (pc and pc:IsValid()) then error("no controller") end
  local name = pc:GetFullName()
  local seat = livePCsCached().names[name]
  if not seat then error("not a live local player") end
  return seat - 1
end

function DA_isLiveLocalPC(pc)
  local name
  pcall(function() name = pc:GetFullName() end)
  if not name then return false end
  return livePCsCached().names[name] ~= nil
end

local function findPlayers()
  local live = DA_livePCs()
  return live[1], live[2]
end
DA_findPlayers = findPlayers   -- exported only so the seat register can compare itself with it

------------------------------------------------------------------------
-- ROSTER (couch co-op step 1; see G:/development/DAserver/COUCH_COOP_DESIGN.md)
-- One list of seats. Seat 1 = the host's first local player. Each seat: kind (local/online), controller,
-- saved profile, hero, screen area. Kept in roster.txt so it survives reloads and restarts.
-- Step 1 only DESCRIBES today's setup; features still use findPlayers() until they're converted.
------------------------------------------------------------------------
DA_MAX_LOCAL = 4
DA_roster = DA_roster or { seats = {} }

-- every local player controller, by seat (seat = engine ControllerId + 1)
function DA_localControllers()
  local out = {}
  for seat, pc in pairs(DA_livePCs()) do
    if seat >= 1 and seat <= DA_MAX_LOCAL then out[seat] = pc end
  end
  return out
end

-- screen area for each local seat, as fractions of the screen (x, y, w, h)
function DA_layout(n)
  if n <= 1 then return { { 0, 0, 1, 1 } } end
  if n == 2 then return { { 0, 0, 0.5, 1 }, { 0.5, 0, 0.5, 1 } } end
  if n == 3 then return { { 0, 0, 1, 0.5 }, { 0, 0.5, 0.5, 0.5 }, { 0.5, 0.5, 0.5, 0.5 } } end  -- 1 top, 2 bottom
  return { { 0, 0, 0.5, 0.5 }, { 0.5, 0, 0.5, 0.5 }, { 0, 0.5, 0.5, 0.5 }, { 0.5, 0.5, 0.5, 0.5 } }
end

local function rosterFile() return DA_modDir .. "/roster.txt" end

function DA_rosterSave()
  local f = io.open(rosterFile(), "w")
  if not f then return end
  f:write("# seat|kind|profile   (written by DATools; profiles are never shared between seats)\n")
  for seat = 1, DA_MAX_LOCAL do
    local s = DA_roster.seats[seat]
    if s then f:write(string.format("%d|%s|%s\n", seat, s.kind or "local", s.profile or "")) end
  end
  f:close()
end

function DA_rosterLoad()

-- Per-seat save: seat 2 is today's p2CurrentProfile; seats 3-4 come from the roster (set when they pick
-- on the select screen). nil = no save picked: never guess one.
function DA_seatProfile(seat)
  if seat == 2 then return p2CurrentProfile end
  local s = DA_roster.seats[seat]
  return s and s.profile or nil
end
function DA_setSeatProfile(seat, profile)
  if seat == 2 then p2CurrentProfile = profile; if DA_rememberP2Profile then pcall(DA_rememberP2Profile, profile) end; return end
  DA_roster.seats[seat] = DA_roster.seats[seat] or { kind = "local" }
  DA_roster.seats[seat].profile = profile
  pcall(DA_rosterSave)
end

-- Which live hero each seat's save was loaded onto (the "never overwrite a save with a fresh hero" guard).
-- Kept in seat_loaded.txt; a name from an older game session never matches a live hero.
DA_seatLoaded = DA_seatLoaded or {}
local function seatLoadedFile() return DA_modDir .. "/seat_loaded.txt" end
function DA_setSeatLoaded(seat, pawnName)
  DA_seatLoaded[seat] = { pawn = pawnName, profile = DA_seatProfile(seat) }
  local f = io.open(seatLoadedFile(), "w")
  if f then
    for sn = 2, DA_MAX_LOCAL do
      local e = DA_seatLoaded[sn]
      if e then f:write(string.format("%d|%s|%s\n", sn, tostring(e.pawn), tostring(e.profile))) end
    end
    f:close()
  end
  if seat == 2 then DA_p2LoadedPawn = pawnName end
end
do
  local f = io.open(seatLoadedFile(), "r")
  if f then
    for line in f:lines() do
      local sn, pawn, prof = line:match("^(%d+)|([^|]*)|(.*)$")
      sn = tonumber(sn)
      if sn and prof == tostring(DA_seatProfile(sn)) then DA_seatLoaded[sn] = { pawn = pawn, profile = prof } end
    end
    f:close()
  end
  if DA_p2LoadedPawn and not DA_seatLoaded[2] then DA_seatLoaded[2] = { pawn = DA_p2LoadedPawn, profile = p2CurrentProfile } end
end
function DA_seatLoadedPawn(seat)
  local e = DA_seatLoaded[seat]
  return e and e.profile == tostring(DA_seatProfile(seat)) and e.pawn or nil
end

-- Hero class each extra seat should spawn as (by controller name); read by the pawn-class hook.
DA_seatHeroClass = DA_seatHeroClass or {}
  local f = io.open(rosterFile(), "r")
  if not f then return false end
  for line in f:lines() do
    local seat, kind, prof = line:match("^(%d+)|([^|]*)|(.*)$")
    seat = tonumber(seat)
    if seat then
      DA_roster.seats[seat] = DA_roster.seats[seat] or {}
      DA_roster.seats[seat].kind = kind ~= "" and kind or "local"
      DA_roster.seats[seat].profile = prof ~= "" and prof or nil
    end
  end
  f:close()
  return true
end

-- refresh live parts (controller, hero, screen) from the game; keep saved parts (profile)
-- Step 2, group 1 (MIGRATE_G1): the roster reads seats from the seat register (Scripts/seats.lua).
-- It keeps only names, not live objects (holding objects between refreshes is a crash risk). The old
-- lookup (DA_localControllers) still runs alongside and any disagreement is logged. Switch off, or
-- seats.lua missing: the old code below runs unchanged.
MIGRATE_G1 = true
-- Step 2, group 2 (MIGRATE_G2): HUD placement, prompt icon owners and the HUD state check read seats
-- from the register, with the old lookups run alongside and compared. false = old code unchanged.
MIGRATE_G2 = true
function DA_g2() return MIGRATE_G2 and DA_seats ~= nil and DA_seats.controllers ~= nil end
-- Step 2, group 3 (16 Dec): player 2's enemy bars (DA_eb.p2LocalPlayer, DA_eb.scan), the save plan
-- (DA_seatSavePlan) and player 2's pick (applyP2Pick) read their controllers from the register; the
-- old lookup is still read and compared every time, and any disagreement is logged ([migrate] G3 ...).
-- Rollback: MIGRATE_G3 = false.
MIGRATE_G3 = true
function DA_g3() return MIGRATE_G3 and DA_seats ~= nil and DA_seats.controllers ~= nil end
-- seat -> controller map for a group 3 caller: the register's, compared against the old one
function DA_g3Controllers(label, legacy)
  if not DA_g3() then return legacy end
  local reg = DA_seats.controllers()
  DA_seats.compareControllers(label, legacy, reg)
  return reg
end
-- Step 2, group 4 (16 Dec): couch join/leave (couchSeats, couchCount), player 2's select screen
-- (openP2Select, guardTick), spawning and moving extra seats (spawnMissingPawns, moveP2ToP1).
-- Same pattern: register read, old lookup compared and logged ([migrate] G4 ...). Rollback: MIGRATE_G4 = false.
MIGRATE_G4 = true
function DA_g4() return MIGRATE_G4 and DA_seats ~= nil and DA_seats.controllers ~= nil end
function DA_g4Controllers(label, legacy)
  if not DA_g4() then return legacy end
  local reg = DA_seats.controllers()
  DA_seats.compareControllers(label, legacy, reg)
  return reg
end
function DA_g4Pair(label)
  local a, b = findPlayers()
  if not DA_g4() then return a, b end
  -- the old lookup only knows players 1 and 2, so compare just those two seats
  local reg = DA_seats.controllers()
  DA_seats.compareControllers(label, { [1] = a, [2] = b }, { [1] = reg[1], [2] = reg[2] })
  return reg[1], reg[2]
end
-- player 1 / player 2 pair for a group 3 caller (old: findPlayers)
function DA_g3Pair(label)
  local a, b = findPlayers()
  if not DA_g3() then return a, b end
  -- the old lookup only knows players 1 and 2, so compare just those two seats
  local reg = DA_seats.controllers()
  DA_seats.compareControllers(label, { [1] = a, [2] = b }, { [1] = reg[1], [2] = reg[2] })
  return reg[1], reg[2]
end
local function rosterRefreshLegacy()
  local pcs = DA_localControllers()
  local n = 0
  for seat = 1, DA_MAX_LOCAL do if pcs[seat] then n = seat end end
  local areas = DA_layout(n)
  for seat = 1, DA_MAX_LOCAL do
    local pc = pcs[seat]
    if pc then
      local s = DA_roster.seats[seat] or { kind = "local" }
      s.pcName, s.pawnName = nil, nil
      pcall(function() s.pcName = pc:GetFName():ToString() end)
      pcall(function() if pc.Pawn and pc.Pawn:IsValid() then s.pawnName = pc.Pawn:GetFName():ToString() end end)
      s.area = areas[seat]
      DA_roster.seats[seat] = s
    elseif DA_roster.seats[seat] and (DA_roster.seats[seat].kind or "local") == "local" then
      DA_roster.seats[seat].pcName, DA_roster.seats[seat].pawnName, DA_roster.seats[seat].area = nil, nil, nil
    end
  end
end
function DA_rosterRefresh()
  local reg
  if MIGRATE_G1 and DA_seats and DA_seats.read then
    local ok, r = pcall(DA_seats.read)
    if ok then reg = r end
  end
  if reg then
    -- compare with the old lookup before using the register
    local legacy = {}
    pcall(function() for seat in pairs(DA_localControllers()) do legacy[seat] = true end end)
    local regSet = {}
    for seat in pairs(reg) do regSet[seat] = true end
    DA_seats.compare("G1 roster", legacy, regSet)
    for seat = 1, DA_MAX_LOCAL do
      local r = reg[seat]
      if r then
        local s = DA_roster.seats[seat] or { kind = "local" }
        s.pcName = r.pcName and (r.pcName:match("([%w_]+)$") or r.pcName) or nil
        s.pawnName = r.pawnName
        s.area = (type(r.w) == "number") and { r.x, r.y, r.w, r.h } or nil
        DA_roster.seats[seat] = s
      elseif DA_roster.seats[seat] and (DA_roster.seats[seat].kind or "local") == "local" then
        DA_roster.seats[seat].pcName, DA_roster.seats[seat].pawnName, DA_roster.seats[seat].area = nil, nil, nil
      end
    end
  else
    rosterRefreshLegacy()
  end
  -- seat 2's profile is today's p2CurrentProfile (kept in sync until seat 2's features are converted)
  if p2CurrentProfile and p2CurrentProfile ~= "" then
    DA_roster.seats[2] = DA_roster.seats[2] or { kind = "local" }
    DA_roster.seats[2].profile = p2CurrentProfile
  end
  return DA_roster
end

function DA_rosterReport()
  DA_rosterRefresh()
  log("[roster] source: %s", (MIGRATE_G1 and DA_seats) and "seat register (G1)" or "old lookup")
  for seat = 1, DA_MAX_LOCAL do
    local s = DA_roster.seats[seat]
    if s then
      local area = s.area and string.format("x%.2f y%.2f w%.2f h%.2f", s.area[1], s.area[2], s.area[3], s.area[4]) or "no screen"
      log("[roster] seat %d %s: controller %s, hero %s, save %s, %s", seat, s.kind or "local",
        s.pcName or "none", s.pawnName or "none", s.profile or "(player 1's own)", area)
    end
  end
end

DA_rosterLoad()

local function pickProfile(sg, lib, ctx, wanted)
  local okU, userProfile = pcall(function() return sg:Get_UserProfile() end)
  if not (okU and userProfile and userProfile:IsValid()) then return nil end
  local okL, list = pcall(function() return lib:GetAllCharacterProfileInfo(userProfile, ctx) end)
  if not okL or type(list) ~= "table" then return nil end
  local override
  local dir = debug.getinfo(1, "S").source:match("^@(.*)[/\\]Scripts[/\\]")
  if dir then
    local f = io.open(dir .. "/p2_profile.txt", "r")
    if f then override = (f:read("*l") or ""):gsub("^%s+", ""):gsub("%s+$", ""); f:close() end
    if override == "" then override = nil end
  end
  local infos = {}
  for _, v in pairs(list) do infos[#infos + 1] = v end
  local exclude = p1ProfileName(sg, ctx, infos)
  if not exclude then log("can't tell which profile player 1 uses - refusing"); return nil end
  local best, bestLvl
  local i = 0
  for _, info in pairs(list) do
    i = i + 1
    local pname = tostring(profileField(info, "_CharacterProfileName") or "")
    if pname == exclude then goto continue end
    local lvl = tonumber(profileField(info, "_CharacterLevel")) or 0
    if override and (pname == override or tostring(i) == override) then return pname end
    if not override and wanted and pname:lower():find(wanted:lower(), 1, true) and (not bestLvl or lvl > bestLvl) then
      best, bestLvl = pname, lvl
    end
    ::continue::
  end
  return best
end

-- Each PlayerController carries its own save-system component; find the one owned by pc.
local function saveCompFor(pc)
  local pcName = pc:GetFullName():match("([^%.]+)$")
  for _, o in pairs(FindAllOf("Tuq_Game_ECS_SaveGame_UE") or {}) do
    if o:IsValid() then
      local full = o:GetFullName()
      if not full:find("Default__", 1, true) and full:find(pcName .. ".", 1, true) then return o end
    end
  end
  return nil
end

local function loadPlayer2()
  local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
  local p1pc, p2pc = findPlayers()
  if not p1pc then log("player 1 not found"); return end
  if not p2pc then log("player 2 not found - press Ctrl+Y (and F5) first"); return end
  local sg1, sg2 = saveCompFor(p1pc), saveCompFor(p2pc)
  log("player 1 save component: %s", sg1 and sg1:GetFullName() or "none")
  log("player 2 save component: %s", sg2 and sg2:GetFullName() or "none")
  if not (sg1 and sg2 and lib and lib:IsValid()) then log("save system not found"); return end
  local okU2, up2 = pcall(function() return sg2:Get_UserProfile() end)
  log("player 2 user profile: %s", (okU2 and up2 and up2:IsValid()) and up2:GetFullName() or "none")
  local okS, ps2 = pcall(function() return p2pc.PlayerState end)
  if okS and ps2 and ps2:IsValid() then
    local okR, errR = pcall(function() sg2:Request_CopyPlayerState({ _PlayerState = ps2, _Operation = OP_LOAD_TO_ACTOR }, p2pc) end)
    log("P2 component CopyPlayerState(LoadToActor) -> %s", okR and "called" or ("ERROR " .. tostring(errR)))
  end
  local okP, pawn = pcall(function() return p2pc.Pawn end)
  if not (okP and pawn and pawn:IsValid()) then log("player 2 has no hero (press F5)"); return end
  local profile = pickProfile(sg1, lib, p1pc, heroClassOf(pawn))
  log("profile for player 2: %s", tostring(profile))
  if not profile then return end
  local req = { _Character = pawn, _CharacterHandle = { _CharacterName = profile, _UserID = { _ID = 0 } } }
  local okC, errC = pcall(function() sg2:Request_CopyToCharacter(req, p2pc) end)
  log("P2 component CopyToCharacter -> %s", okC and "called" or ("ERROR " .. tostring(errC)))
end


------------------------------------------------------------------------
-- Ctrl+K: sign player 2 in as a real Tuque local user, then load their profile.
------------------------------------------------------------------------
local backedUp = false
local function backupSaves()
  if backedUp then return end
  backedUp = true
  local stamp = os.date("%Y%m%d_%H%M%S")
  local la = os.getenv("LOCALAPPDATA")
  local exeDir = debug.getinfo(1, "S").source:match("^@(.*)[/\\]ue4ss[/\\]")
  local pairsToCopy = {}
  if la then pairsToCopy[#pairsToCopy + 1] = la .. "\\CotH\\Saved\\SaveGames" end
  if exeDir then pairsToCopy[#pairsToCopy + 1] = exeDir .. "\\..\\..\\Saved\\SaveGames" end
  for _, src in ipairs(pairsToCopy) do
    local dst = src .. "_backup_" .. stamp
    local rc = DA_copyTree(src, dst)
    log("save backup: %s -> %s (%s)", src, dst, tostring(rc))
  end
end

-- Enum values of every EnumProperty in a request struct, as name -> value.
local function enumValues(structPath)
  local out = {}
  local st = StaticFindObject(structPath)
  if not (st and st:IsValid()) then log("struct not found: %s", structPath); return out end
  pcall(function()
    st:ForEachProperty(function(p)
      local cls = ""
      pcall(function() cls = p:GetClass():GetFName():ToString() end)
      if cls == "EnumProperty" or cls == "ByteProperty" then
        local okE, en = pcall(function() return p:GetEnum() end)
        if okE and en and en:IsValid() then
          local field = p:GetFName():ToString()
          out[field] = {}
          en:ForEachName(function(name, value)
            local n = name:ToString()
            log("  enum %s.%s = %d", field, n, value)
            out[field][n] = value
          end)
        end
      end
    end)
  end)
  return out
end

local function pickEnum(values, want, avoid)
  for n, v in pairs(values or {}) do
    local short = n:match("::(.*)$") or n
    if short:find(want, 1, true) and not (avoid and short:find(avoid, 1, true)) then return v, n end
  end
  return nil
end

local function liveLocalPlayerComp()
  for _, o in pairs(FindAllOf("Tuq_Gameplay_ECS_LocalPlayer_UE") or {}) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then
      log("LocalPlayer component: %s", o:GetFullName())
      return o
    end
  end
end

-- 21 Dec 19:49 (approved experiment): after a mission the host returns to camp offline. On a normal
-- character pick the game creates the session around its "lock hero creation" step, so after a mission
-- (and only if we were hosting) run that one step on this PC - never "spawn heroes". Logs the result.
-- Rollback: REHOST_VIA_LOCK = false.
REHOST_VIA_LOCK = false   -- 21 Dec 20:11 test: lock alone did NOT bring camp online

-- 21 Dec 20:16 (approved experiment): after a mission the game loads camp with InShowPreQuestMenu=false
-- and camp stays offline; from the main menu it loads camp with InShowPreQuestMenu=true, the player picks
-- their character and the game creates the session itself. So after a mission (only if we were hosting
-- and camp came back offline): back up saves, then load camp again the main-menu way, at the
-- return-to-camp checkpoint (the pad). This test: the player picks their character by hand.
-- Rollback: REHOST_VIA_RELOAD = false.
REHOST_VIA_RELOAD = false  -- 21 Dec 20:23 test: camp reload from camp left the host on a blank blue screen

-- 21 Dec 20:27 (approved experiment): automate the main-menu trip that is known to bring camp online.
-- After a mission (only if we were hosting and camp came back offline): back up saves, go to the main
-- menu, wait for it, then load camp from there the way the menu does (pre-quest menu on) but at the
-- return-to-camp pad. This round the player picks their character by hand; the mod logs the widgets
-- on the pick screen so the pick can be automated next. Rollback: REHOST_VIA_MENU = false.
-- 21 Dec 21:03 (approved, read-only): why does the host take the offline way back to camp?
-- (a) watchers on the game's return-to-camp decision and the return screen's network events, registered
--     lazily (blueprint functions load late) and capped at 40 lines each;
-- (b) session snapshots (session state with its real name, plus every simple value on the net manager,
--     the session and the game state) in camp, in the dungeon and during the results screen - hosted or solo.
-- Nothing is changed. Rollback: RETURN_WATCH = false.
RETURN_WATCH = false   -- 22 Dec 21:15: off - return flow passed many clean sessions. Rollback: true
DA_rw = DA_rw or { hooked = {}, count = {} }
DA_RW_HOOKS = {
  "/Game/_Code_CotH/tuqGameplay/Gameflow/Libs/Gameflow_BF_CotH_Tuq_Gameplay.Gameflow_BF_CotH_Tuq_Gameplay_C:Request_TransitionToBaseCamp",
  "/Game/_Code_CotH/tuqGame/SC/Properties/Session_TransitionToLevelForSelected_BP_CotH_Tuq_Game_SC_Property.Session_TransitionToLevelForSelected_BP_CotH_Tuq_Game_SC_Property_C:Do_SessionTransitionToLevelForSelected",
  "/Game/_UI/Widgets/PANELS/Mission/W_Mission_ReturnToBasecamp.W_Mission_ReturnToBasecamp_C:OnNetStateChanged",
  "/Game/_UI/Widgets/PANELS/Mission/W_Mission_ReturnToBasecamp.W_Mission_ReturnToBasecamp_C:OnServerReturningToBaseCamp",
  "/Game/_UI/Widgets/PANELS/Mission/W_Mission_ReturnToBasecamp.W_Mission_ReturnToBasecamp_C:OnStateChanged",
  "/Game/_UI/Widgets/PANELS/Mission/W_Mission_ReturnToBasecamp.W_Mission_ReturnToBasecamp_C:OnShowStateChanged",
  "/Game/_UI/Widgets/PANELS/Mission/W_Mission_Map_Current_Game.W_Mission_Map_Current_Game_C:OnNetStateChanged",
  "/Game/_Code/tuqCharacter/Player/SC/_Perpetual/Properties/RefreshPotionsInBaseCamp_BP_Tuq_Character_Player_SC_Perpetual_Properties.RefreshPotionsInBaseCamp_BP_Tuq_Character_Player_SC_Perpetual_Properties_C:OnSessionStateChanged",
  "/Script/CotH.ArctosGameState:Multicast_ServerReturningToBaseCamp",
}
function DA_rwArg(a)
  local t = "?"
  pcall(function()
    local v = a:get()
    t = tostring(v)
    pcall(function() if v.ToString then t = v:ToString() end end)
    pcall(function() if v.IsValid and v:IsValid() then t = v:GetFName():ToString() end end)
    pcall(function() if v._Status ~= nil then t = t .. "{_Status=" .. tostring(v._Status) .. "}" end end)
  end)
  return t
end
function DA_rwHooks()
  if not RETURN_WATCH then return end
  for _, path in ipairs(DA_RW_HOOKS) do
    if not DA_rw.hooked[path] and StaticFindObject(path) then
      local short = path:match(":(.+)$")
      local ok, err = pcall(function()
        RegisterHook(path, function(ctx, a1, a2, a3, a4)
          DA_rw.count[short] = (DA_rw.count[short] or 0) + 1
          if DA_rw.count[short] > 40 then return end
          local who, sa = "?", "?"
          pcall(function() who = ctx:get():GetFName():ToString() end)
          pcall(function() sa = tostring(StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(FindFirstOf("PlayerController"))) end)
          log("[returnwatch] CALLED %s #%d on %s arg1=%s arg2=%s arg3=%s [standalone=%s mission=%s]",
            short, DA_rw.count[short], who, DA_rwArg(a1), DA_rwArg(a2), DA_rwArg(a3), sa, tostring(DA_missionStatus))
          if short == "Request_TransitionToBaseCamp" then pcall(DA_sessSnap, "return decision") end
        end)
      end)
      DA_rw.hooked[path] = ok
      log("[returnwatch] watch %s -> %s", short, ok and "on" or tostring(err))
    end
  end
end
function DA_rwEnumName(enumPath, v)
  local name = tostring(v)
  pcall(function()
    StaticFindObject(enumPath):ForEachName(function(n, val)
      if val == v then name = tostring(v) .. " " .. n:ToString() end
    end)
  end)
  return name
end
DA_RW_SIMPLE = { BoolProperty = 1, IntProperty = 1, ByteProperty = 1, EnumProperty = 1, NameProperty = 1, StrProperty = 1, FloatProperty = 1 }
function DA_rwDumpProps(label, obj)
  if not (obj and obj:IsValid()) then log("[sess]   %s: not found", label); return end
  local parts = {}
  pcall(function()
    local cls = obj:GetClass()
    local depth = 0
    while cls and cls:IsValid() and depth < 6 do
      depth = depth + 1
      local cn = cls:GetFName():ToString()
      if cn == "Object" or cn == "Actor" or cn == "Info" then break end
      cls:ForEachProperty(function(prop)
        local pc = prop:GetClass():GetFName():ToString()
        if DA_RW_SIMPLE[pc] and #parts < 80 then
          local n = prop:GetFName():ToString()
          local v = "?"
          pcall(function()
            local x = obj[n]
            v = tostring(x)
            pcall(function() if x.ToString then v = x:ToString() end end)
          end)
          parts[#parts + 1] = n .. "=" .. v
        end
      end)
      cls = cls:GetSuperStruct()
    end
  end)
  log("[sess]   %s (%s): %s", label, obj:GetFName():ToString(), #parts > 0 and table.concat(parts, " ") or "(no simple values)")
end
function DA_sessSnap(tag)
  local nm = FindFirstOf("Tuq_Net_Manager_UE")
  local st, sa, srv = "?", "?", "?"
  pcall(function() st = DA_rwEnumName("/Script/tuqNet.ETuq_Net_SessionState", nm:GetNetworkSessionState()) end)
  pcall(function()
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local pc = FindFirstOf("PlayerController")
    sa = tostring(ksl:IsStandalone(pc)); srv = tostring(ksl:IsServer(pc))
  end)
  local players = 0
  pcall(function() for _, ps in pairs(FindAllOf("ArctosPlayerStateBP_C") or {}) do if ps:IsValid() then players = players + 1 end end end)
  log("[sess] ---- %s: mission=%s hosting(F8)=%s session=%s standalone=%s server=%s playerStates=%d",
    tag, tostring(DA_missionStatus), tostring(DA_hosting), st, sa, srv, players)
  if not DA_rw.enumLogged then
    DA_rw.enumLogged = true
    local names = {}
    pcall(function() StaticFindObject("/Script/tuqNet.ETuq_Net_SessionState"):ForEachName(function(n, v) names[#names + 1] = tostring(v) .. "=" .. n:ToString() end) end)
    log("[sess]   session state names: %s", #names > 0 and table.concat(names, ", ") or "(could not read)")
  end
  DA_rwDumpProps("net manager", nm)
  local sess
  pcall(function() for _, o in pairs(FindAllOf("Tuq_Net_ECS_Session_UE") or {}) do if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then sess = o; break end end end)
  DA_rwDumpProps("session", sess)
  pcall(function() log("[sess]   session status (Get_State): %s", tostring(sess:Get_State()._Status)) end)
  DA_rwDumpProps("game state", FindFirstOf("ArctosGameState"))
  -- 21 Dec 21:25 (approved, read-only): the game's own online/transition checks
  local h = StaticFindObject("/Script/CotH.Default__ArctosHelperLib")
  local ctx = FindFirstOf("PlayerController")
  local out = {}
  local function chk(label, fn, enumPath)
    local ok, v = pcall(fn)
    local t = ok and tostring(v) or "err"
    if ok and enumPath then t = DA_rwEnumName(enumPath, v) end
    out[#out + 1] = label .. "=" .. t
  end
  chk("hasMultiplayerSession", function() return h:HasMultiplayerSession() end)
  chk("networkingEnabled", function() return h:IsNetworkingEnabled() end)
  chk("networkedPlayers", function() return h:GetNetworkedPlayerCount() end)
  chk("isServer", function() return h:IsServer() end)
  chk("safeToTransition", function() return h:IsSafeToTransition(ctx) end)
  chk("transitioning", function() return h:Get_IsGameflowTransitioning(ctx) end)
  chk("returnedToMainMenu", function() return h:Get_HasReturnedToMainMenu() end)
  chk("gameflowState", function() return h:GetGameflowState(ctx) end, "/Script/CotH.ECoth_Gameflow_State")
  chk("transitionType", function() return h:GetGameflowTransitionType(ctx) end, "/Script/CotH.EGameflowTransitionType")
  local nm = FindFirstOf("Tuq_Net_Manager_UE")
  chk("connectedToServices", function() return nm:IsConnectedToServices() end)
  chk("serviceConnection", function() return nm:GetCurrentServiceConnectionState() end, "/Script/tuqNet.ETuq_Net_ServiceConnectionState")
  chk("serversOutOfService", function() return nm:Get_ServersOutOfService() end)
  log("[sess]   checks: %s", table.concat(out, " "))
end

-- 21 Dec 22:59 (approved): FOLLOW THE HOST (joined PC only). When the host leaves the results screen it
-- tells joined PCs "I'm starting a transition" (Client_OnStartServerTransition). The host then reloads
-- camp (~30 s) and re-hosts (~8 s more). This PC keeps trying to reconnect to the join address every 8 s
-- (plain ClientTravel; no pre-join save - the game saved this PC's hero at the message) until a
-- connection starts loading the host's map, then creates its hero (the Ctrl+Shift+F6 steps). Gives up
-- after 2 minutes. Only after a results screen (mission state 8), only on a joined PC. Ctrl+J cancels it.
-- Rollback: FOLLOW_HOST = false.
-- 22 Dec 00:30 (approved, step 1 of the menus): LAN DISCOVERY. The host announces its game on the local
-- network (DASplitView.dll broadcasts beacon.txt's line every 2 s while it exists); a joining PC listens
-- for 3 s (da_discover -> lan_hosts.txt). The mod keeps beacon.txt present only while this PC hosts, is
-- online and is in camp. Test key: Ctrl+Shift+F9 = look for games on the network (logs what it finds).
-- Rollback: LAN_BEACON = false (stops announcing) / LAN_DISCOVERY = false.
LAN_BEACON = true
LAN_DISCOVERY = true
DA_dllFns = DA_dllFns or {}
function DA_dllCall(name)
  if not DA_dllFns[name] then
    local dll = (DA_modDir .. "\\DASplitView.dll"):gsub("/", "\\")
    local ok, fn, err = pcall(package.loadlib, dll, name)
    if ok and type(fn) == "function" then DA_dllFns[name] = fn else return false, tostring(err or fn) end
  end
  return pcall(DA_dllFns[name])
end
function DA_beaconLine()
  local who, hero = "Player", ""
  pcall(function() who = firstLocalPC().PlayerState:GetPlayerName():ToString() end)
  pcall(function() hero = firstLocalPC().Pawn:GetClass():GetFName():ToString():match("Player_([A-Za-z]+)_") or "" end)
  local addr = "7777"
  -- 22 Dec 20:05: "|v=public|private" added. The beacon now also means "my camp is back online"; private
  -- games announce too (Quick Play never lists them) so a player already in the game can tell the host is back.
  -- 24 Dec 14:24 (approved): "|c=CODE" so a joiner who types the code finds this game on the home network
  -- directly (no internet needed). Older mods ignore it.
  local codePart = (CODE_LAN_FIRST and DA_br and DA_br.role == "host" and DA_br.code) and ("|c=" .. DA_br.code) or ""
  -- 24 Dec 21:04 (approved): "|xp=STAMP~TOTAL~ACT" - the XP this host's results screen gave for the last
  -- mission, for 15 minutes after it, so a joined PC can make up what its own results screen missed.
  local xpPart = ""
  if XP_TOPUP and DA_xpHostRec and os.time() - DA_xpHostRec.stamp < 900 then
    xpPart = string.format("|xp=%d~%d~%s", DA_xpHostRec.stamp, DA_xpHostRec.total, DA_xpHostRec.act or "")
  end
  local verPart = VERSION_CHECK and ("|mv=" .. DATOOLS_VERSION) or ""
  return string.format("DATOOLS1|%s|%s%s|v=%s%s%s%s", addr, who, hero ~= "" and (" (" .. hero .. ")") or "",
    ((DA_lanPrivacy or "public") == "public") and "public" or "private", codePart, xpPart, verPart)
end
function DA_beaconTick()
  if not LAN_BEACON then return end
  local want = false
  pcall(function()
    local pc = firstLocalPC()
    want = DA_hosting and pc and pc:HasAuthority() and DA_missionStatus == 1
      and not StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(pc)
      and (HOST_READY_SIGNAL or (DA_lanPrivacy or "public") == "public")
  end)
  local path = DA_modDir .. "/beacon.txt"
  if want and BRIDGE_AUTO and DA_br.role == "host" and DA_bridgeStatus() == "failed" then
    DA_br.hostFails = (DA_br.hostFails or 0) + 1
    log("[bridge] host code %s could not be used (try %d) - %s", tostring(DA_br.code), DA_br.hostFails,
      DA_br.hostFails >= 2 and "making a new code" or "trying the same code again in 10 s")
    pcall(DA_dllCall, "da_bridge_stop")
    DA_br.role, DA_br.status, DA_br.retryAt = nil, nil, os.time() + 10
  end
  -- 24 Dec 15:16: a leftover join code (PC1 had tried code SDFS) kept the host bridge from starting, so no
  -- code showed. Hosting wins: forget the join code and stop the join bridge.
  if want and BRIDGE_AUTO and DA_br.joinCode then
    log("[bridge] hosting now - forgetting the join code %s and stopping the join bridge", tostring(DA_br.joinCode))
    if HOST_JOIN_EXCLUSIVE then pcall(DA_cancelJoin, "this PC is hosting") end
    os.remove(DA_modDir .. "/bridge_join.txt")
    DA_br.joinCode = nil
    if DA_br.role == "join" then pcall(DA_dllCall, "da_bridge_stop"); DA_br.role, DA_br.code, DA_br.status = nil, nil, nil end
    local t = io.open(DA_modDir .. "/bridge_test.txt", "r"); BRIDGE_TEST = t ~= nil; if t then t:close() end
  end
  if want and BRIDGE_AUTO and not DA_br.role and not DA_br.joinCode and os.time() >= (DA_br.retryAt or 0) then
    pcall(DA_bridgeRun, "host", DA_hostCode((DA_br.hostFails or 0) >= 2))
  end
  if want then
    local line = DA_beaconLine()
    if line ~= DA_beaconLast then
      local f = io.open(path, "w"); if f then f:write(line .. "\n"); f:close() end
      DA_beaconLast = line
      log("[lan] announcing on the network: %s", line)
    end
  elseif DA_beaconLast then
    os.remove(path); DA_beaconLast = nil
    log("[lan] stopped announcing")
  end
end
-- a host on another mod version can't be joined (24 Dec 22:21). Hosts that don't say (older mods) pass.
function DA_verDiffers(h) return VERSION_CHECK and h and h.ver and h.ver ~= DATOOLS_VERSION end
function DA_lanSameVersion(list)
  local out = {}
  for _, h in ipairs(list or {}) do
    if DA_verDiffers(h) then log("[version] skipping %s '%s': it runs DATools %s, this PC %s", h.addr, tostring(h.name), h.ver, DATOOLS_VERSION)
    else out[#out + 1] = h end
  end
  return out
end
function DA_lanDiscover(cb, includePrivate)
  if not LAN_DISCOVERY then return end
  local ok, err = DA_dllCall("da_discover")
  if not ok then log("[lan] look for games unavailable: %s", tostring(err)); if cb then pcall(cb, nil) end; return end
  log("[lan] looking for games on the network (3 s)...")
  ExecuteWithDelay(3500, function() ExecuteInGameThread(function()
    local list = {}
    local f = io.open(DA_modDir .. "/lan_hosts.txt", "r")
    if f then
      for line in f:lines() do
        local ip, port, name = line:match("^([%d%.]+)|(%d+)|(.*)$")
        local hcode = name and name:match("|c=(%u%u%u%u)")
        local vis = "public"
        local nm, v = name and name:match("^(.-)|v=(%a+)")
        if nm then name, vis = nm, v end
        if ip and (includePrivate or vis ~= "private") then
          list[#list + 1] = { ip = ip, port = tonumber(port), name = name, vis = vis, addr = ip .. ":" .. port, code = hcode, raw = line,
                              ver = line:match("|mv=([%w%.%-_]+)") }
        end
      end
      f:close()
    end
    log("[lan] found %d game(s)%s", #list, #list > 0 and (": " .. table.concat((function() local t = {} for _, h in ipairs(list) do t[#t + 1] = h.addr .. " '" .. h.name .. "'" end return t end)(), ", ")) or "")
    if cb then pcall(cb, list) end
  end) end)
end
pcall(os.remove, DA_modDir .. "/beacon.txt")
if LAN_BEACON then
  local okB, errB = DA_dllCall("da_beacon_on")
  log("[lan] announcer -> %s", okB and "ready" or tostring(errB))
  local function loop()
    pcall(DA_beaconTick)
    ExecuteWithDelay(3000, function() ExecuteInGameThread(loop) end)
  end
  ExecuteWithDelay(5000, function() ExecuteInGameThread(loop) end)
end
RegisterKeyBind(Key.F9, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  log("Ctrl+Shift+F9 pressed: look for games on the network")
  ExecuteInGameThread(function() pcall(DA_lanDiscover, nil) end)
end)
FOLLOW_HOST = true
FOLLOW_RETRY_S = 8
FOLLOW_GIVEUP_S = 120
DA_follow = DA_follow or { active = false }
function DA_followIsServer()
  local srv = true
  pcall(function() srv = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsServer(FindFirstOf("PlayerController")) end)
  return srv
end
function DA_followTravel(addr)
  addr = DA_bridgeAddr(addr)
  local pc = firstLocalPC()
  if not pc then log("[follow] no local player controller"); return false end
  local ok, err = pcall(function() pc:ClientTravel(addr, 0, false, { A = 0, B = 0, C = 0, D = 0 }) end)
  log("[follow] try %d: ClientTravel(%s) -> %s", DA_follow.tries, addr, ok and "called" or ("ERROR " .. tostring(err)))
  return ok
end
-- 21 Dec 23:18 (asked for): while following the host, show the game's own loading screen (DA font,
-- spinner, tips) titled "WAITING FOR HOST" instead of a black screen; it goes away when the host's map
-- loads (the old world's widgets are removed) or when we stop. After the hero is in, close the game's
-- "connection to the online session has been lost" prompt the way its OK button does (OK only closes
-- it - checked 21 Dec 23:16), and only that prompt. Rollback: FOLLOW_OVERLAY / FOLLOW_CLOSE_PROMPT = false.
FOLLOW_OVERLAY = true
FOLLOW_CLOSE_PROMPT = true
DA_LOADSCREEN_CLASS = "/Game/_UI/Widgets/zOld2/Panels/Game/LoadingScreen/W_LoadingScreen.W_LoadingScreen_C"
function DA_waitOverlayShow(sub)
  if not FOLLOW_OVERLAY then return end
  local w = DA_follow and DA_follow.overlay
  local alive = false
  pcall(function() alive = w ~= nil and w:IsValid() and w:IsInViewport() end)
  if not alive then
    local steps = {}
    local function step(n, fn) local ok, err = pcall(fn); steps[#steps + 1] = n .. (ok and "" or ("!(" .. tostring(err) .. ")")) end
    local cls
    step("class", function()
      cls = StaticFindObject(DA_LOADSCREEN_CLASS)
      if not (cls and cls:IsValid()) then pcall(LoadAsset, (DA_LOADSCREEN_CLASS:gsub("_C$", ""))); cls = StaticFindObject(DA_LOADSCREEN_CLASS) end
      if not (cls and cls:IsValid()) then error("loading screen class not found") end
    end)
    if not cls then log("[follow] waiting screen: %s", table.concat(steps, " ")); return end
    step("create", function()
      local pc = firstLocalPC()
      w = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(pc, cls, pc)
      if not (w and w:IsValid()) then error("Create gave nothing") end
    end)
    if not (w and w:IsValid()) then log("[follow] waiting screen: %s", table.concat(steps, " ")); return end
    step("add", function() w:AddToViewport(900) end)
    step("show", function() w:SetShowState(true) end)
    step("noProgressBar", function() w.WLoadingProgress:SetVisibility(1) end)
    step("noNarration", function() w.txtNarration:SetText(FText("")) end)
    step("title", function() w.txtMissionName:SetText(FText("WAITING FOR HOST")) end)
    DA_follow.overlay = w
    log("[follow] waiting screen: %s", table.concat(steps, " "))
  end
  pcall(function() w.txtActName:SetText(FText(sub or "")) end)
end
function DA_waitOverlayHide(why)
  local w = DA_follow and DA_follow.overlay
  if w then
    pcall(function() if w:IsValid() then w:RemoveFromParent() end end)
    DA_follow.overlay = nil
    log("[follow] waiting screen removed (%s)", tostring(why))
  end
end
function DA_closeLostPrompt(triesLeft, words)
  if not FOLLOW_CLOSE_PROMPT then return end
  words = words or { "connection", "lost" }
  local closed = false
  pcall(function()
    for _, pr in pairs(FindAllOf("GenericPrompt_CotH_UI_Navigable_C") or {}) do
      if pr:IsValid() and not pr:GetFullName():find("Default__", 1, true) then
        local shown = false
        pcall(function() shown = pr:IsInViewport() or pr:IsVisible() end)
        local pname = pr:GetFName():ToString()
        local txt = ""
        for _, tb in pairs(FindAllOf("TextBlock") or {}) do
          if tb:IsValid() and tb:GetFullName():find(pname, 1, true) then
            local okT, t = pcall(function() return tb:GetText():ToString() end)
            if okT and t then txt = txt .. " " .. t end
          end
        end
        local low = txt:lower()
        local match = shown
        for _, w in ipairs(words) do if not low:find(w, 1, true) then match = false end end
        if shown and not match and low:gsub("%s", "") ~= "" and DA_netBoxRecent and DA_netBoxRecent() then
          match = true   -- 29 Dec: same box in another language (it opened right after a network call)
          log("[follow] closing a network box by timing (after %s): %s", tostring(DA_netBox.what), txt:sub(1, 120))
        end
        if match then
          local ok, err = pcall(function() pr:AcceptButtonPress(0) end)   -- button 0 = OK (its only button)
          log("[follow] closed the \"%s\" prompt (as OK) -> %s", table.concat(words, " "), ok and "ok" or tostring(err))
          closed = ok
        end
      end
    end
  end)
  if closed then return true end
  if (triesLeft or 0) > 0 then
    ExecuteWithDelay(1000, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, triesLeft - 1, words) end) end)
  end
end
HOST_READY_SIGNAL = true      -- rollback: false = the old blind retries every 8 s
HOST_READY_WAIT_S = 60
function DA_followTick()
  local f = DA_follow
  if not f.active then return end
  local now = os.time()
  if f.connecting then
    if not DA_followIsServer() then
      if not f.connectedAt then f.connectedAt = now; log("[follow] connected to the host after %.0f s - creating my hero in 4 s", now - f.t0) end
      if now - f.connectedAt >= 4 then
        f.active = false
        DA_waitOverlayHide("connected")
        local have
        pcall(function() local pw = firstLocalPC().Pawn; if pw and pw:IsValid() then have = pw:GetFName():ToString() end end)
        if have then
          log("[follow] this PC already has its hero (%s) - no hero steps needed", have)
          ExecuteWithDelay(1000, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 20) end) end)
          return
        end
        log("[follow] running the hero steps (as Ctrl+Shift+F6)")
        ExecuteWithDelay(1000, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 20) end) end)
        local ok, e = pcall(DA_joinLoadThenHero); if not ok then log("[follow] hero steps error: %s", tostring(e)) end
        return
      end
    elseif now - f.connectingAt > 30 then
      log("[follow] the connection started 30 s ago but this PC is still not a client - trying again")
      f.connecting = false
    end
  else
    -- 24 Dec 14:24 (approved): a code nobody is hosting - say so after 10 s instead of trying for 2 minutes
    if f.viaCode then   -- 24 Dec 22:21: the bridge found the host on another mod version
      pcall(DA_bridgeStatus)
      local h, me = tostring(DA_br.detail or ""):match("host has DATools ([^,%s]+), this PC has (%S+)")
      if h then
        f.active = false
        pcall(DA_waitOverlayHide, "version mismatch")
        pcall(DA_dllCall, "da_bridge_stop"); DA_br.role, DA_br.status = nil, nil
        os.remove(DA_modDir .. "/bridge_join.txt"); DA_br.joinCode = nil
        local t = io.open(DA_modDir .. "/bridge_test.txt", "r"); BRIDGE_TEST = t ~= nil; if t then t:close() end
        log("[version] host %s runs DATools %s, this PC %s - not joining", f.viaCode, h, me)
        DA_joinMsg(string.format("Host has DATools %s - you have %s. Both PCs need the same version", h, me))
        return
      end
    end
    if f.viaCode and now - f.t0 >= 10 then
      pcall(DA_bridgeStatus)
      if tostring(DA_br.detail or ""):find("no game hosted", 1, true) then
        f.active = false
        pcall(DA_waitOverlayHide, "no such code")
        pcall(DA_dllCall, "da_bridge_stop"); DA_br.role, DA_br.status = nil, nil
        os.remove(DA_modDir .. "/bridge_join.txt"); DA_br.joinCode = nil
        local t = io.open(DA_modDir .. "/bridge_test.txt", "r"); BRIDGE_TEST = t ~= nil; if t then t:close() end
        DA_joinMsg("No game found with code " .. f.viaCode)
        return
      end
    end
    if now - f.t0 > (f.giveup or FOLLOW_GIVEUP_S) then
      f.active = false
      log("[follow] gave up after %d s and %d tries - rejoin with Ctrl+J", f.giveup or FOLLOW_GIVEUP_S, f.tries)
      DA_waitOverlayHide("gave up")
      return
    end
    -- fallback if the map-load watch isn't available: a new controller in a world where we're a client
    local cur = ""
    pcall(function() cur = firstLocalPC():GetFullName() end)
    if f.tries > 0 and cur ~= "" and cur ~= f.oldPC and not DA_followIsServer() then
      f.connecting = true; f.connectingAt = now
      log("[follow] now a client in a new world - stopping retries")
    elseif HOST_READY_SIGNAL and not f.direct and not f.blind then
      -- 22 Dec 20:05: connect once, only when the host says its camp is back online. Blind retries at a
      -- host that wasn't back yet each failed, and every failure ran the game's "connection failed"
      -- handling (PC2 19:35 left mid-load; 19:54 believed it was at the main menu).
      local hostIp = tostring(f.addr):match("^([%d%.]+)")
      if not f.waitShown then
        f.waitShown = true
        log("[follow] waiting for the host (%s) to say its camp is back online", tostring(hostIp))
        pcall(DA_waitOverlayShow, "Waiting for the host...")
      end
      if f.hostReady and (not f.lastTry or now - f.lastTry >= 15) then
        f.hostReady = false
        f.tries = f.tries + 1; f.lastTry = now
        log("[follow] the host is back online after %d s - connecting (attempt %d)", now - f.t0, f.tries)
        DA_followTravel(f.addr)
      elseif not f.listening and (not f.lastTry or now - f.lastTry >= 15) then
        f.listening = true
        DA_lanDiscover(function(list)
          f.listening = false
          for _, h in ipairs(list or {}) do
            if h.ip == hostIp then f.hostReady = true end
          end
        end, true)
      end
      -- a host on an older mod (or a network that blocks broadcasts) never says it: fall back
      if f.tries == 0 and now - f.t0 >= HOST_READY_WAIT_S then
        f.blind = true
        log("[follow] no word from the host after %d s - trying to connect anyway every %d s", HOST_READY_WAIT_S, FOLLOW_RETRY_S)
      end
    elseif not f.lastTry or now - f.lastTry >= FOLLOW_RETRY_S then
      f.tries = f.tries + 1; f.lastTry = now
      DA_followTravel(f.addr)
      if not f.direct then pcall(DA_waitOverlayShow, string.format("Reconnecting to the host... (attempt %d)", f.tries)) end
    end
  end
  ExecuteWithDelay(1000, function() ExecuteInGameThread(function() local ok, e = pcall(DA_followTick); if not ok then log("[follow] error: %s", tostring(e)) end end) end)
end
-- 21 Dec 23:37 (approved): DASplitView.dll da_follow_arm - the game's own "load my camp" step that
-- follows the host's transition is pointed at the join address instead (once, within 20 s), so this PC
-- shows its loading screen while it waits instead of the main menu + "session lost". The retries below
-- still do the actual reconnecting. Rollback: FOLLOW_REDIRECT = false.
FOLLOW_REDIRECT = true
function DA_followArm()
  local dll = (DA_modDir .. "\\DASplitView.dll"):gsub("/", "\\")
  local res = DA_modDir .. "\\followarm.txt"
  if not DA_followArmFn then
    local ok, fn, err = pcall(package.loadlib, dll, "da_follow_arm")
    if ok and type(fn) == "function" then DA_followArmFn = fn
    else return "unavailable (" .. tostring(err or fn) .. ")" end
  end
  os.remove(res)
  local ok, err = pcall(DA_followArmFn)
  if not ok then return "error (" .. tostring(err) .. ")" end
  local word = "?"
  local f = io.open(res, "r")
  if f then word = f:read("*l") or "?"; f:close() end
  return word
end
-- 24 Dec 12:01 (approved): "Return to camp" from the menu mid-mission. The host changes level while this PC
-- is in a mission (state 4-7); that is also what happens when the host moves on inside a dungeon, where the
-- game keeps this PC connected by itself. So only get ready: arm the camp-load redirect, then watch 15 s.
-- If this PC stops being a client (its own game drops to the main menu / its own camp), run the same
-- "wait for the host's camp, then rejoin" steps as after the results screen. Still connected -> nothing.
-- Rollback: FOLLOW_MIDMISSION = false.
FOLLOW_MIDMISSION = true
MENU_RETURN_FIX = true
-- 24 Dec 12:41 (approved): 15 s was too short - PC2's game sat in limbo and only dropped offline at 20 s.
MIDMISSION_WATCH_S = 60
function DA_midMissionArm(st)
  if DA_midWatch and DA_midWatch.active then return end
  DA_midWatch = { active = true, t0 = os.time(), st = st }
  log("[follow] host changed level during a mission (state %d) - watching %d s in case it is a return to camp", st, MIDMISSION_WATCH_S)
  if FOLLOW_REDIRECT then log("[follow] redirect own camp load to the host -> %s", tostring(DA_followArm())) end
  local function tick()
    local w = DA_midWatch
    if not (w and w.active) then return end
    local gone = DA_followIsServer() or tonumber(DA_missionStatus or -1) == 0
    if gone then
      w.active = false
      log("[follow] this PC lost the host %d s after its level change - it was a return to camp", os.time() - w.t0)
      DA_follow = nil
      local ok, e = pcall(function()
        DA_followBegin("the host returned to camp mid-mission", true)
      end)
      if not ok then log("[follow] error starting the follow: %s", tostring(e)) end
      return
    end
    if os.time() - w.t0 >= MIDMISSION_WATCH_S then
      w.active = false
      log("[follow] still connected to the host %d s after its level change - the game moved this PC itself, nothing to do", MIDMISSION_WATCH_S)
      return
    end
    ExecuteWithDelay(1000, function() ExecuteInGameThread(function() local ok, e = pcall(tick); if not ok then log("[follow] mid-mission watch error: %s", tostring(e)) end end) end)
  end
  ExecuteWithDelay(1000, function() ExecuteInGameThread(function() pcall(tick) end) end)
end
function DA_followStart()
  pcall(DA_restoreHiddenScreens, "the host started a transition")
  if not FOLLOW_HOST or DA_follow.active then return end
  if DA_suppressPrompts then DA_suppressPrompts(60) end
  local pc = firstLocalPC()
  local auth = true
  pcall(function() auth = pc:HasAuthority() end)
  if auth then return end                       -- the host (or single player): nothing to follow
  if DA_missionStatus ~= 8 then
    local st = tonumber(DA_missionStatus or -1) or -1
    if FOLLOW_MIDMISSION and st >= 5 and st <= 7 then return DA_midMissionArm(st) end   -- 24 Dec 13:24: not 4 (still loading; a late mission-start message armed it)
    log("[follow] host transition while not on the results screen (state %s) - not following", tostring(DA_missionStatus)); return
  end
  DA_followBegin("the host is leaving the results screen")
end
function DA_followBegin(why, noArm)
  local pc = firstLocalPC()
  DA_follow = { active = true, addr = readAddress(), t0 = os.time(), tries = 0, noArm = noArm }
  pcall(function() DA_follow.oldPC = pc:GetFullName() end)
  log("[follow] %s - following it to %s (retry every %d s, up to %d s)", why, DA_follow.addr, FOLLOW_RETRY_S, FOLLOW_GIVEUP_S)
  if FOLLOW_REDIRECT and not DA_follow.noArm then log("[follow] redirect own camp load to the host -> %s", tostring(DA_followArm())) end
  ExecuteWithDelay(3000, function() ExecuteInGameThread(function() local ok, e = pcall(DA_followTick); if not ok then log("[follow] error: %s", tostring(e)) end end) end)
end
if FOLLOW_HOST then
  local okH, errH = pcall(function()
    RegisterHook("/Script/CotH.ArctosPlayerState:Client_OnStartServerTransition", function()
      pcall(DA_followStart)
    end)
  end)
  log("[follow] watch for the host's transition -> %s", okH and "on" or tostring(errH))
  local okL, errL = pcall(function()
    RegisterLoadMapPreHook(function(engine, world, url, pendingGame, err)
      if not (DA_follow and DA_follow.active) then return end
      local pg
      pcall(function() pg = pendingGame:get() end)
      local hasPG = false
      pcall(function() hasPG = pg ~= nil and pg:IsValid() end)
      if hasPG and not DA_follow.connecting then
        DA_follow.connecting = true; DA_follow.connectingAt = os.time()
        log("[follow] a connection to the host is loading its map - stopping retries")
      end
    end)
  end)
  log("[follow] map-load watch -> %s", okL and "on" or tostring(errL))
end

REHOST_VIA_MENU = false  -- 21 Dec 21:14: off for one run while we watch the session teardown (works: set true)

-- 21 Dec 21:50 (approved): seamless re-host after a mission. The return leaves the engine's old
-- "GameSession" behind, so the game refuses to host again (found 21 Dec with the tracing tools; live
-- test 21:48 worked). After a mission, if we were hosting and camp came back offline: have
-- DASplitView.dll run the game's own end-session step (what the main menu does), wait 2 s, then host
-- as F8 does. If camp still isn't online 10 s after that, fall back to the automatic menu trip.
-- Rollback: REHOST_VIA_END = false (REHOST_FALLBACK_MENU = false turns off the fallback only).
REHOST_VIA_END = true
REHOST_FALLBACK_MENU = true
function DA_endSession()
  local dll = (DA_modDir .. "\\DASplitView.dll"):gsub("/", "\\")
  local res = DA_modDir .. "\\endsession.txt"
  if not DA_endSessionFn then
    local ok, fn, err = pcall(package.loadlib, dll, "da_endsession")
    if ok and type(fn) == "function" then DA_endSessionFn = fn
    else return "unavailable (" .. tostring(err or fn) .. ")" end
  end
  os.remove(res)
  local ok, err = pcall(DA_endSessionFn)
  if not ok then return "error (" .. tostring(err) .. ")" end
  local word = "?"
  local f = io.open(res, "r")
  if f then word = f:read("*l") or "?"; f:close() end
  return word
end
function DA_rehostViaEnd()
  local function offline()
    local sa = "?"
    pcall(function() sa = tostring(StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(FindFirstOf("PlayerController"))) end)
    return sa
  end
  local function fallback(why)
    log("[rehost] %s", why)
    if REHOST_FALLBACK_MENU then
      log("[rehost] falling back to the automatic main-menu trip")
      local ok, e = pcall(DA_rehostViaMenu); if not ok then log("[rehost] menu trip error: %s", tostring(e)) end
    end
  end
  local sa0 = offline()
  log("[rehost] back in camp after a mission while hosting: offline=%s", sa0)
  if sa0 ~= "true" then log("[rehost] camp is already online - nothing to do"); return end
  local r = DA_endSession()
  log("[rehost] end the leftover session (the main menu's own step) -> %s", tostring(r))
  if r ~= "ended" and r ~= "none" then return fallback("couldn't end the leftover session") end
  ExecuteWithDelay(2000, function() ExecuteInGameThread(function()
    pcall(DA_hostStart, "auto re-host after mission")
    ExecuteWithDelay(10000, function() ExecuteInGameThread(function()
      if offline() == "false" then
        log("[rehost] camp is online again - the other PC can rejoin now (no menu trip)")
      else
        fallback("camp still offline 10 s after re-hosting")
      end
    end) end)
  end) end)
end

-- 21 Dec 21:14 (approved, read-only): after a mission return while hosting, log the session state every
-- second for 60 s (each change, plus a line every 10 s) to see when the game's "ending session" finishes.
-- Rollback: RETURN_SESSION_WATCH = false.
RETURN_SESSION_WATCH = false   -- 22 Dec 21:15: off (two object searches a second for 60 s). Rollback: true
function DA_returnSessWatch()
  local t, last = 0, nil
  log("[retwatch] back in camp after a mission while hosting - watching the session for 60 s; press F8 once it settles")
  local function tick()
    t = t + 1
    local st, sa, ns = "?", "?", "?"
    pcall(function() st = DA_rwEnumName("/Script/tuqNet.ETuq_Net_SessionState", FindFirstOf("Tuq_Net_Manager_UE"):GetNetworkSessionState()) end)
    pcall(function() sa = tostring(StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(FindFirstOf("PlayerController"))) end)
    local cur = st .. " offline=" .. sa
    if cur ~= last or t % 10 == 0 then
      log("[retwatch] +%ds: session %s%s", t, cur, cur ~= last and "  (changed)" or "")
      last = cur
    end
    if t == 3 or t == 30 then pcall(DA_sessSnap, string.format("after return +%ds", t)) end
    if t < 60 then ExecuteWithDelay(1000, function() ExecuteInGameThread(function() pcall(tick) end) end)
    else log("[retwatch] 60 s watch finished") end
  end
  ExecuteWithDelay(1000, function() ExecuteInGameThread(function() pcall(tick) end) end)
end
function DA_rehostViaMenu()
  local function state()
    local st, sa = "?", "?"
    pcall(function() st = tostring(FindFirstOf("Tuq_Net_Manager_UE"):GetNetworkSessionState()) end)
    pcall(function() sa = tostring(StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(FindFirstOf("PlayerController"))) end)
    return st, sa
  end
  local st0, sa0 = state()
  log("[rehost] back in camp after a mission while hosting: session state %s, offline=%s", st0, sa0)
  if sa0 ~= "true" then log("[rehost] camp is already online - nothing to do"); return end
  local la = os.getenv("LOCALAPPDATA")
  if not la then log("[rehost] save folder not found - not continuing without a backup"); return end
  local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeRehost"
  local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
  log("[rehost] backup -> %s (%s)", dst, tostring(rc))
  if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then
    log("[rehost] backup failed - stopping"); return
  end
  local h = StaticFindObject("/Script/CotH.Default__ArctosHelperLib")
  if not (h and h:IsValid()) then log("[rehost] game helper not found - stopping"); return end
  local ok, err = pcall(function() h:RequestTransitionToMainMenu(false) end)
  log("[rehost] step 1: go to main menu -> %s", ok and "requested" or tostring(err))
  if not ok then return end

  -- step 3 watcher: camp online -> allow joining
  local function watchOnline()
    local tries = 0
    local function watch()
      tries = tries + 1
      local st, sa = state()
      if sa == "false" then
        log("[rehost] camp is online again (session state %s)", st)
        if HOST_ALLOW_JOIN then
          pcall(function() FindFirstOf("Tuq_Net_Manager_UE"):Set_IsJoiningAllowed(true) end)
          log("[rehost] joining allowed switched on - the other PC can rejoin now")
        end
        if DA_joinPlaceStart then pcall(DA_joinPlaceStart) end
        return
      end
      if tries % 10 == 0 then log("[rehost] waiting for the character pick: session state %s, offline=%s", st, sa) end
      if tries >= 90 then log("[rehost] still offline 3 minutes after loading camp - giving up"); return end
      ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(watch) end) end)
    end
    ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(watch) end) end)
  end

  -- pick-screen widget log (read-only, a few times, not per frame)
  local seen = {}
  local function logPickWidgets(n)
    local list = {}
    pcall(function()
      for _, w in pairs(FindAllOf("UserWidget") or {}) do
        if w:IsValid() then
          local inView = false
          pcall(function() inView = w:IsInViewport() end)
          if inView then
            local cn = w:GetClass():GetFName():ToString()
            if not seen[cn] then seen[cn] = true; list[#list + 1] = cn end
          end
        end
      end
    end)
    if #list > 0 then log("[rehost] widgets on screen (+%d s): %s", n * 3, table.concat(list, ", ")) end
    if n < 12 then
      ExecuteWithDelay(3000, function() ExecuteInGameThread(function() pcall(logPickWidgets, n + 1) end) end)
    end
  end

  -- step 2 (21 Dec 20:46, approved fix): the menu opens on the "press Enter" title screen, so don't look
  -- for the menu screen; spot the level change instead (mission state 0 and this PC's controller
  -- replaced), wait 3 s, then load camp at the pad the way Play does - no Enter, no Play.
  local oldPC = ""
  pcall(function() oldPC = firstLocalPC():GetFullName() end)
  local waited = 0
  local seenAt = nil
  local function heroOf(pc)
    local hero
    pcall(function() local pw = pc.Pawn; if pw and pw:IsValid() then hero = pw end end)
    return hero
  end
  local function heroSteps()
    -- step 3: give the game 8 s to do its own hero steps (as after Play); if there's still no hero,
    -- run them once ourselves: reload profile, lock hero creation, spawn heroes.
    local pc = firstLocalPC()
    if not (pc and pc:IsValid()) then log("[rehost] step 3: no local player controller - stopping"); return end
    local hero = heroOf(pc)
    if hero then log("[rehost] step 3: the game created the hero itself (%s) - nothing to do", hero:GetFName():ToString()); return end
    log("[rehost] step 3: no hero 8 s after loading camp - running the hero steps once")
    local sg, ps
    pcall(function()
      for _, o in pairs(FindAllOf("Tuq_Game_ECS_SaveGame_UE") or {}) do
        if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then sg = o; break end
      end
    end)
    pcall(function() ps = pc.PlayerState end)
    if sg and ps and ps:IsValid() then
      local ok, err = pcall(function() sg:Request_ReloadUserProfile({ _PlayerState = ps }, pc) end)
      log("[rehost] step 3a reload profile -> %s", ok and "requested" or tostring(err))
    else
      log("[rehost] step 3a reload profile skipped (save system or player state not found)")
    end
    ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
      if heroOf(pc) then log("[rehost] step 3: hero appeared after the profile reload - stopping there"); return end
      local comp = liveLocalPlayerComp()
      if not comp then log("[rehost] step 3: local player component not found - stopping"); return end
      local ok1, e1 = pcall(function() comp:Request_LockPlayerPawnCreation({ _LockPlayerPawnCreation = 1 }, pc) end)
      log("[rehost] step 3b lock hero creation -> %s", ok1 and "requested" or tostring(e1))
      ExecuteWithDelay(400, function() ExecuteInGameThread(function()
        if heroOf(pc) then log("[rehost] step 3: hero appeared after lock - not spawning"); return end
        local ok2, e2 = pcall(function() comp:Request_SpawnAllMemberPawns({}, pc) end)
        log("[rehost] step 3c spawn heroes -> %s", ok2 and "requested" or tostring(e2))
        ExecuteWithDelay(3000, function() ExecuteInGameThread(function()
          local h3 = heroOf(pc)
          log("[rehost] step 3 result: hero %s", h3 and h3:GetFName():ToString() or "STILL MISSING")
        end) end)
      end) end)
    end) end)
  end
  local function waitMenu()
    waited = waited + 1
    local cur = ""
    pcall(function() cur = firstLocalPC():GetFullName() end)
    if (DA_missionStatus == 0 or DA_missionStatus == nil) and cur ~= "" and cur ~= oldPC then
      seenAt = seenAt or waited
      if seenAt == waited then
        log("[rehost] main menu level loaded (controller replaced)")
        pcall(logPickWidgets, 1)
      end
      if waited - seenAt >= 3 then
        local h2 = StaticFindObject("/Script/CotH.Default__ArctosHelperLib")
        local ok2, err2 = pcall(function()
          h2:RequestTransitionToLevel(FName("L__World_BaseCamp"),
            FName("SL__World_BaseCamp_LD:PersistentLevel.Checkpoint_ReturnToBaseCamp"), true, false)
        end)
        log("[rehost] step 2: load camp at the pad, like pressing Play -> %s", ok2 and "requested" or tostring(err2))
        if ok2 then
          ExecuteWithDelay(8000, function() ExecuteInGameThread(function()
            local ok3, e3 = pcall(heroSteps); if not ok3 then log("[rehost] step 3 error: %s", tostring(e3)) end
          end) end)
          watchOnline()
        end
        return
      end
    end
    if waited >= 60 then log("[rehost] main menu level didn't load within 60 s - stopping"); return end
    ExecuteWithDelay(1000, function() ExecuteInGameThread(function() pcall(waitMenu) end) end)
  end
  ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(waitMenu) end) end)
end
function DA_rehostViaReload()
  local function state()
    local st, sa = "?", "?"
    pcall(function() st = tostring(FindFirstOf("Tuq_Net_Manager_UE"):GetNetworkSessionState()) end)
    pcall(function() sa = tostring(StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(FindFirstOf("PlayerController"))) end)
    return st, sa
  end
  local st0, sa0 = state()
  log("[rehost] back in camp after a mission while hosting: session state %s, offline=%s", st0, sa0)
  if sa0 ~= "true" then log("[rehost] camp is already online - nothing to do"); return end
  local la = os.getenv("LOCALAPPDATA")
  if not la then log("[rehost] save folder not found - not reloading without a backup"); return end
  local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeRehost"
  local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
  log("[rehost] backup -> %s (%s)", dst, tostring(rc))
  if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then
    log("[rehost] backup failed - not reloading"); return
  end
  local h = StaticFindObject("/Script/CotH.Default__ArctosHelperLib")
  if not (h and h:IsValid()) then log("[rehost] game helper not found - stopping"); return end
  local ok, err = pcall(function()
    h:RequestTransitionToLevel(FName("L__World_BaseCamp"),
      FName("SL__World_BaseCamp_LD:PersistentLevel.Checkpoint_ReturnToBaseCamp"), true, false)
  end)
  log("[rehost] reload camp the main-menu way (pre-quest menu on, pad checkpoint) -> %s", ok and "requested" or tostring(err))
  if not ok then return end
  -- watch for the game bringing camp online (after the character pick); then allow joining
  local tries = 0
  local function watch()
    tries = tries + 1
    local st, sa = state()
    if sa == "false" then
      log("[rehost] camp is online again after %d s (session state %s)", tries * 2, st)
      if HOST_ALLOW_JOIN then
        pcall(function() FindFirstOf("Tuq_Net_Manager_UE"):Set_IsJoiningAllowed(true) end)
        log("[rehost] joining allowed switched on - the other PC can rejoin now")
      end
      if DA_joinPlaceStart then pcall(DA_joinPlaceStart) end
      return
    end
    if tries % 5 == 0 then log("[rehost] %d s after reload: session state %s, offline=%s", tries * 2, st, sa) end
    if tries >= 60 then log("[rehost] still offline 2 minutes after reload - giving up"); return end
    ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(watch) end) end)
  end
  ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(watch) end) end)
end
function DA_rehostViaLock()
  local function state()
    local st, sa = "?", "?"
    pcall(function() st = tostring(FindFirstOf("Tuq_Net_Manager_UE"):GetNetworkSessionState()) end)
    pcall(function() sa = tostring(StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):IsStandalone(FindFirstOf("PlayerController"))) end)
    return st, sa
  end
  local st0, sa0 = state()
  log("[rehost] back in camp after a mission while hosting: session state %s, offline=%s", st0, sa0)
  if sa0 ~= "true" then log("[rehost] camp is already online - nothing to do"); return end
  local pc = firstLocalPC()
  if not (pc and pc:IsValid()) then log("[rehost] no local player controller - stopping"); return end
  local comp = liveLocalPlayerComp()
  if not comp then log("[rehost] local player component not found - stopping"); return end
  local ok, err = pcall(function() comp:Request_LockPlayerPawnCreation({ _LockPlayerPawnCreation = 1 }, pc) end)
  log("[rehost] lock hero creation -> %s", ok and "requested" or tostring(err))
  for _, ms in ipairs({ 300, 1000, 2500, 5000 }) do
    ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
      local st, sa = state()
      log("[rehost] %d ms after lock: session state %s (2 = creating), offline=%s", ms, st, sa)
      if ms == 5000 and sa == "false" and HOST_ALLOW_JOIN then
        pcall(function() FindFirstOf("Tuq_Net_Manager_UE"):Set_IsJoiningAllowed(true) end)
        log("[rehost] camp is online again - joining allowed switched on; the other PC can rejoin now")
        if DA_joinPlaceStart then pcall(DA_joinPlaceStart) end
      end
    end) end)
  end
end

-- 20 Dec 22:01 (approved): Ctrl+Shift+F6 = "create my hero" on a PC that joined someone's game.
-- Runs the game's own two hero-creation steps, in the order the game runs them after character select
-- (seen 22:00:06: Request_LockPlayerPawnCreation lock=1, then Request_SpawnAllMemberPawns), on this PC's
-- local player component, with this PC's player controller as the context. Only runs when pressed and only
-- as a client of someone else's game. Rollback: JOIN_HERO_KEY = false.
JOIN_HERO_KEY = true
function DA_joinHero()
  if not JOIN_HERO_KEY then return end
  local pc = firstLocalPC()
  if not (pc and pc:IsValid()) then log("[joinhero] no local player controller"); return end
  local isServer = true
  pcall(function() isServer = pc:HasAuthority() end)
  if isServer then log("[joinhero] this PC is the host / single player - not running (only for a joined PC)"); return end
  local comp = liveLocalPlayerComp()
  if not comp then log("[joinhero] local player component not found"); return end
  local hadHero = "none"
  pcall(function() local pw = pc.Pawn; if pw and pw:IsValid() then hadHero = pw:GetFName():ToString() end end)
  log("[joinhero] start: controller %s, hero %s, component %s", pc:GetFName():ToString(), hadHero, comp:GetFName():ToString())
  if DA_streamReport then pcall(DA_streamReport, "Ctrl+Shift+F6") end
  local ok1, e1 = pcall(function() comp:Request_LockPlayerPawnCreation({ _LockPlayerPawnCreation = 1 }, pc) end)
  log("[joinhero] step 1 lock hero creation (1) -> %s", ok1 and "requested" or tostring(e1))
  ExecuteWithDelay(400, function() ExecuteInGameThread(function()
    if not (comp:IsValid() and pc:IsValid()) then log("[joinhero] component or controller gone before step 2"); return end
    local ok2, e2 = pcall(function() comp:Request_SpawnAllMemberPawns({}, pc) end)
    log("[joinhero] step 2 spawn all member heroes -> %s", ok2 and "requested" or tostring(e2))
  end) end)
  -- 20 Dec 22:11 (approved, part of the placement fix): this PC moves its own new hero next to the
  -- host's hero as soon as it appears (this PC controls its own movement, so a host-only move gets undone).
  -- Checks every 0.1 s for up to 5 s after step 2. Rollback: JOIN_HERO_PLACE = false.
  if JOIN_HERO_PLACE then
    local tries = 0
    local function placeSelf()
      tries = tries + 1
      ExecuteInGameThread(function()
        local mine
        pcall(function() local pw = pc.Pawn; if pw and pw:IsValid() then mine = pw end end)
        if not mine then
          if tries < 50 then ExecuteWithDelay(100, placeSelf) else log("[joinplace] own hero never appeared") end
          return
        end
        local other
        pcall(function()
          for _, ch in pairs(FindAllOf("Character") or {}) do
            if ch:IsValid() and ch ~= mine then
              local n = ch:GetFName():ToString()
              if n:find("Character_Player", 1, true) then other = ch; break end
            end
          end
        end)
        if not other then log("[joinplace] own hero %s appeared but no other player hero found", mine:GetFName():ToString()); return end
        local ok, err = pcall(function()
          local hl = other:K2_GetActorLocation()
          local rv = other:GetActorRightVector()
          local before = mine:K2_GetActorLocation()
          local dest = { X = hl.X + rv.X * 150, Y = hl.Y + rv.Y * 150, Z = hl.Z + 60 }
          local orot = other:K2_GetActorRotation()
          local moved = mine:K2_TeleportTo(dest, orot)
          if FACE_LIKE_HOST then
            pcall(function() firstLocalPC():SetControlRotation({ Pitch = 0, Yaw = orot.Yaw, Roll = 0 }) end)
          end
          local after = mine:K2_GetActorLocation()
          log("[joinplace] own hero %s: from %.0f %.0f %.0f -> %.0f %.0f %.0f (teleport %s), next to %s at %.0f %.0f %.0f, after %.1f s",
              mine:GetFName():ToString(), before.X, before.Y, before.Z, after.X, after.Y, after.Z, tostring(moved),
              other:GetFName():ToString(), hl.X, hl.Y, hl.Z, tries / 10)
        end)
        if not ok then log("[joinplace] couldn't move own hero: %s", tostring(err)) end
        pcall(DA_heroCompare, mine, other, "joined PC")
      end)
    end
    ExecuteWithDelay(500, placeSelf)
  end
  for _, ms in ipairs({ 2000, 5000 }) do
    ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
      local h, v = "none", "none"
      pcall(function() local pw = pc.Pawn; if pw and pw:IsValid() then h = pw:GetFName():ToString() end end)
      pcall(function() local t = pc:GetViewTarget(); if t and t:IsValid() then v = t:GetFName():ToString() end end)
      log("[joinhero] %d s later: hero %s, view %s", ms // 1000, h, v)
    end) end)
  end
  if JOIN_UNSTICK then
    -- 24 Dec 12:22 (approved): look at 6 s, act at 12 s (only on a truly stuck screen), look again at 20 s.
    -- At 6 s a transition screen can still be fading out normally (12:18 it was removed by mistake).
    ExecuteWithDelay(6000, function() ExecuteInGameThread(function() DA_unstickTag = "[unstick 6s look]"; pcall(DA_joinUnstick, pc, false) end) end)
    ExecuteWithDelay(12000, function() ExecuteInGameThread(function() DA_unstickTag = nil; pcall(DA_joinUnstick, pc, true) end) end)
    ExecuteWithDelay(20000, function() ExecuteInGameThread(function() DA_unstickTag = "[unstick 20s look]"; pcall(DA_joinUnstick, pc, false) end) end)
  end
end
-- 23 Dec 20:09 (approved): after a rejoin through the bridge PC2 sat on a black screen with the camp's
-- interface (merchant banter) drawing and no control, while the camera WAS on its hero. Something from the
-- game's own failed reconnect is left on: a camera fade, a loading overlay, or input switched off. 6 s after
-- the hero steps this logs all three and clears what it finds; 12 s after, it only logs again.
-- Joined PC only (this runs from the hero steps). Rollback: JOIN_UNSTICK = false.
JOIN_UNSTICK = true
-- 24 Dec 10:37 (approved): with the stuck loading screen removed and input handed back, PC2 still had no
-- keyboard at all (not even Esc). So the game itself is still mid-return. (a) Before removing a stuck screen,
-- list its own functions and call the no-argument ones that finish/close it, so the game's own end-of-load
-- code runs. (b) Log the values that look like a load/transition/input state on the controller, the screens,
-- the game state and the viewport, so the next log shows what the game is waiting on. Joined PC only.
DA_FINISH_WORDS = { "finish", "complete", "close", "hide", "outro", "fadeout", "fade_out", "stop", "remove", "done", "loaded" }
function DA_listFns(obj)
  local out = {}
  pcall(function()
    local cls, depth = obj:GetClass(), 0
    while cls and cls:IsValid() and depth < 6 do
      depth = depth + 1
      local cn = cls:GetFName():ToString()
      if cn == "UserWidget" or cn == "Widget" or cn == "Object" or cn == "Actor" then break end
      cls:ForEachFunction(function(fn)
        local n, np = fn:GetFName():ToString(), 0
        pcall(function() fn:ForEachProperty(function() np = np + 1 end) end)
        out[#out + 1] = { name = n, params = np }
      end)
      cls = cls:GetSuperStruct()
    end
  end)
  return out
end
function DA_tryFinishWidget(w, tag)
  local nm = w:GetFName():ToString()
  local fns, all, called = DA_listFns(w), {}, {}
  for _, f in ipairs(fns) do
    all[#all + 1] = f.name .. "(" .. f.params .. ")"
    local low = f.name:lower()
    local hit = false
    for _, word in ipairs(DA_FINISH_WORDS) do if low:find(word, 1, true) then hit = true end end
    if hit and f.params == 0 and not low:find("bp_on", 1, true) and not low:find("^get") and not low:find("^is") and not low:find("^can") then
      local ok, err = pcall(function() w[f.name](w) end)
      called[#called + 1] = f.name .. (ok and " ok" or (" failed: " .. tostring(err)))
    end
  end
  log("%s %s functions (%d): %s", tag, nm, #all, table.concat(all, ", "):sub(1, 1500))
  log("%s %s finish calls: %s", tag, nm, #called > 0 and table.concat(called, "; ") or "none matched")
  local still = false; pcall(function() still = w:IsInViewport() end)
  return still
end
DA_STATE_WORDS = { "load", "transition", "travel", "input", "block", "ignore", "pause", "state", "ready", "wait", "focus", "disable" }
function DA_dumpStateProps(obj, label, tag)
  if not DA_valid(obj) then log("%s %s: none", tag, label); return end
  local parts = {}
  pcall(function()
    local cls, depth = obj:GetClass(), 0
    while cls and cls:IsValid() and depth < 8 do
      depth = depth + 1
      local cn = cls:GetFName():ToString()
      if cn == "Object" then break end
      cls:ForEachProperty(function(prop)
        local pcn = prop:GetClass():GetFName():ToString()
        if DA_RW_SIMPLE and DA_RW_SIMPLE[pcn] and #parts < 60 then
          local n = prop:GetFName():ToString()
          local low = n:lower()
          for _, word in ipairs(DA_STATE_WORDS) do
            if low:find(word, 1, true) then
              local v = "?"
              pcall(function() local x = obj[n]; v = tostring(x); pcall(function() if x.ToString then v = x:ToString() end end) end)
              parts[#parts + 1] = n .. "=" .. v
              break
            end
          end
        end
      end)
      cls = cls:GetSuperStruct()
    end
  end)
  log("%s %s (%s): %s", tag, label, obj:GetFName():ToString(), #parts > 0 and table.concat(parts, " "):sub(1, 1500) or "(nothing matching)")
end
-- 24 Dec 11:07 (approved): the game keeps its OWN input focus and return-flow state (ArctosHelperLib), apart
-- from Unreal's. Report it (still in a return? blocked by an error box? stage? player ready to play?) and,
-- when a stuck screen was found, hand the game its focus back with its own SetInputFocusOnGame.
-- The "ready to play" / "in a return" flags are only READ here (changing them would message the host).
function DA_restoreHiddenScreens(why)
  if not DA_hiddenScreens or #DA_hiddenScreens == 0 then return end
  for _, h in ipairs(DA_hiddenScreens) do
    local ok = DA_valid(h.w) and pcall(function() h.w:SetVisibility(h.vis or 0) end)
    log("[unstick] %s: gave %s its visibility back (%s) -> %s", tostring(why), h.name, tostring(h.vis), tostring(ok))
  end
  DA_hiddenScreens = {}
end
function DA_gameflowReport(pc, tag)
  local lib = StaticFindObject("/Script/CotH.Default__ArctosHelperLib")
  if not DA_valid(lib) then log("%s game flow: helper library not found", tag); return nil end
  local function q(label, f)
    local ok, v = pcall(f)
    local s = ok and tostring(v) or ("error " .. tostring(v))
    pcall(function() if ok and type(v) == "userdata" and v.ToString then s = v:ToString() end end)
    return label .. "=" .. s
  end
  local ps; pcall(function() ps = pc.PlayerState end)
  local parts = {
    q("transitioning", function() return lib:Get_IsGameflowTransitioning(pc) end),
    q("stage", function() return lib:GetGameflowState(pc) end),
    q("transitionType", function() return lib:GetGameflowTransitionType(pc) end),
    q("blockedByErrorBox", function() return lib:Get_IsBlockedByErrorPrompt() end),
    q("safeToTransition", function() return lib:IsSafeToTransition(pc) end),
    q("readyToPlay", function() return ps._IsReadyToPlay end),
    q("playerIndex", function() return ps._PlayerIndex end),
    q("localIndex0", function() return lib:GetPlayerIndexFromLocalIndex(0) end),
  }
  log("%s game flow: %s", tag, table.concat(parts, " "))
  return lib, ps
end
function DA_joinUnstick(pc, fix)
  if not DA_valid(pc) then log("[unstick] no controller"); return end
  local tag = fix and "[unstick]" or (DA_unstickTag or "[unstick look]")
  -- 24 Dec 12:22 (approved): act on a screen only if the game itself says it is still in a return
  local inReturn = false
  if fix then
    pcall(function() inReturn = StaticFindObject("/Script/CotH.Default__ArctosHelperLib"):Get_IsGameflowTransitioning(pc) == true end)
    -- 24 Dec 12:29: a screen still up at 12 s is stuck either way (12:27 it was, with the game saying it was
    -- not in a return). Screens are only ever made invisible and given back, never removed.
    log("%s the game says it is %s", tag, inReturn and "still in a return" or "not in a return")
    inReturn = true
  end
  -- 1. camera fade
  local pcm; pcall(function() pcm = pc.PlayerCameraManager end)
  if DA_valid(pcm) then
    local amt, on, col = -1, "?", "?"
    pcall(function() amt = pcm.FadeAmount end)
    pcall(function() on = tostring(pcm.bEnableFading) end)
    pcall(function() local c = pcm.FadeColor; col = string.format("%.1f,%.1f,%.1f", c.R, c.G, c.B) end)
    log("%s camera fade: amount %s, fading %s, colour %s", tag, tostring(amt), on, col)
    if fix and ((type(amt) == "number" and amt > 0.01) or on == "true") then
      pcall(function() pcm:StopCameraFade() end)
      pcall(function() pcm:SetManualCameraFade(0.0, { R = 0, G = 0, B = 0, A = 1 }, false) end)
      log("%s cleared the camera fade", tag)
    end
  else log("%s no camera manager", tag) end
  -- 2. input
  local mv, lk = "?", "?"
  pcall(function() mv = tostring(pc:IsMoveInputIgnored()) end)
  pcall(function() lk = tostring(pc:IsLookInputIgnored()) end)
  local pawn, poss = "none", "?"
  pcall(function() local pw = pc.Pawn; if DA_valid(pw) then pawn = pw:GetFName():ToString(); poss = tostring(pw.Controller == pc) end end)
  log("%s input: move ignored %s, look ignored %s, hero %s (controlled by this PC: %s)", tag, mv, lk, pawn, poss)
  if fix then
    pcall(function() pc:ResetIgnoreInputFlags() end)
    pcall(function() local pw = pc.Pawn; if DA_valid(pw) then pw:EnableInput(pc) end end)
    pcall(function() pc:EnableInput(pc) end)
    if mv == "true" or lk == "true" then
      pcall(function() StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):SetInputMode_GameOnly(pc) end)
      log("%s input was switched off - switched back on (game input)", tag)
    end
  end
  -- 3. full-screen overlays left in the viewport (one search, joined PC only, once per pass)
  local shown, removed, stuck = {}, 0, {}
  for _, w in pairs(FindAllOf("UserWidget") or {}) do
    if DA_valid(w) then
      local inV = false; pcall(function() inV = w:IsInViewport() end)
      if inV then
        local nm = w:GetFName():ToString()
        shown[#shown + 1] = nm
        local low = nm:lower()
        local isScreen = (low:find("loading") or low:find("fade") or low:find("transition") or low:find("blackscreen")) and true or false
        if isScreen and not (fix and inReturn) then log("%s %s is on screen (left alone)", tag, nm) end
        if fix and inReturn and isScreen then
          stuck[#stuck + 1] = w
          DA_dumpStateProps(w, "stuck screen", tag)
          local okH, eH = pcall(function() w:SetShowState(false) end)
          local stillH = true; pcall(function() stillH = w:IsInViewport() end)
          log("%s %s: hid it the game's way (SetShowState false) -> %s, still on screen: %s", tag, nm,
              okH and "ok" or tostring(eH), tostring(stillH))
          if not stillH then
            removed = removed + 1
          elseif DA_tryFinishWidget(w, tag) then
            -- never remove it: the game reuses this screen for every transition. Make it invisible and
            -- give its visibility back when the next transition starts (DA_restoreHiddenScreens).
            local vis = 0; pcall(function() vis = w:GetVisibility() end)
            if pcall(function() w:SetVisibility(1) end) then   -- 1 = Collapsed
              DA_hiddenScreens = DA_hiddenScreens or {}
              DA_hiddenScreens[#DA_hiddenScreens + 1] = { w = w, vis = vis, name = nm }
              removed = removed + 1
              log("%s made %s invisible (kept for the game's next transition; visibility was %s)", tag, nm, tostring(vis))
            end
          else
            removed = removed + 1; log("%s %s closed itself after its finish call", tag, nm)
          end
        end
      end
    end
  end
  log("%s widgets on screen (%d): %s", tag, #shown, table.concat(shown, ", "):sub(1, 900))
  if not fix and DA_unstickHadStuck then DA_gameflowReport(pc, tag) end
  if fix then log("%s done: %d overlay(s) removed", tag, removed) end
  -- 24 Dec 09:55 (approved): removing the loading screen does not give back the keyboard/mouse focus it
  -- held (PC2 saw the camp but had no control). After removing one, hand input back to the game. Then, with
  -- no menu open, clear a hero left marked "in a menu" (InUI) - the same fix as the old Ctrl+Shift+U.
  if fix then DA_unstickHadStuck = #stuck > 0 end
  if fix and #stuck > 0 then
    local lib, ps = DA_gameflowReport(pc, tag .. " before:")
    if DA_valid(lib) then
      local idxs, seen = {}, {}
      pcall(function() local v = tonumber(tostring(ps._PlayerIndex)); if v then idxs[#idxs + 1] = v end end)
      pcall(function() local v = tonumber(tostring(lib:GetPlayerIndexFromLocalIndex(0))); if v then idxs[#idxs + 1] = v end end)
      idxs[#idxs + 1] = 0
      for _, i in ipairs(idxs) do
        if not seen[i] then
          seen[i] = true
          local okF, eF = pcall(function() lib:SetInputFocusOnGame(i) end)
          log("%s the game's own SetInputFocusOnGame(%d) -> %s", tag, i, okF and "ok" or tostring(eF))
        end
      end
      DA_gameflowReport(pc, tag .. " after:")
    end
    DA_dumpStateProps(pc, "controller", tag)
    pcall(function() DA_dumpStateProps(pc.Pawn, "hero", tag) end)
    pcall(function() DA_dumpStateProps(pc:GetWorld().GameState, "game state", tag) end)
    pcall(function() DA_dumpStateProps(FindFirstOf("GameViewportClient"), "viewport", tag) end)
    pcall(function() DA_dumpStateProps(FindFirstOf("GameInstance"), "game instance", tag) end)
  end
  if fix and removed > 0 then
    local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local okM = DA_valid(wbl) and pcall(function() wbl:SetInputMode_GameOnly(pc) end)
    local okF = DA_valid(wbl) and pcall(function() wbl:SetFocusToGameViewport() end)
    local okC = pcall(function() pc.bShowMouseCursor = false end)
    log("%s gave input back to the game: game-only mode %s, focus %s, cursor hidden %s", tag,
        tostring(okM), tostring(okF), tostring(okC))
  end
  if fix and DA_statusComp and DA_ST_LABELS then
    local ok, err = pcall(function()
      local pawn = pc.Pawn
      if not DA_valid(pawn) then log("%s InUI: no hero", tag); return end
      local menu = DA_menuOpen and DA_menuOpen()
      local comp = DA_statusComp(pawn)
      for _, sname in ipairs({ "InUI", "DisableEverything" }) do
      local paths = DA_ST_LABELS[sname]
      local g, st = StaticFindObject(paths[1]), StaticFindObject(paths[2])
      if not (comp and DA_valid(g) and DA_valid(st)) then log("%s %s: status not found", tag, sname) else
      local r = comp:Get_Status({ _GroupLabel = g, _StatusLabel = st }, pawn)
      local val, parts = tonumber(tostring(r)), {}
      if type(r) == "table" then
        for k, v in pairs(r) do
          local vv = v; pcall(function() if type(v) == "userdata" and v.GetValue then vv = v:GetValue() end end)
          parts[#parts + 1] = tostring(k) .. "=" .. tostring(vv)
          if val == nil then val = tonumber(tostring(vv)) end
        end
      end
      log("%s %s = %s {%s} (menu open: %s)", tag, sname, tostring(val), table.concat(parts, ", "), tostring(menu))
      if not menu and val == 1 then
        local okS = pcall(function()
          comp:Request_SetOrChangeStatus({ _Handle = { _GroupLabel = g, _StatusLabel = st }, _Status = 2 }, pawn)
        end)
        log("%s hero was marked %s with no menu open -> cleared: %s", tag, sname, tostring(okS))
      end
      end
      end
    end)
    if not ok then log("%s InUI check error %s", tag, tostring(err)) end
  end
end
-- 20 Dec 22:33 (approved): before creating the hero, load on this (joined) PC the same camp map sections
-- the host has loaded (read from the host's log at 22:32), with the same visible/hidden settings, then wait
-- for them (0.5 s checks, up to 20 s). Only on a joined PC; nothing sent to the host, nothing saved.
-- Rollback: JOIN_LOAD_SECTIONS = false (Ctrl+Shift+F6 then goes straight to creating the hero).
JOIN_LOAD_SECTIONS = true
DA_CAMP_SECTIONS = {
  ["/Game/_World/BaseCamp/SubLevels/SL__World_BaseCamp_Art"] = true,
  ["/Game/_World/BaseCamp/SubLevels/SL__World_BaseCamp_Audio"] = true,
  ["/Game/_World/BaseCamp/SubLevels/SL__World_BaseCamp_Cinematics"] = true,
  ["/Game/_World/BaseCamp/SubLevels/SL__World_BaseCamp_LD"] = true,
  ["/Game/_World/BaseCamp/SubLevels/SL__World_BaseCamp_LightingScenario1"] = true,
  ["/Game/_World/BaseCamp/SubLevels/SL__World_BaseCamp_Navmesh"] = true,
  ["/Game/_World/BaseCamp/SubLevels/SL__World_BaseCamp_VFX"] = true,
  ["/Game/_World/BaseCamp/SubLevels/SL__World_BaseCamp_Waypoints"] = true,
  ["/Game/_World/Menu/Character_Showroom/SubLevels/SL_Menu_Character_Showroom_Art"] = false,
  ["/Game/_World/Menu/Character_Showroom/SubLevels/SL_Menu_Character_Showroom_Camera"] = false,
  ["/Game/_World/Menu/Character_Showroom/SubLevels/SL_Menu_Character_Showroom_LD"] = false,
  ["/Game/_World/Menu/Character_Showroom/SubLevels/SL_Menu_Character_Showroom_Lighting"] = false,
  ["/Game/_World/Menu/Character_Showroom/SubLevels/SL_Menu_Character_Showroom_Manager"] = true,
  ["/Game/_World/Coth_AlwaysLoaded/SubLevels/SL__World_Coth_AlwaysLoaded_Content"] = true,
}
function DA_joinLoadThenHero()
  ExecuteWithDelay(15000, function() ExecuteInGameThread(function() pcall(DA_lastPlayedLog, "hero +15s") end) end)
  if not JOIN_LOAD_SECTIONS then return DA_joinHero() end
  local pc = firstLocalPC()
  if not (pc and pc:IsValid()) then log("[joinload] no local player controller"); return end
  local isServer = true
  pcall(function() isServer = pc:HasAuthority() end)
  if isServer then log("[joinload] this PC is the host / single player - not running"); return end
  local world
  pcall(function() world = pc:GetWorld() end)
  if not (world and world:IsValid()) then log("[joinload] no world"); return end
  local targets = {}
  local n = 0
  pcall(function() n = world.StreamingLevels:GetArrayNum() end)
  for i = 1, n do
    pcall(function()
      local ls = world.StreamingLevels[i]
      local name = ls:GetWorldAssetPackageFName():ToString()
      local show = DA_CAMP_SECTIONS[name]
      if show ~= nil then
        ls:SetShouldBeLoaded(true)
        ls:SetShouldBeVisible(show)
        targets[#targets + 1] = { ls = ls, name = name:match("[^/]+$") or name, show = show }
      end
    end)
  end
  log("[joinload] asked to load %d of 14 camp sections (map has %d)", #targets, n)
  if #targets == 0 then log("[joinload] none of the camp sections found - not creating the hero"); return end
  local tries = 0
  local function check()
    tries = tries + 1
    ExecuteInGameThread(function()
      local done, missing = 0, {}
      for _, t in ipairs(targets) do
        local ok = false
        pcall(function()
          ok = t.ls:IsLevelLoaded() and ((not t.show) or t.ls:IsLevelVisible())
        end)
        if ok then done = done + 1 else missing[#missing + 1] = t.name end
      end
      if done == #targets then
        log("[joinload] all %d sections ready after %.1f s - creating the hero", done, tries / 2)
        local okH, eH = pcall(DA_joinHero)
        if not okH then log("[joinhero] error: %s", tostring(eH)) end
      elseif tries >= 40 then
        log("[joinload] only %d/%d ready after 20 s, still waiting on: %s - not creating the hero", done, #targets, table.concat(missing, ", "))
      else
        if tries % 4 == 0 then log("[joinload] %d/%d ready (%.0f s)", done, #targets, tries / 2) end
        ExecuteWithDelay(500, check)
      end
    end)
  end
  ExecuteWithDelay(500, check)
end
-- 20 Dec 22:41 (approved): Ctrl+Shift+F7 on a joined PC = send the game's own "join game" message to the
-- host (ArctosPlayerController:Server_Request_JoinGame, no inputs), the step the old matchmaking flow sent
-- after connecting. Nothing else. Only on a joined PC. Rollback: JOIN_GAME_KEY = false.
JOIN_GAME_KEY = true
RegisterKeyBind(Key.F7, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  log("Ctrl+Shift+F7 pressed: send the game's own 'join game' to the host")
  ExecuteInGameThread(function()
    if not JOIN_GAME_KEY then log("[joingame] off"); return end
    local pc = firstLocalPC()
    if not (pc and pc:IsValid()) then log("[joingame] no local player controller"); return end
    local isServer = true
    pcall(function() isServer = pc:HasAuthority() end)
    if isServer then log("[joingame] this PC is the host / single player - not sending"); return end
    pcall(DA_ntrBPHooks)
    if DA_streamReport then pcall(DA_streamReport, "before join game") end
    local ok, err = pcall(function() pc:Server_Request_JoinGame() end)
    log("[joingame] Server_Request_JoinGame -> %s", ok and "sent" or tostring(err))
    for _, ms in ipairs({ 3000, 10000 }) do
      ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
        local h = "none"
        pcall(function() local pw = pc.Pawn; if pw and pw:IsValid() then h = DA_heroDesc and DA_heroDesc(pw) or pw:GetFName():ToString() end end)
        log("[joingame] %d s later: hero %s", ms // 1000, h)
        if DA_streamReport then pcall(DA_streamReport, string.format("%d s after join game", ms // 1000)) end
      end) end)
    end
  end)
end)
log("[joingame] Ctrl+Shift+F7 = send the game's own 'join game' after joining someone's game")
RegisterKeyBind(Key.F6, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  log("Ctrl+Shift+F6 pressed: load camp, then create my hero (joined PC)")
  ExecuteInGameThread(function() local ok, e = pcall(DA_joinLoadThenHero); if not ok then log("[joinload] error: %s", tostring(e)) end end)
end)
log("[joinhero] Ctrl+Shift+F6 = create my hero after joining someone's game")

local function dumpMembers(comp, ctx, label)
  local fn = StaticFindObject("/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Get_Members")
  if fn and fn:IsValid() then log("Get_Members signature: %s", describeFn(fn)) end
  local ok, list = pcall(function() return comp:Get_Members(ctx) end)
  if not ok then log("%s: Get_Members error %s", label, tostring(list)); return end
  local n = 0
  local function each(i, m)
    n = n + 1
    m = unwrap(m)
    local parts = {}
    for _, f in ipairs({ "_UserID", "_ControllerID", "_SignedState", "_MemberSignedState", "_ControllerState",
                         "_MemberControllerState", "_PawnState", "_MemberPawnState", "_Pawn", "_PlayerController" }) do
      local okF, v = pcall(function() return m[f] end)
      if okF and v ~= nil then
        v = unwrap(v)
        local okI, id = pcall(function() return v._ID end)
        if okI and id ~= nil then v = "ID " .. tostring(unwrap(id))
        elseif type(v) == "userdata" then
          local okN, nm = pcall(function() return v:GetFullName() end)
          v = okN and nm or tostring(v)
        end
        parts[#parts + 1] = f .. "=" .. tostring(v)
      end
    end
    log("%s member %d: %s", label, i, #parts > 0 and table.concat(parts, "  ") or tostring(m))
  end
  if type(list) == "table" then
    for i, m in ipairs(list) do each(i, m) end
  else
    pcall(function() list:ForEach(function(i, m) each(i, m) end) end)
  end
  log("%s: %d member(s)", label, n)
end

local P2_USER = 1
local function signInPlayer2()
  backupSaves()
  local p1pc, p2pc = findPlayers()
  if not (p1pc and p2pc) then log("need two players - press Ctrl+Y and F5 first"); return end
  local comp = liveLocalPlayerComp()
  if not comp then log("LocalPlayer component not found"); return end
  dumpMembers(comp, p1pc, "before")

  local signed = enumValues("/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_Request_SetMemberSignedState")
  local ctrl = enumValues("/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_Request_SetMemberControllerState")
  local signedIn, sName = pickEnum(signed._MemberSignedState, "SignedIn")
  local connected, cName = pickEnum(ctrl._MemberControllerState, "Connected", "Disconnected")
  log("using SignedState=%s (%s), ControllerState=%s (%s), user %d, controller 1",
      tostring(signedIn), tostring(sName), tostring(connected), tostring(cName), P2_USER)

  if signedIn then
    local ok, err = pcall(function()
      comp:Request_SetMemberSignedState({ _UserID = { _ID = P2_USER }, _ControllerID = { _ID = 1 }, _MemberSignedState = signedIn }, p1pc)
    end)
    log("SetMemberSignedState -> %s", ok and "called" or ("ERROR " .. tostring(err)))
  end
  if connected then
    local ok, err = pcall(function()
      comp:Request_SetMemberControllerState({ _UserID = { _ID = P2_USER }, _MemberControllerState = connected }, p1pc)
    end)
    log("SetMemberControllerState -> %s", ok and "called" or ("ERROR " .. tostring(err)))
  end

  ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
    pcall(dumpMembers, comp, p1pc, "after sign-in")
    local sg2 = saveCompFor(p2pc)
    local okS, ps2 = pcall(function() return p2pc.PlayerState end)
    if sg2 and okS and ps2 and ps2:IsValid() then
      local ok, err = pcall(function() sg2:Request_ReloadUserProfile({ _PlayerState = ps2 }, p2pc) end)
      log("P2 ReloadUserProfile -> %s", ok and "called" or ("ERROR " .. tostring(err)))
    end
    ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
      local okU, up = pcall(function() return sg2:Get_UserProfile() end)
      log("player 2 user profile now: %s", (okU and up and up:IsValid()) and up:GetFullName() or "none")
      local okL, err = pcall(loadPlayer2)
      if not okL then log("load error: %s", tostring(err)) end
      ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(heroReport) end) end)
    end) end)
  end) end)
end

RegisterKeyBind(Key.K, {ModifierKey.CONTROL}, function()
  log("Ctrl+K pressed: sign in player 2")
  ExecuteInGameThread(function()
    local ok, err = pcall(signInPlayer2)
    if not ok then log("sign-in error: %s", tostring(err)) end
  end)
end)
log("Ctrl+K = sign player 2 in as their own user, then load their hero (backs up saves first)")


------------------------------------------------------------------------
-- Ctrl+P: which player does the game treat as "player 0"? (HUD, camera, streaming)
------------------------------------------------------------------------
local function nameOf(o)
  if o == nil then return "nil" end
  local ok, valid = pcall(function() return o:IsValid() end)
  if not ok or not valid then return "invalid" end
  local okN, n = pcall(function() return o:GetFullName() end)
  return okN and (n:match("([^%.]+)$") or n) or "?"
end

local function primaryReport()
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local p1pc, p2pc = findPlayers()
  local world = p1pc and p1pc:GetWorld()
  log("world: %s", nameOf(world))
  log("controller 0 (keyboard) PC: %s  pawn: %s", nameOf(p1pc), p1pc and nameOf(p1pc.Pawn) or "-")
  log("controller 1 (pad)      PC: %s  pawn: %s", nameOf(p2pc), p2pc and nameOf(p2pc.Pawn) or "-")
  for i = 0, 1 do
    local okC, pc = pcall(function() return gs:GetPlayerController(p1pc, i) end)
    local okP, pawn = pcall(function() return gs:GetPlayerPawn(p1pc, i) end)
    local okM, cam = pcall(function() return gs:GetPlayerCameraManager(p1pc, i) end)
    log("GetPlayerController(%d) = %s  GetPlayerPawn(%d) = %s  CameraManager = %s", i,
        okC and nameOf(pc) or "err", i, okP and nameOf(pawn) or "err", okM and nameOf(cam) or "err")
  end
  -- Order of PlayerControllers as the world stores them
  local n = 0
  for _, pc in pairs(FindAllOf("PlayerController") or {}) do
    if pc:IsValid() and not pc:GetFullName():find("Default__", 1, true) then
      n = n + 1
      local okc, cid = pcall(function() return DA_cidOf(pc) end)
      log("  PC in memory #%d: %s controllerId=%s", n, nameOf(pc), okc and tostring(cid) or "?")
    end
  end
  -- HUD widgets and who owns them
  for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C") or {}) do
    if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then
      local okO, owner = pcall(function() return w:GetOwningPlayer() end)
      local okV, vis = pcall(function() return w:IsInViewport() end)
      log("  HUD %s  owner=%s  inViewport=%s", nameOf(w), okO and nameOf(owner) or "?", okV and tostring(vis) or "?")
    end
  end
end

RegisterKeyBind(Key.P, {ModifierKey.CONTROL}, function()
  log("Ctrl+P pressed: primary player report")
  ExecuteInGameThread(function()
    local ok, err = pcall(primaryReport)
    if not ok then log("primary report error: %s", tostring(err)) end
  end)
end)
log("Ctrl+P = which player the game treats as player 0 (HUD/camera)")


------------------------------------------------------------------------
-- Ctrl+O: each player's HUD is added full-screen (AddToViewport), so player 2's HUD is
-- drawn over player 1's. Re-add each HUD to its owner's own split (AddToPlayerScreen).
------------------------------------------------------------------------
-- 15 Dec: loot pop-ups (gold, gems, gear). Like the centre area, they keep the HUD's full-screen
-- layout: anchored at the right of the WHOLE screen measured from the HUD's top-left, so player 1's
-- show at the far right and player 2's are off screen. Move each one by (area size - full size) x its
-- anchor, so a right-anchored widget lands at the right edge of its own seat's area.
-- Rollback: HUD_LOOT_FIX = false.
HUD_LOOT_FIX = true
DA_LOOT_WIDGETS = { "W_Hud_Loot_Current_v2", "W_HUD_SideFeed_Item_Gained_v2", "W_UI_Message" }
DA_lootLogged = {}
DA_LOOT_SCREEN_CONTAINERS = { Overlay_HUD = true, SZ_HUD = true }
-- render scale in split screen for the "just collected" pop-ups (current-loot panel stays full size)
DA_LOOT_SCALE = { W_HUD_SideFeed_Item_Gained_v2 = 0.75, W_UI_Message = 0.75 }
-- W_UI_Message also shows camp messages (mission picked / waiting for players): those stay full size,
-- so its scale is set by DA_lootScaleTick by mission state (0.75 only in a mission, state 6).
DA_LOOT_SCALE_MISSION_ONLY = { W_UI_Message = true }
function DA_lootScaleTick()
  if not HUD_LOOT_FIX then return end
  local n = 0
  for seat in pairs(DA_localControllers()) do if seat > n then n = seat end end
  local inMission = DA_missionStatus == 6
  local sig = tostring(n) .. ":" .. tostring(inMission)
  if DA_lootScaleSig == sig and os.clock() - (DA_lootScaleAt or 0) < 20 then return end   -- nothing changed
  DA_lootScaleSig, DA_lootScaleAt = sig, os.clock()
  for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C") or {}) do
    local ok = false
    pcall(function() ok = w:IsValid() and not w:GetFullName():find("Default__", 1, true) end)
    if ok then
      for wname in pairs(DA_LOOT_SCALE_MISSION_ONLY) do
        pcall(function()
          local x = w[wname]
          if x and x:IsValid() then
            local sc = (n >= 2 and inMission) and DA_LOOT_SCALE[wname] or 1
            x:SetRenderScale({ X = sc, Y = sc })
          end
        end)
      end
    end
  end
end
LoopAsync(2000, function()
  ExecuteInGameThread(function() pcall(DA_lootScaleTick) end)
  return false
end)
DA_LOOT_CLASSES = { W_Hud_Loot_Current_v2 = "W_Hud_Loot_Current_C",
  W_HUD_SideFeed_Item_Gained_v2 = "W_HUD_SideFeed_Item_Gained_v2_C", W_UI_Message = "W_UI_Message_C" }
function DA_fitLootWidgets(hud, area, fullW, fullH, seat)
  local tree = hud.WidgetTree
  local root = tree.RootWidget
  local rootName = ""
  pcall(function() rootName = root:GetFName():ToString() end)
  local done = {}
  local report = {}
  for _, wname in ipairs(DA_LOOT_WIDGETS) do
    local wd = nil
    pcall(function() wd = hud[wname] end)                          -- the HUD's own variable (like CenterCanvas)
    if not (wd and wd:IsValid()) then
      wd = nil
      pcall(function() wd = tree:FindWidget(FName(wname)) end)
    end
    if not (wd and wd:IsValid()) then                             -- last resort: find the instance inside this HUD
      wd = nil
      local cls = DA_LOOT_CLASSES[wname]
      local hudPath = nil
      pcall(function() hudPath = hud:GetFullName():match("^%S+%s+(.+)$") end)
      if cls and hudPath then
        for _, x in pairs(FindAllOf(cls) or {}) do
          local fn = nil
          pcall(function() if x:IsValid() then fn = x:GetFullName() end end)
          if fn and fn:find(hudPath .. ".WidgetTree", 1, true) and fn:find("." .. wname, 1, true) then wd = x; break end
        end
      end
    end
    if wd and wd:IsValid() then
      -- Climb to the widget that sits directly in the HUD's full-screen container (the root canvas,
      -- or Overlay_HUD, which holds the whole HUD - moving that moved every HUD element, 15 Dec 20:08).
      -- That widget's slot says where it sits on screen. Never move a full-screen container itself.
      local top, guard, chain, path = wd, 0, {}, { wd }
      while guard < 12 do
        guard = guard + 1
        local par = nil
        pcall(function() par = top:GetParent() end)
        if not (par and par:IsValid()) then top = nil; break end
        local pn = ""; pcall(function() pn = par:GetFName():ToString() end)
        if pn == rootName or DA_LOOT_SCREEN_CONTAINERS[pn] then chain[#chain + 1] = pn; break end
        chain[#chain + 1] = pn
        top = par
        path[#path + 1] = par
      end
      local topName = "?"; pcall(function() topName = top and top:GetFName():ToString() or "?" end)
      if not top or DA_LOOT_SCREEN_CONTAINERS[topName] or topName == rootName then
        report[#report + 1] = wname .. ": no movable widget below the screen container (" .. table.concat(chain, ">") .. "), not moved"
      elseif topName == "CenterCanvas" then
        report[#report + 1] = wname .. " in CenterCanvas (already moved)"
      else
        -- Read the slot of each widget on the path, from the top down; a container that just fills its
        -- parent (stretched / Fill) says nothing, so look one level further down.
        local ax, ay, how, mover = nil, nil, "?", nil
        -- Only ever move the loot widget itself: every container above it so far (Overlay_HUD, SZ_HUD)
        -- turned out to hold the whole HUD, and moving one moved everything (15 Dec 20:08 and 20:31).
        for k = 1, 1 do
          local node = path[k]
          local nx, ny, nhow, fill = nil, nil, "?", false
          pcall(function()
            local an = node.Slot:GetAnchors()
            local mnX, mxX, mnY, mxY = an.Minimum.X, an.Maximum.X, an.Minimum.Y, an.Maximum.Y
            local sx, sy = math.abs(mxX - mnX) > 0.01, math.abs(mxY - mnY) > 0.01
            nx = sx and 0 or mxX; ny = sy and 0 or mxY
            fill = sx and sy
            nhow = string.format("anchors x%.2f-%.2f y%.2f-%.2f", mnX, mxX, mnY, mxY)
          end)
          if not nx then
            pcall(function()
              local h, v = tonumber(tostring(node.Slot.HorizontalAlignment)), tonumber(tostring(node.Slot.VerticalAlignment))
              local frac = { [0] = 0, [1] = 0, [2] = 0.5, [3] = 1 }
              if h then nx = frac[h] or 0; ny = frac[v or 0] or 0; fill = (h == 0 and (v or 0) == 0)
                nhow = string.format("align h%s v%s", tostring(h), tostring(v)) end
            end)
          end
          local nn = "?"; pcall(function() nn = node:GetFName():ToString() end)
          how = (how == "?" and "" or how .. " > ") .. nn .. " " .. nhow
          if nx and not fill then ax, ay, mover = nx, ny, node; break end
        end
        if mover then top = mover end
        local moverName = "?"; pcall(function() moverName = top:GetFName():ToString() end)
        if done[moverName] then ax = nil; how = "same widget as above" end
        done[moverName] = true
        topName = moverName
        if ax then
          local dx, dy = (area[3] - 1) * fullW * ax, (area[4] - 1) * fullH * ay
          pcall(function() top:SetRenderTranslation({ X = dx, Y = dy }) end)
          -- smaller "just collected" pop-ups in split screen (21:27: they take a lot of a half screen)
          if DA_LOOT_SCALE[wname] then
            local sc = (area[3] < 1 or area[4] < 1) and DA_LOOT_SCALE[wname] or 1
            if DA_LOOT_SCALE_MISSION_ONLY[wname] and DA_missionStatus ~= 6 then sc = 1 end
            pcall(function()
              top:SetRenderTransformPivot({ X = (ax > 0.75 and 1) or (ax > 0.25 and 0.5) or 0, Y = (ay > 0.75 and 1) or (ay > 0.25 and 0.5) or 0 })
              top:SetRenderScale({ X = sc, Y = sc })
            end)
          end
          report[#report + 1] = string.format("%s via %s (%s) -> moved %.0f,%.0f", wname, topName, how, dx, dy)
        else
          report[#report + 1] = wname .. " via " .. topName .. ": not moved (" .. how .. ")"
        end
      end
    else
      report[#report + 1] = wname .. " not found"
    end
  end
  local line = table.concat(report, "; ")
  if DA_lootLogged[seat] ~= line then        -- log only when something changed
    DA_lootLogged[seat] = line
    log("[loot] seat %d: %s", seat, line)
  end
end

-- 15 Dec 21:27: the boss bar is part of each HUD (W_Ennemy_Info_Boss_Container, the game's spelling).
-- With split screen every player got one at the top of their own half. Keep one: player 1's, moved to
-- the top centre of the whole screen; the others are made fully transparent (opacity, which the game
-- doesn't touch, rather than visibility, which it switches when a boss appears). Rollback: BOSS_BAR_SHARED = false.
DA_bossLogged = {}
BOSS_BAR_DROP = 0.13          -- split screen: how far below the top (fraction of screen height) the shared bar sits
-- 15 Dec 21:49: in split screen each player sees everyone's bars on screen already, so the party list
-- (AlliesVerticalBox: the small portraits under your own bars) is hidden; that frees the top for the
-- boss bar. Opacity only, so online play / solo keep it. Rollback: HIDE_PARTY_LIST_SPLIT = false.
HIDE_PARTY_LIST_SPLIT = true
function DA_fitPartyList(hud, nSeats)
  local a = nil
  pcall(function() a = hud.AlliesVerticalBox end)
  if not (a and a:IsValid()) then
    a = nil
    pcall(function() a = hud.WidgetTree:FindWidget(FName("AlliesVerticalBox")) end)
  end
  local ok = false
  pcall(function() ok = a ~= nil and a:IsValid() end)
  if not ok then return "not found" end
  local hide = HIDE_PARTY_LIST_SPLIT and nSeats >= 2
  pcall(function() a:SetRenderOpacity(hide and 0 or 1) end)
  return hide and "hidden" or "shown"
end
function DA_fitBossBar(hud, area, fullW, fullH, seat)
  local b = nil
  pcall(function() b = hud.W_Ennemy_Info_Boss_Container end)
  if not (b and b:IsValid()) then
    b = nil
    pcall(function() b = hud.WidgetTree:FindWidget(FName("W_Ennemy_Info_Boss_Container")) end)
  end
  local okB = false
  pcall(function() okB = b ~= nil and b:IsValid() end)
  if not okB then
    if DA_bossLogged[seat] ~= "none" then DA_bossLogged[seat] = "none"; log("[bossbar] seat %d: boss bar not found in the HUD", seat) end
    return
  end
  -- is it inside CenterCanvas (which fitHuds already moves to the middle of the seat's area)?
  local inCC, node, guard = false, b, 0
  while guard < 12 do
    guard = guard + 1
    local par = nil
    pcall(function() par = node:GetParent() end)
    local okP = false
    pcall(function() okP = par ~= nil and par:IsValid() end)
    if not okP then break end
    local pn = ""; pcall(function() pn = par:GetFName():ToString() end)
    if pn == "CenterCanvas" then inCC = true; break end
    node = par
  end
  local line
  local top = 1
  for s2 in pairs(DA_localControllers()) do if s2 > top then top = s2 end end
  if seat == top then   -- the last seat's HUD is drawn on top of the others, so its bar isn't covered
    -- the HUD's full-screen layout starts at the seat area's corner: undo that offset (and CenterCanvas's)
    local dx = -area[1] * fullW - (inCC and (area[3] - 1) * fullW / 2 or 0)
    local dy = -area[2] * fullH - (inCC and (area[4] - 1) * fullH / 2 or 0)
    if top >= 2 then dy = dy + BOSS_BAR_DROP * fullH end   -- below the players' own bars (21:49)
    pcall(function() b:SetRenderTranslation({ X = dx, Y = dy }) end)
    -- 22:05: lowered, the bar vanished. Likely a box above it clips to its own size, so a bar moved
    -- out of that box isn't drawn. Stop clipping on the boxes between the bar and CenterCanvas
    -- (shared seat only) and log what each was set to.
    local chainInfo, nd, g2 = {}, b, 0
    while g2 < 12 do
      g2 = g2 + 1
      local clip; pcall(function() clip = nd:GetClipping() end)
      local nn = "?"; pcall(function() nn = nd:GetFName():ToString() end)
      if nn == "CenterCanvas" then break end
      chainInfo[#chainInfo + 1] = nn .. "=" .. tostring(clip)
      if clip ~= nil and tonumber(tostring(clip)) ~= 0 then pcall(function() nd:SetClipping(0) end) end
      local par = nil
      pcall(function() par = nd:GetParent() end)
      local okP = false
      pcall(function() okP = par ~= nil and par:IsValid() end)
      if not okP then break end
      nd = par
    end
    DA_bossChain = table.concat(chainInfo, " > ")
    DA_bossSharedPath = DA_pathOf(b)
    pcall(function() b:SetRenderOpacity(1) end)
    line = string.format("shared, moved %.0f,%.0f (in CenterCanvas: %s; clipping was %s, now off)", dx, dy, tostring(inCC), tostring(DA_bossChain))
  else
    pcall(function() b:SetRenderOpacity(0) end)
    line = string.format("hidden (seat %d's is shared)", top)
  end
  if DA_bossLogged[seat] ~= line then DA_bossLogged[seat] = line; log("[bossbar] seat %d: %s", seat, line) end
end

-- diagnostic (22:05, no boss bar seen): during missions, log the shared boss bar's state when it changes
LoopAsync(2000, function()
  ExecuteInGameThread(function()
    if not (BOSS_BAR_SHARED and DA_missionStatus == 6 and DA_bossSharedPath) then return end
    local b = DA_resolve(DA_bossSharedPath)
    if not b then return end
    local st = "?"
    pcall(function()
      local t = b.RenderTransform.Translation
      st = string.format("visible %s, visibility %s, opacity %.2f, moved %.0f,%.0f", tostring(b:IsVisible()),
        tostring(b:GetVisibility()), b:GetRenderOpacity(), t.X, t.Y)
    end)
    if st ~= DA_bossStateLogged then DA_bossStateLogged = st; log("[bossbar] shared bar now: %s", st) end
  end)
  return false
end)

ORPHAN_HUD_REMOVE = true
local function fitHuds()
  -- Side-by-side layout: player 0 gets the left half, player 1 the right half.
  -- Each HUD is added to the whole screen, then its anchors are stretched over its own half.
  local n = 0
  for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C", 0) or {}) do
    if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then
      local okO, owner = pcall(function() return w:GetOwningPlayer() end)
      local okI, cid = pcall(function() return DA_cidOf(owner) end)
      local i = (okI and cid) or 0
      -- 20 Dec 15:13 (approved): a HUD whose player has gone (left through the couch menu) was being
      -- fitted back onto player 1's half (15:11). Take it off the screen instead and skip it.
      -- Rollback: ORPHAN_HUD_REMOVE = false.
      local ownerGone = true
      pcall(function() ownerGone = not (owner and owner:IsValid()) end)
      if ORPHAN_HUD_REMOVE and ownerGone then
        local okR, errR = pcall(function() w:RemoveFromParent() end)
        DA_orphanHudsLogged = DA_orphanHudsLogged or {}
        local hn = w:GetFName():ToString()
        if not DA_orphanHudsLogged[hn] then
          DA_orphanHudsLogged[hn] = true
          log("[hud] HUD %s has no player any more - taken off the screen -> %s", hn, okR and "ok" or tostring(errR))
        end
        goto continue_hud
      end
      local regArea
      if DA_g2() then
        local seatR
        pcall(function() seatR = DA_seats.seatOf(owner) end)
        local hudName = "?"
        pcall(function() hudName = w:GetFName():ToString() end)
        DA_seats.compareValue("G2 HUD seat " .. hudName, okI and (cid + 1) or "none", seatR or "none")
        if seatR then
          i = seatR - 1
          pcall(function() regArea = DA_seats.rectOf(seatR) end)
        end
      end
      local steps = {}
      local function step(label, f)
        local ok, err = pcall(f); steps[#steps + 1] = label .. (ok and "" or ("!(" .. tostring(err) .. ")"))
      end
      -- AddToViewport gives a slot stretched over the whole screen; in that mode the
      -- "position" and "size" are really the left/top and right/bottom insets.
      -- SetPositionInViewport / SetDesiredSizeInViewport switch the widget to a point anchor
      -- at the top-left, so they mean plain position and size. Give each HUD an explicit
      -- half-screen box: full height, half width.
      -- Each seat's screen area comes from the roster layout (2 players: left/right halves,
      -- 3: one on top + two below, 4: 2x2). Sizes in viewport units.
      local fullW, fullH = 0, 0
      pcall(function()
        local wll = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
        local vs = wll:GetViewportSize(owner)
        local sc = wll:GetViewportScale(owner)
        sc = (sc and sc > 0) and sc or 1
        fullW = vs.X / sc
        fullH = vs.Y / sc
      end)
      local nLocal = 0
      for seat in pairs(DA_localControllers()) do if seat > nLocal then nLocal = seat end end
      local area = (DA_layout(math.max(nLocal, i + 1)))[i + 1] or { 0, 0, 1, 1 }
      if regArea then
        local function a2s(a) return string.format("%.2f,%.2f,%.2f,%.2f", a[1], a[2], a[3], a[4]) end
        DA_seats.compareValue("G2 HUD area seat " .. (i + 1), a2s(area), a2s(regArea))
        area = regArea
      end
      -- 24 Dec 22:07 (approved): HUD_QUARTER_SCALE. With 3-4 players each area is half height, but the HUD
      -- keeps its full-screen layout, so its lower half (abilities, potions, companion) spilled into the area
      -- below. Shrink the whole HUD to the area's height (0.5) from its top-left corner instead: the game's
      -- own layout then fills the quarter exactly, and the centre/loot/boss nudges are not needed. With 3
      -- players the game keeps player 1's view 16:9, centred at the top, so its area is the middle half.
      -- 2 players: unchanged (scale 1). Rollback: HUD_QUARTER_SCALE = false.
      local nSeatsNow = 0
      for s4 in pairs(DA_localControllers()) do if s4 > nSeatsNow then nSeatsNow = s4 end end
      local qScale = HUD_QUARTER_SCALE and nSeatsNow >= 3 and area[4] < 0.99
      if qScale and nSeatsNow == 3 and i == 0 then area = { 0.25, 0, 0.5, 0.5 } end
      local half = area[3] * fullW            -- this seat's width (kept the old name for the log)
      step("remove", function() w:RemoveFromParent() end)
      step("add", function() w:AddToViewport(10 + i) end)
      if FORCE_HUD_VISIBLE then step("show", function()
        local v = w:GetVisibility()
        if v == 1 or v == 2 then w:SetVisibility(4) end -- Collapsed/Hidden -> visible (not clickable)
      end) end
      step("align", function() w:SetAlignmentInViewport({ X = 0, Y = 0 }) end)
      step("pos", function() w:SetPositionInViewport({ X = area[1] * fullW, Y = area[2] * fullH }, false) end)
      -- Size 0 = let the HUD use its own natural size. A forced box makes the HUD centre its
      -- full-screen layout inside it, which pushes it off.
      step("size", function() w:SetDesiredSizeInViewport({ X = 0, Y = 0 }) end)
      -- The HUD keeps its full-screen layout, so its centre area (interact prompts ...) sits at the
      -- middle of the WHOLE screen measured from the HUD's top-left. Move it to the middle of this
      -- seat's area: shift by (area size - full size) / 2.
      step("scale", function()
        w:SetRenderTransformPivot({ X = 0, Y = 0 })
        local sc = qScale and area[4] or 1
        w:SetRenderScale({ X = sc, Y = sc })
      end)
      if qScale then
        step("centre0", function()     -- undo an earlier half-screen nudge; the scaled HUD needs none
          local cc = nil
          pcall(function() cc = w.CenterCanvas end)
          if not (cc and cc:IsValid()) then cc = w.WidgetTree:FindWidget(FName("CenterCanvas")) end
          cc:SetRenderTranslation({ X = 0, Y = 0 })
        end)
      end
      if HUD_CENTER_FIX and fullW > 0 and not qScale then
        step("centre", function()
          local cc = nil
          pcall(function() cc = w.CenterCanvas end)
          if not (cc and cc:IsValid()) then
            cc = w.WidgetTree:FindWidget(FName("CenterCanvas"))
          end
          cc:SetRenderTranslation({ X = (area[3] - 1) * fullW / 2, Y = (area[4] - 1) * fullH / 2 })
        end)
      end
      if HUD_LOOT_FIX and fullW > 0 and not qScale then
        step("loot", function() DA_fitLootWidgets(w, area, fullW, fullH, i + 1) end)
      end
      if BOSS_BAR_SHARED and fullW > 0 and not qScale then
        step("boss", function() DA_fitBossBar(w, area, fullW, fullH, i + 1) end)
      end
      do
        local nS = 0
        for s3 in pairs(DA_localControllers()) do if s3 > nS then nS = s3 end end
        step("party", function() DA_fitPartyList(w, nS) end)
      end
      steps[#steps + 1] = string.format("seat %d area x%.2f y%.2f w%.2f h%.2f", i + 1, area[1], area[2], area[3], area[4])
      steps[#steps + 1] = string.format("half=%.0f", half)
      n = n + 1
      log("HUD %s (owner %s, controller %s) -> half %d: %s", nameOf(w), okO and nameOf(owner) or "?",
          tostring(cid), i, table.concat(steps, " "))
      ::continue_hud::
    end
  end
  log("fitted %d HUD(s)", n)
end

-- 16 Dec: tune the shared boss bar's height live. Ctrl+Shift+PageDown lowers it, Ctrl+Shift+PageUp
-- raises it (2% of the screen per press); the HUDs are refitted at once and the value is logged.
-- If the bar vanishes past a certain height, a box around it is cutting it off (see [bossbar] lines).
for _, kd in ipairs({ { Key.PAGE_DOWN, 0.02 }, { Key.PAGE_UP, -0.02 } }) do
  RegisterKeyBind(kd[1], { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
    ExecuteInGameThread(function()
      BOSS_BAR_DROP = math.max(0, math.min(0.6, (BOSS_BAR_DROP or 0) + kd[2]))
      DA_bossLogged = {}
      log("[bossbar] drop now %.2f of the screen height - refitting HUDs", BOSS_BAR_DROP)
      pcall(fitHuds)
    end)
  end)
end

-- The black bars at the sides come from the hero cameras locking a 16:9 picture.
-- Turn that lock off so each half fills the full width of the window.
local function unlockAspect()
  local n = 0
  for _, cam in pairs(FindAllOf("CameraComponent") or {}) do
    if cam:IsValid() and not cam:GetFullName():find("Default__", 1, true) then
      local okR, was = pcall(function() return cam.bConstrainAspectRatio end)
      if okR and was then
        pcall(function() cam.bConstrainAspectRatio = false end)
        n = n + 1
        log("camera %s: aspect-ratio lock off", nameOf(cam))
      end
    end
  end
  for _, cm in pairs(FindAllOf("PlayerCameraManager") or {}) do
    if cm:IsValid() and not cm:GetFullName():find("Default__", 1, true) then
      local okR, was = pcall(function() return cm.bDefaultConstrainAspectRatio end)
      log("camera manager %s: default aspect lock was %s", nameOf(cm), okR and tostring(was) or "?")
      pcall(function() cm.bDefaultConstrainAspectRatio = false end)
    end
  end
  log("unlocked %d camera(s)", n)
end

RegisterKeyBind(Key.O, {ModifierKey.CONTROL}, function()
  log("Ctrl+O pressed: fit each HUD to its own player's screen")
  ExecuteInGameThread(function()
    local ok, err = pcall(fitHuds)
    if not ok then log("fit HUD error: %s", tostring(err)) end
    local ok2, err2 = pcall(unlockAspect)
    if not ok2 then log("aspect unlock error: %s", tostring(err2)) end
    local okC, errC = pcall(function()
      local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
      local pc = firstLocalPC()
      ksl:ExecuteConsoleCommand(pc, "r.AllowOcclusionQueries 0", pc)
    end)
    log("occlusion queries off (fixes flicker in split-screen) -> %s", okC and "ok" or ("ERROR " .. tostring(errC)))
  end)
end)
log("Ctrl+O = put each player's HUD in their own half of the screen")


------------------------------------------------------------------------
-- Ctrl+A: record every script-visible audio call (mute, volume, listener, Wwise) so we
-- can see what silences the game when player 2 spawns.
------------------------------------------------------------------------
local AUDIO_WORDS = { "Mute", "Volume", "Listener", "Audio", "Sound", "RTPC", "Bus", "Wwise", "Music", "PostEvent", "AkComponent", "SetState", "SetSwitch" }
local audioRecording, audioHooks = false, 0
local function startAudioRecording()
  if audioRecording then log("audio recording already on (%d hooks)", audioHooks); return end
  audioRecording = true
  local seen = {}
  ForEachUObject(function(obj)
    local ok, full = pcall(function() return obj:GetFullName() end)
    if not ok or not full:find("^Function ") then return end
    local path = full:sub(10)
    local cls, fname = path:match("^(.-):(.+)$")
    if not cls then return end
    local hit = false
    for _, wd in ipairs(AUDIO_WORDS) do
      if fname:find(wd, 1, true) or (wd:find("^Ak") and cls:find(wd, 1, true)) then hit = true; break end
    end
    if cls:find("GameFocus", 1, true) or fname:find("WindowFocus", 1, true) then hit = true end
    if not hit then return end
    if fname:find("^Get") or fname:find("^Is") or fname:find("Tick") or fname:find("__DelegateSignature")
       or fname:find("ExecuteUbergraph") then return end
    if seen[path] then return end
    seen[path] = true
    local short = (cls:match("([^%.]+)$") or cls) .. ":" .. fname
    if pcall(RegisterHook, path, function(ctx, ...)
      local who = "?"
      pcall(function() who = nameOf(ctx:get()) end)
      local args = {}
      for k, a in ipairs({ ... }) do
        if k > 6 then break end
        local s = "?"
        pcall(function()
          local v = a:get()
          if type(v) == "userdata" then
            local okN, n = pcall(function() return v:ToString() end)
            if okN and n then s = n else s = nameOf(v) end
          else
            s = tostring(v)
          end
        end)
        args[#args + 1] = s
      end
      log("AUDIO %s  (on %s)  args: %s", short, who, table.concat(args, " | "))
    end) then audioHooks = audioHooks + 1 end
  end)
  log("audio recording: hooked %d functions - now add player 2 (Ctrl+Y, F5)", audioHooks)
end

RegisterKeyBind(Key.A, {ModifierKey.CONTROL}, function()
  log("Ctrl+A pressed: record audio calls")
  ExecuteInGameThread(function()
    local ok, err = pcall(startAudioRecording)
    if not ok then log("audio record error: %s", tostring(err)) end
  end)
end)
log("Ctrl+A = record audio/mute/listener calls")


------------------------------------------------------------------------
-- Ctrl+W: Wwise listener report. Sound keeps being posted after player 2 spawns, so the
-- likely culprit is the listener (where Wwise "hears" from), not a mute.
------------------------------------------------------------------------
local function wwiseReport()
  local total, shown = 0, 0
  for _, c in pairs(FindAllOf("AkComponent") or {}) do
    if c:IsValid() and not c:GetFullName():find("Default__", 1, true) then
      total = total + 1
      local full = c:GetFullName()
      local okO, owner = pcall(function() return c:GetOwner() end)
      local ownerName = okO and nameOf(owner) or "?"
      local interesting = full:find("Listener") or full:find("Camera") or ownerName:find("Camera")
          or ownerName:find("PlayerController") or ownerName:find("Character_Player")
      if interesting then
        shown = shown + 1
        local loc = "?"
        pcall(function() local v = c:K2_GetComponentLocation(); loc = string.format("%.0f,%.0f,%.0f", v.X, v.Y, v.Z) end)
        local props = {}
        for _, p in ipairs({ "bIsDefaultListener", "bIsSpatialAudioListener", "bUseSpatialAudio", "bAutoDestroy",
                             "bIsActive", "bUseDefaultListeners", "OcclusionRefreshInterval" }) do
          local okP, v = pcall(function() return c[p] end)
          if okP and v ~= nil then props[#props + 1] = p .. "=" .. tostring(v) end
        end
        log("AK %s  owner=%s  at %s  %s", full:match("([^%.]+)$") or full, ownerName, loc, table.concat(props, " "))
      end
    end
  end
  log("AkComponents: %d total, %d on players/cameras shown", total, shown)
  for _, cls in ipairs({ "AkAudioDevice", "AkSpatialAudioVolume", "AkLateReverbComponent", "AkRoomComponent" }) do
    local n = 0
    for _, o in pairs(FindAllOf(cls) or {}) do if o:IsValid() then n = n + 1 end end
    log("  %s instances: %d", cls, n)
  end
  -- camera positions, to compare with the listeners
  for _, cm in pairs(FindAllOf("PlayerCameraManager") or {}) do
    if cm:IsValid() and not cm:GetFullName():find("Default__", 1, true) then
      pcall(function()
        local v = cm:GetCameraLocation()
        log("camera manager %s at %.0f,%.0f,%.0f", nameOf(cm), v.X, v.Y, v.Z)
      end)
    end
  end
end

RegisterKeyBind(Key.W, {ModifierKey.CONTROL}, function()
  log("Ctrl+W pressed: Wwise listener report")
  ExecuteInGameThread(function()
    local ok, err = pcall(wwiseReport)
    if not ok then log("wwise report error: %s", tostring(err)) end
  end)
end)
log("Ctrl+W = Wwise listener report")

-- 15 Dec: tell DASplitView.dll which Wwise listener is player 1's (its sound fix keeps only one
-- listener, and "the first one" was sometimes player 2's camera, so player 1 heard from player 2's spot).
-- The listener is the AkComponent on player 1's camera manager; its address is its Wwise id.
-- Looked for again only when player 1's camera manager changes (level loads). Rollback: LISTENER_P1 = false.
LISTENER_P1 = true
DA_lis = { cm = nil, id = nil, tries = 0 }
function DA_listenerTick()
  if not LISTENER_P1 then return end
  local pc = DA_localControllers()[1]
  local cm, cmName
  pcall(function() cm = pc.PlayerCameraManager end)
  local okV = false
  pcall(function() okV = cm ~= nil and cm:IsValid() end)
  if not okV then return end
  pcall(function() cmName = cm:GetFullName() end)
  if not cmName then return end
  if cmName == DA_lis.cm and (DA_lis.id or DA_lis.tries >= 5) then return end
  if cmName ~= DA_lis.cm then DA_lis.cm, DA_lis.id, DA_lis.tries = cmName, nil, 0 end
  DA_lis.tries = DA_lis.tries + 1
  local found = {}
  for _, c in pairs(FindAllOf("AkComponent") or {}) do
    pcall(function()
      if c:IsValid() then
        local o = c:GetOwner()
        if o and o:IsValid() and o:GetFullName() == cmName then found[#found + 1] = c:GetAddress() end
      end
    end)
  end
  if #found == 0 then
    if DA_lis.tries == 5 then log("[sound] player 1's camera listener not found - the DLL keeps the first listener") end
    return
  end
  DA_lis.id = found[1]
  local f = io.open(DA_modDir .. "/listener_p1.txt", "w")
  if f then f:write(string.format("%d\n", DA_lis.id)); f:close() end
  log("[sound] player 1's listener: %d (%d on that camera)", DA_lis.id, #found)
end
LoopAsync(2000, function()
  ExecuteInGameThread(function() pcall(DA_listenerTick) end)
  return false
end)


------------------------------------------------------------------------
-- Ctrl+E: switch player 2's Wwise listener off/on (test whether the second listener is
-- what silences the game). Switching it off is undone by pressing Ctrl+E again.
------------------------------------------------------------------------
local p2ListenerOff = false
local function toggleP2Listener()
  local _, p2pc = findPlayers()
  if not p2pc then log("player 2 not found"); return end
  local okC, cm = pcall(function() return p2pc.PlayerCameraManager end)
  if not (okC and cm and cm:IsValid()) then log("player 2 camera manager not found"); return end
  local cmName = nameOf(cm)
  local n = 0
  for _, c in pairs(FindAllOf("AkComponent") or {}) do
    if c:IsValid() then
      local okO, owner = pcall(function() return c:GetOwner() end)
      if okO and owner and owner:IsValid() and nameOf(owner) == cmName then
        n = n + 1
        if p2ListenerOff then
          local ok, err = pcall(function() c:Activate(true) end)
          log("player 2 listener %s: Activate -> %s", nameOf(c), ok and "ok" or tostring(err))
        else
          local ok, err = pcall(function() c:Deactivate() end)
          log("player 2 listener %s: Deactivate -> %s", nameOf(c), ok and "ok" or tostring(err))
          -- Deactivate alone did not change anything, so remove the component outright
          local okD, errD = pcall(function() c:K2_DestroyComponent(c) end)
          log("player 2 listener %s: Destroy -> %s", nameOf(c), okD and "ok" or tostring(errD))
        end
      end
    end
  end
  p2ListenerOff = not p2ListenerOff
  log("player 2 listener now %s (%d component(s))", p2ListenerOff and "OFF" or "ON", n)
end

RegisterKeyBind(Key.E, {ModifierKey.CONTROL}, function()
  log("Ctrl+E pressed: toggle player 2's Wwise listener")
  ExecuteInGameThread(function()
    local ok, err = pcall(toggleP2Listener)
    if not ok then log("listener toggle error: %s", tostring(err)) end
  end)
end)
log("Ctrl+E = toggle player 2's Wwise listener (sound test)")


------------------------------------------------------------------------
-- Ctrl+X: sound test. 1st press removes player 2's hero sound components (AkComponents);
-- 2nd press removes player 2's hero entirely (F5 brings it back).
------------------------------------------------------------------------
local xStage = 0
local function soundTestX()
  local _, p2pc = findPlayers()
  local okP, pawn = pcall(function() return p2pc.Pawn end)
  if not (p2pc and okP and pawn and pawn:IsValid()) then log("player 2 has no hero"); xStage = 0; return end
  local pawnName = nameOf(pawn)
  if xStage == 0 then
    local n = 0
    for _, c in pairs(FindAllOf("AkComponent") or {}) do
      if c:IsValid() then
        local okO, owner = pcall(function() return c:GetOwner() end)
        if okO and owner and owner:IsValid() and nameOf(owner) == pawnName then
          local ok, err = pcall(function() c:K2_DestroyComponent(c) end)
          n = n + 1
          log("removed %s from %s -> %s", nameOf(c), pawnName, ok and "ok" or tostring(err))
        end
      end
    end
    log("step 1: removed %d sound component(s) from player 2's hero - listen now", n)
    xStage = 1
  else
    local ok, err = pcall(function() pawn:K2_DestroyActor() end)
    log("step 2: removed player 2's hero %s -> %s - listen now (F5 brings it back)", pawnName, ok and "ok" or tostring(err))
    xStage = 0
  end
end

RegisterKeyBind(Key.X, {ModifierKey.CONTROL}, function()
  log("Ctrl+X pressed: sound test step %d", xStage + 1)
  ExecuteInGameThread(function()
    local ok, err = pcall(soundTestX)
    if not ok then log("sound test error: %s", tostring(err)) end
  end)
end)
log("Ctrl+X = sound test (1st: remove P2 hero's sound components, 2nd: remove P2 hero)")


------------------------------------------------------------------------
-- Ctrl+V: sound test - force the master volume back up, and list the game's volume helpers.
------------------------------------------------------------------------
-- Alt+Tab brings the sound back but the game's own "focus regained" event and forcing the
-- master volume do not. Each press of Ctrl+V tries the next candidate; listen after each.
local vStep = 0
local function listFunctions(obj, filter)
  pcall(function()
    obj:GetClass():ForEachFunction(function(fn)
      local n = fn:GetFName():ToString()
      if not filter or n:find(filter) then log("    fn %s %s", n, describeFn(fn)) end
    end)
  end)
end

local function forceVolume()
  vStep = vStep + 1
  if vStep == 1 then
    log("Ctrl+V step 1: game focus widget -> focus gained")
    for _, w in pairs(FindAllOf("GameFocusUserWidget") or {}) do
      if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then
        log("  widget %s", nameOf(w))
        listFunctions(w)
        for _, fname in ipairs({ "OnFocusChanged", "BP_OnFocusChanged", "SetGameFocus", "OnGameFocusChanged" }) do
          local ok, err = pcall(function() w[fname](w, true) end)
          log("  %s(true) -> %s", fname, ok and "ok" or tostring(err))
        end
      end
    end
  elseif vStep == 2 then
    log("Ctrl+V step 2: full focus cycle (lost, then regained) on each player controller")
    for _, pc in pairs(FindAllOf("CothPlayerControllerBP_C") or {}) do
      if pc:IsValid() and not pc:GetFullName():find("Default__", 1, true) then
        pcall(function() pc:OnWindowFocusChanged(false) end)
      end
    end
    ExecuteWithDelay(500, function()
      ExecuteInGameThread(function()
        for _, pc in pairs(FindAllOf("CothPlayerControllerBP_C") or {}) do
          if pc:IsValid() and not pc:GetFullName():find("Default__", 1, true) then
            local ok, err = pcall(function() pc:OnWindowFocusChanged(true) end)
            log("  %s focus regained -> %s", nameOf(pc), ok and "ok" or tostring(err))
          end
        end
      end)
    end)
  else
    log("Ctrl+V step 3: Wwise helpers (suspend/wakeup/volume)")
    local ak = StaticFindObject("/Script/AkAudio.Default__AkGameplayStatics")
    if ak and ak:IsValid() then
      listFunctions(ak, "Suspend") ; listFunctions(ak, "Wake") ; listFunctions(ak, "Volume") ; listFunctions(ak, "Output")
      local ok, err = pcall(function() ak:WakeupFromSuspend() end)
      log("  WakeupFromSuspend -> %s", ok and "ok" or tostring(err))
      local ok2, err2 = pcall(function() ak:SetRTPCValue(nil, 100.0, 0, nil, FName("Rtpc_Volume_Master_Main")) end)
      log("  master RTPC 100 -> %s", ok2 and "ok" or tostring(err2))
    end
    vStep = 0
  end
end

RegisterKeyBind(Key.V, {ModifierKey.CONTROL}, function()
  log("Ctrl+V pressed: force master volume up")
  ExecuteInGameThread(function()
    local ok, err = pcall(forceVolume)
    if not ok then log("force volume error: %s", tostring(err)) end
  end)
end)
log("Ctrl+V = sound test: each press tries the next way to bring sound back (3 steps)")


------------------------------------------------------------------------
-- Ctrl+G: compare player 1's and player 2's PlayerState and controller fields, to find
-- where the game stores "which hero / which character profile" a player spawns as.
------------------------------------------------------------------------
local function valueText(v)
  if v == nil then return "nil" end
  local t = type(v)
  if t == "number" or t == "boolean" or t == "string" then return tostring(v) end
  if t == "userdata" then
    local okS, s = pcall(function() return v:ToString() end)
    if okS and type(s) == "string" then return '"' .. s .. '"' end
    local okV, valid = pcall(function() return v:IsValid() end)
    if okV then return valid and nameOf(v) or "none" end
    local okI, id = pcall(function() return v._ID end)
    if okI and id ~= nil then return "ID " .. tostring(id) end
  end
  return "(" .. t .. ")"
end

local function dumpFields(obj, label, filter)
  if not (obj and obj:IsValid()) then log("%s: none", label); return end
  log("---- %s = %s", label, obj:GetFullName())
  local cls = obj:GetClass()
  local depth = 0
  while cls and cls:IsValid() and depth < 8 do
    local cname = cls:GetFName():ToString()
    if cname == "Actor" or cname == "Object" or cname == "Info" then break end
    pcall(function()
      cls:ForEachProperty(function(p)
        local pname = p:GetFName():ToString()
        if not filter or pname:lower():find(filter) then
          local ok, v = pcall(function() return obj[pname] end)
          log("   [%s] %s = %s", cname, pname, ok and valueText(v) or "?")
        end
      end)
    end)
    local okS, sup = pcall(function() return cls:GetSuperStruct() end)
    cls = okS and sup or nil
    depth = depth + 1
  end
end

local function identityReport()
  local p1pc, p2pc = findPlayers()
  for i, pc in ipairs({ p1pc, p2pc }) do
    if pc then
      local okS, ps = pcall(function() return pc.PlayerState end)
      dumpFields(okS and ps or nil, "player " .. i .. " PlayerState")
      dumpFields(pc, "player " .. i .. " controller", "char")
      dumpFields(pc, "player " .. i .. " controller", "hero")
      dumpFields(pc, "player " .. i .. " controller", "user")
    else
      log("player %d: none", i)
    end
  end
  local gm = FindFirstOf("GameModeBase")
  if gm and gm:IsValid() then
    log("---- GameMode functions mentioning pawn/hero/character/spawn:")
    pcall(function()
      gm:GetClass():ForEachFunction(function(fn)
        local n = fn:GetFName():ToString()
        local l = n:lower()
        if l:find("pawn") or l:find("hero") or l:find("char") or l:find("spawn") or l:find("select") then
          log("   fn %s %s", n, describeFn(fn))
        end
      end)
    end)
  end
end

RegisterKeyBind(Key.G, {ModifierKey.CONTROL}, function()
  log("Ctrl+G pressed: player identity report")
  ExecuteInGameThread(function()
    local ok, err = pcall(identityReport)
    if not ok then log("identity report error: %s", tostring(err)) end
  end)
end)
log("Ctrl+G = compare player 1 / player 2 identity (PlayerState, hero choice)")


------------------------------------------------------------------------
-- Ctrl+N: give player 2 the NEXT saved character (never player 1's own profile).
-- The hero type comes from the account's "selected character", which player 1 also uses,
-- so this briefly selects player 2's profile, respawns player 2, loads that profile onto
-- them, then selects player 1's profile again. Saves are backed up first.
------------------------------------------------------------------------
local function moveP2ToP1()
  -- every extra seat (2..4) goes next to seat 1, each at its own offset so they don't stack
  local pcs = DA_g4Controllers("G4 move seats", DA_localControllers())
  local ok1, a = pcall(function() return pcs[1].Pawn end)
  if not (ok1 and a and a:IsValid()) then return end
  local offsets = { [2] = { 150, 0 }, [3] = { 0, 150 }, [4] = { -150, 0 } }
  for seat = 2, DA_MAX_LOCAL do
    local pc = pcs[seat]
    local okB, b = pcall(function() return pc.Pawn end)
    if pc and okB and b and b:IsValid() then
      local off = offsets[seat]
      local ok, err = pcall(function()
        local v = a:K2_GetActorLocation()
        b:K2_SetActorLocation({ X = v.X + off[1], Y = v.Y + off[2], Z = v.Z + 50 }, false, {}, true)
        if FACE_LIKE_HOST then
          local ar = a:K2_GetActorRotation()
          local yaw = { Pitch = 0, Yaw = ar.Yaw, Roll = 0 }
          pcall(function() b:K2_SetActorRotation(yaw, true) end)
          pcall(function() pc:SetControlRotation(yaw) end)
        end
      end)
      log("moved seat %d next to seat 1 -> %s", seat, ok and "ok" or tostring(err))
    end
  end
end

DA_moveP2ToP1 = moveP2ToP1



-- Remove player 2's hero, wait for the removal to finish, then respawn and run 'after'.
local function respawnP2(after)
  local _, p2pc = findPlayers()
  local okP, pawn = pcall(function() return p2pc.Pawn end)
  if okP and pawn and pawn:IsValid() then pcall(function() pawn:K2_DestroyActor() end) end
  ExecuteWithDelay(600, function() ExecuteInGameThread(function()
    pcall(spawnMissingPawns)
    ExecuteWithDelay(800, function() ExecuteInGameThread(function()
      moveP2ToP1()
      if MARK_P2_READY then pcall(function()
        local _, p2 = findPlayers()
        p2.PlayerState._IsReadyToPlay = true
      end) end
      if after then pcall(after) end
      -- the game can place the new hero again a moment later (spawn point), so repeat the move
      ExecuteWithDelay(1500, function() ExecuteInGameThread(function() moveP2ToP1() end) end)
      ExecuteWithDelay(3000, function() ExecuteInGameThread(function() moveP2ToP1() end) end)
      -- the game re-adds player 2's HUD when the hero changes; put it back in its half
      ExecuteWithDelay(1500, function() ExecuteInGameThread(function()
        if HUD_STATE_REPAIR then pcall(restoreHuds) end
        pcall(fitHuds)
        autoState_forceRefit = true
      end) end)
    end) end)
  end) end)
end

local p2Pick = 0
local function p2NextCharacter()
  local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
  local p1pc, p2pc = findPlayers()
  if not (p1pc and p2pc) then log("need two players (Ctrl+Y, F5)"); return end
  local sg = saveCompFor(p1pc)
  if not (sg and lib and lib:IsValid()) then log("save system not found"); return end
  pcall(function()
    sg:GetClass():ForEachFunction(function(fn)
      local n = fn:GetFName():ToString()
      if n == "Request_SetSelectedCharacter" or n == "Get_SelectedCharacterProfileInfo" then
        log("  signature %s %s", n, describeFn(fn))
      end
    end)
  end)
  local okU, userProfile = pcall(function() return sg:Get_UserProfile() end)
  if not (okU and userProfile and userProfile:IsValid()) then log("no user profile on player 1's save"); return end
  local okL, list = pcall(function() return lib:GetAllCharacterProfileInfo(userProfile, p1pc) end)
  if not okL or type(list) ~= "table" then log("profile list unavailable"); return end
  local infos = {}
  for _, v in pairs(list) do infos[#infos + 1] = v end
  local p1Profile, how = p1ProfileName(sg, p1pc, infos)
  log("player 1 profile: %s (%s)", tostring(p1Profile), how)
  if not p1Profile then log("refusing: can't tell which profile player 1 uses"); return end

  local choices = {}
  for _, info in ipairs(infos) do
    local pname = tostring(profileField(info, "_CharacterProfileName") or "")
    if pname ~= "" and pname ~= p1Profile and not pname:find("^TEMP") then
      choices[#choices + 1] = { name = pname, level = tostring(profileField(info, "_CharacterLevel")) }
    end
  end
  if #choices == 0 then log("no other saved characters for player 2"); return end
  p2Pick = (p2Pick % #choices) + 1
  local chosen = choices[p2Pick]
  for i, c in ipairs(choices) do log("  choice %d: %s (level %s)%s", i, c.name, c.level, i == p2Pick and "  <- player 2" or "") end

  backupSaves()
  local function select(name)
    local req = { _CharacterHandle = { _CharacterName = name, _UserID = { _ID = 0 } } }
    local ok, err = pcall(function() sg:Request_SetSelectedCharacter(req, p1pc) end)
    log("select %s -> %s", name, ok and "called" or ("ERROR " .. tostring(err)))
    return ok
  end
  if not select(chosen.name) then return end

  ExecuteWithDelay(300, function() ExecuteInGameThread(function()
    respawnP2(function()
      local okP2, newPawn = pcall(function() return p2pc.Pawn end)
      if okP2 and newPawn and newPawn:IsValid() then
        log("player 2 respawned as %s", nameOf(newPawn))
        local req = { _Character = newPawn, _CharacterHandle = { _CharacterName = chosen.name, _UserID = { _ID = 0 } } }
        local okC, errC = pcall(function() sg:Request_CopyToCharacter(req, p1pc) end)
        log("load %s onto player 2 -> %s", chosen.name, okC and "called" or ("ERROR " .. tostring(errC)))
      else
        log("player 2 did not respawn")
      end
      -- always hand the selection back to player 1's profile
      select(p1Profile)
      ExecuteWithDelay(800, function() ExecuteInGameThread(function()
        local now = p1ProfileName(sg, p1pc, infos)
        log("selected profile is now %s (should be player 1's %s)", tostring(now), p1Profile)
        pcall(heroReport)
      end) end)
    end)
  end) end)
end

local heroClasses, p2HeroIdx, p2HeroOverride = nil, 0, nil
-- The game's panel stack (a component on the GameState) tracks open menus per player.
-- Closing a menu behind its back leaves the game thinking it is still open, which hides
-- player 1's HUD. These close menus and restore HUDs the game's own way.
function panelStack()
  for _, o in pairs(FindAllOf("PanelStack_BP_CotH_Tuq_UI_ECS_Child_C") or {}) do
    if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then return o end
  end
  return nil
end

function closePanel(widget, ownerPc)
  -- Calling the panel stack's Remove request from the script crashed the game, so the
  -- screen is taken off directly and the HUD state is repaired afterwards (restoreHuds).
  pcall(function() widget:RemoveFromParent() end)
end

function restoreHuds()
  local stack = panelStack()
  if not stack then return end
  local p1pc, p2pc = findPlayers()
  local states = {}
  for i, pc in ipairs({ p1pc, p2pc }) do
    if pc then
      local okS, st = pcall(function() return stack:Get_HUDState(pc.PlayerState, pc) end)
      states[i] = okS and st or nil
    end
  end
  log("[ui] HUD states: player 1=%s player 2=%s", tostring(states[1]), tostring(states[2]))
  -- Copying player 2's state (2) onto player 1 is what HID player 1's HUD: player 2's HUD
  -- isn't managed by the panel stack, so its state means nothing. 0 is player 1's normal
  -- in-game state; put player 1 back to 0 if anything changed it.
  if p1pc and states[1] ~= nil and states[1] ~= 0 then
    local ok, err = pcall(function()
      stack:ChangeHUDState({ _PlayerState = p1pc.PlayerState, _HUDState = 0 }, p1pc)
    end)
    log("[ui] player 1 HUD state %s -> 0: %s", tostring(states[1]), ok and "ok" or tostring(err))
  end
end

-- Ctrl+B: open the game's character select for player 2. Player 2 is respawned as player
-- 1's hero with the duplicate check ON for player 2 only, which makes the game send
-- player 2 (not player 1) to character select. Any earlier hero override is cleared
-- first, otherwise player 2 would spawn as that hero, there'd be no clash and no screen.
function openP2Select()
  p2SelectBusyUntil = os.clock() + 20
  if DA_p2SelectStarted then pcall(DA_p2SelectStarted) end
  local p1pc, p2pc = DA_g4Pair("G4 open select")
  if not (p1pc and p2pc) then log("need two players (Ctrl+Y, F5)"); return end
  p2HeroOverride = nil
  pcall(function() p1pc._SkipUniqueCharacterCheck = true end)
  local okP, pawn = pcall(function() return p2pc.Pawn end)
  if okP and pawn and pawn:IsValid() then pcall(function() pawn:K2_DestroyActor() end) end
  ExecuteWithDelay(600, function() ExecuteInGameThread(function()
    pcall(function() p2pc._SkipUniqueCharacterCheck = false end)
    local gm = FindFirstOf("GameModeBase")
    local ok, err = pcall(function() gm:RestartPlayer(p2pc) end)
    log("opening character select for player 2 -> %s", ok and "ok" or tostring(err))
    local okW, errW = pcall(watchP2Slots)
    if not okW then log("[select] watcher failed to start: %s", tostring(errW)) end
    ExecuteWithDelay(800, function() ExecuteInGameThread(function() moveP2ToP1() end) end)
  end) end)
end

local function dumpFiltered(w, tag)
  local cls = w:GetClass()
  local depth = 0
  while cls and cls:IsValid() and depth < 4 do
    local cname = cls:GetFName():ToString()
    if cname == "UserWidget" then break end
    pcall(function()
      cls:ForEachProperty(function(p)
        local pname = p:GetFName():ToString()
        local l = pname:lower()
        if l:find("select") or l:find("char") or l:find("profile") or l:find("slot") or l:find("hero")
           or l:find("index") or l:find("current") or l:find("handle") or l:find("class") or l:find("focus") then
          local ok, v = pcall(function() return w[pname] end)
          log("[select] %s [%s] %s = %s", tag, cname, pname, ok and valueText(v) or "?")
        end
      end)
    end)
    local okS, sup = pcall(function() return cls:GetSuperStruct() end)
    cls = okS and sup or nil
    depth = depth + 1
  end
end

-- Grey out player 1's own character on player 2's select screen, the way the game greys
-- out a character that is already active. Each saved-character slot on the screen is a
-- W_Panel_Character_Slot_Selection_C; find the one showing player 1's profile and disable it.
local function slotProfileName(slot)
  for _, fld in ipairs({ "_CharacterProfileInfo", "_ProfileInfo", "CharacterProfileInfo", "_CharacterProfile", "ProfileInfo", "_Info" }) do
    local ok, v = pcall(function() return slot[fld] end)
    if ok and v ~= nil then
      local n = profileField(v, "_CharacterProfileName")
      if n and tostring(n) ~= "" then return tostring(n), fld end
    end
  end
  return nil
end

local dumpedSlot = false
function greyOutP1OnP2Screen(blockProfile)
  local p1pc = findPlayers()
  local sg = saveCompFor(p1pc)
  local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
  local infos = {}
  pcall(function()
    for _, v in pairs(lib:GetAllCharacterProfileInfo(sg:Get_UserProfile(), p1pc)) do infos[#infos + 1] = v end
  end)
  local p1Profile = blockProfile or p1ProfileName(sg, p1pc, infos)
  -- player 2's select screen
  local rootName
  for _, r in pairs(FindAllOf("W_Character_Select_Root_C") or {}) do
    if r:IsValid() and not r:GetFullName():find("Default__", 1, true) then
      local okO, owner = pcall(function() return r:GetOwningPlayer() end)
      local cid
      pcall(function() cid = DA_cidOf(owner) end)
      local okV, vis = pcall(function() return r:IsVisible() end)
      if (cid == 0 or cid == 1) and (not okV or vis) then rootName = nameOf(r) end
    end
  end
  if not rootName then return 0, 0 end
  local found, done = 0, 0
  local all = FindAllOf("W_Panel_Character_Slot_Selection_C") or {}
  local total = 0
  for _ in pairs(all) do total = total + 1 end
  for _, slot in pairs(all) do
    if slot:IsValid() and not slot:GetFullName():find("Default__", 1, true) then
      -- slots live under the game instance, not the screen, so go by owner and visibility
      local okO, owner = pcall(function() return slot:GetOwningPlayer() end)
      local scid
      pcall(function() scid = DA_cidOf(owner) end)
      local okV, vis = pcall(function() return slot:IsVisible() end)
      -- These slot widgets are shared and not owned by player 2. Player 1's own select
      -- screen isn't open, so greying player 1's character in every slot is harmless.
      if true then
        found = found + 1
        if not dumpedSlot then
          dumpedSlot = true
          pcall(dumpFiltered, slot, "slot")
          pcall(function()
            slot:GetClass():ForEachFunction(function(fn)
              local n = fn:GetFName():ToString()
              local l = n:lower()
              if l:find("avail") or l:find("enable") or l:find("lock") or l:find("disable") or l:find("select") then
                log("[select] slot fn %s %s", n, describeFn(fn))
              end
            end)
          end)
        end
        local pname, fld = slotProfileName(slot)
        if pname and pname == p1Profile then
          -- the game's own switch for "this character can't be picked" (greys it and blocks confirm)
          local ok1 = pcall(function() slot:Set_CanBeSelected(false) end)
          local ok2 = pcall(function() slot:SetIsEnabled(false) end)
          -- also try to take it out of gamepad navigation so the cursor skips it
          for _, prop in ipairs({ "_IsNavigable", "bIsNavigable", "_CanBeNavigated", "_IsSelectable", "_CanReceiveFocus", "bIsFocusable", "IsFocusable" }) do
            pcall(function() if slot[prop] ~= nil then slot[prop] = false end end)
          end
          if not navDumped then
            navDumped = true
            local cls = slot:GetClass()
            for _ = 1, 5 do
              if not (cls and cls:IsValid()) then break end
              local cname = cls:GetFName():ToString()
              pcall(function()
                cls:ForEachFunction(function(fn)
                  local n = fn:GetFName():ToString()
                  local l = n:lower()
                  if l:find("navig") or l:find("focus") or l:find("selectab") or l:find("canbe") or l:find("confirm") or l:find("press") or l:find("click") then
                    log("[select] slot nav fn [%s] %s %s", cname, n, describeFn(fn))
                  end
                end)
                cls:ForEachProperty(function(p)
                  local n = p:GetFName():ToString()
                  local l = n:lower()
                  if l:find("navig") or l:find("focus") or l:find("selectab") or l:find("canbe") then
                    local okv, v = pcall(function() return slot[n] end)
                    log("[select] slot nav prop [%s] %s = %s", cname, n, okv and valueText(v) or "?")
                  end
                end)
              end)
              local okS, sup = pcall(function() return cls:GetSuperStruct() end)
              cls = okS and sup or nil
            end
          end
          done = done + 1
          if not greyLogged then
            log("[select] greyed out %s on player 2's screen (field %s): Set_CanBeSelected(false)=%s disable=%s", pname, fld, tostring(ok1), tostring(ok2))
          end
        end
      end
    end
  end
  return found, done
end

-- After opening player 2's screen, keep checking briefly until its slots exist.
function watchP2Slots() end -- replaced by the select-screen guard

RegisterKeyBind(Key.B, {ModifierKey.CONTROL}, function()
  log("Ctrl+B pressed: character select for player 2")
  ExecuteInGameThread(function()
    local ok, err = pcall(openP2Select)
    if not ok then log("select error: %s", tostring(err)) end
  end)
end)
log("Ctrl+B = open the game's character select for player 2 (pick with player 2's pad)")

-- ------------------------------------------------------------------------
-- Ctrl+M: choose player 2's HERO TYPE directly. The game asks GameMode
-- "GetDefaultPawnClassForController" which hero to spawn; it always answers with
-- player 1's hero. We hook that question and answer with player 2's choice instead,
-- then respawn player 2 (visible path) and load a matching saved character that is
-- not player 1's.
-- ------------------------------------------------------------------------

-- Hero classes by exact name (found by the first, slower search). Looking them up by
-- name is safe; walking every object in memory after heroes were destroyed crashed the game.
local HERO_CLASS_NAMES = {
  { hero = "Drizzt",  name = "BP_Tuq_Character_Player_Drizzt_CotH_C" },
  { hero = "Catti",   name = "Tuq_Character_Player_CattiBrie_BP_CotH_C" },
  { hero = "Wulfgar", name = "Tuq_Character_Player_Wulfgar_BP_CotH_C" },
  { hero = "Bruenor", name = "Tuq_Character_Player_Bruenor_BP_CotH_C" },
  { hero = "Auralla", name = "Auralla_Tuq_Character_Player_BP_CotH_C" },
}
-- In a dungeon only the heroes in use are loaded, so FindObject can't see the others.
-- Remember each hero class's full path (found while in camp) in hero_classes.txt, and
-- load it from disk when it isn't in memory.
local heroPathFile = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]Scripts[/\\]") or ".") .. "/hero_classes.txt"
local heroPaths = {}
do
  local f = io.open(heroPathFile, "r")
  if f then
    for line in f:lines() do
      local n, p = line:match("^(%S+)%s+(%S+)$")
      if n and p then heroPaths[n] = p end
    end
    f:close()
  end
end
local function rememberHeroPath(cls)
  local okF, full = pcall(function() return cls:GetFullName() end)
  if not okF then return end
  local path = full:match("^%S+%s+(%S+)$")
  local name = cls:GetFName():ToString()
  if path and heroPaths[name] ~= path then
    heroPaths[name] = path
    local f = io.open(heroPathFile, "w")
    if f then for n, p in pairs(heroPaths) do f:write(n .. " " .. p .. "\n") end f:close() end
    log("remembered hero class path %s", path)
  end
end
function heroClassByName(name)
  local ok, cls = pcall(function() return FindObject("BlueprintGeneratedClass", name) end)
  if ok and cls and cls:IsValid() then rememberHeroPath(cls); return cls end
  local path = heroPaths[name]
  if not path then log("hero class %s not loaded and its path isn't known yet (pick it once in camp)", name); return nil end
  local pkgAsset = path:gsub("_C$", "")
  pcall(function() LoadAsset(pkgAsset) end)
  pcall(function() LoadAsset(path) end)
  local ok2, cls2 = pcall(function() return StaticFindObject(path) end)
  if ok2 and cls2 and cls2:IsValid() then log("loaded hero class %s from disk", name); return cls2 end
  log("couldn't load hero class %s (%s)", name, path)
  return nil
end

local function findHeroClasses()
  local ordered = {}
  for _, h in ipairs(HERO_CLASS_NAMES) do
    local cls = heroClassByName(h.name)
    if cls then ordered[#ordered + 1] = { hero = h.hero, cls = cls } end
  end
  return ordered
end

local hookedPawnClass = false
local function hookPawnClass()
  if hookedPawnClass then return end
  hookedPawnClass = true
  local ok, err = pcall(RegisterHook, "/Script/Engine.GameModeBase:GetDefaultPawnClassForController", function(ctx, inController)
    local okI, pc = pcall(function() return inController:get() end)
    local who = okI and nameOf(pc) or "?"
    local _, p2pc = findPlayers()
    if p2HeroOverride and p2pc and okI and pc and pc:IsValid() and nameOf(pc) == nameOf(p2pc) then
      log("[pawn class] asked for %s -> answering %s", who, nameOf(p2HeroOverride))
      return p2HeroOverride
    end
    -- seats 3-4 (and any seat set through the roster)
    local cls = DA_seatHeroClass[who]
    if cls and cls:IsValid() then
      log("[pawn class] asked for %s -> answering %s (seat override)", who, nameOf(cls))
      return cls
    end
    log("[pawn class] asked for %s (no override)", who)
  end)
  log("hook GetDefaultPawnClassForController -> %s", ok and "ok" or tostring(err))
end

local function p2NextHero()
  hookPawnClass()
  heroClasses = heroClasses or findHeroClasses()
  for i, h in ipairs(heroClasses) do log("  hero %d: %s (%s)", i, h.hero, nameOf(h.cls)) end
  if #heroClasses == 0 then log("no hero classes found in memory"); return end
  p2HeroIdx = (p2HeroIdx % #heroClasses) + 1
  local h = heroClasses[p2HeroIdx]
  p2HeroOverride = h.cls
  log("player 2 hero type -> %s", h.hero)
  respawnP2(function()
    local p1pc, p2pc = findPlayers()
    local okP, pawn = pcall(function() return p2pc.Pawn end)
    log("player 2 is now %s", okP and nameOf(pawn) or "none")
    -- load a saved character of that hero which is not player 1's
    local sg = saveCompFor(p1pc)
    local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
    local profile = pickProfile(sg, lib, p1pc, h.hero == "Catti" and "CattiBrie" or h.hero)
    if profile and okP and pawn and pawn:IsValid() then
      local req = { _Character = pawn, _CharacterHandle = { _CharacterName = profile, _UserID = { _ID = 0 } } }
      local okC, errC = pcall(function() sg:Request_CopyToCharacter(req, p1pc) end)
      log("loaded %s onto player 2 -> %s", profile, okC and "called" or tostring(errC))
      if okC then p2CurrentProfile = profile end
    else
      log("no saved %s (other than player 1's) - player 2 keeps starter gear", h.hero)
    end
    ExecuteWithDelay(1200, function() ExecuteInGameThread(function() pcall(heroReport) end) end)
  end)
end

RegisterKeyBind(Key.OEM_PERIOD, {ModifierKey.CONTROL}, function()
  log("Ctrl+. pressed: next hero type for player 2")
  ExecuteInGameThread(function()
    local ok, err = pcall(p2NextHero)
    if not ok then log("hero picker error: %s", tostring(err)) end
  end)
end)
log("Ctrl+. (full stop) = cycle player 2's hero type (Drizzt, Catti, Wulfgar, Bruenor, ...) and load a matching save")

-- ------------------------------------------------------------------------
-- Character-select watcher: when a hero is confirmed on the game's character-select
-- screen, the screen calls LocalPlayer.Request_LockPlayerPawnCreation(widget). Log who
-- owns that screen and what it has selected, so we can act on player 2's pick.
-- ------------------------------------------------------------------------

local function hoveredProfile(w)
  local okS, slot = pcall(function() return w.W_Panel_Save_Slot end)
  if not (okS and slot and slot:IsValid()) then return nil end
  local okH, info = pcall(function() return slot._HoveredCharacterProfile end)
  if not okH or info == nil then return nil end
  local name = profileField(info, "_CharacterProfileName")
  local lvl = profileField(info, "_CharacterLevel")
  return name and tostring(name) or nil, lvl
end

local function heroForProfile(pname)
  for _, h in ipairs(HERO_CLASS_NAMES) do
    if pname:find("^" .. h.hero) then return h end
  end
  return nil
end

-- After a level load: every extra seat without a hero spawns as the hero of its own save, then that
-- exact save is loaded onto it. A seat with no save picked spawns with its default hero and nothing is
-- loaded or saved for it (never guess a save).
function DA_spawnExtraSeats()
  local pcs = DA_localControllers()
  local sg = pcs[1] and saveCompFor(pcs[1])
  local toLoad = {}
  for seat = 2, DA_MAX_LOCAL do
    local pc = pcs[seat]
    if pc then
      local hasPawn = false
      pcall(function() hasPawn = pc.Pawn ~= nil and pc.Pawn:IsValid() end)
      local profile = DA_seatProfile(seat)
      if not hasPawn then
        local h = profile and heroForProfile(profile)
        local cls = h and heroClassByName(h.name)
        if cls then
          hookPawnClass()
          if seat == 2 then p2HeroOverride = cls end
          DA_seatHeroClass[nameOf(pc)] = cls
        end
        if profile then toLoad[#toLoad + 1] = { seat = seat, pc = pc, profile = profile } end
      end
    end
  end
  pcall(spawnMissingPawns)
  if sg and #toLoad > 0 then
    ExecuteWithDelay(800, function() ExecuteInGameThread(function()
      for _, e in ipairs(toLoad) do
        local okP, pawn = pcall(function() return e.pc.Pawn end)
        if okP and pawn and pawn:IsValid() then
          local req = { _Character = pawn, _CharacterHandle = { _CharacterName = e.profile, _UserID = { _ID = 0 } } }
          local okC, errC = pcall(function() sg:Request_CopyToCharacter(req, pcs[1]) end)
          if okC then DA_setSeatLoaded(e.seat, nameOf(pawn)) end
          log("[auto] loaded seat %d's save %s onto %s -> %s", e.seat, e.profile, nameOf(pawn), okC and "ok" or tostring(errC))
        else
          log("[auto] couldn't load seat %d's save (no hero yet)", e.seat)
        end
      end
    end) end)
  end
end

-- Player 2 confirmed a saved character on the game's select screen: spawn player 2 as
-- that hero (same method as Ctrl+.) and load exactly that save onto them.
local function applyP2Pick(w, pname)
  -- Player 2 has picked: let the normal "players without a hero" backup run again. If the respawn
  -- below fails (it sometimes does), that backup is what spawns them a few seconds later.
  DA_couchPickPending = nil
  local p1pc, p2pc = DA_g3Pair("G3 pick")
  local sg = saveCompFor(p1pc)
  local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
  local infos = {}
  pcall(function()
    local up = sg:Get_UserProfile()
    for _, v in pairs(lib:GetAllCharacterProfileInfo(up, p1pc)) do infos[#infos + 1] = v end
  end)
  local p1Profile = p1ProfileName(sg, p1pc, infos)
  if not p1Profile or pname == p1Profile then
    log("[select] player 2 picked %s - that is player 1's save (or unknown), not allowed. Reopening the screen.", pname)
    local _, p2c = DA_g3Pair("G3 pick")
    closePanel(w, p2c)
    ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(openP2Select) end) end)
    return
  end
  local h = heroForProfile(pname)
  if not h then log("[select] don't know which hero %s is", pname); return end
  local cls = heroClassByName(h.name)
  if not cls then log("[select] hero class %s not available here", h.name); return end
  hookPawnClass()
  p2HeroOverride = cls
  log("[select] player 2 picked %s -> spawning as %s", pname, h.hero)
  local _, p2forClose = DA_g3Pair("G3 pick")
  closePanel(w, p2forClose)
  respawnP2(function()
    local okP, pawn = pcall(function() return p2pc.Pawn end)
    if okP and pawn and pawn:IsValid() then
      local req = { _Character = pawn, _CharacterHandle = { _CharacterName = pname, _UserID = { _ID = 0 } } }
      local okC, errC = pcall(function() sg:Request_CopyToCharacter(req, p1pc) end)
      log("[select] loaded %s onto player 2 -> %s", pname, okC and "called" or tostring(errC))
      if okC then
        p2CurrentProfile = pname
        DA_setP2LoadedPawn(nameOf(pawn))
        if DA_rememberP2Profile then pcall(DA_rememberP2Profile, pname) end
      end
      if DA_onSeatPicked then pcall(DA_onSeatPicked, 2, okC and pname or nil) end
      p2SelectBusyUntil = os.clock() + 5
    else
      log("[select] player 2 did not spawn")
    end
  end)
end

local function dumpSelectWidget(w)
  if not (w and w:IsValid()) then log("[select] no widget"); return end
  for _, sub in ipairs({ "W_Panel_Save_Slot", "W_Panel_New_Character_Select" }) do
    local okS, sw = pcall(function() return w[sub] end)
    if okS and sw and sw:IsValid() then pcall(dumpFiltered, sw, sub) end
  end
  local okO, owner = pcall(function() return w:GetOwningPlayer() end)
  local cid = "?"
  pcall(function() cid = tostring(DA_cidOf(owner)) end)
  log("[select] %s confirmed, owned by %s (controller %s)", nameOf(w), okO and nameOf(owner) or "?", cid)
  local cls = w:GetClass()
  local depth = 0
  while cls and cls:IsValid() and depth < 4 do
    local cname = cls:GetFName():ToString()
    if cname == "UserWidget" then break end
    pcall(function()
      cls:ForEachProperty(function(p)
        local pname = p:GetFName():ToString()
        local l = pname:lower()
        if l:find("select") or l:find("char") or l:find("profile") or l:find("slot") or l:find("hero")
           or l:find("index") or l:find("current") or l:find("handle") or l:find("class") then
          local ok, v = pcall(function() return w[pname] end)
          log("[select]   [%s] %s = %s", cname, pname, ok and valueText(v) or "?")
        end
      end)
    end)
    local okS, sup = pcall(function() return cls:GetSuperStruct() end)
    cls = okS and sup or nil
    depth = depth + 1
  end
end

for _, path in ipairs({
  "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Request_LockPlayerPawnCreation",
  "/Script/TuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Request_LockPlayerPawnCreation",
}) do
  local ok = pcall(RegisterHook, path, function(ctx, req, worldCtx)
    local okW, w = pcall(function() return worldCtx:get() end)
    ExecuteInGameThread(function()
      if not (okW and w and w:IsValid()) then return end
      local okO, owner = pcall(function() return w:GetOwningPlayer() end)
      local cid
      pcall(function() cid = DA_cidOf(owner) end)
      local pname, lvl = hoveredProfile(w)
      log("[select] confirm on %s's screen (controller %s): %s (level %s)", okO and nameOf(owner) or "?",
          tostring(cid), tostring(pname), tostring(lvl))
      if cid == 0 and DA_onP1Picked then pcall(DA_onP1Picked, pname) end
      if cid == 1 then p2SelectDone = true end
      if cid == 1 and (not pname or pname == "") then
        -- the game leaves the pick blank when the character is already in use (player 1's)
        log("[select] player 2 picked a character that is already in use - reopening the screen")
        ExecuteWithDelay(300, function() ExecuteInGameThread(function()
          local _, p2c = findPlayers()
          closePanel(w, p2c)
          ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(openP2Select) end) end)
        end) end)
      elseif cid == 1 and pname then
        -- wait a moment so the screen finishes its own confirm before we take over
        ExecuteWithDelay(300, function() ExecuteInGameThread(function()
          local ok2, err = pcall(applyP2Pick, w, pname)
          if not ok2 then log("[select] apply error: %s", tostring(err)) end
        end) end)
      end
    end)
  end)
  if ok then log("character-select watcher on (%s)", path); break end
end

RegisterKeyBind(Key.N, {ModifierKey.CONTROL}, function()
  log("Ctrl+N pressed: next saved character for player 2")
  ExecuteInGameThread(function()
    local ok, err = pcall(p2NextCharacter)
    if not ok then log("character picker error: %s", tostring(err)) end
  end)
end)
log("Ctrl+N = give player 2 the next saved character (never player 1's)")

RegisterKeyBind(Key.L, {ModifierKey.CONTROL}, function()
  log("Ctrl+L pressed: load player 2 from save")
  ExecuteInGameThread(function()
    local ok, err = pcall(loadPlayer2)
    if not ok then log("load error: %s", tostring(err)) end
  end)
  ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(heroReport) end) end)
end)
log("Ctrl+L = load player 2's PlayerState + hero from save (read-only)")

------------------------------------------------------------------------
-- AUTO SPLIT-SCREEN (Ctrl+T toggles, on by default). Once a second player exists
-- (Ctrl+Y), this keeps things set up without extra key presses:
--   * spawns player 2's hero whenever it is missing (e.g. after loading a dungeon)
--   * if the hero comes out invisible (no gear), respawns it once - a second spawn dresses it
--   * puts each HUD in its own half and turns occlusion culling off whenever new HUDs appear
-- Nothing happens with only one player, in menus, or while player 1 has no hero.
------------------------------------------------------------------------
local autoOn = true
local AUTO_RESPAWN = false -- respawning player 2 automatically caused a character-select loop
local autoState = { fittedHuds = "", redressed = {}, busy = false, redos = 0 }

local function meshCount(pawn)
  local pawnName = pawn:GetFullName()
  local n = 0
  for _, c in pairs(FindAllOf("SkeletalMeshComponent") or {}) do
    if c:IsValid() then
      local okO, owner = pcall(function() return c:GetOwner() end)
      if okO and owner and owner:IsValid() and owner:GetFullName() == pawnName then n = n + 1 end
    end
  end
  return n
end

local function hudKey()
  local names = {}
  for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C") or {}) do
    if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then names[#names + 1] = nameOf(w) end
  end
  table.sort(names)
  return table.concat(names, ","), #names
end

local function setOcclusion()
  pcall(function()
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local pc = firstLocalPC()
    ksl:ExecuteConsoleCommand(pc, "r.AllowOcclusionQueries 0", pc)
  end)
end

local function autoTick()
  if not autoOn or autoState.busy then return end
  local p1pc, p2pc = findPlayers()
  DA_autoT("findPlayers")
  if AUTO_JOIN and p1pc and not p2pc and p2CurrentProfile and (DA_couchWanted == nil or DA_couchWanted >= 2) then
    -- player 2 was dropped (e.g. by loading a dungeon): add them back once per level
    local okW0, w0 = pcall(function() return nameOf(p1pc:GetWorld()) end)
    local okP0, pw0 = pcall(function() return p1pc.Pawn end)
    if okW0 and w0 == "CothWorld" and okP0 and pw0 and pw0:IsValid() then
      local key = nameOf(pw0)
      if autoState.readdFor ~= key then
        autoState.readdFor = key
        local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        local ok, err = pcall(function() gs:CreatePlayer(p1pc, 1, true) end)
        log("[auto] player 2 was dropped by the level load - adding them back -> %s", ok and "ok" or tostring(err))
      end
    end
    return
  end
  if not (p1pc and p2pc) then autoState.fittedHuds = ""; autoState.redos = 0; return end
  local okW, worldName = pcall(function() return nameOf(p1pc:GetWorld()) end)
  if not okW or worldName ~= "CothWorld" then return end
  local okP1, pawn1 = pcall(function() return p1pc.Pawn end)
  if not (okP1 and pawn1 and pawn1:IsValid()) then return end
  -- player 1's hero changes on every level load: allow fresh respawn attempts then
  local p1Name = nameOf(pawn1)
  if autoState.p1 ~= p1Name then autoState.p1 = p1Name; autoState.redos = 0 end

  -- one-press join: a brand-new player 2 (Ctrl+Y) goes straight to character select
  local p2Name = nameOf(p2pc)
  autoState.seenP2 = autoState.seenP2 or {}
  local now = os.clock()
  if AUTO_JOIN and not autoState.seenP2[p2Name] then
    autoState.seenP2[p2Name] = true
    if p2CurrentProfile then
      log("[auto] player 2 (%s) is back - respawning as %s", p2Name, p2CurrentProfile)
      autoState.p2Respawns = 0
      -- fall through to the "no hero" respawn below
    else
      autoState.quietUntil = now + 20
      log("[auto] new player 2 (%s) - opening character select", p2Name)
      pcall(openP2Select)
      return
    end
  end
  if autoState.quietUntil and now < autoState.quietUntil then return end
  if p2SelectBusyUntil and now < p2SelectBusyUntil then return end
  DA_autoT("checks")
  -- while any character-select screen is up, leave player 2 alone
  for _, r in ipairs(DA_guardRoots and DA_guardRoots() or {}) do
    local okV, vis = pcall(function() return r:IsVisible() end)
    if okV and vis then autoState.quietUntil = now + 3; return end
  end

  local okP2, pawn2 = pcall(function() return p2pc.Pawn end)
  if okP2 and pawn2 and pawn2:IsValid() then autoState.p2Respawns = 0 end
  if not (okP2 and pawn2 and pawn2:IsValid()) then
    if not AUTO_JOIN then
      -- After a level load (player 1 gets a new hero) player 2 comes back without one. Do what F5
      -- does, once per level, 5 seconds after player 1's hero appears. Never repeats on its own,
      -- so it can't loop; F5 still works by hand.
      autoState.f5Done = autoState.f5Done or {}
      autoState.f5Seen = autoState.f5Seen or {}
      if not autoState.f5Done[p1Name] then
        local t = os.time()
        autoState.f5Seen[p1Name] = autoState.f5Seen[p1Name] or t
        if t - autoState.f5Seen[p1Name] >= 5 then
          autoState.f5Done[p1Name] = true
          if DA_couchPickPending then
            log("[auto] not spawning extra players: they're about to pick a hero (couch co-op)")
            return
          end
          log("[auto] extra players have no hero after the level load - spawning them (same as F5)")
          pcall(DA_spawnExtraSeats)
          -- the game drops them at the level's default start (out in the blue); move them to
          -- player 1 straight away, and again shortly after in case the spawn settles late
          pcall(moveP2ToP1)
          ExecuteWithDelay(250, function() ExecuteInGameThread(function() pcall(moveP2ToP1) end) end)
          ExecuteWithDelay(1500, function() ExecuteInGameThread(function() pcall(restoreAudio) end) end)
        end
      end
      return
    end
    -- e.g. after loading a dungeon: bring player 2 back as the character they picked
    autoState.p2Respawns = (autoState.p2Respawns or 0) + 1
    if autoState.p2Respawns > 3 then
      if autoState.p2Respawns == 4 then log("[auto] player 2 won't respawn here - giving up (press F5 to try by hand)") end
      return
    end
    if p2CurrentProfile then
      local h = heroForProfile(p2CurrentProfile)
      local cls = h and heroClassByName(h.name)
      if h and cls then
        autoState.quietUntil = now + 10
        log("[auto] player 2 has no hero - respawning as %s", p2CurrentProfile)
        hookPawnClass()
        p2HeroOverride = cls
        local profile = p2CurrentProfile
        respawnP2(function()
          local okP, pawn = pcall(function() return p2pc.Pawn end)
          local sg = saveCompFor(p1pc)
          if okP and pawn and pawn:IsValid() and sg then
            local req = { _Character = pawn, _CharacterHandle = { _CharacterName = profile, _UserID = { _ID = 0 } } }
            pcall(function() sg:Request_CopyToCharacter(req, p1pc) end)
            log("[auto] loaded %s onto player 2", profile)
          end
        end)
      end
    end
    return
  end

  -- invisible hero (only the hidden base mesh): respawn once (disabled, see AUTO_RESPAWN)
  local pawnName = nameOf(pawn2)
  if AUTO_RESPAWN and not autoState.redressed[pawnName] then
    autoState.redressed[pawnName] = true
    autoState.busy = true
    ExecuteWithDelay(2500, function()
      ExecuteInGameThread(function()
        autoState.busy = false
        local ok, p = pcall(function() return p2pc.Pawn end)
        if ok and p and p:IsValid() and nameOf(p) == pawnName then
          local n = meshCount(p)
          if n <= 1 and autoState.redos < 2 then
            autoState.redos = autoState.redos + 1
            log("[auto] player 2's hero %s has no gear (%d mesh) - respawning (attempt %d)", pawnName, n, autoState.redos)
            pcall(function() p:K2_DestroyActor() end)
          else
            log("[auto] player 2's hero %s is dressed (%d meshes)", pawnName, n)
          end
        end
      end)
    end)
    return
  end

  DA_autoT("selectCheck+hero")
  -- HUD layout: refit whenever the set of HUD widgets changes
  local key, count = hudKey()
  DA_autoT("hudKey")
  local dropped = false
  for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C") or {}) do
    if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then
      local okV, inVp = pcall(function() return w:IsInViewport() end)
      if okV and inVp == false then dropped = true end
    end
  end
  -- Don't put back a HUD the game took off itself: the game removes the HUD when the
  -- launch pad starts a mission, and putting it back was cancelling the launch.
  -- A HUD the game took off is put back only once things have settled: in camp (1), with a
  -- mission picked (2) or during the mission (6) - never during the launch (3-5), where re-adding
  -- it cancelled the launch. At most once every 10 s.
  DA_autoT("hudList")
  pcall(DA_rosterRefresh)
  DA_autoT("roster")
  pcall(DA_syncHudsWithMenus)
  DA_autoT("hudMenus")
  -- controller icons on player 2's prompts: this goes through ~300 prompt buttons, so every 10 s, or
  -- soon after a menu opens (was every 3 s: a 450 ms spike each time, 16 Dec)
  -- 20 Dec 14:50: in a mission every 30 s instead of 10 (each pass was a 240-360 ms spike); a menu
  -- opening still triggers a pass at once
  local promptEvery = (DA_missionStatus == 6) and 30 or 10
  if DA_fixP2Prompts and (os.clock() - (DA_promptsAt or -100) > promptEvery
      or (DA_lastPanelOpenAt and os.clock() - DA_lastPanelOpenAt < 6)) then
    DA_promptsAt = os.clock()
    pcall(DA_fixP2Prompts, false)
    DA_autoT("prompts")
  end
  local st = DA_missionStatus
  -- (not while the chest test is on: the reward screen takes the HUD off on purpose)
  if dropped and count >= 2 and (st == 1 or st == 2 or st == 6) and os.time() - (autoState.readdAt or 0) >= 10
    and not DA_chestTestActive and not DA_menuOpen() then
    autoState.readdAt = os.time()
    log("[auto] a HUD was taken off screen (mission state %s) - putting both back", tostring(st))
    autoState.fittedHuds = ""
    key = key .. "#readd"
  end
  if count >= 2 and key ~= autoState.fittedHuds then
    log("[auto] fitting %d HUDs and turning occlusion culling off", count)
    pcall(fitHuds)
    setOcclusion()
    autoState.fittedHuds = key
  end
end

-- 20 Dec 14:50: timing, to find the remaining ~80 ms in this job. DA_autoT(label) marks a point; when the
-- whole tick takes over 40 ms, the time between marks is logged (at most every 20 s). Measuring only.
DA_autoMarks = {}
function DA_autoT(label) DA_autoMarks[#DA_autoMarks + 1] = { label, os.clock() } end
LoopAsync(3000, function()
  ExecuteInGameThread(function()
    DA_autoMarks = { { "start", os.clock() } }
    local ok, err = pcall(autoTick)
    if not ok then log("[auto] error: %s", tostring(err)) end
    local t1 = os.clock()
    local total = (t1 - DA_autoMarks[1][2]) * 1000
    if total > 40 and os.clock() - (DA_autoTimedAt or -100) > 20 then
      DA_autoTimedAt = os.clock()
      local parts, prev = {}, DA_autoMarks[1][2]
      for i = 2, #DA_autoMarks do
        parts[#parts + 1] = string.format("%s %d", DA_autoMarks[i][1], math.floor((DA_autoMarks[i][2] - prev) * 1000))
        prev = DA_autoMarks[i][2]
      end
      parts[#parts + 1] = string.format("rest %d", math.floor((t1 - prev) * 1000))
      log("[timing] split-screen upkeep took %d ms: %s", math.floor(total), table.concat(parts, ", "))
    end
  end)
  return false
end)

RegisterKeyBind(Key.T, {ModifierKey.CONTROL}, function()
  autoOn = not autoOn
  autoState.fittedHuds = ""
  log("Ctrl+T pressed: auto split-screen %s", autoOn and "ON" or "OFF")
end)
log("Ctrl+T = toggle auto split-screen (on by default): auto spawn, re-dress, HUD fit, occlusion fix")




------------------------------------------------------------------------
-- Ctrl+Z: letterbox experiment. Each half of the screen is boxed to 16:9 because the
-- camera's final view ("POV") asks for a fixed aspect ratio. Report what each camera
-- manager's POV says, then keep switching that request off every frame or so.
------------------------------------------------------------------------
local unboxOn = false
HALF_ASPECT = 960 / 1080   -- one half of a 1920x1080 side-by-side split
local function povReport(cm, label)
  for _, path in ipairs({ "CameraCachePrivate", "ViewTarget" }) do
    pcall(function()
      local holder = cm[path]
      local pov = holder.POV
      log("[box] %s %s.POV: constrain=%s aspect=%s fov=%s", label, path,
          tostring(pov.bConstrainAspectRatio), tostring(pov.AspectRatio), tostring(pov.FOV))
    end)
  end
  pcall(function() log("[box] %s bDefaultConstrainAspectRatio=%s DefaultAspectRatio=%s", label,
    tostring(cm.bDefaultConstrainAspectRatio), tostring(cm.DefaultAspectRatio)) end)
end

-- Keep the vertical field of view and crop the sides (instead of keeping the width and
-- boxing top/bottom): LocalPlayer.AspectRatioAxisConstraint 0 = MaintainYFOV.
-- Writing bConstrainAspectRatio directly doesn't stick (it's a packed bit), so use the
-- camera component's own setter, SetConstraintAspectRatio(false), on every camera.
local function unboxCameraComponents()
  local n = 0
  for _, cls in ipairs({ "CameraComponent", "CineCameraComponent" }) do
    for _, c in pairs(FindAllOf(cls) or {}) do
      if c:IsValid() and not c:GetFullName():find("Default__", 1, true) then
        local ok = pcall(function() c:SetConstraintAspectRatio(false) end)
        -- test: tell the camera its picture is the shape of one half (960x1080), so even if
        -- the 16:9 box is still being applied somewhere, it becomes the size of the half
        pcall(function() c.AspectRatio = HALF_ASPECT end)
        if ok then n = n + 1 end
      end
    end
  end
  log("[box] SetConstraintAspectRatio(false) on %d camera(s)", n)
end

local function keepVerticalFov()
  local p1pc, p2pc = findPlayers()
  for i, pc in ipairs({ p1pc, p2pc }) do
    if pc then
      pcall(function()
        local lp = pc.Player
        log("[box] player %d screen slot: origin=(%s,%s) size=(%s,%s)", i,
            tostring(lp.Origin.X), tostring(lp.Origin.Y), tostring(lp.Size.X), tostring(lp.Size.Y))
      end)
      local ok, err = pcall(function()
        local lp = pc.Player
        local before = lp.AspectRatioAxisConstraint
        lp.AspectRatioAxisConstraint = 0
        log("[box] player %d aspect axis %s -> 0 (keep vertical view, crop sides)", i, tostring(before))
      end)
      if not ok then log("[box] player %d aspect axis error: %s", i, tostring(err)) end
    end
  end
end

local unboxCams, unboxAt, unboxPcs = {}, -100, {}
local function unboxOnce()
  if os.clock() - unboxAt > 2 then
    unboxAt = os.clock()
    local a, b = findPlayers()
    unboxPcs = { a, b }
    unboxCams = {}
    for _, cm in pairs(FindAllOf("PlayerCameraManager") or {}) do unboxCams[#unboxCams + 1] = cm end
  end
  -- each player's slot on screen: full height, keep the game's width and x position
  pcall(function()
    for _, pc in ipairs(unboxPcs) do
      if pc and pc:IsValid() then
        local lp = pc.Player
        if lp.Size.Y < 0.99 then
          lp.Origin = { X = lp.Origin.X, Y = 0 }
          lp.Size = { X = lp.Size.X, Y = 1 }
        end
      end
    end
  end)
  for _, cm in ipairs(unboxCams) do
    if cm:IsValid() and not cm:GetFullName():find("Default__", 1, true) then
      pcall(function() cm.bDefaultConstrainAspectRatio = false end)
      pcall(function() cm.CameraCachePrivate.POV.bConstrainAspectRatio = false end)
      pcall(function() cm.ViewTarget.POV.bConstrainAspectRatio = false end)
      pcall(function() cm.CameraCachePrivate.POV.AspectRatio = HALF_ASPECT end)
      pcall(function() cm.ViewTarget.POV.AspectRatio = HALF_ASPECT end)
    end
  end
end

RegisterKeyBind(Key.Z, {ModifierKey.CONTROL}, function()
  unboxOn = not unboxOn
  log("Ctrl+Z pressed: letterbox fix %s", unboxOn and "ON" or "OFF")
  ExecuteInGameThread(function()
    for _, cm in pairs(FindAllOf("PlayerCameraManager") or {}) do
      if cm:IsValid() and not cm:GetFullName():find("Default__", 1, true) then pcall(povReport, cm, nameOf(cm)) end
    end
  end)
  if unboxOn then
    ExecuteInGameThread(function() pcall(keepVerticalFov); pcall(unboxCameraComponents) end)
    LoopAsync(16, function()
      if not unboxOn then return true end
      ExecuteInGameThread(function() pcall(unboxOnce) end)
      return false
    end)
    ExecuteWithDelay(1500, function() ExecuteInGameThread(function()
      for _, cm in pairs(FindAllOf("PlayerCameraManager") or {}) do
        if cm:IsValid() and not cm:GetFullName():find("Default__", 1, true) then pcall(povReport, cm, "after " .. nameOf(cm)) end
      end
    end) end)
  end
end)
log("Ctrl+Z = letterbox experiment (report camera aspect, toggle the 16:9 box off)")


------------------------------------------------------------------------
-- Split-screen view fix (native): DASplitView.dll sits in this mod's folder. Once loaded it makes
-- each half fill the screen top to bottom (sides cropped) and centres the hero. Settings in
-- DASplitView.ini next to it; it writes DASplitView.log. Loading it twice does nothing extra.
------------------------------------------------------------------------
do
  local here = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("/", "\\")
  local modDir = here:match("^(.*)\\Scripts\\[^\\]*$")
  local candidates = { modDir and (modDir .. "\\DASplitView.dll"), "ue4ss\\Mods\\DATools\\DASplitView.dll",
                       "Mods\\DATools\\DASplitView.dll" }
  local loaded = false
  for _, path in ipairs(candidates) do
    if path and not loaded then
      local f = io.open(path, "rb")
      if f then
        f:close()
        local ok, res, err = pcall(package.loadlib, path, "*")
        if ok and res then loaded = true; DA_helperLoaded = true; log("split-screen view fix loaded (%s)", path)
        else log("split-screen view fix failed to load from %s: %s", path, tostring(err or res)) end
      end
    end
  end
  if not loaded then log("split-screen view fix: DASplitView.dll not found or not loadable") end
end

------------------------------------------------------------------------
-- Select-screen guard (light-weight version).
-- FindAllOf walks every object in the game, so calling it several times a second made the
-- game lag, and touching slots while a screen was still being built crashed it. Now:
--   * select screens are noticed when they are built (hook on UserWidget Construct),
--   * the 14 shared slot widgets are looked up once and cached,
--   * the profile to block is worked out once per screen,
--   * slots are only touched once the screen has been up for 1.5 s, once per second.
------------------------------------------------------------------------
guard = { rootPaths = {}, slotPaths = nil, block = nil, since = nil }
-- the select-screen roots, looked up fresh (see DA_resolve)
function DA_guardRoots()
  local out = {}
  for _, p in ipairs(guard.rootPaths) do local r = DA_resolve(p); if r then out[#out + 1] = r end end
  return out
end

-- (no Construct hook: hooking every widget construction crashed the game on the mission map)

local function guardSlots()
  local out = {}
  if guard.slotPaths then
    for _, p in ipairs(guard.slotPaths) do
      local s = DA_resolve(p)
      if not s then out = nil; break end
      out[#out + 1] = s
    end
    if not out then guard.slotPaths = nil end
  end
  if not guard.slotPaths then
    guard.slotPaths, out = {}, {}
    for _, s in pairs(FindAllOf("W_Panel_Character_Slot_Selection_C") or {}) do
      if s:IsValid() and not s:GetFullName():find("Default__", 1, true) then
        guard.slotPaths[#guard.slotPaths + 1] = DA_pathOf(s); out[#out + 1] = s
      end
    end
  end
  return out
end

local function guardTick()
  -- The select screen widget is created once and reused, so the Construct hook may never
  -- see it. Look for it in memory now and then (at most every 10 s, and only with 2 players).
  local now0 = os.clock()
  local seedEvery = (#guard.rootPaths == 0) and 10 or 30
  -- just after a menu opens, look on every tick until a select screen turns up: the screen can appear
  -- a moment after the menu event, and one early look that missed it meant a 10 s wait (16 Dec 19:47)
  if DA_lastPanelOpenAt and now0 - DA_lastPanelOpenAt < 4 and #guard.rootPaths == 0 then seedEvery = 0 end
  -- 20 Dec 14:50: no periodic search during a mission (states 3-8): there is no select screen there, and
  -- the search (FindAllOf, ~80 ms) ran every 10 s all mission long. A menu opening still triggers a look.
  local stG = DA_missionStatus
  local inMission = stG ~= nil and stG >= 3 and stG <= 8
  if inMission and seedEvery > 0 then seedEvery = math.huge end
  if (not guard.lastSeed or now0 - guard.lastSeed > seedEvery) then
    local _, p2 = DA_g4Pair("G4 guard")
    if p2 then
      guard.lastSeed = now0
      for _, r in pairs(FindAllOf("W_Character_Select_Root_C") or {}) do
        if r:IsValid() and not r:GetFullName():find("Default__", 1, true) then
          local rp, known = DA_pathOf(r), false
          for _, k in ipairs(guard.rootPaths) do if k == rp then known = true end end
          if rp and not known then guard.rootPaths[#guard.rootPaths + 1] = rp end
        end
      end
    end
  end
  -- which select screen (if any) is showing, and whose is it?
  local shown, cid
  local keep = {}
  for _, rp in ipairs(guard.rootPaths) do
    local r = DA_resolve(rp)
    if r then
      keep[#keep + 1] = rp
      local okV, vis = pcall(function() return r:IsVisible() end)
      if okV and vis then
        shown = r
        pcall(function() cid = DA_cidOf(r:GetOwningPlayer()) end)
        if DA_g4() then
          -- whose screen: the register's seat for the owning controller (cid = seat - 1)
          local seat
          pcall(function() seat = DA_seats.seatOf(r:GetOwningPlayer()) end)
          local regCid = seat and (seat - 1) or nil
          DA_seats.compareValue("G4 guard screen owner", cid, regCid)
          cid = regCid
        end
      end
    end
  end
  guard.rootPaths = keep
  if not shown then guard.since, guard.block = nil, nil; return end
  local now = os.clock()
  guard.since = guard.since or now
  if now - guard.since < 0.3 then return end -- let the screen finish building first (was 1 s; 16 Dec)

  if not guard.block then
    if cid == 1 then
      local p1pc = DA_g4Pair("G4 guard")
      local sg = saveCompFor(p1pc)
      local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
      local infos = {}
      pcall(function() for _, v in pairs(lib:GetAllCharacterProfileInfo(sg:Get_UserProfile(), p1pc)) do infos[#infos + 1] = v end end)
      guard.block = p1ProfileName(sg, p1pc, infos)
    elseif cid == 0 then
      guard.block = p2CurrentProfile
    end
    if not guard.block then return end
    log("[guard] select screen for controller %s: blocking %s", tostring(cid), guard.block)
  end

  for _, slot in ipairs(guardSlots()) do
    if slot:IsValid() then
      local pname = slotProfileName(slot)
      if pname == guard.block then
        pcall(function() slot:Set_CanBeSelected(false) end)
        pcall(function() slot:SetIsEnabled(false) end)
        pcall(function() slot._IsNavigable = false end)
      end
    end
  end
end

DA_guardPending = false
LoopAsync(1000, function()
  if DA_guardPending then return false end   -- don't pile up jobs while the game is busy
  DA_guardPending = true
  ExecuteInGameThread(function()
    DA_guardPending = false
    local ok, err = pcall(guardTick)
    if not ok then log("[guard] error: %s", tostring(err)) end
  end)
  return false
end)
log("select-screen guard on (light-weight)")

------------------------------------------------------------------------
-- Ctrl+U: UI panel-stack report. Player 2's select screen is closed by this script
-- (RemoveFromParent), not through the game's panel stack, so the game may still think a
-- menu is open for player 1 - hiding player 1's HUD and blocking things like the ready-up
-- pad. List the panel-stack API so we can close screens the game's own way.
------------------------------------------------------------------------
local function listFns(obj, words)
  local cls = obj:GetClass()
  for _ = 1, 6 do
    if not (cls and cls:IsValid()) then break end
    local cname = cls:GetFName():ToString()
    pcall(function()
      cls:ForEachFunction(function(fn)
        local n = fn:GetFName():ToString()
        local l = n:lower()
        for _, w in ipairs(words) do
          if l:find(w, 1, true) then log("[ui] [%s] %s %s", cname, n, describeFn(fn)); break end
        end
      end)
    end)
    local okS, sup = pcall(function() return cls:GetSuperStruct() end)
    cls = okS and sup or nil
  end
end

RegisterKeyBind(Key.U, {ModifierKey.CONTROL}, function()
  log("Ctrl+U pressed: UI panel-stack report")
  ExecuteInGameThread(function()
    local words = { "close", "pop", "remove", "push", "open", "back", "panel", "stack", "focus", "hud", "visible" }
    for _, cname in ipairs({ "W_PanelStack_Handler_Tuq_UI_ECS_C", "Tuq_UI_ECS_PanelStack_UE", "Tuq_UI_ECS_UE",
                             "Tuq_UI_Manager", "UIManagerBP_C" }) do
      for _, o in pairs(FindAllOf(cname) or {}) do
        if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then
          local owner = "?"
          pcall(function() owner = nameOf(o:GetOwningPlayer()) end)
          log("[ui] instance %s (owner %s)", o:GetFullName(), owner)
          pcall(listFns, o, words)
          break
        end
      end
    end
    for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C") or {}) do
      if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then
        local v, op, inVp, owner = "?", "?", "?", "?"
        pcall(function() v = tostring(w:GetVisibility()) end)
        pcall(function() op = tostring(w:GetRenderOpacity()) end)
        pcall(function() inVp = tostring(w:IsInViewport()) end)
        pcall(function() owner = nameOf(w:GetOwningPlayer()) end)
        log("[ui] HUD %s owner=%s visibility=%s opacity=%s inViewport=%s", nameOf(w), owner, v, op, inVp)
      end
    end
  end)
end)
log("Ctrl+U = UI panel-stack report (why player 1's HUD hides)")

------------------------------------------------------------------------
-- Ctrl+F12: party / ready-up report. The launch pad starts a mission when the party
-- management system says "enough members are ready". List its API and what it reports
-- for each player, so we can see why player 2 standing on the pad doesn't count.
------------------------------------------------------------------------
RegisterKeyBind(Key.F12, {ModifierKey.CONTROL}, function()
  log("Ctrl+F12 pressed: party / ready-up report")
  ExecuteInGameThread(function()
    local pm
    for _, o in pairs(FindAllOf("PartyManagement_BP_Tuq_Gameplay_ECS_C") or {}) do
      if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then pm = o; break end
    end
    if not pm then log("[party] party management not found"); return end
    log("[party] %s", pm:GetFullName())
    local p1pc, p2pc = findPlayers()
    local getters = {}
    local cls = pm:GetClass()
    for _ = 1, 4 do
      if not (cls and cls:IsValid()) then break end
      local cname = cls:GetFName():ToString()
      pcall(function()
        cls:ForEachFunction(function(fn)
          local n = fn:GetFName():ToString()
          log("[party] fn [%s] %s %s", cname, n, describeFn(fn))
          if n:find("^Get_") then getters[#getters + 1] = n end
        end)
      end)
      local okS, sup = pcall(function() return cls:GetSuperStruct() end)
      cls = okS and sup or nil
    end
    for _, g in ipairs(getters) do
      local ok, v = pcall(function() return pm[g](pm, p1pc) end)
      log("[party] %s(ctx) -> %s", g, ok and valueText(v) or ("err " .. tostring(v)))
      for i, pc in ipairs({ p1pc, p2pc }) do
        if pc then
          local ok2, v2 = pcall(function() return pm[g](pm, pc.PlayerState, pc) end)
          if ok2 then log("[party] %s(player %d) -> %s", g, i, valueText(v2)) end
        end
      end
    end
    for i, pc in ipairs({ p1pc, p2pc }) do
      if pc then
        pcall(function() log("[party] player %d PlayerState _IsReadyToPlay=%s", i, tostring(pc.PlayerState._IsReadyToPlay)) end)
      end
    end
  end)
end)
log("Ctrl+F12 = party / ready-up report")

-- record hero class paths once while they're all loaded (camp), for use in dungeons
ExecuteWithDelay(15000, function() ExecuteInGameThread(function()
  for _, h in ipairs(HERO_CLASS_NAMES) do pcall(heroClassByName, h.name) end
end) end)

------------------------------------------------------------------------
-- Launch-pad watcher: the pad calls PartyManagement.Request_SetMemberReadyState for
-- each player as they step on/off it. Log which player and what state, so we can see
-- whether player 2 is ever marked ready. (Targeted hook, registered once, no memory scan.)
------------------------------------------------------------------------
pcall(RegisterHook, "/Script/tuqGameplay.Tuq_Gameplay_ECS_PartyManagement_UE:Request_SetMemberReadyState", function(ctx, req, worldCtx)
  local who, state, by = "?", "?", "?"
  pcall(function()
    local r = req:get()
    local okA, ps = pcall(function() return r._PlayerActor._PlayerState:Get() end)
    if not okA then okA, ps = pcall(function() return r._PlayerActor._PlayerState end) end
    if okA and ps then
      pcall(function() who = nameOf(ps) .. " (" .. tostring(ps.PlayerNamePrivate:ToString()) .. ")" end)
    end
    local okS, rs = pcall(function() return r._ReadyState end)
    if okS and rs then
      local parts = {}
      for _, f in ipairs({ "_IsReady", "_ReadyState", "_State", "_Ready", "_Value", "_Reason" }) do
        local okF, v = pcall(function() return rs[f] end)
        if okF and v ~= nil then parts[#parts + 1] = f .. "=" .. tostring(v) end
      end
      state = #parts > 0 and table.concat(parts, " ") or tostring(rs)
    end
  end)
  pcall(function() by = nameOf(worldCtx:get()) end)
  log("[pad] SetMemberReadyState: player %s -> %s (from %s)", who, state, by)
end)
log("launch-pad watcher on")

------------------------------------------------------------------------
-- Launch-pad fix (experiment). Solo: the pad marks you ready, then 50 ms later the game
-- moves on ("SetReadyState_ForAllMembers") and launches. With player 2 both players are
-- marked ready, the party system itself says "all ready", but the launch never moves on.
-- The gate is the Blueprint condition "PartyManagement_AreEnoughMembersReadyToStart".
-- With two players, answer that condition from the party system's own "all members
-- ready" result instead of the Blueprint's own check.
------------------------------------------------------------------------
local padGateHooked, padGateLogs = false, 0
-- This condition is checked every frame, so cache everything (FindAllOf is expensive).
local padCache = { pm = nil, p1 = nil, p2 = nil, at = -100 }
local function partyAllReady()
  local now = os.clock()
  if now - padCache.at > 3 then
    padCache.at = now
    padCache.p1, padCache.p2 = findPlayers()
    -- the party manager is looked for only with two players, and only when the one we know is gone
    -- (this hook runs every frame; the search was a 70 ms spike every 3 s, 16 Dec)
    padCache.pm = padCache.p2 and DA_resolve(padCache.pmPath) or nil
    if padCache.p2 and not padCache.pm then
      for _, o in pairs(FindAllOf("PartyManagement_BP_Tuq_Gameplay_ECS_C") or {}) do
        if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then padCache.pm = o; padCache.pmPath = DA_pathOf(o); break end
      end
    end
  end
  if not (padCache.pm and padCache.p2) then return nil end
  local ok, v = pcall(function() return padCache.pm:Get_IsAllMembersReady(padCache.p1) end)
  return ok and v or nil
end

LoopAsync(5000, function()
  if padGateHooked then return true end
  ExecuteInGameThread(function()
    if padGateHooked then return end
    local inst = FindFirstOf("PartyManagement_AreEnoughMembersReadyToStart_Tuq_Gameplay_SC_Condition_C")
    if not (inst and inst:IsValid()) then return end
    local okF, full = pcall(function() return inst:GetClass():GetFullName() end)
    local clsPath = okF and full:match("^%S+%s+(%S+)$")
    if not clsPath then return end
    padGateHooked = true
    local fnPath = clsPath .. ":DoIsTrue"
    local ok, err = pcall(RegisterHook, fnPath, function(ctx)
      local ready = partyAllReady() -- nil when solo: leave the game's own check alone
      if ready then
        padGateLogs = padGateLogs + 1
        if padGateLogs <= 3 then log("[pad] two players, party says all ready -> letting the launch continue") end
        return true
      end
    end)
    log("[pad] launch gate hook on %s -> %s", fnPath, ok and "ok" or tostring(err))
  end)
  return false
end)

------------------------------------------------------------------------
-- Ctrl+F11: party member details. "Waiting for new players to join" suggests player 2
-- is a party member who hasn't finished joining. Dump every field of every party member.
------------------------------------------------------------------------
local function structFieldNames(path)
  local names = {}
  local st = StaticFindObject(path)
  if st and st:IsValid() then
    pcall(function() st:ForEachProperty(function(p) names[#names + 1] = p:GetFName():ToString() end) end)
  end
  return names
end

local function dumpValue(v, prefix, depth)
  v = unwrap(v)
  if type(v) ~= "userdata" and type(v) ~= "table" then log("[member] %s = %s", prefix, tostring(v)); return end
  local okS, s = pcall(function() return v:ToString() end)
  if okS and type(s) == "string" then log("[member] %s = \"%s\"", prefix, s); return end
  local okV, valid = pcall(function() return v:IsValid() end)
  if okV then log("[member] %s = %s", prefix, valid and nameOf(v) or "none"); return end
  -- struct: try to find its field names through its type
  local okT, st = pcall(function() return v:GetStruct() end)
  if depth < 3 and okT and st and st:IsValid() then
    pcall(function()
      st:ForEachProperty(function(p)
        local n = p:GetFName():ToString()
        local okF, fv = pcall(function() return v[n] end)
        if okF then dumpValue(fv, prefix .. "." .. n, depth + 1) end
      end)
    end)
    return
  end
  log("[member] %s = %s", prefix, valueText(v))
end

RegisterKeyBind(Key.F11, {ModifierKey.CONTROL}, function()
  log("Ctrl+F11 pressed: party member details")
  ExecuteInGameThread(function()
    local pm
    for _, o in pairs(FindAllOf("PartyManagement_BP_Tuq_Gameplay_ECS_C") or {}) do
      if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then pm = o; break end
    end
    if not pm then log("[member] no party manager"); return end
    local p1pc, p2pc = findPlayers()
    pcall(function()
      local st = StaticFindObject("/Script/tuqGameplay.Tuq_Gameplay_ECS_PartyManagement_PartyMember")
      st:ForEachProperty(function(p)
        if p:GetFName():ToString() == "_MemberType" then
          local en = p:GetEnum()
          en:ForEachName(function(n, v) log("[member] MemberType %d = %s", v, n:ToString()) end)
        end
      end)
    end)
    log("[member] PartyMember struct fields: %s",
        table.concat(structFieldNames("/Script/tuqGameplay.Tuq_Gameplay_ECS_PartyManagement_PartyMember"), ", "))
    local ok, list = pcall(function() return pm:Get_PartyMembers(p1pc) end)
    local function fields(m, label)
      m = unwrap(m)
      local parts = {}
      for _, f in ipairs({ "_MemberType", "_IsLeader", "_IsReady", "_HasQuickJoined" }) do
        local okF, v = pcall(function() return m[f] end)
        if okF then
          v = unwrap(v)
          parts[#parts + 1] = f .. "=" .. tostring(v)
        end
      end
      local who = "?"
      pcall(function() who = nameOf(m._Actor._PlayerState:Get()) end)
      if who == "?" then pcall(function() who = nameOf(m._Actor._PlayerState) end) end
      log("[member] %s (%s): %s", label, who, table.concat(parts, "  "))
    end
    if ok and type(list) == "table" then
      for i, m in ipairs(list) do fields(m, "member" .. i) end
    else
      local okF = pcall(function() list:ForEach(function(i, m) dumpValue(m:get(), "member" .. i, 0) end) end)
      if not okF then log("[member] couldn't read member list: %s", tostring(list)) end
    end
    for i, pc in ipairs({ p1pc, p2pc }) do
      if pc then
        local okM, m = pcall(function() return pm:Get_PartyMember(pc.PlayerState, {}, pc) end)
        if okM then pcall(fields, m, "player" .. i) else log("[member] Get_PartyMember(player %d) error: %s", i, tostring(m)) end
      end
    end
    -- Find the on-screen text itself: any TextBlock whose text mentions waiting/join,
    -- plus the chain of widgets it sits inside (that names the screen that shows it).
    pcall(function()
      local n = 0
      for _, tb in pairs(FindAllOf("TextBlock") or {}) do
        if tb:IsValid() then
          local okT, t = pcall(function() return tb:GetText():ToString() end)
          if okT and t and (t:lower():find("wait") or t:lower():find("join")) then
            n = n + 1
            if n <= 20 then
              local okV, vis = pcall(function() return tb:IsVisible() end)
              log("[member] TEXT \"%s\" visible=%s  %s", t, tostring(okV and vis), tb:GetFullName())
            end
          end
        end
      end
      log("[member] %d text block(s) mention wait/join", n)
    end)
    -- The message lives in W_UI_Message (inside each HUD). List its functions/fields and
    -- watch its functions, so the next queue shows what turns "waiting" on.
    pcall(function()
      local msg
      for _, w in pairs(FindAllOf("W_UI_Message_C") or {}) do
        if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then msg = w; break end
      end
      if not msg then log("[member] W_UI_Message not found"); return end
      local cls = msg:GetClass()
      local clsPath = cls:GetFullName():match("^%S+%s+(%S+)$")
      pcall(function()
        cls:ForEachProperty(function(p)
          local pn = p:GetFName():ToString()
          local okv, v = pcall(function() return msg[pn] end)
          log("[member] W_UI_Message field %s = %s", pn, okv and valueText(v) or "?")
        end)
      end)
      local hooked = 0
      pcall(function()
        cls:ForEachFunction(function(fn)
          local fname = fn:GetFName():ToString()
          log("[member] W_UI_Message fn %s %s", fname, describeFn(fn))
          if not uiMsgHooked and not fname:find("Ubergraph") and not fname:find("__Delegate") then
            if pcall(RegisterHook, clsPath .. ":" .. fname, function(ctx, ...)
              local args = {}
              for k, a in ipairs({ ... }) do
                if k > 4 then break end
                local s = "?"
                pcall(function() s = valueText(a:get()) end)
                args[#args + 1] = s
              end
              local who = "?"
              pcall(function() who = nameOf(ctx:get()) end)
              log("[msg] %s on %s args: %s", fname, who, table.concat(args, " | "))
            end) then hooked = hooked + 1 end
          end
        end)
      end)
      if hooked > 0 then uiMsgHooked = true end
      log("[member] watching %d W_UI_Message functions - now cancel and re-queue the dungeon", hooked)
    end)
    -- the online session's view of players
    pcall(function()
      local net = FindFirstOf("Tuq_Net_Manager_UE")
      for _, fname in ipairs({ "Get_NumberOfPlayersInSession", "GetNumPlayers", "Get_SessionPlayerCount", "Get_MaxPlayers" }) do
        local okN, v = pcall(function() return net[fname](net) end)
        if okN then log("[member] net %s = %s", fname, valueText(v)) end
      end
    end)
  end)
end)
log("Ctrl+F11 = party member details (why 'waiting for new players to join')")

------------------------------------------------------------------------
-- Ctrl+F2: session-state report. The "waiting for new players" message is driven by the
-- network session state (Tuq_Net_ECS_Session_State), sent whenever the mission queue
-- changes. Dump that struct's fields and the live session component's current state.
------------------------------------------------------------------------
local function dumpStructType(path, label)
  local st = StaticFindObject(path)
  if not (st and st:IsValid()) then log("[session] struct %s not found", path); return end
  pcall(function()
    st:ForEachProperty(function(p)
      local cls, extra = "?", ""
      pcall(function() cls = p:GetClass():GetFName():ToString() end)
      if cls == "EnumProperty" or cls == "ByteProperty" then
        pcall(function()
          local names = {}
          p:GetEnum():ForEachName(function(n, v) names[#names + 1] = v .. "=" .. (n:ToString():match("::(.*)$") or n:ToString()) end)
          extra = " {" .. table.concat(names, ", ") .. "}"
        end)
      elseif cls == "StructProperty" then
        pcall(function() extra = " <" .. p:GetStruct():GetFName():ToString() .. ">" end)
      end
      log("[session] %s.%s : %s%s", label, p:GetFName():ToString(), cls, extra)
    end)
  end)
end

RegisterKeyBind(Key.F2, {ModifierKey.CONTROL}, function()
  log("Ctrl+F2 pressed: session-state report")
  ExecuteInGameThread(function()
    dumpStructType("/Script/tuqNet.Tuq_Net_ECS_Session_State", "State")
    dumpStructType("/Script/tuqNet.Tuq_Net_ECS_Session_State_SelectedMission", "SelectedMission")
    local p1pc = findPlayers()
    for _, cname in ipairs({ "Tuq_Net_ECS_Session_UE", "Session_BP_CotH_Tuq_Net_ECS_C", "Session_BP_Tuq_Net_ECS_C" }) do
      for _, o in pairs(FindAllOf(cname) or {}) do
        if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then
          log("[session] component %s", o:GetFullName())
          local cls = o:GetClass()
          for _ = 1, 4 do
            if not (cls and cls:IsValid()) then break end
            local cn = cls:GetFName():ToString()
            pcall(function()
              cls:ForEachFunction(function(fn)
                log("[session] fn [%s] %s %s", cn, fn:GetFName():ToString(), describeFn(fn))
              end)
            end)
            local okS, sup = pcall(function() return cls:GetSuperStruct() end)
            cls = okS and sup or nil
          end
          for _, g in ipairs({ "Get_State", "Get_SessionState", "Get_CurrentState" }) do
            local ok, st = pcall(function() return o[g](o, p1pc) end)
            if not ok then ok, st = pcall(function() return o[g](o) end) end
            if ok and st ~= nil then
              st = unwrap(st)
              for _, f in ipairs({ "_Status", "_NumPlayers", "_ExpectedPlayers", "_ConnectedPlayers", "_MaxPlayers",
                                   "_IsOpen", "_IsWaitingForPlayers", "_Players", "_PlayerCount" }) do
                local okF, v = pcall(function() return st[f] end)
                if okF and v ~= nil then log("[session] %s.%s = %s", g, f, valueText(unwrap(v))) end
              end
            end
          end
          break
        end
      end
    end
  end)
end)
log("Ctrl+F2 = session-state report (what drives 'waiting for new players')")

------------------------------------------------------------------------
-- Ctrl+F3: experiment - push the session from "MissionSelected" (2) to
-- "MissionCountdown" (3), keeping the selected mission, to see if the launch then runs
-- with both players. Logs the connected-client count first (likely the real blocker).
------------------------------------------------------------------------
RegisterKeyBind(Key.F3, {ModifierKey.CONTROL}, function()
  log("Ctrl+F3 pressed: force mission countdown")
  ExecuteInGameThread(function()
    local sess
    for _, o in pairs(FindAllOf("Session_BP_CotH_Tuq_Net_ECS_C") or {}) do
      if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then sess = o; break end
    end
    if not sess then log("[session] no session component"); return end
    pcall(function() log("[session] connected clients: %s", tostring(sess:Get_ClientsCount())) end)
    local okS, st = pcall(function() return sess:Get_State() end)
    if not okS then log("[session] Get_State failed: %s", tostring(st)); return end
    st = unwrap(st)
    local cur = "?"
    pcall(function() cur = tostring(st._Status) end)
    log("[session] state before: %s", cur)
    local p1pc = findPlayers()
    -- each press moves one step on: 2 MissionSelected -> 3 Countdown -> 4 MissionStarting
    local curN = tonumber(cur) or 2
    local target = (curN >= 2 and curN < 4) and (curN + 1) or 3
    local ok, err = pcall(function()
      sess:Request_ChangeState({ _State = { _Status = target, _SelectedMission = st._SelectedMission } }, p1pc)
    end)
    log("[session] Request_ChangeState(%d) -> %s", target, ok and "called" or tostring(err))
    ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
      pcall(function() log("[session] state after: %s", tostring(unwrap(sess:Get_State())._Status)) end)
    end) end)
  end)
end)
log("Ctrl+F3 = experiment: step the mission session on (countdown, then starting)")

------------------------------------------------------------------------
-- Ctrl+F7: launch-pad experiment. Only three checks run while on the pad: "enough members ready"
-- (already answered yes above), "session state", and "all players have a valid pawn". Player 2's
-- hero was spawned outside the game's normal flow, so the pawn check is the prime suspect.
-- Ctrl+F7 toggles answering it "yes" whenever two players are present. (The earlier recorder walked
-- every object and called the checks itself; that crashed, so this version only hooks one known class.)
------------------------------------------------------------------------
local pawnForce, pawnHook, pawnLogs = true, nil, 0   -- on by default: this is the launch-pad fix
local PAWN_COND = "PartyManagement_AllPlayersHaveValidPawn_Tuq_Gameplay_SC_Condition"
local PAWN_PATH = "/Game/_Code/tuqGameplay/SC/Conditions/PartyManagement/" .. PAWN_COND .. "." .. PAWN_COND .. "_C:DoIsTrue"
local function pawnHookOn()
  local fn = PAWN_PATH
  local inst = FindFirstOf(PAWN_COND .. "_C")
  if inst and inst:IsValid() then
    local okF, full = pcall(function() return inst:GetClass():GetFullName() end)
    local clsPath = okF and full:match("^%S+%s+(%S+)$")
    if clsPath then fn = clsPath .. ":DoIsTrue" end
  end
  local ok, pre, post = pcall(RegisterHook, fn, function()
    if not pawnForce then return end
    -- Two players present? (Not "all ready": once the countdown starts the game changes everyone's
    -- ready state, and tying this to "all ready" made the countdown cancel and restart in a loop.)
    partyAllReady()                            -- refreshes padCache (cheap; rescans every 3 s)
    if not (padCache.p2 and padCache.p2:IsValid()) then return end
    pawnLogs = pawnLogs + 1
    if pawnLogs <= 3 then log("[pad] two players: answering 'all players have a valid pawn' = yes") end
    return true
  end)
  if ok then pawnHook = { fn = fn, pre = pre, post = post } end
  log("[pad] pawn-check hook on %s -> %s", fn, ok and "ok" or tostring(pre))
end
RegisterKeyBind(Key.F7, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    pawnForce = not pawnForce
    pawnLogs = 0
    if pawnForce and not pawnHook then pcall(pawnHookOn) end
    log("Ctrl+F7: force 'all players have a valid pawn' %s", pawnForce and "ON" or "OFF")
  end)
end)
-- install as soon as the pad's check exists (it loads with the camp)
LoopAsync(5000, function()
  if pawnHook then return true end
  ExecuteInGameThread(function()
    if pawnHook then return end
    local inst = FindFirstOf(PAWN_COND .. "_C")
    if inst and inst:IsValid() then pcall(pawnHookOn) end
  end)
  return false
end)
log("Ctrl+F7 = launch-pad fix on/off (on by default): with two players, the 'all players have a valid pawn' check answers yes")

------------------------------------------------------------------------
-- Ctrl+F8: save-system report (read-only). Lists every function the save component and the
-- save library offer (with parameters), which save component belongs to which player, and the
-- hero each player has. Groundwork for saving player 2's progress. Writes nothing.
------------------------------------------------------------------------
local function dumpClassFunctions(obj, label)
  local okC, cls = pcall(function() return obj:GetClass() end)
  if not (okC and cls and cls:IsValid()) then log("[save] %s: no class", label); return end
  local n = 0
  while cls and cls:IsValid() do
    local cname = cls:GetFName():ToString()
    if cname == "Object" or cname == "ActorComponent" then break end
    pcall(function()
      cls:ForEachFunction(function(fn)
        n = n + 1
        log("[save] %s %s:%s(%s)", label, cname, fn:GetFName():ToString(), describeFn(fn))
      end)
    end)
    local okS, sup = pcall(function() return cls:GetSuperStruct() end)
    cls = okS and sup or nil
  end
  log("[save] %s: %d functions", label, n)
end

RegisterKeyBind(Key.F8, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    log("Ctrl+F8: save-system report")
    local p1pc, p2pc = findPlayers()
    for i, pc in ipairs({ p1pc, p2pc }) do
      if pc then
        local sg = saveCompFor(pc)
        local okP, pawn = pcall(function() return pc.Pawn end)
        log("[save] player %d: controller %s, save component %s, hero %s", i, nameOf(pc),
            sg and nameOf(sg) or "none", (okP and pawn and pawn:IsValid()) and nameOf(pawn) or "none")
        if i == 1 and sg then dumpClassFunctions(sg, "component") end
      end
    end
    local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
    if lib and lib:IsValid() then dumpClassFunctions(lib, "library") end
    log("[save] report done")
  end)
end)
log("Ctrl+F8 = save-system report (read-only)")

------------------------------------------------------------------------
-- Watch the game's own save calls (read-only): which hero and profile it copies and when it
-- writes the save. Tells us the game's normal save sequence.
------------------------------------------------------------------------
do
  local SG = "/Script/tuqGame.Tuq_Game_ECS_SaveGame_UE:"
  local function reqDesc(req)
    local parts = {}
    pcall(function()
      local r = req:get()
      pcall(function() local c = r._Character:Get(); parts[#parts + 1] = "hero " .. ((c and c:IsValid()) and nameOf(c) or "none") end)
      pcall(function() parts[#parts + 1] = "profile " .. r._CharacterHandle._CharacterName:ToString() end)
      pcall(function() local s = r._PlayerState:Get(); parts[#parts + 1] = "state " .. ((s and s:IsValid()) and nameOf(s) or "none") end)
      pcall(function() parts[#parts + 1] = "op " .. tostring(r._Operation) end)
    end)
    return table.concat(parts, ", ")
  end
  for _, fn in ipairs({ "Request_CopyFromCharacter", "Request_CopyToCharacter", "Request_CopyPlayerState", "Request_SaveUserProfile" }) do
    local ok, err = pcall(RegisterHook, SG .. fn, function(ctx, req, inCtx)
      local who = "?"
      pcall(function() who = nameOf(ctx:get()) end)
      local desc = reqDesc(req)
      log("[save-watch] %s on %s: %s", fn, who, desc)
      if fn == "Request_CopyFromCharacter" and DA_onGameSavedHero then pcall(DA_onGameSavedHero, desc) end
      if fn == "Request_CopyFromCharacter" and DA_leaveCheckSave then pcall(DA_leaveCheckSave, desc) end
    end)
    if not ok then log("[save-watch] could not watch %s: %s", fn, tostring(err)) end
  end
end

------------------------------------------------------------------------
-- Ctrl+F9: save player 2's hero (experiment). First press: report what would be saved and where.
-- Second press within 15 s: back up the saves, copy player 2's hero into their own profile with the
-- game's own function, then ask the game to write the save file.
------------------------------------------------------------------------
local p2SaveArmedUntil = 0
-- Save plan for one extra seat (2..4). Never guess: only the save that seat picked, only onto a hero
-- that was loaded from that save, never player 1's save and never another seat's save.
function DA_seatSavePlan(seat)
  local pcs = DA_g3Controllers("G3 save plan", DA_localControllers())
  local p1pc, pc = pcs[1], pcs[seat]
  if not (p1pc and pc) then return nil, "seat " .. seat .. " isn't here" end
  local okP, pawn = pcall(function() return pc.Pawn end)
  if not (okP and pawn and pawn:IsValid()) then return nil, "seat " .. seat .. " has no hero" end
  local sg = saveCompFor(p1pc)
  local lib = StaticFindObject("/Script/tuqGame.Default__Tuq_Game_SaveGame_Lib_UE")
  if not (sg and lib and lib:IsValid()) then return nil, "save system not found" end
  local okU, userProfile = pcall(function() return sg:Get_UserProfile() end)
  local okL, list = pcall(function() return lib:GetAllCharacterProfileInfo(userProfile, p1pc) end)
  if not (okU and okL and type(list) == "table") then return nil, "profile list unavailable" end
  local infos = {}
  for _, v in pairs(list) do infos[#infos + 1] = v end
  local p1name = p1ProfileName(sg, p1pc, infos)
  if not p1name then return nil, "can't tell which profile player 1 uses" end
  local hero = heroClassOf(pawn) or "?"
  local target, cands = DA_seatProfile(seat), {}
  if not target then return nil, "seat " .. seat .. " hasn't picked a save on the select screen" end
  for _, info in ipairs(infos) do
    local pname = tostring(profileField(info, "_CharacterProfileName") or "")
    local lvl = profileField(info, "_CharacterLevel")
    if pname == target then cands[#cands + 1] = pname .. " (level " .. tostring(lvl) .. ")" end
  end
  if target == p1name then return nil, "refusing: that is player 1's profile" end
  for other = 2, DA_MAX_LOCAL do
    if other ~= seat and DA_seatProfile(other) == target and pcs[other] then
      return nil, "refusing: seat " .. other .. " also uses " .. target
    end
  end
  if #cands == 0 then return nil, "seat " .. seat .. "'s save " .. target .. " no longer exists" end
  local h = heroForProfile(target)
  if not (h and hero:find(h.hero:sub(1, 5), 1, true) or (h and h.hero:find(hero:sub(1, 5), 1, true))) then
    return nil, "seat " .. seat .. "'s hero (" .. hero .. ") doesn't match their save " .. target
  end
  if DA_seatLoadedPawn(seat) ~= nameOf(pawn) then
    return nil, "seat " .. seat .. "'s current hero wasn't loaded from " .. target .. " (saving it would overwrite that save's progress)"
  end
  return { seat = seat, p1pc = p1pc, sg = sg, pawn2 = pawn, target = target, p1name = p1name, hero = hero, cands = cands }
end
local function p2SavePlan() return DA_seatSavePlan(2) end

RegisterKeyBind(Key.F9, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    local plan, why = p2SavePlan()
    if not plan then log("[p2save] %s", why); p2SaveArmedUntil = 0; return end
    if os.time() > p2SaveArmedUntil then
      p2SaveArmedUntil = os.time() + 15
      log("[p2save] PLAN: copy player 2's %s (%s) into profile %s; player 1's profile %s is left alone. Candidates: %s",
          plan.hero, nameOf(plan.pawn2), plan.target, plan.p1name, table.concat(plan.cands, "; "))
      log("[p2save] press Ctrl+F9 again within 15 s to do it (saves get backed up first)")
      return
    end
    p2SaveArmedUntil = 0
    DA_saveP2(plan, "Ctrl+F9")
  end)
end)

-- Copy player 2's hero into their own profile and write the save (backs up first).
-- Copy each seat's hero into its own profile, then write the save file once (backs up first).
local p2Saving = false
function DA_saveSeats(plans, why)
  if p2Saving or #plans == 0 then return end
  p2Saving = true
  ExecuteWithDelay(3000, function() p2Saving = false end)
  local la = os.getenv("LOCALAPPDATA")
  if la and os.time() - (DA_lastP2Backup or 0) > 600 then      -- at most one backup per 10 minutes
    DA_lastP2Backup = os.time()
    local src, dst = la .. "\\CotH\\Saved\\SaveGames", la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeP2save"
    local rc = DA_copyTree(src, dst)
    log("[p2save] backup -> %s (%s)", dst, tostring(rc))
  end
  for _, plan in ipairs(plans) do
    log("[p2save] saving seat %d (%s): %s -> %s", plan.seat or 2, why, nameOf(plan.pawn2), plan.target)
    local req = { _Character = plan.pawn2, _CharacterHandle = { _CharacterName = plan.target, _UserID = { _ID = 0 } } }
    local ok, err = pcall(function() plan.sg:Request_CopyFromCharacter(req, plan.p1pc) end)
    log("[p2save] CopyFromCharacter(seat %d's hero -> %s) -> %s", plan.seat or 2, plan.target, ok and "called" or tostring(err))
  end
  local first = plans[1]
  ExecuteWithDelay(700, function() ExecuteInGameThread(function()
    local ok2, err2 = pcall(function() first.sg:Request_SaveUserProfile({}, first.p1pc) end)
    log("[p2save] SaveUserProfile -> %s.", ok2 and "called" or tostring(err2))
  end) end)
end
function DA_saveP2(plan, why) DA_saveSeats({ plan }, why) end

-- Plans for every extra seat that can be saved safely (the others are reported and skipped).
function DA_allSeatPlans(reason)
  local plans = {}
  local pcs = DA_localControllers()
  for seat = 2, DA_MAX_LOCAL do
    if pcs[seat] then
      local plan, why = DA_seatSavePlan(seat)
      if plan then plans[#plans + 1] = plan
      else log("[p2save] %s, but can't save seat %d: %s", reason, seat, why) end
    end
  end
  return plans
end

-- Automatic: whenever the game saves player 1's hero (e.g. at the end of a mission), save player
-- 2's hero into their own profile too. Our own copy for player 2 is ignored (no loop).
AUTO_SAVE_P2 = true
function DA_onGameSavedHero(desc)
  if not AUTO_SAVE_P2 or p2Saving then return end
  local saved = desc:match("profile ([%w_]+)")
  if not saved then return end
  for seat = 2, DA_MAX_LOCAL do                                 -- only react to player 1's hero being saved
    if saved == DA_seatProfile(seat) then return end
  end
  local plans = DA_allSeatPlans("game saved player 1")
  if #plans > 0 then
    ExecuteWithDelay(200, function() ExecuteInGameThread(function() DA_saveSeats(plans, "game saved player 1") end) end)
  end
end
log("Ctrl+F9 = save player 2's hero (press twice; first press only reports). Auto-save of player 2 when the game saves player 1: ON")

------------------------------------------------------------------------
-- Mission-end save for player 2. The game saves player 1 only after the heroes are gone, so we
-- save player 2 while they still exist: when the mission moves to its outro (7) and again at the
-- results screen (8). Same safety rules as Ctrl+F9.
------------------------------------------------------------------------
do
  local sess, sessPath, sessAt, lastStatus = nil, nil, -100, nil
  LoopAsync(1000, function()
    ExecuteInGameThread(function()
      sess = DA_resolve(sessPath)
      if not sess then
        if os.clock() - sessAt < 10 then return end
        sessAt = os.clock()
        sess = FindFirstOf("Session_BP_CotH_Tuq_Net_ECS_C")
        if not (sess and sess:IsValid()) then sess = nil; sessPath = nil; return end
        sessPath = DA_pathOf(sess)
      end
      local okS, st = pcall(function() return unwrap(sess:Get_State())._Status end)
      if not okS then return end
      local status = tonumber(tostring(st)) or tostring(st)
      if status == lastStatus then return end
      log("[mission] state %s -> %s", tostring(lastStatus), tostring(status))
      pcall(DA_restoreHiddenScreens, "mission state changed")
      if XP_AUDIT then
        local stN = tonumber(status)
        if stN == 3 then pcall(DA_xpSnapshot, "mission start") end
        if stN == 1 and tonumber(lastStatus) ~= 2 then
          ExecuteWithDelay(8000, function() ExecuteInGameThread(function() pcall(DA_xpSnapshot, "back in camp +8s") end) end)
        end
        if stN == 8 then
          for _, ms in ipairs({ 6000, 20000, 40000 }) do
            ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
              if DA_missionStatus == 8 then pcall(DA_xpSnapshot, string.format("results +%ds", ms // 1000)); pcall(DA_xpTally, string.format("+%ds", ms // 1000)) end
            end) end)
          end
        end
      end
      -- 21 Dec 18:42: back in camp after a mission (results 8 -> 0 -> camp 1): re-host if we were hosting
      -- (only after a results screen, so going to the main menu and back doesn't re-host)
      if status == 8 then DA_rehostArmed = true; DA_rehostArmedAt = nil end
      -- 24 Dec 12:52 (approved): "Go to Kelvin's Cairn" from the pause menu changes level on the host only,
      -- with no message to the other PCs and no results screen. Host: arm the re-host as after a results
      -- screen, but only if camp loads within 60 s (quitting to the main menu doesn't re-host). Joined PC:
      -- dropped offline from a mission -> assume a return to camp and rejoin the host's camp (no redirect of
      -- this PC's own camp load). Rollback: MENU_RETURN_FIX = false.
      local stN, lastN = tonumber(status), tonumber(lastStatus)
      if MENU_RETURN_FIX and stN and stN >= 4 and stN <= 7 then
        local j = false; pcall(function() j = DA_isJoined() end)
        DA_joinedInMission = j or nil
      end
      if MENU_RETURN_FIX and stN == 0 and lastN and lastN >= 3 and lastN <= 7 then
        if DA_hosting and not DA_rehostArmed then
          DA_rehostArmed = true; DA_rehostArmedAt = os.time()
          log("[rehost] left a mission without a results screen while hosting - will host camp again if it loads within 60 s")
        end
        if DA_joinedInMission then
          DA_joinedInMission = nil
          if DA_midWatch and DA_midWatch.active then
            log("[follow] lost the host mid-mission - the mid-mission watch is already handling it")
          elseif FOLLOW_HOST and not (DA_follow and DA_follow.active) then
            log("[follow] lost the host mid-mission with no notice from it - assuming a return to camp")
            ExecuteWithDelay(2000, function() ExecuteInGameThread(function()
              local ok, e = pcall(DA_followBegin, "the host left the mission (menu return to camp)", true)
              if not ok then log("[follow] error starting the follow: %s", tostring(e)) end
            end) end)
          end
        end
      end
      -- 21 Dec 21:03 (read-only): return-decision watchers and session snapshots
      if RETURN_WATCH then
        pcall(DA_rwHooks)
        if status == 1 or status == 6 then
          ExecuteWithDelay(8000, function() ExecuteInGameThread(function() pcall(DA_sessSnap, "mission state " .. tostring(status) .. " +8s") end) end)
        elseif status == 7 then
          pcall(DA_sessSnap, "outro (state 7)")
        elseif status == 8 then
          for _, ms in ipairs({ 1000, 8000, 16000 }) do
            ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
              if DA_missionStatus == 8 then pcall(DA_rwHooks); pcall(DA_sessSnap, string.format("results +%ds", ms // 1000)) end
            end) end)
          end
        end
      end
      if status == 1 and DA_rehostArmed and DA_rehostArmedAt and os.time() - DA_rehostArmedAt > 60 then
        DA_rehostArmed = false; DA_rehostArmedAt = nil
        log("[rehost] camp took more than 60 s after leaving the mission - not hosting again automatically")
      end
      if status == 1 and DA_rehostArmed then
        DA_rehostArmed = false; DA_rehostArmedAt = nil
        if DA_hosting and RETURN_SESSION_WATCH then pcall(DA_returnSessWatch) end
        if DA_hosting and REHOST_VIA_END then
          ExecuteWithDelay(3000, function() ExecuteInGameThread(function()
            local ok, e = pcall(DA_rehostViaEnd); if not ok then log("[rehost] error: %s", tostring(e)) end
          end) end)
        elseif DA_hosting and REHOST_VIA_MENU then
          ExecuteWithDelay(3000, function() ExecuteInGameThread(function()
            local ok, e = pcall(DA_rehostViaMenu); if not ok then log("[rehost] error: %s", tostring(e)) end
          end) end)
        elseif DA_hosting and REHOST_VIA_RELOAD then
          ExecuteWithDelay(3000, function() ExecuteInGameThread(function()
            local ok, e = pcall(DA_rehostViaReload); if not ok then log("[rehost] error: %s", tostring(e)) end
          end) end)
        elseif DA_hosting and REHOST_VIA_LOCK then
          ExecuteWithDelay(3000, function() ExecuteInGameThread(function()
            local ok, e = pcall(DA_rehostViaLock); if not ok then log("[rehost] error: %s", tostring(e)) end
          end) end)
        elseif DA_hosting then
          ExecuteWithDelay(3000, function() ExecuteInGameThread(function() pcall(DA_autoRehostCheck) end) end)
        end
      end
      lastStatus = status
      DA_missionStatus = status
      if status == 1 and DA_onCampLoaded then pcall(DA_onCampLoaded) end
      -- leaving camp ends any chest test (its watchers, and its pause on putting HUDs back)
      if status ~= 1 and DA_endChestTest then pcall(DA_endChestTest, "left camp") end
      -- After a level load (in a dungeon, or back in camp) the game hides every HUD and only shows
      -- player 1's again: give player 2 player 1's HUD state. Only once per load (a few tries over
      -- ~15 s while things settle), so player 2's own menus are left alone afterwards.
      if (status == 6 or status == 1) and DA_fixP2HudState then
        for _, ms in ipairs({ 3000, 7000, 15000 }) do
          ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
            if DA_missionStatus == status then pcall(DA_fixP2HudState) end
          end) end)
        end
      end
      if AUTO_SAVE_P2 and (status == 7 or status == 8) then
        local why = status == 7 and "mission outro" or "results screen"
        DA_saveSeats(DA_allSeatPlans("mission ending"), why)
      end
    end)
    return false
  end)
end

------------------------------------------------------------------------
-- Ctrl+F6: jump-input recorder. Hooks the jump/input-action functions on both heroes and both
-- controllers and logs which object each call lands on, so we can see how player 2's second
-- jump press reaches player 1. Press again to remove the hooks.
------------------------------------------------------------------------
local jumpHooks = {}
local function jumpRecorderOn()
  local p1pc, p2pc = findPlayers()
  local seen, targets = {}, {}
  for _, pc in ipairs({ p1pc, p2pc }) do
    if pc then
      targets[#targets + 1] = pc
      local okP, pawn = pcall(function() return pc.Pawn end)
      if okP and pawn and pawn:IsValid() then targets[#targets + 1] = pawn end
    end
  end
  for _, obj in ipairs(targets) do
    local okC, cls = pcall(function() return obj:GetClass() end)
    while okC and cls and cls:IsValid() do
      local cname = cls:GetFName():ToString()
      if cname == "Actor" or cname == "Object" then break end
      local okF, full = pcall(function() return cls:GetFullName() end)
      local path = okF and full:match("^%S+%s+(%S+)$")
      pcall(function()
        cls:ForEachFunction(function(fn)
          local fname = fn:GetFName():ToString()
          if path and (fname:find("Jump") or fname:find("InpAct") or fname:find("Interact") or fname:find("Ladder")
              or fname:find("Climb") or fname:find("ViewTarget") or fname:find("Reward")) and not seen[path .. fname] and #jumpHooks < 60 then
            seen[path .. fname] = true
            local key = path .. ":" .. fname
            local ok, pre, post = pcall(RegisterHook, key, function(ctx, ...)
              local who = "?"
              pcall(function() who = nameOf(ctx:get()) end)
              local extra = ""
              local first = select(1, ...)
              if fname:find("ViewTarget") and first then
                pcall(function() extra = " -> " .. nameOf(first:get()) end)
              end
              log("[jump] %s.%s on %s%s", cname, fname, who, extra)
            end)
            if ok then jumpHooks[#jumpHooks + 1] = { fn = key, pre = pre, post = post } end
          end
        end)
      end)
      local okS, sup = pcall(function() return cls:GetSuperStruct() end)
      cls = okS and sup or nil
    end
  end
  log("[jump] recorder ON: %d hooks", #jumpHooks)
end
RegisterKeyBind(Key.F6, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    if #jumpHooks > 0 then
      for _, h in ipairs(jumpHooks) do pcall(UnregisterHook, h.fn, h.pre, h.post) end
      log("[jump] recorder OFF (%d hooks removed)", #jumpHooks)
      jumpHooks = {}
    else
      local ok, err = pcall(jumpRecorderOn)
      if not ok then log("[jump] error: %s", tostring(err)) end
    end
  end)
end)
log("Ctrl+F6 = jump / interaction / view recorder (on/off)")

------------------------------------------------------------------------
-- Jump leak fix. Sometimes player 2's second jump press is delivered to player 1's hero instead
-- (the jump recorder shows Character.Jump landing on player 1 with player 2 pressing). Player 1 plays
-- on keyboard, so a jump on player 1's hero while Space isn't held can only be player 2's: cancel it
-- on player 1 and do it on player 2 instead, and pass the matching "stop jumping" across as well.
------------------------------------------------------------------------
JUMP_FIX = false   -- superseded by JUMP_INTENT_FIX below (kept for comparison)
do
  local guard, redirected = false, false
  local blockP1Until, blockP1Name = nil, nil
  local savedJumpZ, jumpZPawn = nil, nil
  local function p1Space(p1pc)
    local ok, down = pcall(function() return p1pc:IsInputKeyDown({ KeyName = FName("SpaceBar") }) end)
    if not ok then return true end   -- can't tell: leave the game alone
    return down
  end
  local function players()
    local p1pc, p2pc = findPlayers()
    if not (p1pc and p2pc) then return nil end
    local ok1, a = pcall(function() return p1pc.Pawn end)
    local ok2, b = pcall(function() return p2pc.Pawn end)
    if not (ok1 and ok2 and a and b and a:IsValid() and b:IsValid()) then return nil end
    return p1pc, a, b
  end
  local leaks = 0
  pcall(RegisterHook, "/Script/Engine.Character:Jump", function(ctx)
    if guard or not JUMP_FIX then return end
    local okS, self = pcall(function() return ctx:get() end)
    if not okS then return end
    local p1pc, a, b = players()
    if not p1pc or nameOf(self) ~= nameOf(a) then return end
    if p1Space(p1pc) then return end
    leaks = leaks + 1
    if leaks <= 5 then log("[jumpfix] player 2's jump landed on player 1 - moving it to player 2 (%d)", leaks) end
    redirected = true
    blockP1Until = os.clock() + 0.4             -- player 1's "can I jump?" answers no for a moment
    blockP1Name = nameOf(a)
    -- The launch happens inside Jump() itself, before any check we can answer. So take player 1's jump
    -- strength to zero just for this call (a jump with no upward speed is no hop at all), then put it back.
    pcall(function()
      local cm = a.CharacterMovement
      if savedJumpZ == nil then savedJumpZ = cm.JumpZVelocity end
      cm.JumpZVelocity = 0
      jumpZPawn = a
      ExecuteWithDelay(400, function() ExecuteInGameThread(function()
        pcall(function()
          if jumpZPawn and jumpZPawn:IsValid() and savedJumpZ then jumpZPawn.CharacterMovement.JumpZVelocity = savedJumpZ end
        end)
        savedJumpZ, jumpZPawn = nil, nil
      end) end)
    end)
    guard = true
    pcall(function() a:StopJumping() end)     -- clear the jump request on player 1 before it happens
    pcall(function() b:Jump() end)
    guard = false
  end, function(ctx)
    -- post: make sure player 1's jump request stays cleared
    if guard or not redirected then return end
    guard = true
    pcall(function() ctx:get():StopJumping() end)
    guard = false
  end)
  pcall(RegisterHook, "/Script/Engine.Character:StopJumping", function(ctx)
    if guard or not redirected then return end
    local p1pc, a, b = players()
    if not p1pc then redirected = false; return end
    local okS, self = pcall(function() return ctx:get() end)
    if okS and nameOf(self) == nameOf(a) then
      redirected = false
      guard = true
      pcall(function() b:StopJumping() end)
      guard = false
    end
  end)
  -- The jump happens straight away inside Jump(), so clearing it afterwards is too late. Make the
  -- engine's "can this character jump?" check answer no for player 1 while a leaked jump is blocked.
  pcall(RegisterHook, "/Script/Engine.Character:CanJumpInternal", function(ctx)
    if not blockP1Until or os.clock() > blockP1Until then return end
    local okS, self = pcall(function() return ctx:get() end)
    if okS and nameOf(self) == blockP1Name then return false end
  end)
  log("jump leak fix on (JUMP_FIX)")
end

------------------------------------------------------------------------
-- Ctrl+F5: jump-condition recorder. The tracer showed each hero's own state machine entering
-- "Jump_TakeOff" and its jump service calling Jump; on the leaked presses player 1's machine does it
-- too. So the leak is in a transition condition that reads the jump input. Hook every loaded state
-- condition whose name mentions input/jump/button and log each instance that answers, with whose
-- state machine it belongs to. Press again to remove.
------------------------------------------------------------------------
local jcHooks = {}
local function jcOn(instPattern)
  -- Find the native base class of the game's state conditions from one we know, then list every
  -- live condition and keep the ones about input/jump (no whole-object scan, which crashed here).
  local known = FindFirstOf("PartyManagement_AllPlayersHaveValidPawn_Tuq_Gameplay_SC_Condition_C")
  if not (known and known:IsValid()) then log("[jc] no known condition loaded yet"); return end
  local cls, chain, base = known:GetClass(), {}, nil
  while cls and cls:IsValid() do
    local n = cls:GetFName():ToString()
    chain[#chain + 1] = n
    if not n:find("_C$") and not base then base = n end
    local okS, sup = pcall(function() return cls:GetSuperStruct() end)
    cls = okS and sup or nil
  end
  log("[jc] condition class chain: %s (native base %s)", table.concat(chain, " < "), tostring(base))
  local classes, seenCls = {}, {}
  local shown = 0
  if instPattern == "LIST" then
    -- list the distinct assets that own state checks (to find a device's name)
    local assets = {}
    for _, o in pairs(FindAllOf(base) or {}) do
      local okI, iname = pcall(function() return o:GetFullName() end)
      local asset = okI and iname:match("^%S+%s+([^:]+)")
      if asset and not asset:find("/Player/", 1, true) and not asset:find("/Transitions/", 1, true) then assets[asset] = (assets[asset] or 0) + 1 end
    end
    local list = {}
    for a, n in pairs(assets) do list[#list + 1] = a end
    table.sort(list)
    for i = 1, #list, 6 do log("[jc] assets: %s", table.concat(list, "  ", i, math.min(i + 5, #list))) end
    return
  end
  for _, o in pairs(FindAllOf(base) or {}) do
    local okC, c = pcall(function() return o:GetClass() end)
    local okI, iname = pcall(function() return o:GetFullName() end)
    if okC and c and c:IsValid() then
      local okF, full = pcall(function() return c:GetFullName() end)
      local path = okF and tostring(full):match("^%S+%s+(%S+)$")
      local relevant
      if instPattern then
        relevant = okI and iname:find(instPattern) ~= nil
      else
        relevant = path and (path:find("Input") or path:find("Jump") or path:find("Button"))
          or (okI and iname:find("Jump") and (iname:find("Drizzt") or iname:find("Auralla") or iname:find("TakeOff") or iname:find("Idle")))
      end
      if relevant then
        if shown < 40 and okI then shown = shown + 1; log("[jc] candidate %s", iname) end
        if path and not seenCls[path] then seenCls[path] = true; classes[#classes + 1] = path end
      end
    end
  end
  local seen = {}
  for _, path in ipairs(classes) do
    path = tostring(path)
    local short, i = path, 0
    while true do local j = string.find(path, ".", i + 1, true); if not j then break end; i = j end
    if i > 0 then short = string.sub(path, i + 1) end
    -- Hook DoIsTrue, plus every function the class itself defines (a Blueprint condition often answers
    -- through its own event rather than DoIsTrue, which is why the chest checks never showed up).
    local fnNames = { "DoIsTrue" }
    local clsObj = StaticFindObject(path)
    if clsObj and clsObj:IsValid() then
      local own = {}
      pcall(function()
        clsObj:ForEachFunction(function(f)
          local okN, n = pcall(function() return f:GetFName():ToString() end)
          if okN and n and n ~= "DoIsTrue" and not n:find("ExecuteUbergraph", 1, true) then fnNames[#fnNames + 1] = n; own[#own + 1] = n end
        end)
      end)
      log("[jc] %s defines: %s", short, (#own > 0) and table.concat(own, ", ") or "(nothing of its own)")
    end
    for _, fname in ipairs(fnNames) do
      local fn = path .. ":" .. fname
      local ok, pre, post = pcall(RegisterHook, fn, function(ctx, ...)
        local full = "?"
        pcall(function() full = ctx:get():GetFullName() end)
        local owner = full:match("(Drizzt[^%.]*)") or full:match("(Auralla[^%.]*)") or full:match("(Wulfgar[^%.]*)")
          or full:match("(Bruenor[^%.]*)") or full:match("(Catti[^%.]*)") or "?"
        local key = short .. ":" .. fname .. "|" .. owner .. "|" .. (owner == "?" and full or "")
        -- log each check at most twice a second, so the moments it's asked show up in the log
        local now = os.clock()
        if not seen[key] or now - seen[key] > 0.5 then
          seen[key] = now
          -- describe any object arguments (e.g. which player or profile it was asked about)
          local args = {}
          for i, p in ipairs({ ... }) do
            local d = "?"
            pcall(function()
              local v = p:get()
              if type(v) == "userdata" and v.IsValid and v:IsValid() and v.GetFullName then d = v:GetFullName()
              else d = tostring(v) end
            end)
            args[#args + 1] = string.format("a%d=%s", i, tostring(d):sub(-120))
          end
          log("[jc] %s:%s asked (owner %s) %s %s", short, fname, owner, full:sub(-160), table.concat(args, " "))
        end
      end)
      if ok then jcHooks[#jcHooks + 1] = { fn = fn, pre = pre, post = post } end
    end
  end
  log("[jc] recorder ON: %d condition classes hooked: %s", #jcHooks, table.concat(classes, " "))
end
-- Wide recorder: every function of every loaded chest (Loot_Ceremony) or interact class, actors,
-- components and state-machine parts alike, with who called it. Used to see where player 2's chest
-- press stops compared with player 1's.
local wideInstCache = {}
local function wideOn(words, instNeeds, withPositions)
  local bases = { "Actor", "ActorComponent", "Tuq_SC_StateControl_Condition_UE",
    "Tuq_SC_StateControl_Service_UE", "Tuq_SC_StateControl_State_UE", "Tuq_SC_StateControl_Transition_UE",
    "Tuq_SC_StateControl_UE", "Tuq_SC_StateControl_Property_UE", "UserWidget" }
  local classes, seenCls = {}, {}
  for _, b in ipairs(bases) do
    local okA, all = pcall(FindAllOf, b)
    local n = 0
    for _, o in pairs((okA and all) or {}) do
      n = n + 1
      local okC, c = pcall(function() return o:GetClass() end)
      while okC and c and c:IsValid() do
        local okF, full = pcall(function() return c:GetFullName() end)
        local path = okF and tostring(full):match("^%S+%s+(%S+)$")
        if not path or seenCls[path] then break end
        seenCls[path] = true
        local hit = false
        for _, w in ipairs(words) do if path:find(w, 1, true) then hit = true end end
        if hit then classes[#classes + 1] = { path = path, cls = c } end
        local okS, sup = pcall(function() return c:GetSuperStruct() end)
        okC, c = okS, sup
      end
    end
    log("[wide] base %s: %d objects", b, n)
  end
  local seen, count = {}, 0
  for _, e in ipairs(classes) do
    local own = {}
    pcall(function()
      e.cls:ForEachFunction(function(f)
        local okN, n = pcall(function() return f:GetFName():ToString() end)
        if okN and n and not n:find("Tick", 1, true) and not n:find("ExecuteUbergraph", 1, true) then own[#own + 1] = n end
      end)
    end)
    local short = e.path:match("([^%.]+)$") or e.path
    log("[wide] %s: %s", short, table.concat(own, ", "))
    for _, fname in ipairs(own) do
      if count >= 220 then break end
      local fn = e.path .. ":" .. fname
      local ok, pre, post = pcall(RegisterHook, fn, function(ctx, ...)
        -- shared classes (sensors, status checks): only the instances that belong to what we watch
        if instNeeds and instNeeds[short] then
          -- cached per instance, so ticking checks don't build names every frame
          local id = "?"
          pcall(function() id = ctx:get():GetFName():ToString() end)
          local hit = wideInstCache[id]
          if hit == nil then
            local full = ""
            pcall(function() full = ctx:get():GetFullName() end)
            hit = full:find(instNeeds[short], 1, true) ~= nil
            wideInstCache[id] = hit
          end
          if not hit then return end
        end
        local inst = "?"
        pcall(function() inst = ctx:get():GetFName():ToString() end)
        -- whose is it: walk the outer chain for the first hero, controller or device name
        pcall(function()
          local o, depth = ctx:get(), 0
          while o and o:IsValid() and depth < 8 do
            local n = o:GetFName():ToString()
            if n:find("Drizzt") or n:find("Auralla") or n:find("Wulfgar") or n:find("Bruenor") or n:find("Catti")
              or n:find("Controller") or n:find("Loot") or n:find("Vendor") or n:find("Merchant") then
              inst = inst .. " <" .. n .. ">"; break
            end
            local okO, nx = pcall(function() return o:GetOuter() end); o = okO and nx or nil; depth = depth + 1
          end
        end)
        local key = short .. ":" .. fname .. "|" .. inst
        local now = os.clock()
        if seen[key] and now - seen[key] < 1.0 then return end
        seen[key] = now
        local args = {}
        for i, p in ipairs({ ... }) do
          if i > 4 then break end
          local d = "?"
          pcall(function()
            local v = p:get()
            if type(v) == "userdata" and v.IsValid and v:IsValid() and v.GetFName then d = v:GetFName():ToString()
            else d = tostring(v) end
          end)
          args[#args + 1] = string.format("a%d=%s", i, tostring(d):sub(-80))
        end
        local pos = ""
        if withPositions then
          pcall(function()
            local p1pc, p2pc = findPlayers()
            for i, pc in ipairs({ p1pc, p2pc }) do
              local okL, l = pcall(function() return pc.Pawn:K2_GetActorLocation() end)
              if okL and l then pos = pos .. string.format(" p%d=(%.0f,%.0f,%.0f)", i, l.X, l.Y, l.Z) end
            end
          end)
        end
        log("[wide] %s:%s on %s %s%s", short, fname, inst, table.concat(args, " "), pos)
      end)
      if ok then count = count + 1; jcHooks[#jcHooks + 1] = { fn = fn, pre = pre, post = post } end
    end
  end
  log("[wide] recorder ON: %d functions hooked across %d classes", count, #classes)
end
function lootPropsReport(when)
  local function nm(o)
    local n = "nil"
    pcall(function() if o and o:IsValid() then n = o:GetFName():ToString() end end)
    return n
  end
  for _, cn in ipairs({ "Interact_ShowUIPanel_BP_Tuq_Device_Loot_Ceremony_SC_Property_C",
                        "Interact_TrackPlayers_BP_Tuq_Device_Loot_Ceremony_SC_Property_C",
                        "ShowInteractButton_BP_Tuq_Device_Loot_Ceremony_SC_Property_C" }) do
    for _, o in pairs(FindAllOf(cn) or {}) do
      local okA, actor = pcall(function() return o._Actor end)
      if okA and actor and actor:IsValid() then           -- live ones only (templates have no actor)
        local short = cn:match("^(%w+_%w+)") or cn
        local parts = { "actor=" .. nm(actor) }
        pcall(function() parts[#parts + 1] = "CurrentInstigator=" .. nm(o.CurrentInstigator) end)
        pcall(function() parts[#parts + 1] = "CurrentPlayer=" .. nm(o.CurrentPlayer) end)
        pcall(function() parts[#parts + 1] = "PlayerController=" .. nm(o.PlayerController) end)
        pcall(function() parts[#parts + 1] = "_InteractionCounter=" .. tostring(o._InteractionCounter) end)
        pcall(function() parts[#parts + 1] = "PanelStackComp=" .. nm(o.PanelStackComp) end)
        pcall(function()
          local list = {}
          o.AllInstigators:ForEach(function(k, v) list[#list + 1] = tostring(k:get()) .. "->" .. nm(v:get()) end)
          parts[#parts + 1] = "AllInstigators={" .. table.concat(list, ", ") .. "}"
        end)
        pcall(function()
          local list = {}
          o._InteractingActors:ForEach(function(i, v) list[#list + 1] = nm(v:get()) end)
          parts[#parts + 1] = "_InteractingActors={" .. table.concat(list, ", ") .. "}"
        end)
        log("[lootprops %s] %s %s: %s", when, short, o:GetFName():ToString(), table.concat(parts, " "))
      end
    end
  end
end
RegisterKeyBind(Key.F5, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    if #jcHooks > 0 then
      pcall(lootPropsReport, "stop")
      for _, h in ipairs(jcHooks) do pcall(UnregisterHook, h.fn, h.pre, h.post) end
      log("[jc] recorder OFF"); jcHooks = {}
    elseif JC_PATTERN == "WIDE" then
      local chest = FindFirstOf("Loot_Ceremony_C")
      if chest and chest:IsValid() then
        pcall(lootPropsReport, "start")
        -- chest parts, the shared menu stack, and any loot-menu screens (to record a normal player 1 open)
        local ok, err = pcall(wideOn, { "Loot_Ceremony", "LootCeremony", "PanelStack", "Loot" }, nil, true); if not ok then log("[wide] error %s", tostring(err)) end
      else
        -- in a dungeon: the ladder recorder (ladder parts, ladder sensors, the heroes' ladder status checks)
        log("[wide] ladder recorder")
        local ok, err = pcall(wideOn, { "Ladder", "Physics_SC_Conditions_Sensor", "IsActorStatusSet_BP_Tuq_SC_Conditions_Actor" },
          { BP_Tuq_Physics_SC_Conditions_Sensor_C = "Ladder", IsActorStatusSet_BP_Tuq_SC_Conditions_Actor_C = "Ladder" }, true)
        if not ok then log("[wide] error %s", tostring(err)) end
      end
    else
      local ok, err = pcall(jcOn, JC_PATTERN); if not ok then log("[jc] error %s", tostring(err)) end
    end
  end)
end)
JC_PATTERN = "WIDE"   -- which state-machine checks Ctrl+F5 records (nil = the jump checks)
log("Ctrl+F5 = state-check recorder (on/off), now recording: %s", tostring(JC_PATTERN))
pcall(RegisterKeyBind, Key.HOME, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    if #jcHooks > 0 then
      for _, h in ipairs(jcHooks) do pcall(UnregisterHook, h.fn, h.pre, h.post) end
      log("[jc] recorder OFF"); jcHooks = {}
    else
      local ok, err = pcall(jcOn, "[Rr]eward"); if not ok then log("[jc] error %s", tostring(err)) end
    end
  end)
end)
log("Ctrl+Home = rewards-chest condition recorder (on/off)")

------------------------------------------------------------------------
-- Jump leak fix, at the source. Each hero's state machine leaves "LocoIdle" for "Jump_Start" when
-- its "Intent_Bool" condition (the jump intent) is true. On the leaked presses player 1's jump intent
-- is set by player 2's controller. So: when player 1's jump-transition intent check says yes but
-- player 1 isn't holding Space, answer no, and give the jump to player 2 instead.
------------------------------------------------------------------------
JUMP_INTENT_FIX = true
do
  local INTENT = "/Game/_Code/tuqCharacter/SC/Conditions/Tuq_Character_SC_Condition_Intent_Bool.Tuq_Character_SC_Condition_Intent_Bool_C:DoIsTrue"
  local logged = 0
  local function heroOf(pawn) return heroClassOf(pawn) end
  -- This check runs many times a frame. Building each condition's full name every time was slow and
  -- risky (a condition being cleaned up mid-frame can crash a name lookup), so check it's valid first and
  -- remember each condition's answer by the move it belongs to.
  local fullCache, cacheSize = {}, 0
  local function intentHook(ctx, ...)
    if not JUMP_INTENT_FIX then return end
    if JUMP_HOOK_SOLO_SKIP and DA_twoPlayers == false then return end   -- solo: no leak to fix
    local obj = ctx:get()
    local okV, valid = pcall(function() return obj ~= nil and obj:IsValid() end)
    if not (okV and valid) then return end
    -- Key on the transition this check belongs to (its outer) plus its own name. That outer name is
    -- unique per live move (e.g. "...Transition_To_Jump_Start_C_2147453338"); a memory address is not:
    -- in a fight objects are freed and new ones reuse the address, and an ability check was then
    -- mistaken for a cached jump check and blocked.
    local okI, id = pcall(function()
      local outer = obj:GetOuter()
      local on = (outer and outer:IsValid()) and outer:GetFName():ToString() or "?"
      return on .. ":" .. obj:GetFName():ToString()
    end)
    if not okI then return end
    local full = fullCache[id]
    if full == nil then
      local okN, fn = pcall(function() return obj:GetFullName() end)
      full = (okN and fn:find("Transition_To_Jump", 1, true)) and fn or false
      if cacheSize > 4000 then fullCache, cacheSize = {}, 0 end   -- keep it small across level loads
      fullCache[id] = full
      cacheSize = cacheSize + 1
    end
    if not full then return end                                     -- only the jump transitions
    local p1pc, p2pc = findPlayers()
    if not (p1pc and p2pc) then return end
    local ok1, a = pcall(function() return p1pc.Pawn end)
    local ok2, b = pcall(function() return p2pc.Pawn end)
    if not (ok1 and ok2 and a and b and a:IsValid() and b:IsValid()) then return end
    -- whose state machine is this? The condition lives in the hero's state-control asset, so go by hero type
    local h1, h2 = heroOf(a), heroOf(b)
    if not h1 or h1 == h2 then return end                           -- same hero type: can't tell, leave it
    local key = h1 == "Catti" and "Catti" or h1
    if not full:find("/" .. key, 1, true) and not full:find("_" .. key, 1, true) then return end
    local okK, down = pcall(function() return p1pc:IsInputKeyDown({ KeyName = FName("SpaceBar") }) end)
    if okK and down then return end                                  -- player 1 really is jumping
    -- 29 Dec (tester report): with player 1 on a CONTROLLER too, this blocked player 1's own jumps from
    -- walking (a dash first worked: that jump starts from another state). Player 1's own controller's
    -- jump button counts as a real jump too; only a jump with neither of player 1's jump keys held
    -- is the leak from player 2.
    local okG, padDown = pcall(function() return p1pc:IsInputKeyDown({ KeyName = FName("Gamepad_FaceButton_Bottom") }) end)
    if okG and padDown then return end
    if logged < 3 then
      logged = logged + 1
      local params = {}
      for i = 1, select("#", ...) do
        local p = select(i, ...)
        local okP, v = pcall(function() return p:get() end)
        params[#params + 1] = okP and (type(v) == "userdata" and (pcall(function() return v:GetFullName() end) and v:GetFullName() or "struct") or tostring(v)) or "?"
      end
      log("[jumpintent] blocking player 1's jump intent (%s) params: %s", full:match("Transition_To_Jump[%w_]*") or "?", table.concat(params, " | "))
    end
    -- (We can't see whether the game's own answer was yes, so we can't safely hand the press to
    -- player 2 from here: this check runs every frame. Player 1 only jumps with Space anyway.)
    return false
  end
  -- The jump check's class isn't loaded when the game starts, so keep trying until it is.
  local hooked = false
  local function tryIntentHook()
    if hooked then return true end
    local ok = pcall(RegisterHook, INTENT, intentHook)
    if ok then hooked = true; log("jump intent fix on (JUMP_INTENT_FIX)") end
    return hooked
  end
  if not tryIntentHook() then
    log("jump intent fix waiting for the game to load the jump check")
    LoopAsync(3000, function()
      if hooked then return true end
      ExecuteInGameThread(function() pcall(tryIntentHook) end)
      return false
    end)
  end
end

------------------------------------------------------------------------
-- Character-screen camera fix. Player 2's character screen is shown full screen through player 1's
-- view: the game points PLAYER 1's camera at player 2's showcase camera ("Camera_<Hero>_Attributes").
-- That part is intended. The bug is on close: the game resets player 2's camera but never player 1's,
-- so player 1's view stays stuck on the showcase. So when player 2's camera goes back to their hero
-- while player 1 is still on player 2's showcase, put player 1's view back on player 1's hero too.
------------------------------------------------------------------------
VIEW_FIX = true
do
  local guard, p1OnShowcase, pending = false, false, nil
  pcall(RegisterHook, "/Script/Engine.PlayerController:SetViewTargetWithBlend", function(ctx, target)
    if guard or not VIEW_FIX then return end
    pending = nil
    local okC, pc = pcall(function() return ctx:get() end)
    local okT, t = pcall(function() return target:get() end)
    if not (okC and okT and pc and t) then return end
    -- check validity before touching names: an invalid camera here crashed the game once
    local okV, valid = pcall(function() return pc:IsValid() and t:IsValid() end)
    if not (okV and valid) then return end
    local p1pc, p2pc = findPlayers()
    if not (p1pc and p2pc) then return end
    local ok1, a = pcall(function() return p1pc.Pawn end)
    local ok2, b = pcall(function() return p2pc.Pawn end)
    if not (ok1 and ok2 and a and b and a:IsValid() and b:IsValid()) then return end
    local tname = nameOf(t)
    if nameOf(pc) == nameOf(p1pc) then
      local h1, h2 = heroClassOf(a), heroClassOf(b)
      local charScreen = tname:find("_Attributes", 1, true) ~= nil and h2 ~= nil and h1 ~= h2 and tname:find(h2, 1, true) ~= nil
      -- other player 2 menus with a 3D scene (merchant ...) also borrow player 1's camera
      local p2Menu = DA_menuOwner == 2 and tname ~= nameOf(a)
      if tname == nameOf(a) then p1OnShowcase = false
      elseif charScreen or p2Menu then
        p1OnShowcase = true
        log("[viewfix] player 1's camera borrowed for player 2's menu (%s)", tname)
      end
    elseif nameOf(pc) == nameOf(p2pc) and p1OnShowcase and tname == nameOf(b) then
      pending = { p1pc = p1pc, a = a }     -- player 2's screen is closing
    end
  end, function()
    if guard or not pending then return end
    local p = pending
    pending, p1OnShowcase = nil, false
    guard = true
    pcall(function() p.p1pc:SetViewTargetWithBlend(p.a, 0.2, 0, 0, false) end)
    guard = false
    log("[viewfix] player 2 closed their menu - put player 1's view back on player 1")
  end)
  log("character-screen camera fix on (VIEW_FIX)")
end

------------------------------------------------------------------------
-- Ctrl+F1: character-screen report (read-only). Open player 2's character screen, then press it.
-- Lists the visible menu widgets, who owns each one, and every hero they point at, to find where
-- the screen picks up player 1's stats.
------------------------------------------------------------------------
local function widgetHeroRefs(w)
  local refs = {}
  local okC, cls = pcall(function() return w:GetClass() end)
  while okC and cls and cls:IsValid() do
    local cname = cls:GetFName():ToString()
    if cname == "UserWidget" or cname == "Widget" or cname == "Object" then break end
    pcall(function()
      cls:ForEachProperty(function(p)
        local pcls = ""
        pcall(function() pcls = p:GetClass():GetFName():ToString() end)
        if pcls == "ObjectProperty" or pcls == "WeakObjectProperty" then
          local pname = p:GetFName():ToString()
          local okV, v = pcall(function() return w[pname] end)
          if okV and v then
            pcall(function() if v.Get then v = v:Get() end end)
            local okN, n = pcall(function() return v:GetFullName() end)
            if okN and n and (n:find("Character_Player") or n:find("PlayerController") or n:find("PlayerState")) then
              refs[#refs + 1] = pname .. "=" .. (n:match("([^%.]+)$") or n)
            end
          end
        end
      end)
    end)
    local okS, sup = pcall(function() return cls:GetSuperStruct() end)
    cls = okS and sup or nil
  end
  return refs
end
RegisterKeyBind(Key.F1, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    log("Ctrl+F1: character-screen report")
    local n = 0
    for _, w in pairs(FindAllOf("UserWidget") or {}) do
      if w:IsValid() then
        local okV, vis = pcall(function() return w:IsVisible() end)
        local nm = nameOf(w)
        local okF, full = pcall(function() return w:GetFullName() end)
        local interesting = okF and (full:find("PanelStack", 1, true) or nm:find("Attribute") or nm:find("Stat")
          or nm:find("Character") or nm:find("Equip") or nm:find("Inventory"))
        if okV and vis and interesting and not nm:find("HUD", 1, true) and not full:find("Default__", 1, true) then
          n = n + 1
          local okO, owner = pcall(function() return w:GetOwningPlayer() end)
          local refs = widgetHeroRefs(w)
          log("[stats] widget %s (owner %s) %s", (full:match("[^%s]+$") or nm):gsub("^/Engine/Transient%.", ""), (okO and owner and owner:IsValid()) and nameOf(owner) or "none",
              #refs > 0 and table.concat(refs, ", ") or "")
        end
      end
    end
    log("[stats] %d widgets on screen", n)
  end)
end)
log("Ctrl+F1 = character-screen report (read-only)")

------------------------------------------------------------------------
-- Ctrl+F4: rewards-chest report (read-only). Player 2's press never gets the chest as an interact
-- focus, while the merchant works. Dump the chest actors, their interact parts and each hero's
-- interact parts, to find what limits the chest to player 1.
------------------------------------------------------------------------
local function interactApiReport()
  -- every native (/Script/) class about interacting, with each function's parameters
  local n = 0
  for _, c in pairs(FindAllOf("Class") or {}) do
    local okF, full = pcall(function() return c:GetFullName() end)
    if okF and full:find("/Script/", 1, true) and full:find("Interact", 1, true) then
      n = n + 1
      local fns = {}
      pcall(function()
        c:ForEachFunction(function(f)
          fns[#fns + 1] = f:GetFName():ToString() .. "(" .. describeFn(f) .. ")"
        end)
      end)
      log("[iapi] %s", full)
      for _, d in ipairs(fns) do log("[iapi]    %s", d:sub(1, 600)) end
    end
  end
  log("[iapi] %d interact classes", n)
end

local function receiverReport()
  -- each interactable's owner-player setting (read-only)
  local n = 0
  for _, r in pairs(FindAllOf("Tuq_Gameplay_ECS_Interact_Receiver_UE") or {}) do
    local actorName, owner = "?", "?"
    pcall(function()
      local prm = r._Params
      owner = tostring(prm._OwnerPlayerIndex)
      local okW, a = pcall(function() return prm._Actor:Get() end)
      if okW and a and a:IsValid() then actorName = a:GetFName():ToString() end
    end)
    if actorName == "?" then
      pcall(function()
        local o, d = r, 0
        while o and o:IsValid() and d < 6 do
          local nm = o:GetFName():ToString()
          if not nm:find("^Tuq_") then actorName = "(outer) " .. nm; break end
          o = o:GetOuter(); d = d + 1
        end
      end)
    end
    n = n + 1
    if actorName:find("Loot") or actorName:find("Merchant") or actorName:find("Vendor") or n <= 40 then
      log("[recv] %s owner=%s (%s)", actorName, owner, r:GetFName():ToString())
    end
  end
  log("[recv] %d interact receivers", n)
end

local function showVal(label, v, depth)
  depth = depth or 0
  local t = type(v)
  if t ~= "table" then log("[istate] %s%s = %s", string.rep("  ", depth), label, valueText(v)); return end
  log("[istate] %s%s:", string.rep("  ", depth), label)
  if depth > 3 then return end
  for k, x in pairs(v) do showVal(tostring(k), x, depth + 1) end
end

local function interactStateReport()
  -- ask the game's own getters (read-only): the chest's interact state, and each hero's focus
  local chest
  for _, r in pairs(FindAllOf("Tuq_Gameplay_ECS_Interact_Receiver_UE") or {}) do
    local ok = pcall(function()
      local a = r._Params._Actor:Get()
      if a and a:IsValid() and a:GetFName():ToString():find("Loot_Ceremony", 1, true) then chest = r end
    end)
  end
  if chest then
    local ok, v = pcall(function() return chest:Get() end)
    log("[istate] chest receiver Get() ok=%s type=%s", tostring(ok), type(v))
    if ok then showVal("chest", v) end
    local ok2, v2 = pcall(function() return chest:GetAction(1) end)
    log("[istate] chest GetAction(1) ok=%s type=%s", tostring(ok2), type(v2))
    if ok2 then showVal("chest action 1", v2) end
    -- the receiver's fields straight from memory as well
    pcall(function()
      local cur = chest._Current
      log("[istate] chest _Current present: %s", tostring(cur ~= nil))
    end)
  else
    log("[istate] chest receiver not found")
  end
  local p1pc, p2pc = findPlayers()
  for i, pc in ipairs({ p1pc, p2pc }) do
    local okP, pawn = pcall(function() return pc.Pawn end)
    if okP and pawn and pawn:IsValid() then
      for _, comp in pairs(FindAllOf("Tuq_Gameplay_ECS_Interact_UE") or {}) do
        local mine = false
        pcall(function() local a = comp._Params._Actor:Get(); mine = a and a:IsValid() and a:GetFName():ToString() == pawn:GetFName():ToString() end)
        if mine then
          for _, g in ipairs({ "Get_CurrentState", "Get_CurrentFocusedActionType", "Get_CurrentFocusedActionCondition", "HasPendingRequests" }) do
            local okG, gv = pcall(function() return comp[g](comp) end)
            log("[istate] player %d %s -> ok=%s %s", i, g, tostring(okG), okG and valueText(gv) or tostring(gv))
          end
          local okF, fv = pcall(function() return comp:Get_CurrentFocused() end)
          log("[istate] player %d Get_CurrentFocused ok=%s type=%s", i, tostring(okF), type(fv))
          if okF then
            showVal("player " .. i .. " focused", fv)
          end
        end
      end
    end
  end
end

local function chestReport()
  pcall(interactStateReport)
  if true then return end
  pcall(receiverReport)
  pcall(interactApiReport)
  local chests = {}
  for _, cn in ipairs({ "Loot_Ceremony_C", "BP_Loot_Ceremony_Chest_Base_C" }) do
    for _, a in pairs(FindAllOf(cn) or {}) do
      if a:IsValid() then chests[#chests + 1] = a end
    end
  end
  log("[chest] %d chest actors", #chests)
  local owners = {}
  for _, a in ipairs(chests) do owners[a:GetFName():ToString()] = "chest" end
  local p1pc, p2pc = findPlayers()
  for i, pc in ipairs({ p1pc, p2pc }) do
    local okP, pawn = pcall(function() return pc.Pawn end)
    if okP and pawn and pawn:IsValid() then owners[pawn:GetFName():ToString()] = "player " .. i end
  end
  -- the chest's interact settings live in struct fields; open them up (field names + values)
  local function dumpStructValue(v, st, indent, depth)
    if depth > 4 or not st then return end
    pcall(function()
      st:ForEachProperty(function(p)
        local pn = p:GetFName():ToString()
        local pc = "?"
        pcall(function() pc = p:GetClass():GetFName():ToString() end)
        local okV, fv = pcall(function() return v[pn] end)
        local txt = okV and valueText(fv) or "?"
        if okV and pc == "ArrayProperty" then
          local items = {}
          pcall(function()
            fv:ForEach(function(i, e)
              local ev = e:get()
              local d = valueText(ev)
              -- array of structs: show their fields too
              pcall(function()
                local inner = p:GetInner()
                if inner:GetClass():GetFName():ToString() == "StructProperty" then
                  local parts = {}
                  inner:GetStruct():ForEachProperty(function(q)
                    local qn = q:GetFName():ToString()
                    local okQ, qv = pcall(function() return ev[qn] end)
                    parts[#parts + 1] = qn .. "=" .. (okQ and valueText(qv) or "?")
                  end)
                  d = "{" .. table.concat(parts, ", ") .. "}"
                end
              end)
              items[#items + 1] = d
            end)
          end)
          txt = string.format("[%d] %s", #items, table.concat(items, " | "))
        end
        log("[chest] %s%s (%s) = %s", indent, pn, pc, txt)
        if pc == "StructProperty" and okV then
          local okS, sub = pcall(function() return p:GetStruct() end)
          if okS and sub then dumpStructValue(fv, sub, indent .. "  ", depth + 1) end
        end
      end)
    end)
  end
  local a = chests[1]
  if a then
    dumpFields(a, "chest actor", "action")
    local cls = a:GetClass()
    while cls and cls:IsValid() do
      pcall(function()
        cls:ForEachProperty(function(p)
          local pn = p:GetFName():ToString()
          if pn == "Action A" or pn == "Properties" or pn == "_Params_Setup" then
            local okV, v = pcall(function() return a[pn] end)
            log("[chest] struct %s:", pn)
            if okV then dumpStructValue(v, p:GetStruct(), "  ", 1) end
          end
        end)
      end)
      local okS, sup = pcall(function() return cls:GetSuperStruct() end)
      cls = okS and sup or nil
    end
  end
  -- the chest's state-machine services and conditions (what turns interacting on, and for whom)
  for _, b in ipairs({ "Tuq_SC_StateControl_Service_UE", "Tuq_SC_StateControl_Condition_UE" }) do
    local shownS = 0
    for _, o in pairs(FindAllOf(b) or {}) do
      local okI, iname = pcall(function() return o:GetFullName() end)
      if okI and iname:find("Loot_Ceremony", 1, true) then
        shownS = shownS + 1
        if shownS <= 25 then dumpFields(o, "chest SC " .. b) end
      end
    end
    log("[chest] %s: %d parts", b, shownS)
  end
  -- each hero's interact services (what the hero is focused on and why it won't send a request)
  local shownI, seenComp = 0, {}
  for _, cn in ipairs({ "Tuq_Character_SC_Service_Interact_BP_C" }) do
    for _, o in pairs(FindAllOf(cn) or {}) do
      local okI, iname = pcall(function() return o:GetFullName() end)
      if okI and iname:find("LocoIdle", 1, true) and cn == "Tuq_Character_SC_Service_Interact_BP_C" then
        -- the hero's interact component holds what it's focused on: dump it in depth, once per hero
        local okC, comp = pcall(function() return o.InteractComponent end)
        if okC and comp and comp:IsValid() then
          local cname = comp:GetFName():ToString()
          if not seenComp[cname] then
            seenComp[cname] = true
            local okA, actor = pcall(function() return o.Actor end)
            log("[chest] ==== interact component %s of %s", cname, (okA and actor and actor:IsValid()) and actor:GetFName():ToString() or "?")
            local c2 = comp:GetClass()
            while c2 and c2:IsValid() do
              local n2 = c2:GetFName():ToString()
              if n2 == "ActorComponent" or n2 == "Object" then break end
              log("[chest]  class %s", n2)
              dumpStructValue(comp, c2, "    ", 1)
              local okS, sup = pcall(function() return c2:GetSuperStruct() end)
              c2 = okS and sup or nil
            end
          end
        end
      end
    end
  end
  if true then log("[chest] report done"); return end
  -- every component that belongs to a chest or a hero and is about interacting
  local n = 0
  for _, c in pairs(FindAllOf("ActorComponent") or {}) do
    local okO, outer = pcall(function() return c:GetOuter() end)
    local oname = okO and outer and outer:IsValid() and outer:GetFName():ToString() or nil
    local who = oname and owners[oname]
    if who then
      local cname = "?"
      pcall(function() cname = c:GetClass():GetFName():ToString() end)
      if cname:find("Interact") or cname:find("Loot") or who == "chest" then
        n = n + 1
        if n <= 30 then dumpFields(c, who .. " component " .. cname) end
      end
    end
  end
  log("[chest] report done (%d components)", n)
end
-- (the read-only chest report, chestReport, is no longer on a key; Ctrl+F4 runs the chest test)


------------------------------------------------------------------------
-- Ctrl+F10: rewards-chest test for player 2 (manual, test only).
-- Finding: the chest's interact receiver only carries its "Open Loot Chest" action (type 1) while the
-- game thinks someone has loot, and it only checks player 1. With player 1's loot empty the action list
-- is empty, so nobody can focus or use the chest. The chest's own "player has loot" check runs on the
-- player who pressed. Test: while player 1's action list is empty and player 2 stands at the chest,
-- add the action the same way the game does, with the chest's own action settings. Saves are backed up
-- first. Press again to take the action back off.
------------------------------------------------------------------------
local chestTest = { added = false, hooks = {} }
local function chestFind()
  for _, r in pairs(FindAllOf("Tuq_Gameplay_ECS_Interact_Receiver_UE") or {}) do
    local a
    pcall(function() a = r._Params._Actor:Get() end)
    if a and a:IsValid() and a:GetFName():ToString():find("Loot_Ceremony", 1, true) then return r, a end
  end
end
local function chestActionCount(r)
  local n = -1
  pcall(function()
    local cur = r:Get()
    n = 0
    for _ in pairs(cur._Actions or {}) do n = n + 1 end
  end)
  return n
end
-- The chest's menu piece (Interact_ShowUIPanel) listens on the hero who walked up for
-- SensorInteract/Activated to become Set; player 2's press never sets it. Set it ourselves.
local SI_GROUP = "/Game/_Code/tuqCharacter/Player/ECS/Labels/ActorStatus/Group/SensorInteract_LB_Tuq_Character_Player_ECS_Labels_ActorStatus_Group.SensorInteract_LB_Tuq_Character_Player_ECS_Labels_ActorStatus_Group"
local SI_ACTIVATED = "/Game/_Code/tuqCharacter/Player/ECS/Labels/ActorStatus/Status/Activated_LB_Tuq_Character_Player_ECS_Labels_ActorStatus_Status.Activated_LB_Tuq_Character_Player_ECS_Labels_ActorStatus_Status"
local function statusCompOf(pawn)
  local want = pawn:GetFName():ToString()
  for _, c in pairs(FindAllOf("Tuq_ECS_Defaults_ActorStatus_UE") or {}) do
    local hit = false
    pcall(function()
      local o, d = c, 0
      while o and o:IsValid() and d < 5 do
        if o:GetFName():ToString() == want then hit = true; break end
        o = o:GetOuter(); d = d + 1
      end
    end)
    if hit then return c end
  end
end
local function setSensorInteract(pawn, value)     -- value 1 = Set, 2 = NotSet
  local comp = statusCompOf(pawn)
  if not comp then log("[chesttest] no status component on %s", pawn:GetFName():ToString()); return false end
  local g, st = StaticFindObject(SI_GROUP), StaticFindObject(SI_ACTIVATED)
  if not (g and g:IsValid() and st and st:IsValid()) then log("[chesttest] SensorInteract labels not found"); return false end
  local ok, err = pcall(function()
    comp:Request_SetOrChangeStatus({ _Handle = { _GroupLabel = g, _StatusLabel = st }, _Status = value }, pawn)
  end)
  log("[chesttest] SensorInteract/Activated = %d on %s -> %s", value, pawn:GetFName():ToString(), ok and "ok" or tostring(err))
  return ok
end
local lastP2Request = 0
DA_chestMenuFix = true
-- The menu piece can't find player 2's controller or menu stack (the game's player registry only has
-- player 1), so hand them over before it reacts.
-- The real open (recorded from player 1): after OnSensorInteract the chest calls
-- W_PanelStack_Handler_Tuq_UI_ECS_C:Add({_Actor = hero}, ShowUIPanel._PanelHandle). For player 2 the chest
-- gives up before that call, so make it ourselves.
DA_chestOpenPanel = true
local panelAddSeen = 0
local function listHandlers()
  local out = {}
  for _, h in pairs(DA_findCached("W_PanelStack_Handler_Tuq_UI_ECS_C") or {}) do
    if h:IsValid() then
      local owner = "?"
      pcall(function() owner = h:GetOwningPlayer():GetFName():ToString() end)
      out[#out + 1] = { h = h, owner = owner }
      log("[chesttest] menu handler %s owned by %s", h:GetFName():ToString(), owner)
    end
  end
  return out
end
local function openLootPanelForP2(pawn2)
  if os.clock() - panelAddSeen < 1.0 then log("[chesttest] the game opened a panel itself; not adding"); return end
  local _, p2pc = findPlayers()
  local p2name = p2pc and p2pc:GetFName():ToString() or "?"
  local handlers = listHandlers()
  local target
  for _, e in ipairs(handlers) do if e.owner == p2name then target = e.h end end
  if not target and #handlers > 0 then
    target = handlers[1].h
    log("[chesttest] no handler owned by player 2; using %s", target:GetFName():ToString())
  end
  if not target then log("[chesttest] no menu handler found"); return end
  local label, layer
  for _, o in pairs(FindAllOf("Interact_ShowUIPanel_BP_Tuq_Device_Loot_Ceremony_SC_Property_C") or {}) do
    local live = false
    pcall(function() live = o._Actor ~= nil and o._Actor:IsValid() end)
    if live then
      pcall(function() label = o._PanelHandle._Label; layer = o._PanelHandle._Layer end)
    end
  end
  if not (label and label:IsValid()) then log("[chesttest] chest panel handle not found"); return end
  log("[chesttest] step A: Add(%s, %s layer %s) on %s", pawn2:GetFName():ToString(), label:GetFName():ToString(), tostring(layer), target:GetFName():ToString())
  local ok, err = pcall(function() target:Add({ _Actor = pawn2 }, { _Label = label, _Layer = layer }) end)
  log("[chesttest] step B: Add returned -> %s", ok and "ok" or tostring(err))
end
local function primeMenuForP2()
  local _, p2pc = findPlayers()
  if not (p2pc and p2pc:IsValid()) then return end
  local pcName = p2pc:GetFName():ToString()
  local pawnName = ""
  pcall(function() pawnName = p2pc.Pawn:GetFName():ToString() end)
  local stack
  -- list every menu stack and where it lives; take the one under player 2's controller or hero
  for _, ps in pairs(FindAllOf("Tuq_UI_ECS_PanelStack_UE") or {}) do
    local chain = {}
    pcall(function()
      local o, d = ps, 0
      while o and o:IsValid() and d < 6 do
        local n = o:GetFName():ToString()
        chain[#chain + 1] = n
        if not stack and (n == pcName or (pawnName ~= "" and n == pawnName)) then stack = ps end
        o = o:GetOuter(); d = d + 1
      end
    end)
    local cls = "?"
    pcall(function() cls = ps:GetClass():GetFName():ToString() end)
    log("[chesttest] menu stack %s: %s", cls, table.concat(chain, " < "))
    if not stack then stack = ps end      -- there's only one, shared (on the game state)
  end
  for _, o in pairs(FindAllOf("Interact_ShowUIPanel_BP_Tuq_Device_Loot_Ceremony_SC_Property_C") or {}) do
    local live = false
    pcall(function() live = o._Actor ~= nil and o._Actor:IsValid() end)
    if live then
      local ok1 = pcall(function() o.PlayerController = p2pc end)
      local ok2 = stack and pcall(function() o.PanelStackComp = stack end)
      log("[chesttest] primed the menu piece: controller %s (%s), menu stack %s (%s)",
        pcName, ok1 and "ok" or "failed", stack and stack:GetFName():ToString() or "not found", ok2 and "ok" or "failed")
    end
  end
end
local function chestWatchOn()
  if #chestTest.hooks > 0 then return end
  for _, fn in ipairs({
    "/Game/_QuestDesign/Ingredients/_Global_SC_Ingredients/Loot_Ceremony/Base/SC_ChestOpening/Conditions/PlayerHasLoot_BP_Tuq_Device_Loot_Ceremony_SC_Condition.PlayerHasLoot_BP_Tuq_Device_Loot_Ceremony_SC_Condition_C:OnAction",
    "/Game/_Code/tuqGameplay/SC/Conditions/Tuq_Gameplay_SC_Condition_InteractReceiver_OnAction_BP.Tuq_Gameplay_SC_Condition_InteractReceiver_OnAction_BP_C:OnAction",
    "/Game/_Code/tuqCharacter/SC/Service/Tuq_Character_SC_Service_Interact_BP.Tuq_Character_SC_Service_Interact_BP_C:DoRequestAction",
  }) do
    local short = fn:match(":(.+)$") or fn
    local who = fn:find("PlayerHasLoot", 1, true) and "PlayerHasLoot" or (fn:find("Character_SC_Service", 1, true) and "hero request" or "receiver OnAction")
    local ok, pre, post = pcall(RegisterHook, fn, function(ctx)
      local inst = "?"
      pcall(function()
        local o, d = ctx:get(), 0
        while o and o:IsValid() and d < 8 do
          local n = o:GetFName():ToString()
          if n:find("Drizzt") or n:find("Auralla") or n:find("Wulfgar") or n:find("Bruenor") or n:find("Catti") or n:find("Loot") or n:find("Merchant") then inst = n; break end
          o = o:GetOuter(); d = d + 1
        end
      end)
      log("[chesttest] %s %s (%s)", who, short, inst)
      if who == "hero request" then
        -- the request's instance name carries the hero type (LocoIdle_..._Auralla_...); match player 2's
        local _, p2pc = findPlayers()
        local cls = ""
        pcall(function() cls = p2pc.Pawn:GetClass():GetFName():ToString() end)
        for _, h in ipairs({ "Drizzt", "Auralla", "Wulfgar", "Bruenor", "Catti" }) do
          if cls:find(h, 1, true) and inst:find(h, 1, true) then lastP2Request = os.clock() end
        end
      end
      if who == "receiver OnAction" and os.clock() - lastP2Request < 1.0 and DA_chestMenuFix and not DA_interactTraceOnly
        and os.clock() - (DA_lastMenuPulse or 0) > 2.0 then
        lastP2Request = 0
        DA_lastMenuPulse = os.clock()
        ExecuteWithDelay(100, function() ExecuteInGameThread(function()
          local _, p2pc = findPlayers()
          local pawn2; pcall(function() pawn2 = p2pc.Pawn end)
          if pawn2 and pawn2:IsValid() then pcall(primeMenuForP2) end
          if pawn2 and pawn2:IsValid() and setSensorInteract(pawn2, 1) then
            ExecuteWithDelay(600, function() ExecuteInGameThread(function()
              if DA_chestOpenPanel and pawn2:IsValid() then
                local okO, errO = pcall(openLootPanelForP2, pawn2)
                if not okO then log("[chesttest] open panel error %s", tostring(errO)) end
              end
            end) end)
            ExecuteWithDelay(1500, function() ExecuteInGameThread(function()
              log("[chesttest] report start")
              if lootPropsReport then pcall(lootPropsReport, "after menu signal") end
              log("[chesttest] report end")
            end) end)
            ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
              if pawn2:IsValid() then setSensorInteract(pawn2, 2) end
            end) end)
          end
        end) end)
      end
    end)
    if ok then chestTest.hooks[#chestTest.hooks + 1] = { fn = fn, pre = pre, post = post } end
  end
  -- which hero the player-tracking piece decides is "the instigator" (out parameter, read after the call)
  local tpFn = "/Game/_QuestDesign/Ingredients/_Global_SC_Ingredients/Loot_Ceremony/Base/SC/Properties/Interact_TrackPlayers_BP_Tuq_Device_Loot_Ceremony_SC_Property.Interact_TrackPlayers_BP_Tuq_Device_Loot_Ceremony_SC_Property_C:GetInstigator"
  local okT, preT, postT = pcall(RegisterHook, tpFn, function(ctx, inst)
    log("[chesttest] TrackPlayers GetInstigator called")
  end, function(ctx, inst)
    local n = "?"
    pcall(function() local v = inst:get(); n = (v and v:IsValid()) and v:GetFName():ToString() or "nil" end)
    log("[chesttest] TrackPlayers GetInstigator -> %s", n)
  end)
  log("[chesttest] GetInstigator probe -> %s", okT and "ok" or tostring(preT))
  if okT then chestTest.hooks[#chestTest.hooks + 1] = { fn = tpFn, pre = preT, post = postT } end
  -- the menu piece's "someone is in the menu" step, and the tracking piece's status step
  for _, f in ipairs({
    "/Game/_QuestDesign/Ingredients/_Global_SC_Ingredients/Loot_Ceremony/Base/SC/Properties/Interact_ShowUIPanel_BP_Tuq_Device_Loot_Ceremony_SC_Property.Interact_ShowUIPanel_BP_Tuq_Device_Loot_Ceremony_SC_Property_C:OnSensorInteract",
    "/Game/_QuestDesign/Ingredients/_Global_SC_Ingredients/Loot_Ceremony/Base/SC/Properties/Interact_TrackPlayers_BP_Tuq_Device_Loot_Ceremony_SC_Property.Interact_TrackPlayers_BP_Tuq_Device_Loot_Ceremony_SC_Property_C:OnActorStatusChanged",
  }) do
    local okF, preF, postF = pcall(RegisterHook, f, function(ctx)
      log("[chesttest] %s fired", f:match(":(.+)$"))
      if f:find(":OnSensorInteract", 1, true) and DA_chestP2Exp then DA_chestP2ExpCheck() end
    end)
    if okF then chestTest.hooks[#chestTest.hooks + 1] = { fn = f, pre = preF, post = postF } end
  end
  -- who gets which status, and who listens for which status (the menu waits on a status change)
  local function ownerOf(ctx)
    local who = "?"
    pcall(function()
      local o, d = ctx:get(), 0
      while o and o:IsValid() and d < 6 do
        local n = o:GetFName():ToString()
        if n:find("Drizzt") or n:find("Auralla") or n:find("Wulfgar") or n:find("Bruenor") or n:find("Catti") or n:find("Loot") then who = n; break end
        o = o:GetOuter(); d = d + 1
      end
    end)
    return who
  end
  local function labelOf(h)
    local g, st = "?", "?"
    pcall(function() g = h._GroupLabel:GetFName():ToString() end)
    pcall(function() st = h._StatusLabel:GetFName():ToString() end)
    return g .. "/" .. st
  end
  local statusFns = {
    { "/Script/tuqECS.Tuq_ECS_Defaults_ActorStatus_UE:Request_SetOrChangeStatus", function(ctx, req)
        local who = ownerOf(ctx); if who == "?" then return end
        local lab, stv = "?", "?"
        pcall(function() local r = req:get(); lab = labelOf(r._Handle); stv = tostring(r._Status) end)
        log("[chesttest] status SET on %s: %s = %s", who, lab, stv)
      end },
    { "/Script/tuqECS.Tuq_ECS_Defaults_ActorStatus_UE:Bind_OnSpecificStatusChanged", function(ctx, h)
        local who = ownerOf(ctx); if who == "?" then return end
        local lab = "?"
        pcall(function() lab = labelOf(h:get()) end)
        log("[chesttest] status LISTEN on %s: %s", who, lab)
      end },
    { "/Script/tuqECS.Tuq_ECS_Defaults_ActorStatus_UE:Unbind_OnSpecificStatusChanged", function(ctx, h)
        local who = ownerOf(ctx); if who == "?" then return end
        local lab = "?"
        pcall(function() lab = labelOf(h:get()) end)
        log("[chesttest] status UNLISTEN on %s: %s", who, lab)
      end },
  }
  for _, e in ipairs(statusFns) do
    local okS, preS, postS = pcall(RegisterHook, e[1], e[2])
    log("[chesttest] status probe %s -> %s", e[1]:match(":(.+)$"), okS and "ok" or tostring(preS))
    if okS then chestTest.hooks[#chestTest.hooks + 1] = { fn = e[1], pre = preS, post = postS } end
  end
  do
    local fA = "/Game/_Code/tuqUI/ECS/PanelStack/Widgets/W_PanelStack_Handler_Tuq_UI_ECS.W_PanelStack_Handler_Tuq_UI_ECS_C:Add"
    local okA, preA, postA = pcall(RegisterHook, fA, function(ctx)
      panelAddSeen = os.clock()
      local who = "?"
      pcall(function() who = ctx:get():GetOwningPlayer():GetFName():ToString() end)
      log("[chesttest] menu handler Add called (handler owned by %s)", who)
    end)
    log("[chesttest] handler Add probe -> %s", okA and "ok" or tostring(preA))
    if okA then chestTest.hooks[#chestTest.hooks + 1] = { fn = fA, pre = preA, post = postA } end
  end
  log("[chesttest] watching chest presses (%d hooks)", #chestTest.hooks)
end
function DA_endChestTest(why)
  if #chestTest.hooks == 0 and not DA_chestTestActive and not chestTest.added then return end
  for _, h in ipairs(chestTest.hooks) do pcall(UnregisterHook, h.fn, h.pre, h.post) end
  chestTest.hooks = {}
  chestTest.added = false
  DA_chestTestActive = false
  log("[chesttest] test switched off (%s)", why)
end
local function chestTestRun()
  local r, chest = chestFind()
  if not r then log("[chesttest] chest not found (are you in camp?)"); return end
  if chestTest.added then
    local ok, err = pcall(function() r:RequestRemoveAction({ _ActionType = 1 }) end)
    chestTest.added = false
    DA_chestTestActive = false
    log("[chesttest] took the open action back off the chest -> %s", ok and "ok" or tostring(err))
    ExecuteWithDelay(300, function() ExecuteInGameThread(function() log("[chesttest] chest actions now %d", chestActionCount(r)) end) end)
    return
  end
  chestWatchOn()
  local count = chestActionCount(r)
  if count ~= 0 then
    log("[chesttest] chest already has %d action(s) (player 1 has loot, or a leftover test action); not adding. Ctrl+Shift+F4 removes it.", count)
    return
  end
  local p1pc, p2pc = findPlayers()
  local pawn2
  pcall(function() pawn2 = p2pc.Pawn end)
  if not (pawn2 and pawn2:IsValid()) then log("[chesttest] no player 2 hero"); return end
  local dist = 1e9
  pcall(function()
    local a, b = pawn2:K2_GetActorLocation(), chest:K2_GetActorLocation()
    dist = math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
  end)
  if dist > 600 then log("[chesttest] player 2 is %.0f away from the chest; stand next to it first", dist); return end
  -- back up the saves first (opening the chest hands out rewards and saves)
  local la = os.getenv("LOCALAPPDATA")
  if la then
    local src, dst = la .. "\\CotH\\Saved\\SaveGames", la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeChestTest"
    local rc = DA_copyTree(src, dst)
    log("[chesttest] backup -> %s (%s)", dst, tostring(rc))
  end
  chestWatchOn()
  local radius = 250.0
  -- reach: at least 350, and always enough to cover where player 2 is standing now
  radius = math.max(350.0, dist + 100.0)
  -- Plain values only. Passing the chest's own settings block (it holds a class reference and a list)
  -- crashed the game, so every field here is a number, bool or name; anything left out stays zero.
  local req = { _Action = {
    _ActionType = 1,
    _Radius = radius,
    _RelativeLocation = { X = 0.0, Y = 0.0, Z = 0.0 },
    -- an all-zero transform (rotation 0,0,0,0) is not a valid rotation; the game lagged badly with it
    _InstigatorTargetTransform = {
      Rotation = { X = 0.0, Y = 0.0, Z = 0.0, W = 1.0 },
      Translation = { X = 0.0, Y = 0.0, Z = 0.0 },
      Scale3D = { X = 1.0, Y = 1.0, Z = 1.0 },
    },
    _Info = {
      _IsEnabled = true,
      _DisplayName = { _ValueName = FName("Open Loot Chest") },
      _Condition = 0,
      _ShouldHold = false,
      _HoldDuration = 1.8,
      _ShouldMoveInstigatorToTarget = false,
      _ShouldRequestMove = false,
    },
  } }
  log("[chesttest] step 1: calling RequestAddAction (plain values, radius %.0f)", radius)
  local ok, err = pcall(function() r:RequestAddAction(req) end)
  log("[chesttest] step 2: RequestAddAction returned -> %s", ok and "ok" or tostring(err))
  DA_chestTestActive = ok
  log("[chesttest] added the open action for player 2 (distance %.0f, radius %.0f) -> %s", dist, radius, ok and "ok" or tostring(err))
  if ok then chestTest.added = true end
  ExecuteWithDelay(300, function() ExecuteInGameThread(function()
    log("[chesttest] chest actions now %d. Zoe: press interact at the chest now.", chestActionCount(r))
  end) end)
end
RegisterKeyBind(Key.F4, {ModifierKey.CONTROL}, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(chestTestRun); if not ok then log("[chesttest] error %s", tostring(err)) end
  end)
end)
RegisterKeyBind(Key.F4, {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
  ExecuteInGameThread(function()
    local r = chestFind()
    if not r then log("[chesttest] chest not found"); return end
    local ok, err = pcall(function() r:RequestRemoveAction({ _ActionType = 1 }) end)
    chestTest.added = false
    DA_chestTestActive = false
    log("[chesttest] Ctrl+Shift+F4: removed the chest's open action -> %s", ok and "ok" or tostring(err))
  end)
end)
log("Ctrl+F4 = rewards-chest test for player 2 (press again to undo); Ctrl+Shift+F4 = remove the chest's open action")

-- 16 Dec 20:41, chest experiment for player 2 (approved for a test). The trace showed the chest's menu
-- piece records player 2 as the one pressing, then stops before opening the loot menu (for player 1 it
-- calls the menu handler's Add with the hero and the chest's panel). With the experiment armed
-- (Ctrl+Shift+H), when player 2 presses at the chest: wait a moment; if the game hasn't opened a menu
-- itself and the chest has recorded player 2's hero, back up the saves and make that same Add call for
-- her (openLootPanelForP2). Off by default; Ctrl+Shift+H again disarms it.
DA_chestP2Exp = false
DA_chestP2ExpAt = -100
function DA_chestP2ExpCheck()
  if os.clock() - DA_chestP2ExpAt < 4 then return end            -- the sensor fires several times per press
  ExecuteWithDelay(400, function() ExecuteInGameThread(function()
    if not DA_chestP2Exp or os.clock() - DA_chestP2ExpAt < 4 then return end
    local _, p2pc = DA_g4Pair("G4 chest experiment")
    local pawn2; pcall(function() pawn2 = p2pc.Pawn end)
    local okP = false; pcall(function() okP = pawn2 ~= nil and pawn2:IsValid() end)
    if not okP then return end
    -- did the chest record player 2 as the one pressing?
    local inst
    for _, o in pairs(FindAllOf("Interact_ShowUIPanel_BP_Tuq_Device_Loot_Ceremony_SC_Property_C") or {}) do
      pcall(function()
        if o._Actor ~= nil and o._Actor:IsValid() and o.CurrentInstigator ~= nil and o.CurrentInstigator:IsValid() then
          inst = o.CurrentInstigator:GetFullName()
        end
      end)
    end
    local p2name; pcall(function() p2name = pawn2:GetFullName() end)
    if inst ~= p2name then log("[chestexp] last press wasn't player 2's (chest has %s)", tostring(inst)); return end
    if os.clock() - panelAddSeen < 1.0 then log("[chestexp] the game opened a menu itself; leaving it"); return end
    DA_chestP2ExpAt = os.clock()
    local la = os.getenv("LOCALAPPDATA")
    if not la then log("[chestexp] no save folder - not opening without a backup"); return end
    local src, dst = la .. "\\CotH\\Saved\\SaveGames", la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeChestP2"
    local rc = DA_copyTree(src, dst)
    log("[chestexp] backup -> %s (%s)", dst, tostring(rc))
    if not tostring(rc):find("ok", 1, true) and not tostring(rc):find("robocopy", 1, true) then
      log("[chestexp] backup failed - not opening"); return
    end
    -- 20:53: the game never asks for player 2's loot menu itself (the earlier "game asked" reading came
    -- from this experiment's own call). With the handover armed, give player 2's controller the menu
    -- handler first, then ask: tests whether the handler discarded our earlier request because of its owner.
    if DA_chestOwnerSwapArmed and not DA_chestSwap then
      local h
      for _, x in pairs(DA_findCached("W_PanelStack_Handler_Tuq_UI_ECS_C") or {}) do h = x end
      local p1 = DA_localControllers()[1]
      local okS, errS = pcall(function() h:SetOwningPlayer(p2pc) end)
      log("[chestswap] menu handler now owned by player 2 -> %s", okS and "ok" or tostring(errS))
      if okS then
        DA_chestSwap = { at = os.clock(), p1Path = DA_pathOf(p1), handlerPath = DA_pathOf(h), shown = false }
        ExecuteWithDelay(5000, function() ExecuteInGameThread(function()
          if DA_chestSwap and not DA_chestSwap.shown then DA_chestSwapRestoreFn("the loot menu never showed") end
        end) end)
        ExecuteWithDelay(180000, function() ExecuteInGameThread(function()
          if DA_chestSwap then DA_chestSwapRestoreFn("3-minute limit") end
        end) end)
      end
    end
    log("[chestexp] opening the loot menu for player 2 (%s)", pawn2:GetFName():ToString())
    local okO, errO = pcall(openLootPanelForP2, pawn2)
    log("[chestexp] -> %s", okO and "called" or tostring(errO))
    ExecuteWithDelay(1500, function() ExecuteInGameThread(function()
      if lootPropsReport then pcall(lootPropsReport, "after chest experiment") end
    end) end)
  end) end)
end
-- 16 Dec 20:49, second chest experiment (approved): the recorder showed the game DOES ask the shared
-- menu handler to open the loot menu for player 2, and the handler throws it away once it has loaded
-- (CleanupLoadedPanel) instead of showing it (OnAdd, then focus to its owner). The handler is owned by
-- player 1's controller. So when the loot menu is requested for player 2's hero: back up the saves and
-- make player 2's controller the handler's owner while it loads and while she uses it; give it back
-- to player 1 when the menu is removed, or after 5 s if it never showed, or after 3 minutes at most.
-- Ctrl+Shift+H arms/disarms it (off by default). The first experiment (DA_chestP2Exp) is retired.
DA_chestOwnerSwapArmed = false
DA_chestSwap = nil      -- { at, p1Path, handlerPath, shown }
function DA_chestSwapRestoreFn(why)
  local sw = DA_chestSwap
  if not sw then return end
  DA_chestSwap = nil
  local h, p1 = DA_resolve(sw.handlerPath), DA_resolve(sw.p1Path)
  if not p1 then p1 = DA_localControllers()[1] end
  local ok, err = pcall(function() h:SetOwningPlayer(p1) end)
  log("[chestswap] menu handler given back to player 1 (%s) -> %s", why, ok and "ok" or tostring(err))
end
function DA_chestOwnerSwap(ctx, info)
  if DA_chestSwap then return end
  local h; pcall(function() h = ctx:get() end)
  local actor; pcall(function() actor = info:get()._Actor end)
  local okA = false; pcall(function() okA = actor ~= nil and actor:IsValid() end)
  if not okA then log("[chestswap] loot menu asked for, but no hero in the request"); return end
  local pcs = DA_g4Controllers("G4 chest swap", DA_localControllers())
  local p1, p2 = pcs[1], pcs[2]
  local p2pawn; pcall(function() p2pawn = p2.Pawn end)
  local same = false; pcall(function() same = p2pawn ~= nil and actor:GetFullName() == p2pawn:GetFullName() end)
  if not same then return end     -- player 1's own chest: leave the game alone
  local la = os.getenv("LOCALAPPDATA")
  if not la then log("[chestswap] no save folder - not swapping without a backup"); return end
  local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeChestP2"
  local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
  log("[chestswap] backup -> %s (%s)", dst, tostring(rc))
  if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then log("[chestswap] backup failed - not swapping"); return end
  local ok, err = pcall(function() h:SetOwningPlayer(p2) end)
  log("[chestswap] loot menu for player 2: menu handler now owned by player 2 -> %s", ok and "ok" or tostring(err))
  if not ok then return end
  DA_chestSwap = { at = os.clock(), p1Path = DA_pathOf(p1), handlerPath = DA_pathOf(h), shown = false }
  -- never leave player 1 without menus: give it back if the menu never showed, and in any case later
  ExecuteWithDelay(5000, function() ExecuteInGameThread(function()
    if DA_chestSwap and not DA_chestSwap.shown then DA_chestSwapRestoreFn("the loot menu never showed") end
  end) end)
  ExecuteWithDelay(180000, function() ExecuteInGameThread(function()
    if DA_chestSwap then DA_chestSwapRestoreFn("3-minute limit") end
  end) end)
end
-- shown / removed: the handler's own steps (hooked once, when first armed)
DA_chestSwapHooked = false
function DA_chestSwapHooks()
  if DA_chestSwapHooked then return end
  DA_chestSwapHooked = true
  local base = "/Game/_Code/tuqUI/ECS/PanelStack/Widgets/W_PanelStack_Handler_Tuq_UI_ECS.W_PanelStack_Handler_Tuq_UI_ECS_C:"
  pcall(RegisterHook, base .. "OnAdd", function()
    -- only the loot menu counts (20:56: the start menu opening was taken for it)
    if DA_chestSwap and not DA_chestSwap.shown and tostring(DA_lastPanelLabel):find("Loot_Ceremony", 1, true) then
      DA_chestSwap.shown = true; log("[chestswap] the loot menu is showing for player 2")
    elseif DA_chestSwap and not DA_chestSwap.shown then
      DA_chestSwapRestoreFn("another menu opened (" .. tostring(DA_lastPanelLabel) .. ")")
    end
  end)
  pcall(RegisterHook, base .. "CleanupLoadedPanel", function()
    if DA_chestSwap and not DA_chestSwap.shown then log("[chestswap] the handler still threw the loot menu away") end
  end)
  pcall(RegisterHook, base .. "DoOnRemoved", function()
    if DA_chestSwap and DA_chestSwap.shown then
      ExecuteWithDelay(300, function() ExecuteInGameThread(function() DA_chestSwapRestoreFn("loot menu closed") end) end)
    end
  end)
end
-- 21:21 option B (approved): borrow player 1's slot in the game's player registry for player 2.
-- The registry's own "signed in" request takes a user id and a controller id; sending it for player 1's
-- user id (0) with player 2's controller id should point that slot at her controller (the game resolves
-- the controller from the id). Ctrl+Shift+H borrows (after a save backup), Ctrl+Shift+H again gives it
-- back (controller id 0). While borrowed, Zoe tries the chest and her character screen. Gives it back
-- by itself after 3 minutes. Runtime state only; a restart also undoes it.
DA_slotBorrowed = false
function DA_slotSet(ctrlId, why)
  if not DA_membersComp then pcall(DA_localMembersReport) end
  local comp, ctx = DA_membersComp, DA_membersCtx
  if not comp then log("[borrow] registry not found"); return false end
  local ok, err = pcall(function()
    comp:Request_SetMemberSignedState({ _UserID = { _ID = 0 }, _ControllerID = { _ID = ctrlId }, _MemberSignedState = 1 }, ctx or comp)
  end)
  log("[borrow] slot 1 -> controller %d (%s): %s", ctrlId, why, ok and "requested" or tostring(err))
  ExecuteWithDelay(600, function() ExecuteInGameThread(function() pcall(DA_localMembersReport) end) end)
  return ok
end
RegisterKeyBind(Key.H, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    if not DA_slotBorrowed then
      local la = os.getenv("LOCALAPPDATA")
      if not la then log("[borrow] no save folder - not borrowing without a backup"); return end
      local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeSlotBorrow"
      local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
      log("[borrow] backup -> %s (%s)", dst, tostring(rc))
      if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then log("[borrow] backup failed - not borrowing"); return end
      local cid = 1
      pcall(function() cid = DA_cidOf(DA_localControllers()[2]) end)
      if DA_slotSet(cid, "lent to player 2") then
        DA_slotBorrowed = true
        DA_slotBorrowAt = os.clock()
        local at = DA_slotBorrowAt
        ExecuteWithDelay(180000, function() ExecuteInGameThread(function()
          if DA_slotBorrowed and DA_slotBorrowAt == at then DA_slotSet(0, "3-minute limit"); DA_slotBorrowed = false end
        end) end)
      end
    else
      DA_slotSet(0, "given back to player 1")
      DA_slotBorrowed = false
    end
  end)
end)
-- (the 20:49 menu-handover experiment no longer has a key; DA_chestOwnerSwapArmed stays off)
DA_chestHandoverKey = function()
  ExecuteInGameThread(function()
    DA_chestOwnerSwapArmed = not DA_chestOwnerSwapArmed
    -- the press is caught by the chest watch (sensor hook), which then asks for the menu itself
    DA_chestP2Exp = DA_chestOwnerSwapArmed
    if DA_chestOwnerSwapArmed then pcall(DA_chestSwapHooks); pcall(chestWatchOn) elseif DA_chestSwap then DA_chestSwapRestoreFn("disarmed") end
    log("[chestswap] player 2 chest experiment %s", DA_chestOwnerSwapArmed and "ARMED: Zoe, press interact at the chest" or "off")
  end)
end

-- 16 Dec 21:00: the chest's menu piece walks the game's own local-player registry (the LocalPlayer
-- component on the game state: Get_Members) before it asks for the loot menu. Report that registry:
-- one entry per controller slot, with its controller and its signed-in / controller / hero states.
-- If player 2's slot has no controller or isn't "claimed", the chest can't match her hero. Read-only.
function DA_localMembersReport()
  local comp, ctxObj
  for _, c in pairs(FindAllOf("LocalPlayer_BP_CotH_Gameplay_ECS_C") or {}) do
    pcall(function() if c:IsValid() and not c:GetFullName():find("Default__", 1, true) then comp = c end end)
  end
  for _, c in pairs(FindAllOf("Tuq_ECS_Context_BP_CotH_C") or {}) do
    pcall(function() if c:IsValid() and not c:GetFullName():find("Default__", 1, true) then ctxObj = c end end)
  end
  if not comp then log("[members] local-player registry not found"); return end
  DA_membersComp, DA_membersCtx = comp, ctxObj
  DA_membersSeen = {}
  local ok, list = pcall(function() return comp:Get_Members(ctxObj or comp) end)
  if not ok then log("[members] Get_Members failed: %s", tostring(list)); return end
  local n = 0
  local function each(m)
    n = n + 1
    -- an array element can come back wrapped; unwrap it (21:12: every field read failed)
    pcall(function() if type(m) == "userdata" and m.get then local g = m:get(); if g ~= nil then m = g end end end)
    local parts = { "(" .. type(m) .. ")" }
    pcall(function() parts[#parts + 1] = "userId=" .. tostring(m._UserID._ID) end)
    pcall(function() parts[#parts + 1] = "platformUserId=" .. tostring(m._PlatformUserID._ID) end)
    pcall(function() parts[#parts + 1] = "controllerId=" .. tostring(m._ControllerID._ID) end)
    DA_membersSeen = DA_membersSeen or {}
    pcall(function() DA_membersSeen[#DA_membersSeen + 1] = { user = m._UserID._ID, ctrl = m._ControllerID._ID } end)
    pcall(function()
      local pc = m._PlayerController:Get()
      parts[#parts + 1] = "controller=" .. ((pc and pc:IsValid()) and pc:GetFName():ToString() or "none")
    end)
    pcall(function()
      local st = m._MemberStates
      parts[#parts + 1] = string.format("signed=%s controller=%s hero=%s", tostring(st._SignedState), tostring(st._ControllerState), tostring(st._PawnState))
    end)
    log("[members] slot %d: %s", n, table.concat(parts, " "))
  end
  pcall(function()
    if type(list) == "table" then for _, m in pairs(list) do each(m) end
    else list:ForEach(function(i, el) each(el:get()) end) end
  end)
  log("[members] %d local-player slot(s) in the game's registry", n)
  -- the game's local-player manager (on the game instance): how many local players it created itself
  pcall(function()
    local mgr
    for _, x in pairs(FindAllOf("Tuq_Gameplay_LocalPlayers_LocalPlayersManager_UE") or {}) do
      pcall(function() if x:IsValid() and not x:GetFullName():find("Default__", 1, true) then mgr = x end end)
    end
    if not mgr then log("[members] local-player manager not found"); return end
    local okN, num = pcall(function() return mgr:GetNumberOfLocalPlayers() end)
    log("[members] manager says %s local player(s)", okN and tostring(num) or ("? " .. tostring(num)))
    local okS, sec = pcall(function() return mgr:GetSecondaryLocalPlayers() end)
    local c = 0
    pcall(function()
      if type(sec) == "table" then for _ in pairs(sec) do c = c + 1 end else sec:ForEach(function() c = c + 1 end) end
    end)
    log("[members] manager's secondary local players: %s", okS and tostring(c) or ("? " .. tostring(sec)))
  end)
end

-- 16 Dec 21:16, manager experiment (approved): the game's local-player manager (on the game instance)
-- knows 1 local player and 0 secondary ones; player 2 was added through the engine and never reached
-- it, so the game's player registry (which the chest and probably the character screen read) has no
-- slot for her. The registry's own requests can only change an existing slot (21:12 test). Ctrl+Shift+G
-- calls the manager's CreateLocalPlayers once and reports manager, registry and engine players before
-- and after. Nothing is saved; a restart undoes it.
function DA_engineLocalPlayersText()
  local parts = {}
  for seat, pc in pairs(DA_livePCs()) do
    local pn = "?"; pcall(function() pn = pc:GetFName():ToString() end)
    parts[#parts + 1] = string.format("seat %d=%s", seat, pn)
  end
  return #parts .. " (" .. table.concat(parts, ", ") .. ")"
end
function DA_managerExperiment()
  log("[members] ---- before ----")
  DA_localMembersReport()
  log("[members] engine local players: %s", DA_engineLocalPlayersText())
  local mgr
  for _, x in pairs(FindAllOf("Tuq_Gameplay_LocalPlayers_LocalPlayersManager_UE") or {}) do
    pcall(function() if x:IsValid() and not x:GetFullName():find("Default__", 1, true) then mgr = x end end)
  end
  if not mgr then log("[members] manager not found"); return end
  -- 21:21 option A: the manager has a creation lock; open it first, then create
  local okL, errL = pcall(function() mgr:LockLocalPlayerCreation(false) end)
  log("[members] manager LockLocalPlayerCreation(false) -> %s", okL and "called" or tostring(errL))
  local ok, err = pcall(function() mgr:CreateLocalPlayers() end)
  log("[members] manager CreateLocalPlayers -> %s", ok and "called" or tostring(err))
  for _, ms in ipairs({ 1000, 4000 }) do
    ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
      log("[members] ---- after %.0f s ----", ms / 1000)
      pcall(DA_localMembersReport)
      log("[members] engine local players: %s", DA_engineLocalPlayersText())
    end) end)
  end
end
RegisterKeyBind(Key.G, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(DA_managerExperiment)
    if not ok then log("[members] error: %s", tostring(err)) end
  end)
end)

-- 16 Dec 21:30, chest deep dive (option 2, approved): which of the chest's checks fails for player 2?
-- The chest's menu piece runs these game functions while it handles a press (from its variable names):
-- IsActorLocallyOwned, GetComponentInCrate(IsValid), Get_StorageItemCount, Get_Members, Get_IsLayer*.
-- Ctrl+Shift+X hooks them (only while on) and logs every call made during a chest press, with its
-- arguments and the answer (worked out by asking the same question again right after). Press with
-- Cameron, then with Zoe, and compare. Read-only; Ctrl+Shift+X again unhooks everything.
DA_nt = { on = false, hooks = {}, inChest = false, n = 0 }
DA_NT_SENSOR = "/Game/_QuestDesign/Ingredients/_Global_SC_Ingredients/Loot_Ceremony/Base/SC/Properties/Interact_ShowUIPanel_BP_Tuq_Device_Loot_Ceremony_SC_Property.Interact_ShowUIPanel_BP_Tuq_Device_Loot_Ceremony_SC_Property_C:OnSensorInteract"
function DA_ntName(v)
  local out = tostring(v)
  pcall(function()
    if type(v) == "userdata" and v.get then local g = v:get(); if g ~= nil then v = g end end
    if type(v) == "userdata" and v.IsValid then
      out = v:IsValid() and v:GetFName():ToString() or "invalid"
    elseif type(v) ~= "userdata" then
      out = valueText(v)
    end
  end)
  return out
end
function DA_ntArgs(...)
  local parts = {}
  for i = 1, select("#", ...) do
    local a = select(i, ...)
    local t = DA_ntName(a)
    if t == "?" or t:find("^userdata") or t:find("RemoteUnrealParam") then
      pcall(function() local g = a:get(); if type(g) == "table" then t = valueText(g) end end)
    end
    parts[#parts + 1] = t
  end
  return table.concat(parts, ", ")
end
DA_NT_FUNCS = {
  { "/Script/CotH.ArctosHelperLib:IsActorLocallyOwned", function(o, a) return o:IsActorLocallyOwned(a[1]) end },
  { "/Script/tuqGNet.Tuq_GNet_Utils_Lib_UE:IsActorLocallyOwned", function(o, a) return o:IsActorLocallyOwned(a[1]) end },
  { "/Script/tuqECS.Tuq_ECS_Utils_UE_Lib:GetComponentInCrate", function(o, a) return o:GetComponentInCrate(a[1], a[2], a[3]) end },
  { "/Script/tuqECS.Tuq_ECS_Utils_UE_Lib:GetComponentInCrateIsValid", nil },
  { "/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Storage_UE:Get_StorageItemCount", function(o, a) return o:Get_StorageItemCount(a[1], a[2]) end },
  { "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Get_Members", function(o, a)
      local r = o:Get_Members(a[1]); local c = 0
      pcall(function() if type(r) == "table" then for _ in pairs(r) do c = c + 1 end else r:ForEach(function() c = c + 1 end) end end)
      return c .. " member(s)"
    end },
  { "/Script/tuqUI.Tuq_UI_ECS_PanelStack_UE:Get_IsLayerOccupied", nil },
  { "/Script/tuqUI.Tuq_UI_ECS_PanelStack_UE:Get_IsLayerPendingAddRequest", nil },
  { "/Script/Engine.GameplayStatics:GetGameState", nil },
}
function DA_ntOn()
  DA_nt.on = true
  local okS, preS, postS = pcall(RegisterHook, DA_NT_SENSOR, function(ctx, payload)
    DA_nt.inChest = true
    DA_nt.startAt = os.clock()
    DA_nt.n = DA_nt.n + 1
    log("[native] ---- chest press %d begins (%s) ----", DA_nt.n, DA_ntArgs(payload))
  end, function()
    DA_nt.inChest = false
    log("[native] ---- chest press %d ends ----", DA_nt.n)
    -- 21:33: asking a function again from inside its own hook crashed the game. Ask afterwards instead,
    -- outside every hook, with the arguments saved during the press.
    local calls = DA_nt.calls or {}
    DA_nt.calls = {}
    ExecuteWithDelay(50, function() ExecuteInGameThread(function()
      DA_nt.asking = true
      for i, c in ipairs(calls) do
        local okA, r = pcall(function()
          for _, v in ipairs(c.args) do
            if type(v) == "userdata" and v.IsValid and not v:IsValid() then error("argument gone") end
          end
          return c.again(c.obj, c.args)
        end)
        log("[native]   answer %d %s -> %s", i, c.short, okA and DA_ntName(r) or ("(couldn't ask: " .. tostring(r) .. ")"))
      end
      DA_nt.asking = false
    end) end)
  end)
  if okS then DA_nt.hooks[#DA_nt.hooks + 1] = { DA_NT_SENSOR, preS, postS } end
  log("[native] chest press hook -> %s", okS and "ok" or tostring(preS))
  for _, e in ipairs(DA_NT_FUNCS) do
    local path, again = e[1], e[2]
    local short = path:match("%.([^.]+)$") or path
    -- these run very often: register them without the crash breadcrumbs (a file write per call)
    local reg = (DA_crumb and DA_crumb.raw and DA_crumb.raw.RegisterHook) or RegisterHook
    local ok, pre, post = pcall(reg, path, function(ctx, ...)
      if not DA_nt.inChest or DA_nt.asking then return end
      if os.clock() - (DA_nt.startAt or 0) > 0.5 then DA_nt.inChest = false; return end   -- the press is long over
      DA_nt.calls = DA_nt.calls or {}
      local idx = #DA_nt.calls + 1
      log("[native]   call %d %s(%s)", idx, short, DA_ntArgs(...))
      if again and idx <= 60 then
        local vals = {}
        for i = 1, select("#", ...) do
          local a = select(i, ...)
          local v; pcall(function() v = a:get() end)
          vals[i] = v
        end
        local obj; pcall(function() obj = ctx:get() end)
        DA_nt.calls[idx] = { short = short, again = again, args = vals, obj = obj }
      else
        DA_nt.calls[idx] = { short = short, again = function() return "(not asked)" end, args = {}, obj = nil }
      end
    end)
    if ok then DA_nt.hooks[#DA_nt.hooks + 1] = { path, pre, post } end
    log("[native] hook %s -> %s", short, ok and "ok" or tostring(pre))
  end
end
function DA_ntOff()
  for _, h in ipairs(DA_nt.hooks) do pcall(UnregisterHook, h[1], h[2], h[3]) end
  DA_nt.hooks, DA_nt.on, DA_nt.inChest = {}, false, false
  log("[native] chest native trace OFF")
end
RegisterKeyBind(Key.X, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    if DA_nt.on then DA_ntOff() else
      local ok, err = pcall(DA_ntOn)
      log("[native] chest native trace ON -> %s. Cameron presses at the chest, then Zoe.", ok and "ok" or tostring(err))
    end
  end)
end)

-- 16 Dec, per-player camp investigation: Ctrl+Shift+I = read-only interaction trace. Reports every
-- interactable's owner-player setting and the chest's interact state, then logs each interaction
-- request (whose hero, which receiver) and each menu opened, until pressed again. Changes nothing:
-- the chest-menu nudge that the chest test uses is held off while the trace is on.
RegisterKeyBind(Key.I, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    DA_interactTraceOnly = not DA_interactTraceOnly
    if DA_interactTraceOnly then
      log("[trace] interaction trace ON (read-only). Zoe: try the chest, merchant and character screen; then you do the same.")
      pcall(receiverReport)
      pcall(interactStateReport)
      if lootPropsReport then pcall(lootPropsReport, "trace on") end   -- the chest's tracked players
      pcall(DA_localMembersReport)
      pcall(chestWatchOn)
    else
      if lootPropsReport then pcall(lootPropsReport, "trace off") end
      log("[trace] interaction trace OFF")
    end
  end)
end)

------------------------------------------------------------------------
-- Ctrl+Shift+O: HUD report (read-only). Player 2's HUD can go blank after a level load while still
-- being on screen; show each HUD's visibility, opacity and which hero/controller it is tied to.
------------------------------------------------------------------------
RegisterKeyBind(Key.O, {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(function()
      local p1pc, p2pc = findPlayers()
      for i, pc in ipairs({ p1pc, p2pc }) do
        local pn = "nil"
        pcall(function() pn = pc.Pawn:GetFName():ToString() end)
        log("[hudrep] player %d controller %s hero %s", i, pc and pc:GetFName():ToString() or "nil", pn)
      end
      for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C") or {}) do
        if w:IsValid() then
          local parts = {}
          pcall(function() parts[#parts + 1] = "inViewport=" .. tostring(w:IsInViewport()) end)
          pcall(function() parts[#parts + 1] = "visibility=" .. tostring(w:GetVisibility()) end)
          pcall(function() parts[#parts + 1] = "opacity=" .. tostring(w:GetRenderOpacity()) end)
          pcall(function() parts[#parts + 1] = "owner=" .. w:GetOwningPlayer():GetFName():ToString() end)
          pcall(function() parts[#parts + 1] = "ownerHero=" .. w:GetOwningPlayerPawn():GetFName():ToString() end)
          log("[hudrep] HUD %s: %s", w:GetFName():ToString(), table.concat(parts, " "))
          -- (the list of everything in the HUD that points at a hero or controller was removed 16 Dec:
          -- one of those references was stale and reading it crashed the game)
        end
      end
    end)
    if not ok then log("[hudrep] error %s", tostring(err)) end
    if DA_fixP2HudState then
      local ok2, err2 = pcall(DA_fixP2HudState); if not ok2 then log("[hudrep] error %s", tostring(err2)) end
    end
  end)
end)
-- second step of Ctrl+Shift+O: player 2's HUD state (2 = hidden) back to normal (0)
function DA_fixP2HudState(quiet)
  local stack = DA_resolve(DA_hudStackPath)
  if not stack then
    for _, o in pairs(FindAllOf("PanelStack_BP_CotH_Tuq_UI_ECS_Child_C") or {}) do
      if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then stack = o end
    end
    if stack then DA_hudStackPath = DA_pathOf(stack) end
  end
  if not stack then if not quiet then log("[hudrep] no panel stack") end; return end
  local pcs = DA_localControllers()
  if DA_g2() then
    local reg = DA_seats.controllers()
    DA_seats.compareControllers("G2 HUD state", pcs, reg)
    pcs = reg
  end
  local states, parts = {}, {}
  for seat = 1, DA_MAX_LOCAL do
    local pc = pcs[seat]
    if pc then
      local okS, st = pcall(function() return stack:Get_HUDState(pc.PlayerState, pc) end)
      states[seat] = okS and st or ("?" .. tostring(st))
      parts[#parts + 1] = string.format("seat %d=%s", seat, tostring(states[seat]))
    end
  end
  local abnormal = false
  DA_hudShownFix = DA_hudShownFix or {}
  for seat = 1, DA_MAX_LOCAL do
    local pcN; pcall(function() pcN = pcs[seat]:GetFullName() end)
    -- state 0 (not registered with the menus) after we told that HUD to show itself is the normal
    -- two-player state for player 1; the watch was redoing it every 6 s
    local fixed0 = states[seat] == 0 and pcN and DA_hudShownFix[seat] == pcN
    if states[seat] == 2 or (states[seat] == 0 and not fixed0) then abnormal = true end
  end
  if quiet and not abnormal then DA_hudWatchBad = 0; return end
  if quiet then
    -- the watch only acts when a hidden HUD stays hidden for two checks in a row (6 s), so a HUD the
    -- game hides for a moment (a cutscene, a menu opening) is left alone
    DA_hudWatchBad = (DA_hudWatchBad or 0) + 1
    if DA_hudWatchBad < 2 then return end
    DA_hudWatchBad = 0
  end
  log("[hudrep] HUD states: %s (menu open: %s)", table.concat(parts, " "), tostring(DA_menuOpen and DA_menuOpen()))
  -- 2 = hidden. Never copy "hidden": player 1's state is hidden while they have a menu or popup open.
  -- With no menu open, any player stuck on hidden goes back to the normal in-game state: player 1's
  -- if that's normal, otherwise 1 (the normal value seen both in camp and in dungeons).
  if DA_menuOpen and DA_menuOpen() then return end
  local normal = (type(states[1]) == "number" and states[1] == 1) and states[1] or 1
  for seat = 1, DA_MAX_LOCAL do
    local pc = pcs[seat]
    local hasHero = false
    pcall(function() hasHero = pc.Pawn ~= nil and pc.Pawn:IsValid() end)
    if pc and (states[seat] == 2 or (states[seat] == 0 and hasHero)) then
      local ok, err = pcall(function()
        stack:ChangeHUDState({ _PlayerState = pc.PlayerState, _HUDState = normal }, pc)
      end)
      log("[hudrep] seat %d HUD state %s -> %s: %s", seat, tostring(states[seat]), tostring(normal), ok and "ok" or tostring(err))
      if states[seat] == 0 then
        -- 0 = this player's HUD isn't registered with the menu stack (player 2's select screen
        -- unregisters player 1's and only registers player 2's back), so changing its state does
        -- nothing. Register this player's own HUD widget again, then set it to normal.
        local hud
        local pcName = pc:GetFullName()
        for _, w in pairs(DA_findCached("W_CotH_UI_HUD_C") or {}) do
          pcall(function()
            if w:IsValid() and not w:GetFullName():find("Default__", 1, true)
               and w:GetOwningPlayer():GetFullName() == pcName then hud = w end
          end)
        end
        -- Registering it again is refused from Lua (the widget can't be passed as a weak pointer),
        -- but an unregistered HUD isn't driven by the menu stack at all, so just tell the widget to
        -- show itself (the game's own show state, the same switch that made COUCH CO-OP selectable).
        local okS, errS = false, "no HUD widget for this player"
        if hud then
          okS, errS = pcall(function()
            hud:SetShowState(true)
            if not hud:IsVisible() then hud:SetVisibility(4) end
          end)
        end
        local shown = "?"
        pcall(function() shown = tostring(hud.bIsShown) .. ", visible " .. tostring(hud:IsVisible()) end)
        log("[hudrep] seat %d HUD told to show itself -> %s (shown %s)", seat, okS and "ok" or tostring(errS), shown)
        if okS then pcall(function() DA_hudShownFix[seat] = pc:GetFullName() end) end
      end
    end
  end
end
log("Ctrl+Shift+O = HUD report, then put player 2's HUD state back to normal")
-- 16 Dec: single player, the HUD stayed hidden after closing the character screen (and the repair only
-- ran on mission changes or after player 2's pick). Check every 3 s, in camp or a mission with no menu
-- open; it fixes a HUD only if it stays hidden for 6 s. Rollback: HUD_WATCH = false.
HUD_WATCH = true
LoopAsync(3000, function()
  ExecuteInGameThread(function()
    if not HUD_WATCH or not DA_fixP2HudState then return end
    local st = DA_missionStatus
    if st ~= 1 and st ~= 6 then return end
    if DA_menuOpen and DA_menuOpen() then return end
    pcall(DA_fixP2HudState, true)
  end)
  return false
end)
for _, fn in ipairs({ "RegisterHUD", "UnregisterHUD" }) do
  pcall(RegisterHook, "/Script/tuqUI.Tuq_UI_ECS_PanelStack_UE:" .. fn, function(ctx, req)
    local who = "?"
    pcall(function() who = req:get()._PlayerState:Get():GetFName():ToString() end)
    log("[hudrep] game %s for %s", fn, who)
    DA_findForget("W_CotH_UI_HUD_C")
  end)
end

------------------------------------------------------------------------
-- Ctrl+Shift+P: menu handler report (read-only). Every menu is drawn in one full-screen handler
-- (W_PanelStack_Handler_Tuq_UI_ECS_C, made by the shared PanelStack). For per-player menus we need to
-- know who owns it, how it sits on screen, and which panels are open in it and for whom.
------------------------------------------------------------------------
RegisterKeyBind(Key.P, {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
  ExecuteInGameThread(function()
    -- every object is checked before its name is read: reading the name of an empty
    -- reference crashes the game instead of raising an error
    local function nm(o)
      local out = "none"
      pcall(function()
        if o ~= nil and o.IsValid and o:IsValid() then out = o:GetFName():ToString() end
      end)
      return out
    end
    local function get(f) local ok, v = pcall(f); return ok and v or nil end
    local ok, err = pcall(function()
      for _, h in pairs(DA_findCached("W_PanelStack_Handler_Tuq_UI_ECS_C") or {}) do
        if nm(h) ~= "none" and not nm(h):find("Default__", 1, true) then
          local parts = {}
          parts[#parts + 1] = "owner=" .. nm(get(function() return h:GetOwningPlayer() end))
          parts[#parts + 1] = "inViewport=" .. tostring(get(function() return h:IsInViewport() end))
          parts[#parts + 1] = "visibility=" .. tostring(get(function() return h:GetVisibility() end))
          parts[#parts + 1] = "stack=" .. nm(get(function() return h.PanelStack_Comp end))
          log("[menus] handler %s: %s", nm(h), table.concat(parts, " "))
          for _, ov in ipairs({ "Background", "Main", "Overlay", "Prompt" }) do
            local o = get(function() return h[ov] end)
            if nm(o) ~= "none" then
              local n = get(function() return o:GetChildrenCount() end) or 0
              local kids = {}
              for i = 0, n - 1 do
                local c = get(function() return o:GetChildAt(i) end)
                if nm(c) ~= "none" then
                  kids[#kids + 1] = nm(c) .. "(owner " .. nm(get(function() return c:GetOwningPlayer() end)) .. ")"
                end
              end
              log("[menus]    %s: %d open %s", ov, n, table.concat(kids, ", "))
            end
          end
        end
      end
      local p1pc, p2pc = findPlayers()
      log("[menus] player 1 = %s, player 2 = %s", nm(p1pc), nm(p2pc))
    end)
    if not ok then log("[menus] error %s", tostring(err)) end
  end)
end)
log("Ctrl+Shift+P = menu handler report (read-only)")

------------------------------------------------------------------------
-- MENUS FOLLOW THE OPENER (test; Ctrl+Shift+M toggles).
-- Every menu (merchant, map, character screen ...) is drawn in one full-screen handler,
-- W_PanelStack_Handler_Tuq_UI_ECS_C. When a menu opens or closes the handler calls
-- DoSetFocusOnTopMostOrBackToGame(controller) with the controller of the player it belongs to.
-- After that call, put the whole handler on that player's half of the screen (each half is about
-- as wide as a 1080p screen, so menus lay out normally). Off = back to full screen.
------------------------------------------------------------------------
MENU_FOLLOW = false  -- off: the 3D "showroom" menus (merchant, character screen) use player 1's camera
local MENU_FOCUS_FN = "/Game/_Code/tuqUI/ECS/PanelStack/Widgets/W_PanelStack_Handler_Tuq_UI_ECS.W_PanelStack_Handler_Tuq_UI_ECS_C:DoSetFocusOnTopMostOrBackToGame"
local menuHook = nil
local function placeMenuHandler(h, half)   -- half: 0 = player 1, 1 = player 2, nil = full screen
  if not (h and h:IsValid()) then return end
  local okV, inVp = pcall(function() return h:IsInViewport() end)
  if not (okV and inVp) then log("[menus] handler isn't a screen widget; leaving it"); return end
  local halfW, fullH, fullW = 0, 0, 0
  pcall(function()
    local wll = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    local pc = findPlayers()
    local vs = wll:GetViewportSize(pc)
    local sc = wll:GetViewportScale(pc)
    sc = (sc and sc > 0) and sc or 1
    fullW = vs.X / sc; halfW = fullW / 2; fullH = vs.Y / sc
  end)
  if halfW <= 0 then return end
  local ok, err = pcall(function()
    h:SetAlignmentInViewport({ X = 0, Y = 0 })
    if half == nil then
      h:SetPositionInViewport({ X = 0, Y = 0 }, false)
      h:SetDesiredSizeInViewport({ X = fullW, Y = fullH })
    else
      h:SetPositionInViewport({ X = halfW * half, Y = 0 }, false)
      h:SetDesiredSizeInViewport({ X = halfW, Y = fullH })
    end
  end)
  log("[menus] menu handler -> %s: %s", half == nil and "full screen" or ("player " .. (half + 1) .. "'s half"), ok and "ok" or tostring(err))
end
local lastMenuHalf = "unset"
-- Flat popups (tutorial hints ...) are drawn only in the menu box, so they can follow the opener even
-- with MENU_FOLLOW off. Menus with a 3D scene (merchant, character screen) can't: they use player 1's camera.
MENU_FOLLOW_FLAT = true
DA_FLAT_PANEL_WORDS = { "Tutorial", "Hint", "Popup", "Tooltip", "Message" }
local lastPanelLabel = ""
local MENU_ADD_FN = "/Game/_Code/tuqUI/ECS/PanelStack/Widgets/W_PanelStack_Handler_Tuq_UI_ECS.W_PanelStack_Handler_Tuq_UI_ECS_C:Add"
local addHook = nil
local function isFlatPanel(label)
  for _, w in ipairs(DA_FLAT_PANEL_WORDS) do if label:find(w, 1, true) then return true end end
  return false
end
local function tryMenuHook()
  if not addHook then
    local okA, preA, postA = pcall(RegisterHook, MENU_ADD_FN, function(ctx, info, handle)
      pcall(function()
        local h = handle:get()
        lastPanelLabel = h._Label:GetFName():ToString()
        if lastPanelLabel:find("Matchmaking_LB", 1, true) then
          local a, hn = "?", "?"
          pcall(function() local i = info:get(); a = i._Actor:GetFullName() end)
          pcall(function() hn = ctx:get():GetFName():ToString() end)
          log("[quickplay] Matchmaking Add: handler %s, actor %s, by mod: %s", hn, a, tostring(DA_msOpening == true))
          if not DA_msOpening then DA_msGameActor = a end
        end
        if lastPanelLabel:find("Matchmaking_LB", 1, true) and not DA_msHandleSaved then
          DA_msHandle = { label = h._Label, layer = h._Layer }
          pcall(DA_msSaveHandle, h._Label, h._Layer)
        end
        if lastPanelLabel:find("Start_Menu_LB", 1, true) and not DA_smHandleSaved then
          DA_smHandle = { label = h._Label, layer = h._Layer }
          pcall(DA_msSaveHandle, h._Label, h._Layer, DA_modDir .. "/sm_handle.txt", "start menu")
        end
      end)
      log("[menus] panel opened: %s", lastPanelLabel)
      DA_lastPanelLabel = lastPanelLabel
      if DA_onPanelOpened then pcall(DA_onPanelOpened, lastPanelLabel) end
      if DA_chestOwnerSwapArmed and lastPanelLabel:find("Loot_Ceremony", 1, true) then
        pcall(DA_chestOwnerSwap, ctx, info)
      end
    end)
    if okA then addHook = { pre = preA, post = postA } end
  end
  if menuHook then return true end
  local ok, pre, post = pcall(RegisterHook, MENU_FOCUS_FN, function(ctx, pcParam)
    local h = ctx:get()
    local pcName = ""
    pcall(function()
      local pc = pcParam:get()
      if pc and pc:IsValid() then pcName = pc:GetFName():ToString() end
    end)
    local p1pc, p2pc = findPlayers()
    if not (p1pc and p2pc) then return end       -- single player: leave menus alone
    local half
    if pcName == p1pc:GetFName():ToString() then half = 0
    elseif pcName == p2pc:GetFName():ToString() then half = 1 end
    if half == nil then return end
    DA_menuOwner = half + 1           -- 1 or 2: whose menu the game last gave focus to (used by VIEW_FIX)
    -- flat popups follow their player even when MENU_FOLLOW is off; everything else stays full screen
    if not MENU_FOLLOW and MENU_FOLLOW_FLAT then
      local flat = isFlatPanel(lastPanelLabel)
      ExecuteWithDelay(1, function() ExecuteInGameThread(function()
        pcall(placeMenuHandler, h, flat and half or nil)
      end) end)
    end
    -- menus are full screen, but the game only hides the opener's HUD: hide both while one is open
    for _, ms in ipairs({ 300, 1000 }) do
      ExecuteWithDelay(ms, function() ExecuteInGameThread(function() pcall(DA_syncHudsWithMenus) end) end)
    end
    if not MENU_FOLLOW then return end
    lastMenuHalf = half
    ExecuteWithDelay(1, function() ExecuteInGameThread(function() pcall(placeMenuHandler, h, half) end) end)
  end)
  if ok then menuHook = { pre = pre, post = post }; log("[menus] menus follow the opener: hooked") end
  return ok
end
tryMenuHook()
LoopAsync(5000, function()
  if tryMenuHook() then return true end    -- stop once hooked
  return false
end)
-- A moved menu box stays moved across mod reloads; with the feature off, put it back to full screen.
do
  local resetDone = false
  LoopAsync(3000, function()
    if resetDone or MENU_FOLLOW then return resetDone end
    ExecuteInGameThread(function()
      for _, h in pairs(DA_findCached("W_PanelStack_Handler_Tuq_UI_ECS_C") or {}) do
        local okN, n = pcall(function() return h:IsValid() and h:GetFName():ToString() or "" end)
        if okN and n ~= "" and not n:find("Default__", 1, true) then
          pcall(placeMenuHandler, h, nil)
          resetDone = true
        end
      end
    end)
    return false
  end)
end
RegisterKeyBind(Key.M, {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
  ExecuteInGameThread(function()
    MENU_FOLLOW = not MENU_FOLLOW
    lastMenuHalf = "unset"
    log("[menus] menus follow the opener: %s", MENU_FOLLOW and "ON" or "OFF")
    if not MENU_FOLLOW then
      for _, h in pairs(DA_findCached("W_PanelStack_Handler_Tuq_UI_ECS_C") or {}) do
        local okN, n = pcall(function() return h:IsValid() and h:GetFName():ToString() or "" end)
        if okN and n ~= "" and not n:find("Default__", 1, true) then pcall(placeMenuHandler, h, nil) end
      end
    end
  end)
end)
log("Ctrl+Shift+M = menus follow the opener on/off (off by default)")

------------------------------------------------------------------------
-- CONTROLLER PROMPTS FOR PLAYER 2 (Ctrl+Shift+K: report + fix).
-- Each controller has its own PlayerKeybinds (InputInterface: 1 Xbox, 2 PS4, 3 PS5, 4 Keyboard), but every
-- prompt widget (KeybindWidget and subclasses) has m_iPlayerIndex, default 0, and shows THAT player's
-- keybinds. Prompts on player 2's side still say 0, so they show player 1's keyboard keys.
-- Fix: set m_iPlayerIndex = 1 on prompt widgets owned by player 2's controller.
------------------------------------------------------------------------
function DA_fixP2Prompts(verbose)
  local function nm(o)
    local out = "none"
    pcall(function() if o ~= nil and o.IsValid and o:IsValid() then out = o:GetFName():ToString() end end)
    return out
  end
  local p1pc, p2pc = findPlayers()
  if not (p1pc and p2pc) then return 0 end
  if verbose then
    for i, pc in ipairs({ p1pc, p2pc }) do
      local kb = nil
      pcall(function() kb = pc.PlayerKeybinds end)
      local ii, pref, sw = "?", "?", "?"
      pcall(function() ii = tostring(kb.InputInterface) end)
      pcall(function() pref = tostring(kb.PreferedGamepadInterface) end)
      pcall(function() sw = tostring(kb.bCanSwitchInputInterface) end)
      log("[prompts] player %d keybinds %s: input=%s preferred pad=%s can switch=%s", i, nm(kb), ii, pref, sw)
    end
  end
  local p2name = nm(p2pc)
  -- every extra local seat (2..4) gets controller icons, not just player 2
  local padOwners = {}
  local seatPcs = DA_localControllers()
  if DA_g2() then
    local reg = DA_seats.controllers()
    DA_seats.compareControllers("G2 prompt owners", seatPcs, reg)
    seatPcs = reg
  end
  for seat, pc in pairs(seatPcs) do if seat >= 2 then padOwners[nm(pc)] = true end end
  local fixed, seen = 0, 0
  for _, w in pairs(FindAllOf("KeybindWidget") or {}) do
    pcall(function()
      if not w:IsValid() or w:GetFullName():find("Default__", 1, true) then return end
      seen = seen + 1
      local owner = nm(w:GetOwningPlayer())
      local idx = w.m_iPlayerIndex
      if owner == p2name and idx ~= 1 then
        w:SetPlayerIndex(1, false)
        fixed = fixed + 1
        if verbose then log("[prompts] %s (player 2's) index %s -> 1", nm(w), tostring(idx)) end
      end
    end)
  end
  -- The prompt buttons (W_UI_Widget_Generic_Keybind_Button_C) have _ForceGamePadIcon: turn it on for player 2's
  local forced, buttons = 0, 0
  for _, b in pairs(FindAllOf("W_UI_Widget_Generic_Keybind_Button_C") or {}) do
    pcall(function()
      if not b:IsValid() or b:GetFullName():find("Default__", 1, true) then return end
      buttons = buttons + 1
      if padOwners[nm(b:GetOwningPlayer())] and not b._ForceGamePadIcon then
        b._ForceGamePadIcon = true
        pcall(function() b:DoUpdateInput() end)
        forced = forced + 1
      end
    end)
  end
  if verbose or forced > 0 then log("[prompts] %d prompt buttons, %d of player 2's set to controller icons", buttons, forced) end
  if verbose then
    -- where the interact prompts live (inside a HUD or on their own), to fix their placement
    for _, w in pairs(FindAllOf("W_Interact_Prompt_v2_C") or {}) do
      pcall(function()
        if not w:IsValid() or w:GetFullName():find("Default__", 1, true) then return end
        local chain, o, d = {}, w, 0
        while d < 8 do
          local par = nil
          pcall(function() par = o:GetParent() end)
          if not (par and par:IsValid()) then break end
          chain[#chain + 1] = nm(par)
          o = par; d = d + 1
        end
        local inVp = false
        pcall(function() inVp = w:IsInViewport() end)
        log("[prompts] interact prompt %s owner %s inViewport=%s parents: %s", nm(w), nm(w:GetOwningPlayer()), tostring(inVp), table.concat(chain, " < "))
      end)
    end
  end
  return fixed + forced
end
RegisterKeyBind(Key.K, {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(DA_fixP2Prompts, true); if not ok then log("[prompts] error %s", tostring(err)) end
  end)
end)
log("Ctrl+Shift+K = controller prompts for player 2 (report + fix)")

RegisterKeyBind(Key.L, {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(DA_rosterReport); if not ok then log("[roster] error %s", tostring(err)) end
  end)
end)
log("Ctrl+Shift+L = roster report (seats, controllers, heroes, saves, screen areas)")

-- Ctrl+Shift+J: jump fix on/off (to test whether it's what's blocking something)
RegisterKeyBind(Key.J, {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
  JUMP_INTENT_FIX = not JUMP_INTENT_FIX
  log("jump intent fix %s (Ctrl+Shift+J)", JUMP_INTENT_FIX and "ON" or "OFF")
end)
log("Ctrl+Shift+J = jump fix on/off")

------------------------------------------------------------------------
-- Ctrl+Shift+U: unstick player 1 (report + fix). Abilities/jump dead but walking works fits a hero left
-- marked "in a menu" (UI/InUI) or "disable everything". Report both statuses for every seat's hero; with no
-- menu open, clear a stuck InUI. DisableEverything is only reported.
------------------------------------------------------------------------
local ST_LABELS = {
  InUI = { "/Game/_Code_CotH/UI/Status/Group/UI_LB_Tuq_UI_Status_Group_Coth.UI_LB_Tuq_UI_Status_Group_CotH",
           "/Game/_Code_CotH/UI/Status/Status/InUI_LB_Tuq_UI_Status_Coth.InUI_LB_Tuq_UI_Status_Coth" },
  DisableEverything = { "/Game/_Code/tuqCharacter/Player/ECS/Labels/ActorStatus/Group/General_LB_Tuq_Character_Player_ECS_Labels_ActorStatus_Group.General_LB_Tuq_Character_Player_ECS_Labels_ActorStatus_Group",
           "/Game/_Code/tuqCharacter/Player/ECS/Labels/ActorStatus/Status/DisableEverything_LB_Tuq_Character_Player_ECS_Labels_ActorStatus_Status.DisableEverything_LB_Tuq_Character_Player_ECS_Labels_ActorStatus_Status" },
}
local function statusComp(pawn)
  local want = pawn:GetFName():ToString()
  for _, c in pairs(FindAllOf("Tuq_ECS_Defaults_ActorStatus_UE") or {}) do
    local hit = false
    pcall(function()
      local o, d = c, 0
      while o and o:IsValid() and d < 5 do
        if o:GetFName():ToString() == want then hit = true; break end
        o = o:GetOuter(); d = d + 1
      end
    end)
    if hit then return c end
  end
end
DA_statusComp = statusComp; DA_ST_LABELS = ST_LABELS   -- for DA_joinUnstick (24 Dec)
RegisterKeyBind(Key.U, {ModifierKey.CONTROL, ModifierKey.SHIFT}, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(function()
      local menu = DA_menuOpen and DA_menuOpen()
      log("[unstick] menu open: %s", tostring(menu))
      for seat, pc in pairs(DA_localControllers()) do
        local pawn
        pcall(function() pawn = pc.Pawn end)
        if pawn and pawn:IsValid() then
          local comp = statusComp(pawn)
          for name, paths in pairs(ST_LABELS) do
            local g, st = StaticFindObject(paths[1]), StaticFindObject(paths[2])
            local v = "?"
            if comp and g and st and g:IsValid() and st:IsValid() then
              local okS, r = pcall(function() return comp:Get_Status({ _GroupLabel = g, _StatusLabel = st }, pawn) end)
              v = okS and tostring(r) or ("err " .. tostring(r))
              if name == "InUI" and seat == 1 and not menu and okS and tonumber(tostring(r)) == 1 then
                local okC, e2 = pcall(function()
                  comp:Request_SetOrChangeStatus({ _Handle = { _GroupLabel = g, _StatusLabel = st }, _Status = 2 }, pawn)
                end)
                log("[unstick] seat 1 InUI was set with no menu open -> cleared: %s", okC and "ok" or tostring(e2))
              end
            end
            log("[unstick] seat %d %s: %s = %s", seat, nameOf(pawn), name, v)
          end
        end
      end
    end)
    if not ok then log("[unstick] error %s", tostring(err)) end
  end)
end)
log("Ctrl+Shift+U = unstick: report InUI / DisableEverything per hero, clear a stuck InUI on player 1")

------------------------------------------------------------------------
-- COUCH CO-OP MAIN-MENU BUTTON (step 3). The start menu (W_Panel_Start_Menu_C) has a hidden "Switch Account"
-- button (SwitchAccount_Selection). Game widgets have their own show state (bIsShown / SetShowState),
-- separate from the engine's visibility; navigation skips widgets that aren't "shown" (that's why Credits
-- can be "visible" yet empty). So: SetShowState(true) and relabel it "COUCH CO-OP".
-- No polling: only when the game itself initialises or refreshes the menu (UpdateStartMenuContext), on the
-- live menu it hands us. Presses are only logged for now (the game's own switch-account action still runs).
------------------------------------------------------------------------
-- 21 Dec 23:47 (approved, step 1): reveal the start menu's hidden JOIN SESSION button (the game's own
-- join panel: Direct Connect address box + LAN Sessions list) and LOG what its buttons do - the game's
-- own behaviour runs unchanged. Rollback: JOIN_BUTTON = false (and JOINMENU_WATCH = false for the logs).
JOIN_BUTTON = true
JOINMENU_WATCH = false   -- 24 Dec 22:37 clean-up (the hooks the join menu needs still go in)
function DA_showJoinButton(panel, why)
  if not JOIN_BUTTON then return end
  local b
  pcall(function() b = panel.JoinSession_Selection end)
  if not (b and b:IsValid()) then return end
  if MS_JOIN_LAYOUT then
    local okH = pcall(function() b:SetShowState(false) end)
    if not DA_jbHiddenLogged then DA_jbHiddenLogged = true; log("[joinmenu] JOIN GAME hidden on the start menu (joining is in Manage Session now) -> %s", okH and "ok" or "failed") end
    pcall(DA_joinMenuHooks)
    return
  end
  pcall(function() b._IsNavigable = true end)
  pcall(function() b.SelectionLabel = FText("JOIN GAME") end)
  pcall(function() b.T_SelectionLabel:SetText(FText("JOIN GAME")) end)
  local ok, err = pcall(function() b:SetShowState(true) end)
  local label = "?"
  pcall(function() label = b.T_SelectionLabel:GetText():ToString() end)
  log("[joinmenu] JOIN SESSION shown (%s): %s, label '%s'", why, ok and "ok" or tostring(err), label)
  pcall(DA_joinMenuHooks)
end
DA_jm = DA_jm or { hooked = {}, count = {} }
DA_JM_BASE = "/Game/_UI/Widgets/PANELS/Start_Screen/"
DA_JM_HOOKS = {
  DA_JM_BASE .. "W_Panel_Start_Menu.W_Panel_Start_Menu_C:OnJoinSession_Pressed",
  DA_JM_BASE .. "W_Panel_Start_Menu.W_Panel_Start_Menu_C:OnJoinSession_Previous",
  DA_JM_BASE .. "W_Panel_Start_Menu.W_Panel_Start_Menu_C:OnQuickplay_Pressed",
  DA_JM_BASE .. "W_Panel_JoinSession.W_Panel_JoinSession_C:BP_Initialize_InGame",
  DA_JM_BASE .. "W_Panel_JoinSession.W_Panel_JoinSession_C:OnDirectConnect_Pressed",
  DA_JM_BASE .. "W_Panel_JoinSession.W_Panel_JoinSession_C:OnLanSessions_Previous",
  DA_JM_BASE .. "W_Panel_JoinSession.W_Panel_JoinSession_C:DoGet_ShouldShowQuickJoin",
  DA_JM_BASE .. "W_Panel_JoinSession.W_Panel_JoinSession_C:UpdateNetworkSessionStateText",
  DA_JM_BASE .. "W_Panel_JoinSession_LanSessions.W_Panel_JoinSession_LanSessions_C:RefreshLanSessions",
  DA_JM_BASE .. "W_Panel_JoinSession_LanSessions.W_Panel_JoinSession_LanSessions_C:OnRefresh_Pressed",
  DA_JM_BASE .. "W_Panel_JoinSession_LanSessions.W_Panel_JoinSession_LanSessions_C:OnFoundSessions",
  DA_JM_BASE .. "W_Panel_JoinSession_Session_Entry.W_Panel_JoinSession_Session_Entry_C:OnSetData",
  DA_JM_BASE .. "W_Panel_JoinSession_Session_Entry.W_Panel_JoinSession_Session_Entry_C:JoinSession",
}
function DA_joinMenuTypedText(panel)
  local t = "?"
  pcall(function()
    local ti = panel.W_CotH_UI_Navigable_TextInput
    for _, name in ipairs({ "GetText", "GetInputText" }) do
      local ok, v = pcall(function() return ti[name](ti) end)
      if ok and v then pcall(function() t = v:ToString() end); if t ~= "?" then return end end
    end
    for _, tb in pairs(FindAllOf("EditableTextBox") or {}) do
      if tb:IsValid() and tb:GetFullName():find(ti:GetFName():ToString(), 1, true) then t = tb:GetText():ToString(); return end
    end
    for _, tb in pairs(FindAllOf("EditableText") or {}) do
      if tb:IsValid() and tb:GetFullName():find(ti:GetFName():ToString(), 1, true) then t = tb:GetText():ToString(); return end
    end
  end)
  return t
end
-- 21 Dec 23:58: the debug join buttons only play their sound (their press isn't wired up in this build).
-- When one of them is pressed, call the game's own handler for it - the one its menu would have called -
-- unless the game already did. Buttons: start menu JOIN GAME, join panel Direct Connect, LAN Refresh.
DA_JM_BUTTONS = {
  { field = "JoinSession_Selection",     owner = "W_Panel_Start_Menu_C",             fn = "OnJoinSession_Pressed" },
}
function DA_jmButtonPressed(btn)
  local bname = ""
  pcall(function() bname = btn:GetFName():ToString() end)
  for _, e in ipairs(DA_JM_BUTTONS) do
    if bname:find(e.field, 1, true) then
      local owner
      pcall(function()
        for _, o in pairs(FindAllOf(e.owner) or {}) do
          if o:IsValid() and not o:GetFullName():find("Default__", 1, true) then
            local f; pcall(function() f = o[e.field] end)
            if f and f:IsValid() and f:GetAddress() == btn:GetAddress() then owner = o; break end
          end
        end
      end)
      if not owner then log("[joinmenu] %s pressed but its menu wasn't found", bname); return end
      DA_jmLastPress = DA_jmLastPress or {}
      local nowT = os.time()
      if DA_jmLastPress[e.field] and nowT - DA_jmLastPress[e.field] < 1 then return end   -- one press, however many hooks saw it
      DA_jmLastPress[e.field] = nowT
      local before = DA_jm.count[e.fn] or 0
      ExecuteWithDelay(150, function() ExecuteInGameThread(function()
        if (DA_jm.count[e.fn] or 0) > before then
          log("[joinmenu] %s pressed - the game handled it itself", bname)
          if e.fn == "OnJoinSession_Pressed" then ExecuteWithDelay(700, function() ExecuteInGameThread(function() pcall(DA_joinScreenReport, owner) end) end) end
          return
        end
        local ok, err = pcall(function() owner[e.fn](owner, btn) end)   -- InFromButtonWidget = the pressed button
        log("[joinmenu] %s pressed - calling the game's %s -> %s", bname, e.fn, ok and "ok" or tostring(err))
        if e.fn == "OnJoinSession_Pressed" then DA_joinPanelFilled = false; DA_joinPanelStatus = DA_JOIN_HINT; ExecuteWithDelay(300, function() ExecuteInGameThread(function() pcall(DA_joinPanelTidy) end) end) end
        if e.fn == "OnJoinSession_Pressed" then ExecuteWithDelay(700, function() ExecuteInGameThread(function() pcall(DA_joinScreenReport, owner) end) end) end
      end) end)
      return
    end
  end
end
-- 24 Dec 13:40 (approved, read-only): how does the game open its join screen? Logged once per press of
-- JOIN GAME: every join screen, where it sits (outer objects and parent widgets), whether it is on screen,
-- and the start menu's own join-related functions. Nothing is changed.
JOIN_SCREEN_REPORT = false   -- 24 Dec 22:37 clean-up
function DA_joinScreenReport(owner)
  if not JOIN_SCREEN_REPORT then return end
  local okO, on = pcall(function() return owner:GetFullName() end)
  log("[joinscreen] JOIN GAME pressed on %s", okO and tostring(on) or "?")
  pcall(function()
    local fns = {}
    for _, f in ipairs(DA_listFns(owner)) do
      local l = f.name:lower()
      if l:find("join") or l:find("session") or l:find("panel") or l:find("screen") or l:find("switch") or l:find("show") then fns[#fns + 1] = f.name .. "(" .. f.params .. ")" end
    end
    log("[joinscreen] start menu functions: %s", table.concat(fns, ", "):sub(1, 1500))
  end)
  for _, jp in pairs(FindAllOf("W_Panel_JoinSession_C") or {}) do
    if DA_valid(jp) and not jp:GetFullName():find("Default__", 1, true) then
      local inV, vis = "?", "?"
      pcall(function() inV = tostring(jp:IsInViewport()) end)
      pcall(function() vis = tostring(jp:IsVisible()) end)
      local outers, parents = {}, {}
      pcall(function() local o = jp:GetOuter(); local d = 0; while o and o:IsValid() and d < 8 do outers[#outers + 1] = o:GetFName():ToString(); o = o:GetOuter(); d = d + 1 end end)
      pcall(function() local w = jp:GetParent(); local d = 0; while w and w:IsValid() and d < 12 do parents[#parents + 1] = w:GetFName():ToString(); w = w:GetParent(); d = d + 1 end end)
      log("[joinscreen] %s inViewport=%s visible=%s", jp:GetFName():ToString(), inV, vis)
      log("[joinscreen]   outers: %s", table.concat(outers, " < "))
      log("[joinscreen]   parent widgets: %s", table.concat(parents, " < "))
    end
  end
  for _, sw in pairs(FindAllOf("WidgetSwitcher") or {}) do
    pcall(function()
      if sw:GetFullName():find("Start_Menu", 1, true) or sw:GetFullName():find("Main_Menu", 1, true) then
        log("[joinscreen] switcher %s active index %s", sw:GetFullName():sub(1, 200), tostring(sw:GetActiveWidgetIndex()))
      end
    end)
  end
end
if JOIN_BUTTON then
  local okB, errB = pcall(function()
    RegisterHook("/Game/_Code/tuqUI/Base/Widgets/W_Tuq_UI_Button.W_Tuq_UI_Button_C:DoOnButtonPressed", function(ctx)
      local b; pcall(function() b = ctx:get() end)
      if b then pcall(DA_jmButtonPressed, b) end
    end)
  end)
  DA_jmButtonHookPending = not okB
  log("[joinmenu] watch button presses -> %s", okB and "on" or "later (button class not loaded yet)")
end
-- 22 Dec 00:04 (approved, step 2): the join panel's Connect button calls the game's own "join session at
-- this address" (RequestTransitionToJoinSession), which asks the dead online service and fails with
-- "Not connected to online services". Take it over: close that prompt (as OK), remember the address in
-- join_address.txt, connect straight to it (ClientTravel, a few retries) and create this PC's hero once
-- in (unless it already has one). You join as the character shown on the main menu. Also tidy the panel:
-- status line instead of "<MISSING STRING TABLE ENTRY>", address box pre-filled with the last address.
-- Rollback: JOIN_DIRECT = false (JOIN_PANEL_TIDY = false for the panel text only).
JOIN_DIRECT = true
JOIN_PANEL_TIDY = true
ONLINE_CODE_JOIN = true
CODE_LAN_FIRST = true   -- 24 Dec 14:24: a typed code is looked for on the home network first
-- 24 Dec 14:24 (approved): while the join page is on screen, keep the box in capitals, letters only, at most
-- 4 (unless digits/dots show it is an address). Checked 6 times a second, only while the page is visible.
function DA_joinBoxWatch()
  if DA_joinBoxWatching then return end
  DA_joinBoxWatching = true
  local function tick()
    local tb = DA_joinBox
    local vis = false
    pcall(function() vis = DA_valid(tb) and DA_valid(DA_joinBoxPanel) and DA_joinBoxPanel:IsVisible() end)
    if not vis then DA_joinBoxWatching = false; return end
    pcall(function()
      local t = tb:GetText():ToString()
      if not t:find("[%d%.:]") then
        local c = t:upper():gsub("[^A-Z]", ""):sub(1, 4)
        if c ~= t then tb:SetText(FText(c)) end
      end
    end)
    ExecuteWithDelay(150, function() ExecuteInGameThread(tick) end)
  end
  tick()
end
DA_JOIN_HINT = "Enter the host's 4-letter code"
DA_joinPanelStatus = DA_JOIN_HINT
function DA_writeJoinAddress(addr)
  local f = io.open(DA_modDir .. "/join_address.txt", "w")
  if f then f:write(addr .. "\n"); f:close(); return true end
  return false
end
function DA_joinMsg(text)
  log("[direct] %s", text)
  DA_joinPanelStatus = text
  pcall(DA_joinPanelTidy)
end
function DA_rememberedCode()
  for _, fn in ipairs({ "/join_code.txt", "/bridge_join.txt" }) do
    local f = io.open(DA_modDir .. fn, "r")
    if f then
      local c = (f:read("l") or ""):upper():match("^%s*(%u%u%u%u)%s*$"); f:close()
      if c then return c end
    end
  end
end
-- 29 Dec 21:10 (approved, tester logs): hosting and joining now cancel each other cleanly.
-- Pressing HOST while a join is still trying stops the join (its retries kept going with the helper
-- already stopped); pressing JOIN while hosting stops hosting first (hosting used to cancel the join 3 s
-- later). Rollback: HOST_JOIN_EXCLUSIVE = false.
HOST_JOIN_EXCLUSIVE = true
function DA_cancelJoin(why)
  local f = DA_follow
  if not (f and f.active) then return false end
  f.active = false
  log("[join] cancelling the join in progress (%s) after %d tries", tostring(why), f.tries or 0)
  pcall(DA_waitOverlayHide, "join cancelled")
  if DA_br.role == "join" then pcall(DA_dllCall, "da_bridge_stop"); DA_br.role, DA_br.code, DA_br.status = nil, nil, nil end
  os.remove(DA_modDir .. "/bridge_join.txt"); DA_br.joinCode = nil
  local t = io.open(DA_modDir .. "/bridge_test.txt", "r"); BRIDGE_TEST = t ~= nil; if t then t:close() end
  return true
end
function DA_stopHostingForJoin()
  if not DA_hosting then return end
  log("[host] joining another game - stopping hosting on this PC first")
  DA_hosting = false
  if DA_br.role == "host" then pcall(DA_dllCall, "da_bridge_stop"); DA_br.role, DA_br.code, DA_br.status = nil, nil, nil end
  os.remove(DA_modDir .. "/beacon.txt"); DA_beaconLast = nil
end
function DA_alreadyJoining(tag)
  log("[%s] already joining - ignored", tag)
  pcall(DA_joinMsg, "Still joining - please wait")
  ExecuteWithDelay(300, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 10) end) end)
end
function DA_directJoin(addr, lanChecked)
  if not JOIN_DIRECT then return end
  if HOST_JOIN_EXCLUSIVE and not (DA_follow and DA_follow.active) then pcall(DA_stopHostingForJoin) end
  if DA_suppressPrompts then DA_suppressPrompts(45) end
  addr = (addr or ""):gsub("%s+", "")
  -- 24 Dec 14:24 (approved): tidy what was typed. Digits, dots or a colon = a home-network address (odd
  -- characters dropped). Otherwise it is a code: capitals, letters only, exactly 4, never I or O - anything
  -- else gets a message instead of a silent failure. A code is first looked for on the home network (the
  -- host's announcement carries its code) and joined there directly; if it isn't there, through the bridge.
  if ONLINE_CODE_JOIN and addr ~= "" then
    if addr:find("[%d%.:]") then
      addr = addr:gsub("[^%w%.:%-]", "")
    else
      local code = addr:upper():gsub("[^A-Z]", "")
      if #code ~= 4 then
        return DA_joinMsg(string.format("Codes are 4 letters - that was %d", #code))
      end
      if code:find("[IO]") then
        return DA_joinMsg("Codes never use the letters I or O")
      end
      local jf = io.open(DA_modDir .. "/join_code.txt", "w"); if jf then jf:write(code .. "\n"); jf:close() end
      if CODE_LAN_FIRST and not lanChecked then
        if DA_follow and DA_follow.active then DA_alreadyJoining("direct"); return end
        DA_joinMsg("Looking for game " .. code .. "...")
        DA_lanDiscover(function(list)
          for _, h in ipairs(list or {}) do
            if h.code == code and h.ip ~= "127.0.0.1" and DA_verDiffers(h) then
              log("[direct] code %s is %s but it runs DATools %s (this PC %s) - not joining", code, h.addr, h.ver, DATOOLS_VERSION)
              return DA_joinMsg(string.format("Host has DATools %s - you have %s. Both PCs need the same version", h.ver, DATOOLS_VERSION))
            end
            if h.code == code and h.ip ~= "127.0.0.1" then
              log("[direct] code %s is %s on the home network - joining it directly", code, h.addr)
              DA_joinPanelStatus = "Found " .. code .. " on your network - joining..."
              return pcall(DA_directJoin, h.addr, true)
            end
          end
          log("[direct] code %s is not on the home network - joining online through the bridge", code)
          pcall(DA_directJoin, code, true)
        end, true)
        return
      end
      addr = code
    end
  end
  -- 24 Dec 13:24 (approved, stage 6a): the JOIN GAME box takes a 4-letter online code as well as an
  -- address. A code joins through the bridge (remembered in bridge_join.txt); an address is a home-network
  -- join and clears any remembered code. Rollback: ONLINE_CODE_JOIN = false.
  local viaCode
  if ONLINE_CODE_JOIN and addr ~= "" then
    local code = addr:upper():match("^(%a%a%a%a)$")
    if code then
      if code:find("[IO]") then
        log("[direct] '%s' looks like a code but codes never use I or O", code)
        DA_joinPanelStatus = "Online codes never use the letters I or O - check the code and press Connect again"
        pcall(DA_joinPanelTidy); return
      end
      local f = io.open(DA_modDir .. "/bridge_join.txt", "w"); if f then f:write(code .. "\n"); f:close() end
      DA_br.joinCode = code; BRIDGE_TEST = true; viaCode = code
      log("[direct] online code %s typed - joining through the bridge", code)
      addr = "127.0.0.1:" .. tostring(BRIDGE_PORT)
    elseif DA_bridgeJoinCode() then
      os.remove(DA_modDir .. "/bridge_join.txt")
      DA_br.joinCode = nil
      local t = io.open(DA_modDir .. "/bridge_test.txt", "r"); BRIDGE_TEST = t ~= nil; if t then t:close() end
      if DA_br.role == "join" then pcall(DA_dllCall, "da_bridge_stop"); DA_br.role, DA_br.code, DA_br.status = nil, nil, nil end
      log("[direct] address typed - home-network join, the remembered online code is cleared")
    end
  end
  if addr == "" or addr:lower() == "localhost" then log("[direct] no usable address ('%s') - leaving it to the game", addr); return end
  if not addr:find(":", 1, true) then addr = addr .. ":7777" end
  if DA_follow and DA_follow.active then DA_alreadyJoining("direct"); return end
  log("[direct] Connect pressed for %s - joining it directly (the game's own lookup needs the old online service)", addr)
  log("[direct] address saved for next time / follow-the-host -> %s", tostring(DA_writeJoinAddress(addr)))
  if viaCode then DA_joinPanelStatus = "Joining online game " .. viaCode .. "..."
  elseif not tostring(DA_joinPanelStatus):find("^Found") then DA_joinPanelStatus = "Connecting to " .. addr .. "..." end
  pcall(DA_joinPanelTidy)
  ExecuteWithDelay(300, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 10, { "online services" }) end) end)
  ExecuteWithDelay(300, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 10, { "find", "session" }) end) end)
  DA_follow = { active = true, direct = true, addr = addr, t0 = os.time(), tries = 0, giveup = 40 }
  -- 24 Dec 12:01 (approved): through the bridge, wait for the host's "camp is online" (relayed by the
  -- bridge) before connecting, up to 120 s, instead of 5 blind tries in 40 s (PC1 was still loading camp).
  if BRIDGE_PORT and addr == ("127.0.0.1:" .. BRIDGE_PORT) then
    -- 24 Dec 12:29: waiting first let the game's own Quick Play start loading its solo camp, and connecting
    -- in the middle of that left its transition screen up (black screen). Connect at once again, as before
    -- 12:01; only the give-up time is longer (120 s, retry every 8 s) for a host still loading camp.
    DA_follow.giveup = 120
    DA_follow.viaCode = viaCode or DA_bridgeJoinCode()
    pcall(DA_bridgeAddr, addr)
    log("[direct] through the bridge - bridge started, connecting now (retry every %d s, up to 120 s)", FOLLOW_RETRY_S)
  end
  pcall(function() DA_follow.oldPC = firstLocalPC():GetFullName() end)
  ExecuteWithDelay(1200, function() ExecuteInGameThread(function() local ok, e = pcall(DA_followTick); if not ok then log("[direct] error: %s", tostring(e)) end end) end)
end
-- 22 Dec 01:05: a game crash (01:02:45, null read inside this code's ExecuteWithDelay) came from
-- touching the join panel while the game was still building it (start menu opening on Esc). Every widget
-- is now checked valid first, and only a panel that is on screen is touched (pcall can't catch a crash).
function DA_valid(o)
  local ok, v = pcall(function() return o ~= nil and o:IsValid() end)
  return ok and v
end
-- 24 Dec 14:03 (approved): join page layout. Title JOIN GAME; short white hint (yellow only for messages);
-- "Hostname / IP" -> CODE; bigger code box; CONNECT in menu size under the box; the group moved to the middle;
-- the (empty) home-network list kept hidden. Text is set every time; sizes/positions once per opening,
-- measured from the game's own layout first. Rollback: JOIN_PAGE_STYLE = false.
JOIN_PAGE_STYLE = true
DA_joinStyled = DA_joinStyled or {}
function DA_jpTexts(panel)
  local pn = panel:GetFName():ToString()
  local out = {}
  for _, tb in pairs(FindAllOf("TextBlock") or {}) do
    if DA_valid(tb) then
      local full = tb:GetFullName()
      if full:find("/Engine/Transient", 1, true) and full:find("." .. pn .. ".", 1, true) then out[#out + 1] = tb end
    end
  end
  return out
end
function DA_joinPageText(panel)
  if not JOIN_PAGE_STYLE then return end
  local hint = DA_joinPanelStatus == DA_JOIN_HINT
  local st; pcall(function() st = panel.txtStatus end)
  if DA_valid(st) then
    pcall(function()
      local c = hint and { R = 1, G = 1, B = 1, A = 1 } or { R = 1, G = 0.85, B = 0.15, A = 1 }
      st:SetColorAndOpacity({ SpecifiedColor = c, ColorUseRule = 0 })
    end)
    -- 24 Dec 14:44: shrinking by render scale left the game laying the line out at full size, so wrapping
    -- looked far too narrow (5 lines). Make the font itself smaller instead (60%), once; fall back to the
    -- render scale only if the font can't be changed.
    DA_jpFont = DA_jpFont or {}
    local fk = st:GetFullName()
    if DA_jpFont[fk] == nil then
      local okF, eF = pcall(function()
        local f = st.Font
        DA_jpFontSize = DA_jpFontSize or f.Size
        f.Size = math.floor(DA_jpFontSize * 0.6 + 0.5)
        st:SetFont(f)
      end)
      DA_jpFont[fk] = okF
      log("[joinpage] status line font %s -> %s", tostring(DA_jpFontSize), okF and "60%" or ("failed: " .. tostring(eF)))
    end
    if DA_jpFont[fk] then pcall(function() st:SetRenderScale({ X = 1, Y = 1 }) end)
    else pcall(function() st:SetRenderScale({ X = 0.6, Y = 0.6 }) end) end
    -- 24 Dec 14:38: a long message made the page wider and the game re-centred everything to the right.
    -- Wrap the line at a fixed width (narrower than the page) and centre it, so the page never grows.
    local okW = pcall(function() st.WrapTextAt = 1600 end)
    local okA = pcall(function() st:SetAutoWrapText(true) end)
    pcall(function() st:SetJustification(1) end)   -- 1 = centre
    if not DA_jpWrapLogged then DA_jpWrapLogged = true; log("[joinpage] status line wrap: WrapTextAt %s, AutoWrapText %s", tostring(okW), tostring(okA)) end
    -- 14:41: still moved. Safety net: after any text change, compare the page's width with its width when it
    -- was laid out, and shift it back by half the difference so it stays centred whatever the text.
    ExecuteWithDelay(120, function() ExecuteInGameThread(function() pcall(DA_joinPageRecentre, panel) end) end)
  end
  local key = panel:GetFullName()
  if DA_joinStyled[key] == "texts" or DA_joinStyled[key] == "done" then return end
  local changed = {}
  for _, tb in pairs(DA_jpTexts(panel)) do
    local t = ""; pcall(function() t = tb:GetText():ToString() end)
    local up = t:upper()
    if up == "JOIN SESSION" then pcall(function() tb:SetText(FText("JOIN GAME")) end); changed[#changed + 1] = "title"
    elseif up:find("HOSTNAME", 1, true) then pcall(function() tb:SetText(FText("CODE")) end); changed[#changed + 1] = "label"
    end
  end
  local b; pcall(function() b = panel.W_DirectConnect_Selection end)
  if DA_valid(b) then
    pcall(function() b.SelectionLabel = FText("CONNECT") end)
    pcall(function() b.T_SelectionLabel:SetText(FText("CONNECT")) end)
    changed[#changed + 1] = "connect"
  end
  local lan; pcall(function() lan = panel.W_Panel_JoinSession_LanSessions end)
  if DA_valid(lan) then pcall(function() lan:SetVisibility(1) end) end
  DA_joinStyled[key] = "texts"
  log("[joinpage] texts: %s", table.concat(changed, ", "))
  ExecuteWithDelay(250, function() ExecuteInGameThread(function() pcall(DA_joinPageLayout, panel) end) end)
end
function DA_joinPageRecentre(panel)
  if not DA_valid(panel) then return end
  local a = DA_joinApplied and DA_joinApplied[panel:GetFullName()]
  if not a then return end
  local w = 0; pcall(function() w = panel:GetDesiredSize().X end)
  if not w or w <= 0 then return end
  if not a.w0 then
    if DA_joinPanelStatus == DA_JOIN_HINT then a.w0 = w end   -- learn the normal width while the short hint shows
    return
  end
  local dx = a[1] - (w - a.w0) / 2
  if a.lastDx ~= dx then
    a.lastDx = dx
    pcall(function() panel:SetRenderTranslation({ X = dx, Y = a[5] or 0 }) end)
    log("[joinpage] page width %.0f (was %.0f when laid out) - page moved to %.0f to stay centred", w, a.w0, dx)
  end
end
function DA_joinPageLayout(panel)
  if not DA_valid(panel) then return end
  local key = panel:GetFullName()
  if DA_joinStyled[key] == "done" then return end
  DA_joinStyled[key] = "done"
  -- 24 Dec 14:13: second pass. Measuring positions failed and the per-item moves pushed the box off the left
  -- edge. Now: the box grows to the right (left pivot), CONNECT stays on the box's row just past the bigger
  -- box, and the WHOLE page is moved so its column sits in the middle of the screen. Errors are logged.
  local box, btn, vb
  pcall(function() box = panel.W_CotH_UI_Navigable_TextInput end)
  pcall(function() btn = panel.W_DirectConnect_Selection end)
  pcall(function() vb = panel.VBox_Main end)
  local BOX_SCALE, BTN_SCALE = 1.6, 1.3
  local wll = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
  local vwL, vhL = 1920, 1080
  local okV, eV = pcall(function()
    local pc = firstLocalPC()
    local vs, sc = wll:GetViewportSize(pc), wll:GetViewportScale(pc)
    sc = (sc and sc > 0) and sc or 1
    vwL, vhL = vs.X / sc, vs.Y / sc
  end)
  local function dsize(w)
    local x, y, err = nil, nil, nil
    local ok, e = pcall(function() local d = w:GetDesiredSize(); x, y = d.X, d.Y end)
    if not ok then err = tostring(e) end
    return x, y, err
  end
  local bw, bh, be = dsize(box)
  local cw, ch, ce = dsize(btn)
  local pw, ph, pe = dsize(panel)
  log("[joinpage] viewport %.0fx%.0f (%s); desired sizes: box %s x %s %s, connect %s x %s %s, page %s x %s %s",
    vwL, vhL, okV and "ok" or tostring(eV), tostring(bw), tostring(bh), be or "", tostring(cw), tostring(ch), ce or "",
    tostring(pw), tostring(ph), pe or "")
  DA_joinApplied = DA_joinApplied or {}
  local a = DA_joinApplied[key]
  if not a then
    -- page column: the start menu draws its pages in a column whose centre is about 24% across the screen
    -- (photo 14:13: title centred at 462 of 1920). Move the whole page so that column is centred.
    local dxPage = vwL * (0.5 - 462 / 1920)
    local dyGroup = vhL * 0.18
    -- 24 Dec 14:17: CONNECT under the box, centred on it. Worked out from the photo at 14:17 and the logged
    -- sizes (box row 860, CONNECT 891, page 1854 wide, in a 3840-wide layout): the box's middle is 636 to
    -- the left of CONNECT's middle, and CONNECT needs to drop 150 to clear the bigger box.
    local u = vwL / 3840
    -- 24 Dec 14:35: tightened from the photo. Title and hint come down 220 px (440 here); the code box keeps its
    -- place just under the hint (group -11), and the code + box + CONNECT group moves right 118 px (236 here)
    -- so the box row is centred under the title instead of hanging to the left.
    a = { dxPage, -11 * u, -636 * u, 150 * u, 440 * u, 236 * u }
    DA_joinApplied[key] = a
  end
  if not a.w0 and pw and pw > 0 then a.w0 = pw end   -- the page's width with the short hint
  pcall(function() panel:SetRenderTranslation({ X = a[1], Y = a[5] or 0 }) end)
  a.lastDx = a[1]
  if DA_valid(vb) then pcall(function() vb:SetRenderTranslation({ X = a[6] or 0, Y = a[2] }) end) end
  if DA_valid(box) then
    pcall(function() box:SetRenderTransformPivot({ X = 0, Y = 0.5 }) end)
    pcall(function() box:SetRenderScale({ X = BOX_SCALE, Y = BOX_SCALE }) end)
  end
  if DA_valid(btn) then
    pcall(function() btn:SetRenderTransformPivot({ X = 0.5, Y = 0.5 }) end)
    pcall(function() btn:SetRenderScale({ X = BTN_SCALE, Y = BTN_SCALE }) end)
    pcall(function() btn:SetRenderTranslation({ X = a[3], Y = a[4] or 0 }) end)
  end
  -- the CODE label: bigger, growing to the left so it doesn't cover the box
  for _, tb in pairs(DA_jpTexts(panel)) do
    local t = ""; pcall(function() t = tb:GetText():ToString() end)
    if t == "CODE" then
      pcall(function() tb:SetRenderTransformPivot({ X = 1, Y = 0.5 }) end)
      pcall(function() tb:SetRenderScale({ X = 2.0, Y = 2.0 }) end)
    end
  end
  if ONLINE_CODE_JOIN then
    local pn = panel:GetFName():ToString()
    for _, cls in ipairs({ "EditableTextBox", "EditableText" }) do
      for _, tb in pairs(FindAllOf(cls) or {}) do
        pcall(function()
          if tb:GetFullName():find("/Engine/Transient", 1, true) and tb:GetFullName():find(pn, 1, true) then
            if tb:GetText():ToString():lower() == "localhost" then tb:SetText(FText("")); log("[joinpage] cleared the leftover 'localhost'") end
            tb:SetHintText(FText(""))
          end
        end)
      end
    end
  end
  log("[joinpage] page moved right %.0f, group down %.0f, CONNECT moved %.0f,%.0f (box x%.1f, connect x%.1f, CODE x2)", a[1], a[2], a[3], a[4] or 0, BOX_SCALE, BTN_SCALE)
end
function DA_joinPanelTidy()
  if not JOIN_PANEL_TIDY then return end
  for _, panel in pairs(FindAllOf("W_Panel_JoinSession_C") or {}) do
    local onScreen = false
    if DA_valid(panel) and not panel:GetFullName():find("Default__", 1, true) then
      pcall(function() onScreen = panel:IsVisible() end)
    end
    if onScreen then
      -- a new opening: style it again (at most once per 5 s, so a box that won't pre-fill doesn't re-measure)
      if not DA_joinPanelFilled then
        local k = panel:GetFullName()
        DA_joinStyledAt = DA_joinStyledAt or {}
        if os.time() - (DA_joinStyledAt[k] or 0) >= 5 then DA_joinStyled[k] = nil; DA_joinStyledAt[k] = os.time() end
      end
      local st; pcall(function() st = panel.txtStatus end)
      if DA_valid(st) then pcall(function() st:SetText(FText(DA_joinPanelStatus)) end) end
      pcall(DA_joinPageText, panel)
      if ONLINE_CODE_JOIN and DA_joinPanelFilled then pcall(DA_joinBoxWatch) end
      local ti; pcall(function() ti = panel.W_CotH_UI_Navigable_TextInput end)
      if not DA_joinPanelFilled and DA_valid(ti) then
        local addr = (ONLINE_CODE_JOIN and (DA_rememberedCode() or "")) or readAddress()   -- 24 Dec 14:13: codes only
        local done = false
        pcall(function()
          local tiName = ti:GetFName():ToString()
          for _, cls in ipairs({ "EditableTextBox", "EditableText" }) do
            for _, tb in pairs(FindAllOf(cls) or {}) do
              if not done and tb:IsValid() and tb:GetFullName():find("/Engine/Transient", 1, true) and tb:GetFullName():find(panel:GetFName():ToString(), 1, true) and tb:GetFullName():find(tiName, 1, true) then
                tb:SetText(FText(addr)); done = true; DA_joinBox = tb; DA_joinBoxPanel = panel
                if ONLINE_CODE_JOIN then pcall(function() tb:SetHintText(FText("")) end) end   -- 24 Dec 14:17: no "localhost"
              end
            end
          end
        end)
        if done then DA_joinPanelFilled = true; log("[direct] address box pre-filled with %s", addr); if ONLINE_CODE_JOIN then pcall(DA_joinBoxWatch) end end
      end
    end
  end
end
if JOIN_DIRECT then
  local okD, errD = pcall(function()
    RegisterHook("/Script/CotH.ArctosHelperLib:RequestTransitionToJoinSession", function(ctx, a1)
      local addr = ""
      pcall(function() local v = a1:get(); addr = v.ToString and v:ToString() or tostring(v) end)
      ExecuteInGameThread(function() pcall(DA_directJoin, addr) end)
    end)
  end)
  log("[direct] watch the join panel's Connect -> %s", okD and "on" or tostring(errD))
end
-- ===== Idle pause (22 Dec 18:10, asked for) =====
-- The game crashed at 06:33 after sitting idle in camp for ~5 hours, inside UE4SS while mod code ran.
-- After 15 minutes with nothing changing (player 1 not moving or turning, no menu opened, no other
-- player, no mission change), the mod's repeating loops skip their work and the breadcrumbs stop.
-- Any change resumes at once. Hooks keep running. Rollback: IDLE_PAUSE = false.
IDLE_PAUSE = true
IDLE_AFTER_S = 15 * 60
JUMP_HOOK_SOLO_SKIP = true
DA_idle = { paused = false, sig = nil, since = os.time() }
IDLE_PS_FAST = true
function DA_idleSignature()
  local p1pc, p2pc = findPlayers()
  local two = false
  pcall(function() two = p2pc ~= nil and DA_valid(p2pc) and DA_valid(p2pc.Pawn) end)
  DA_twoPlayers = two
  local parts = { tostring(two), tostring(lastPanelLabel), tostring(DA_missionStatus or "") }
  pcall(function()
    local pawn = p1pc.Pawn
    if DA_valid(pawn) then
      local l = pawn:K2_GetActorLocation()
      parts[#parts + 1] = pawn:GetFName():ToString()
      parts[#parts + 1] = string.format("%d,%d,%d", math.floor(l.X / 20), math.floor(l.Y / 20), math.floor(l.Z / 20))
    else parts[#parts + 1] = "nopawn" end
  end)
  pcall(function()
    local r = p1pc:GetControlRotation()
    parts[#parts + 1] = string.format("%d,%d", math.floor(r.Pitch), math.floor(r.Yaw))
  end)
  -- 22 Dec 23:12 (found with the frame probe): FindAllOf("PlayerState") here cost ~104 ms EVERY SECOND - the
  -- 1-2 s stutter (this raw timer is outside the [perf] timer). Read the count from the game state's own
  -- player list instead. Rollback: IDLE_PS_FAST = false.
  if IDLE_PS_FAST then
    pcall(function() parts[#parts + 1] = tostring(p1pc:GetWorld().GameState.PlayerArray:GetArrayNum()) end)
  else
    pcall(function() parts[#parts + 1] = tostring(#(FindAllOf("PlayerState") or {})) end)
  end
  return table.concat(parts, "|"), two
end
function DA_idleTick()
  if not IDLE_PAUSE then
    if DA_idle.paused then DA_idle.paused = false; log("[idle] pause switched off - resuming") end
    return
  end
  local ok, sig, two = pcall(DA_idleSignature)
  if not ok then return end
  local now = os.time()
  -- once per level, 20 s in: look for the session text on the HUD too (read-only, see DA_sessionLabelWatch)
  if SESSION_LABEL_WATCH and sig and not sig:find("nopawn", 1, true) then
    local pawnKey = sig:match("^[^|]*|[^|]*|[^|]*|([^|]*)") or "?"
    if DA_slwPawn ~= pawnKey then DA_slwPawn = pawnKey; DA_slwAt = now end
    if DA_slwAt and now - DA_slwAt >= 20 and not DA_slwSeen["hud " .. pawnKey] then
      pcall(DA_sessionLabelWatch, "hud " .. pawnKey)
    end
  end
  if sig ~= DA_idle.sig or two then
    DA_idle.sig = sig; DA_idle.since = now
    if DA_idle.paused then DA_idle.paused = false; log("[idle] activity - resuming the mod's loops") end
    return
  end
  if not DA_idle.paused and now - DA_idle.since >= IDLE_AFTER_S then
    DA_idle.paused = true
    log("[idle] nothing has changed for %d minutes - pausing the mod's loops until something moves", IDLE_AFTER_S // 60)
    if DA_crumb and DA_crumb.f then pcall(function() DA_crumb.f:flush() end) end
  end
end
-- runs on its own 1 s game-thread timer (not through the paused loop wrapper)
if LoopInGameThreadWithDelay then
  LoopInGameThreadWithDelay(1000, function() pcall(DA_idleTick) end)
  -- 22 Dec 20:55: [perf] report of the job tally (see PERF_TALLY near the top). Own raw timer, so it
  -- isn't counted itself; silent while the idle pause is on.
  -- 22 Dec 23:10 (diagnostic, read-only): frame-hitch probe. Runs once per frame on its own raw game-thread
  -- timer and measures the gap between frames; any frame over 40 ms is counted, with whether the mod's Lua
  -- memory dropped across it (= a garbage collection ran in that frame). Summary every 10 s ([frames]).
  -- Turn off: FRAME_PROBE = false.
  FRAME_PROBE = false   -- 23 Dec 18:16: off - stutter fixed and the overnight run was clean. Diagnostic: true
  DA_fp = { last = os.clock(), mem = collectgarbage("count"), n = 0, hitch = 0, gcHitch = 0, max = 0, gcs = 0, t0 = os.clock(), list = {} }
  LoopInGameThreadWithDelay(1, function() pcall(function()
    if not FRAME_PROBE then return end
    local fp, now, mem = DA_fp, os.clock(), collectgarbage("count")
    local dt = (now - fp.last) * 1000
    local gc = mem < fp.mem - 256            -- lost more than 256 KB since last frame: a collection step freed it
    if gc then fp.gcs = fp.gcs + 1 end
    fp.n = fp.n + 1
    if dt > 40 and not (DA_idle and DA_idle.paused) then
      fp.hitch = fp.hitch + 1; if gc then fp.gcHitch = fp.gcHitch + 1 end
      if dt > fp.max then fp.max = dt end
      if #fp.list < 8 then fp.list[#fp.list + 1] = string.format("%.0f%s", dt, gc and "gc" or "") end
    end
    fp.last, fp.mem = now, mem
    if now - fp.t0 >= 10 then
      if fp.hitch > 0 or fp.gcs > 0 then
        print(string.format("[DATools] [frames] 10 s: %d frames (%.0f fps), %d over 40 ms (max %.0f ms; %d of them with a Lua collection) [%s], Lua memory %.1f MB, collections freeing >256 KB: %d\n",
          fp.n, fp.n / (now - fp.t0), fp.hitch, fp.max, fp.gcHitch, table.concat(fp.list, " "), mem / 1024, fp.gcs))
      end
      fp.n, fp.hitch, fp.gcHitch, fp.max, fp.gcs, fp.t0, fp.list = 0, 0, 0, 0, 0, now, {}
    end
  end) end)
  LoopInGameThreadWithDelay(5000, function() pcall(function()
    if not (PERF_TALLY and DA_perf) then return end
    local now = os.time()
    if now - DA_perf.since < (PERF_TALLY_EVERY_S or 60) then return end
    local span = now - DA_perf.since
    local rows, total = {}, 0
    for name, e in pairs(DA_perf.t) do rows[#rows + 1] = { name, e }; total = total + e.ms end
    DA_perf.t = {}; DA_perf.since = now
    if (DA_idle and DA_idle.paused) or #rows == 0 then return end
    table.sort(rows, function(x, y) return x[2].ms > y[2].ms end)
    print(string.format("[DATools] [perf] last %d s: mod used %.0f ms of game-thread time (%.1f%%), %s, top jobs:\n",
      span, total, total / (span * 10), DEBUG_KEYS and "debug keys on" or string.format("%d debug keys off", DA_keysSkipped or 0)))
    for i = 1, math.min(10, #rows) do
      local name, e = rows[i][1], rows[i][2]
      print(string.format("[DATools] [perf]   %6.0f ms  x%-5d avg %5.1f  max %5.0f  %s\n", e.ms, e.n, e.ms / e.n, e.max, name))
    end
  end) end)
else
  print("[DATools] idle pause not available (no game-thread timers in this UE4SS)\n")
end
-- ===== Camp session label (22 Dec 18:25, asked for) =====
-- The camp HUD's "Current Session: ..." line (W_CotH_UI_HUD > W_Mission_Map_Current_Game.txtName) now
-- says what kind of game this is: LOCAL (LAN, with PUBLIC / INVITE ONLY on the host), COUCH CO-OP
-- (two or more players on one PC), or both. With neither, the game's own text (OFFLINE) is left alone.
-- The game hides this line on a joined PC; in camp it is now shown there too, without the
-- MANAGE SESSION prompt (that is the host's to use). Rollback: SESSION_LABEL = false.
SESSION_LABEL = true
function DA_sessionLabelText()
  local seats = 0
  for _ in pairs(DA_localControllers() or {}) do seats = seats + 1 end
  local p1pc = findPlayers()
  local auth = true
  pcall(function() auth = p1pc:HasAuthority() end)
  local client = not auth
  local parts = {}
  if seats >= 2 then parts[#parts + 1] = "COUCH CO-OP" end
  if DA_hosting and auth then
    -- 25 Dec 08:38 (asked for): the host always read "LOCAL - PUBLIC + ONLINE CODE X" (cut short on screen to
    -- LOCAL) even with an online player in. Now it says who is actually here: players beyond this PC's own
    -- seats, split into online (the bridge's connected peers) and home network (the rest).
    local total = seats
    pcall(function() total = p1pc:GetWorld().GameState.PlayerArray:GetArrayNum() end)
    local remote = math.max(0, total - seats)
    local code = (DA_br.role == "host" and DA_bridgeStatus() == "hosting") and DA_br.code or nil
    local online = math.min(remote, code and (DA_br.peers or 0) or 0)
    local lan = remote - online
    local priv = ((DA_lanPrivacy or "public") == "public") and "" or " (INVITE ONLY)"
    if remote == 0 then
      parts[#parts + 1] = (code and ("HOSTING - CODE " .. code) or "HOSTING ON YOUR NETWORK") .. priv
    else
      if online > 0 then parts[#parts + 1] = "ONLINE" .. (code and (" - CODE " .. code) or "") end
      if lan > 0 then parts[#parts + 1] = "LOCAL" end
      parts[#parts] = parts[#parts] .. priv
    end
  elseif client then
    if DA_br.role == "join" then parts[#parts + 1] = "ONLINE (CODE " .. DA_br.code .. ")" else parts[#parts + 1] = "LOCAL" end
  end
  if #parts == 0 then return nil, client end
  return "Current Session: " .. table.concat(parts, " + "), client
end
-- 22 Dec 21:15 (approved): the HUD list expired every 5 s and the map widget's every 10 s; each refresh is a
-- full object search (~70 ms freeze), so a hitch every 1-3 s. Now the lists are kept until the mission state
-- changes, a listed object goes away, or no listed HUD is on screen (then at most one search per 10 s).
-- Rollback: SESSION_LABEL_STICKY = false.
SESSION_LABEL_STICKY = true
DA_slc = DA_slc or { mission = nil, lastScan = -100 }
function DA_sessionLabelTick()
  if not SESSION_LABEL then return end
  local text, client = DA_sessionLabelText()
  local age = SESSION_LABEL_STICKY and 1e9 or nil
  -- 24 Dec 13:40 (approved): also start over when this PC joins or leaves a game - PC2 used up its 6 searches
  -- on the main menu while connecting and had none left once it reached camp (no banner).
  -- 25 Dec 08:38: a couch player who drops in gets a new HUD that the kept lists didn't have, so it kept the
  -- game's own text (ONLINE). Start over when the number of players on this PC changes too.
  local nSeats = 0
  for _ in pairs(DA_localControllers() or {}) do nSeats = nSeats + 1 end
  if SESSION_LABEL_STICKY and (DA_slc.mission ~= DA_missionStatus or DA_slc.client ~= tostring(client) or DA_slc.seats ~= nSeats) then
    DA_slc.mission = DA_missionStatus; DA_slc.client = tostring(client); DA_slc.seats = nSeats
    DA_findForget("W_CotH_UI_HUD_C"); DA_findForget("W_Mission_Map_Current_Game_C")
    DA_slc.lastScan = os.clock()
    DA_slc.rescans = 0; DA_slc.reported = false
  end
  local all = DA_findCached("W_Mission_Map_Current_Game_C", age or 10) or {}
  if not DA_slOnce or DA_slOnce ~= tostring(client) .. tostring(DA_missionStatus) .. tostring(text) then
    DA_slOnce = tostring(client) .. tostring(DA_missionStatus) .. tostring(text)
    log("[slabel] state: joined=%s mission=%s text=%s widgets=%d", tostring(client), tostring(DA_missionStatus), tostring(text), #all)
  end
  -- 18:55: only the HUD on screen. The 18:46 change found an old, hidden HUD (every container false).
  local liveHud = {}
  for _, h in pairs(DA_findCached("W_CotH_UI_HUD_C", age) or {}) do   -- 19:40: was FindAllOf every second (84 ms lag spikes)
    if DA_valid(h) then
      local inV = false; pcall(function() inV = h:IsInViewport() end)
      if inV then liveHud[#liveHud + 1] = h:GetFName():ToString() end
    end
  end
  -- 23 Dec 18:10 (approved): the host's label was missing - hosting from Manage Session seems to build a new
  -- HUD while the old one still counts as on screen, so the kept lists pointed at a hidden widget. Search
  -- again when no label we write to is actually visible (camp only), and cap searches at 6 per mission state
  -- (in dungeons the widget is legitimately hidden; uncapped this cost ~150 ms every 10 s there).
  local shownSomewhere = false
  for _, w in pairs(all) do
    if DA_valid(w) then
      local full = w:GetFullName()
      local onScreen = false
      for _, hn in ipairs(liveHud) do if full:find(hn .. ".", 1, true) then onScreen = true end end
      if onScreen and not full:find("Default__", 1, true) then
        if client and DA_missionStatus == 1 then
          pcall(function() if not w:IsVisible() then w:SetVisibility(4) end end)      -- 4 = shown, not clickable
          -- 18:27: on PC1 it still showed nothing - a container above it may be hidden too. Show each
          -- hidden parent up to (not including) the HUD itself, and log the chain once per widget.
          local chain, node = {}, w
          for _ = 1, 6 do
            local par; pcall(function() par = node:GetParent() end)
            if not DA_valid(par) then break end
            local pn = par:GetFName():ToString()
            if pn:find("W_CotH_UI_HUD", 1, true) then break end
            local pv = false; pcall(function() pv = par:IsVisible() end)
            chain[#chain + 1] = pn .. "=" .. tostring(pv)
            if not pv then pcall(function() par:SetVisibility(4) end) end
            node = par
          end
          if not DA_slSeen then DA_slSeen = {} end
          if not DA_slSeen[full] then
            DA_slSeen[full] = true
            local tv = "?"; pcall(function() tv = w.txtName:GetText():ToString() end)
            local wv = false; pcall(function() wv = w:IsVisible() end)
            log("[slabel] joined PC: widget visible=%s text='%s' parents: %s -> setting '%s'", tostring(wv), tv, table.concat(chain, ", "), tostring(text))
          end
          local ms; pcall(function() ms = w.W_ManageSession end)
          if DA_valid(ms) then pcall(function() if ms:IsVisible() then ms:SetVisibility(1) end end) end  -- 1 = hidden
        end
        -- 19:12: on PC1 it showed for a few frames then hid again. Log what the game changes (first 30 s,
        -- every 3 s) and put it back: the widget and its text, shown and fully opaque.
        if client and DA_missionStatus == 1 then
          DA_slDiag = DA_slDiag or {}
          local d = DA_slDiag[full] or { t0 = os.time(), last = 0 }
          DA_slDiag[full] = d
          local tn0; pcall(function() tn0 = w.txtName end)
          if os.time() - d.t0 <= 30 and os.time() - d.last >= 3 then
            d.last = os.time()
            local st = {}
            local function desc(nm, x)
              if not DA_valid(x) then st[#st + 1] = nm .. "=none"; return end
              local v, vis, op = false, "?", "?"
              pcall(function() v = x:IsVisible() end)
              pcall(function() vis = tostring(x:GetVisibility()) end)
              pcall(function() op = string.format("%.2f", x:GetRenderOpacity()) end)
              st[#st + 1] = string.format("%s visible=%s vis=%s opacity=%s", nm, tostring(v), vis, op)
            end
            desc("widget", w); desc("txtName", tn0)
            local par; pcall(function() par = w:GetParent() end); desc("parent", par)
            local ms; pcall(function() ms = w.W_ManageSession end); desc("manage", ms)
            if SLABEL_DIAG then log("[slabel] joined PC check +%ds: %s", os.time() - d.t0, table.concat(st, "; ")) end
          end
          pcall(function() if w:GetRenderOpacity() < 0.99 then w:SetRenderOpacity(1.0) end end)
          if DA_valid(tn0) then
            pcall(function() if not tn0:IsVisible() then tn0:SetVisibility(4) end end)
            pcall(function() if tn0:GetRenderOpacity() < 0.99 then tn0:SetRenderOpacity(1.0) end end)
          end
        end
        if text then
          local tn; pcall(function() tn = w.txtName end)
          if DA_valid(tn) then
            local cur = ""; pcall(function() cur = tn:GetText():ToString() end)
            if cur ~= text then pcall(function() tn:SetText(FText(text)) end) end
            local wv = false; pcall(function() wv = w:IsVisible() and tn:IsVisible() end)
            if wv then shownSomewhere = true end
          end
        end
      end
    end
  end
  if SESSION_LABEL_STICKY then
    local nothingUsable = (#liveHud == 0 or #all == 0)
    local hiddenInCamp = text and DA_missionStatus == 1 and not shownSomewhere
    if (nothingUsable or hiddenInCamp) and (DA_slc.rescans or 0) < 6 and os.clock() - DA_slc.lastScan >= 10 then
      DA_slc.lastScan = os.clock(); DA_slc.rescans = (DA_slc.rescans or 0) + 1
      log("[slabel] %s - searching again (%d/6 this state)", nothingUsable and "no HUD on screen" or "label not visible", DA_slc.rescans)
      DA_findForget("W_CotH_UI_HUD_C"); DA_findForget("W_Mission_Map_Current_Game_C")
    elseif shownSomewhere and not DA_slc.reported then
      DA_slc.reported = true
      log("[slabel] showing '%s' (mission %s, joined=%s)", tostring(text), tostring(DA_missionStatus), tostring(client))
    end
  end
end
LoopAsync(1000, function() pcall(DA_sessionLabelTick); return false end)
-- ===== Leave-game investigation (22 Dec 18:30, read-only) =====
-- A joined PC's start menu has no way to leave. When the start menu opens, log which of the game's own
-- options exist and whether they're shown (host and joined), and log the game's leave/return functions
-- when they run. Nothing is changed. Stop: LEAVE_WATCH = false.
LEAVE_WATCH = true
DA_LEAVE_FIELDS = { "Play_Selection", "Quickplay_Selection", "JoinSession_Selection", "ChangeHero_Selection",
  "ReturnToBaseCamp", "ReturnToMenu_Selection", "LeaveParty", "Options_Selection", "Credits_Selection",
  "Exit_Selection", "SwitchAccount_Selection", "TestMaps_Selection" }
DA_LEAVE_FNS = { "OnReturnToMenu_Pressed", "OnLeaveParty_Pressed", "OnReturnToBaseCamp_Pressed",
  "ShowLeaveMissionConfirmation", "LeaveMissionConfirmChange", "LeaveConfirmClose", "OnExit_Pressed",
  "UpdateStartMenuContext", "IsALeavePartyConfirmation" }
function DA_leaveWatchMenu()
  if not LEAVE_WATCH then return end
  local auth = true
  pcall(function() auth = findPlayers():HasAuthority() end)
  for _, sm in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
    if DA_valid(sm) and not sm:GetFullName():find("Default__", 1, true) then
      local vis = false; pcall(function() vis = sm:IsVisible() end)
      if vis then
        local out = {}
        for _, f in ipairs(DA_LEAVE_FIELDS) do
          local w; pcall(function() w = sm[f] end)
          if DA_valid(w) then
            local v, lbl = false, ""
            pcall(function() v = w:IsVisible() end)
            pcall(function() lbl = w.T_SelectionLabel:GetText():ToString() end)
            if lbl == "" then pcall(function() lbl = w.SelectionLabel:ToString() end) end
            out[#out + 1] = string.format("%s=%s'%s'", f, v and "shown" or "hidden", lbl)
          else
            out[#out + 1] = f .. "=none"
          end
        end
        local sig = (auth and "host" or "joined") .. table.concat(out, " ")
        if sig ~= DA_leaveSig then
          DA_leaveSig = sig
          log("[leave] start menu on the %s PC (mission %s): %s", auth and "host" or "joined", tostring(DA_missionStatus), table.concat(out, ", "))
        end
      end
    end
  end
end
function DA_leaveWatchHooks()
  if not LEAVE_WATCH or DA_leaveHooked then return end
  local base = "/Game/_UI/Widgets/PANELS/Start_Screen/W_Panel_Start_Menu.W_Panel_Start_Menu_C:"
  if not DA_ufnExists(base .. "OnReturnToMenu_Pressed") then return end
  DA_leaveHooked = true
  for _, fn in ipairs(DA_LEAVE_FNS) do
    if DA_ufnExists(base .. fn) then
      local ok = pcall(function()
        RegisterHook(base .. fn, function(ctx, a1, a2)
          local auth = true
          pcall(function() auth = findPlayers():HasAuthority() end)
          log("[leave] game called %s on the %s PC (arg1=%s arg2=%s)", fn, auth and "host" or "joined",
            DA_rwArg and DA_rwArg(a1) or "?", DA_rwArg and DA_rwArg(a2) or "?")
        end)
      end)
      if not ok then log("[leave] could not watch %s", fn) end
    end
  end
  log("[leave] watching the start menu's leave/return functions")
end
-- ===== Leave a joined game (22 Dec 18:55, approved step 2) =====
-- On a joined PC the start menu had no way out. The game's own RETURN TO MAIN MENU (hidden there) saves
-- your hero and returns to the main menu - on the host it calls RequestTransitionToMainMenu and
-- Request_CopyFromCharacter into the host's own profile (PC2 log 18:47:11). So on a joined PC: show it,
-- and hide JOIN GAME and COUCH CO-OP (not usable while joined). When it is pressed: back up the saves
-- first, note which profile should be saved, quiet the game's "connection lost" boxes, and log a
-- warning if the game saves into any other profile. Rollback: LEAVE_JOINED = false.
LEAVE_JOINED = true
function DA_isJoined()
  local auth = true
  pcall(function() auth = findPlayers():HasAuthority() end)
  return not auth
end
function DA_joinedMenu(panel, why)
  if not LEAVE_JOINED or not DA_isJoined() then return false end
  local function setShown(field, on)
    local b; pcall(function() b = panel[field] end)
    if not DA_valid(b) then return "none" end
    if on then pcall(function() b._IsNavigable = true end) end
    local ok = pcall(function() b:SetShowState(on) end)
    return ok and (on and "shown" or "hidden") or "failed"
  end
  local r = setShown("ReturnToMenu_Selection", true)
  local j = setShown("JoinSession_Selection", false)
  local c = setShown("SwitchAccount_Selection", false)
  log("[leave] joined PC menu (%s): RETURN TO MAIN MENU %s, JOIN GAME %s, COUCH CO-OP %s", tostring(why), r, j, c)
  pcall(DA_leaveHook)
  return true
end
function DA_leaveHook()
  if not LEAVE_JOINED or DA_leaveHooked2 then return end
  local fn = "/Game/_UI/Widgets/PANELS/Start_Screen/W_Panel_Start_Menu.W_Panel_Start_Menu_C:OnReturnToMenu_Pressed"
  if not DA_ufnExists(fn) then return end
  DA_leaveHooked2 = true
  local ok, err = pcall(function()
    RegisterHook(fn, function() pcall(DA_onLeavePressed) end)
  end)
  log("[leave] watch RETURN TO MAIN MENU -> %s", ok and "on" or tostring(err))
end
function DA_onLeavePressed()
  if not DA_isJoined() then return end          -- host: the game's own behaviour, untouched
  DA_leaveAt = os.time()
  if DA_suppressPrompts then DA_suppressPrompts(45) end
  -- back up first (synchronous copy), before the game writes anything
  local la = os.getenv("LOCALAPPDATA")
  if la then
    local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeLeave"
    local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
    DA_leaveBackup = dst
    log("[leave] leaving the host's game - saves backed up -> %s (%s)", dst, tostring(rc))
  else
    log("[leave] leaving - WARNING: save folder not found, no backup made")
  end
  local sg
  for _, o in pairs(FindAllOf("Tuq_Game_ECS_SaveGame_UE") or {}) do
    if DA_valid(o) and not o:GetFullName():find("Default__", 1, true) then sg = o; break end
  end
  local profile = sg and DA_joinLastPlayed and DA_joinLastPlayed(sg) or nil
  DA_leaveExpect = profile
  log("[leave] the game should save my hero into my own profile: %s", tostring(profile))
end
function DA_leaveCheckSave(desc)
  if not DA_leaveAt or os.time() - DA_leaveAt > 30 or not DA_leaveExpect then return end
  if tostring(desc):find("profile " .. DA_leaveExpect, 1, true) then
    log("[leave] save check OK: the game saved into my own profile (%s)", DA_leaveExpect)
  else
    log("[leave] WARNING: the game saved into a different profile than mine (%s) - %s. Backup: %s",
      DA_leaveExpect, tostring(desc), tostring(DA_leaveBackup))
  end
end
-- 22 Dec 01:06 (asked for): the START MENU's Quickplay button (main menu and camp) - look for a game on
-- the network first: found -> join it (from camp with the pre-join save); none -> let the game's own
-- quick play fail, close its "failed to find a session" box as OK would, and the game then opens
-- Manage Session, where the card points to HOST GAME (Local). Rollback: QUICKPLAY_LOCAL = false.
QUICKPLAY_LOCAL = true
-- 22 Dec 01:20 (asked for): the game's own online quick play runs beside ours and ends in "failed to
-- find a session" / "not connected to online services" / "couldn't connect". While a mod join or quick play
-- is in progress (DA_suppressUntil), such a box is hidden the moment it opens and closed as OK.
-- Only boxes with those words; any other box is left alone. Rollback: PROMPT_SUPPRESS = false.
PROMPT_SUPPRESS = true
-- 29 Dec: the game's network calls that end in an error box (any language). The box opening within a
-- few seconds of one of them, while a mod join / quick play is running, is closed as OK.
DA_netBox = DA_netBox or { at = -100, what = nil }
DA_NETBOX_FNS = { ShowServiceConnectionError = 6, FindSessions = 15, JoinSession = 15, LeaveMultiplayerToMainMenu = 6 }
function DA_netBoxRecent()
  if not DA_netBox.what then return false end
  return os.clock() - DA_netBox.at <= (DA_NETBOX_FNS[DA_netBox.what] or 6)
end
function DA_netBoxHooks()
  if DA_netBoxHooked then return end
  DA_netBoxHooked = true
  for fn in pairs(DA_NETBOX_FNS) do
    local ok = pcall(RegisterHook, "/Script/tuqNet.Tuq_Net_Manager_UE:" .. fn, function()
      DA_netBox.at = os.clock(); DA_netBox.what = fn
    end)
    if not ok then log("[quiet] couldn't watch %s", fn) end
  end
end
ExecuteWithDelay(4000, function() ExecuteInGameThread(function() pcall(DA_netBoxHooks) end) end)
DA_SUPPRESS_WORDS = { { "find", "session" }, { "online", "services" }, { "connect" }, { "connection", "lost" } }
function DA_suppressPrompts(seconds)
  DA_suppressUntil = math.max(DA_suppressUntil or 0, os.time() + seconds)
end
function DA_fastClosePrompt(n)
  local handled, pending = false, false
  for _, pr in pairs(FindAllOf("GenericPrompt_CotH_UI_Navigable_C") or {}) do
    if DA_valid(pr) and not pr:GetFullName():find("Default__", 1, true) then
      local pname = pr:GetFName():ToString()
      local txt = ""
      for _, tb in pairs(FindAllOf("TextBlock") or {}) do
        if DA_valid(tb) and tb:GetFullName():find(pname, 1, true) then
          local okT, t = pcall(function() return tb:GetText():ToString() end)
          if okT and t then txt = txt .. " " .. t end
        end
      end
      local low = txt:lower()
      if low:gsub("%s", "") == "" then pending = true end
      -- 29 Dec (tester report): in other languages the words never matched, so the "can't connect to
      -- online services" box stayed open over the join page. The game opens these boxes from its own
      -- network code: a box that opens just after one of those calls is closed whatever its language.
      if low:gsub("%s", "") ~= "" and DA_netBoxRecent() then
        pcall(function() pr:SetRenderOpacity(0.0) end)
        local ok = pcall(function() pr:AcceptButtonPress(0) end)
        log("[quiet] hid and closed a network box (opened %.1f s after %s) -> %s; its text: %s",
          os.clock() - DA_netBox.at, tostring(DA_netBox.what), ok and "ok" or "failed", txt:sub(1, 160))
        handled = true
        if DA_qpNoGame then DA_qpNoGame.closed = true; DA_qpNoGame.lastClose = os.time() end
        goto nextPrompt
      end
      for _, set in ipairs(DA_SUPPRESS_WORDS) do
        local all = true
        for _, w in ipairs(set) do if not low:find(w, 1, true) then all = false end end
        if all then
          pcall(function() pr:SetRenderOpacity(0.0) end)
          local ok = pcall(function() pr:AcceptButtonPress(0) end)
          log("[quiet] hid and closed the game's \"%s\" box -> %s", table.concat(set, " "), ok and "ok" or "failed")
          handled = true
          if DA_qpNoGame then DA_qpNoGame.closed = true; DA_qpNoGame.lastClose = os.time() end
          break
        end
      end
    end
    ::nextPrompt::
  end
  if not handled and (pending or n == 0) and n < 8 then
    ExecuteWithDelay(60, function() ExecuteInGameThread(function() pcall(DA_fastClosePrompt, n + 1) end) end)
  end
end
function DA_startMenuQuickplay()
  if not QUICKPLAY_LOCAL then return end
  if DA_follow and DA_follow.active then DA_alreadyJoining("quickplay"); return end
  if MS_JOIN_LAYOUT then
    log("[quickplay] Quickplay pressed - opening Manage Session (JOIN GAME / HOST GAME)")
    DA_suppressPrompts(60)
    DA_qpNoGame = { t0 = os.time(), closed = false, opened = false, searching = false }
    pcall(DA_qpNoGameTick)
    return
  end
  log("[quickplay] Quickplay pressed - looking for a game on the network first")
  DA_suppressPrompts(60)
  -- 23 Dec: with a host code in bridge_join.txt, Quick Play joins that game through the bridge (no LAN search),
  -- so it also works when the host is on another network. Menus for codes come in stage 6.
  local bcode = BRIDGE_AUTO and DA_bridgeJoinCode()
  if bcode then
    log("[quickplay] bridge code %s set - joining through the bridge", bcode)
    pcall(DA_quickJoin, "127.0.0.1:" .. tostring(BRIDGE_PORT))
    return
  end
  DA_qpNoGame = { t0 = os.time(), closed = false, opened = false, searching = true }
  DA_lanDiscover(function(list)
    list = DA_lanSameVersion(list)
    if list and #list > 0 then
      log("[quickplay] found %s '%s' - joining", list[1].addr, list[1].name)
      DA_qpNoGame = nil
      pcall(DA_quickJoin, list[1].addr)
    else
      log("[quickplay] no games found - Manage Session will open (HOST GAME there)")
      DA_msCardOverride = { title = "QUICK PLAY (Local)", desc = "Local Session\n\nNo games found on your network.\n\nChoose HOST GAME (Local) to host one - the other PC's Quick Play will then find you." }
      ExecuteWithDelay(60000, function() DA_msCardOverride = nil end)
      DA_qpNoGame = DA_qpNoGame or { t0 = os.time(), closed = false, opened = false }
      DA_qpNoGame.searching = false
      pcall(DA_qpNoGameTick)
    end
  end)
end
-- 22 Dec 01:12: from the MAIN menu the game's own quick play loads camp and shows "not connected to
-- online services" (not "failed to find a session"), and Manage Session never opens. So when no game is
-- found the mod closes either box (as OK) and opens Manage Session itself, the way holding M does
-- (the menu stack's Add with Manage Session's panel handle). Gives up after 60 s.
-- 22 Dec 01:20: the one-off search (ForEachUObject) found nothing and froze PC2 for 2 s every 3 s - gone.
-- Instead the handle is written to ms_handle.txt the first time the game opens Manage Session (hold M
-- once, ever, per PC) and read back from then on; the label itself is a fixed game asset.
DA_MS_LABEL_PATH = "/Game/_Code_CotH/tuqUI/ECS/PanelStack/Labels/Matchmaking_LB_Tuq_UI_ECS.Matchmaking_LB_Tuq_UI_ECS"
function DA_msHandleFile() return DA_modDir .. "/ms_handle.txt" end
function DA_msSaveHandle(label, layer, file, what)
  local lp = ""; pcall(function() lp = label:GetFullName():gsub("^%S+%s+", "") end)
  local kind, val = type(layer), ""
  if kind == "number" or kind == "boolean" then val = tostring(layer)
  else
    pcall(function() val = layer:GetFullName():gsub("^%S+%s+", ""); kind = "object" end)
    if val == "" then pcall(function() val = tostring(layer:get()); kind = "number" end) end
  end
  log("[quickplay] %s's panel handle: label %s, layer %s (%s)", what or "Manage Session", lp, tostring(val), kind)
  if val == "" then log("[quickplay] layer can't be stored - will need it opened by hand each session"); return end
  local f = io.open(file or DA_msHandleFile(), "w")
  if f then
    f:write(lp .. "\n" .. kind .. "\n" .. val .. "\n"); f:close()
    if file then DA_smHandleSaved = true else DA_msHandleSaved = true end
  end
end
function DA_msFindHandle()
  if DA_msHandle and DA_valid(DA_msHandle.label) then return DA_msHandle end
  local f = io.open(DA_msHandleFile(), "r")
  if not f then return nil end
  local lp, kind, val = f:read("l"), f:read("l"), f:read("l"); f:close()
  local label = StaticFindObject(lp ~= "" and lp or DA_MS_LABEL_PATH)
  if not DA_valid(label) then return nil end
  local layer
  if kind == "object" then layer = StaticFindObject(val); if not DA_valid(layer) then return nil end
  else layer = tonumber(val) end
  if layer == nil then return nil end
  DA_msHandle = { label = label, layer = layer }; DA_msHandleSaved = true
  log("[quickplay] Manage Session's panel handle read from ms_handle.txt")
  return DA_msHandle
end
-- 24 Dec 13:45 (approved): MANAGE SESSION LAYOUT. Quick Play opens Manage Session; its buttons are JOIN GAME
-- (the old Quick Play button) and HOST GAME. JOIN GAME opens the start menu on top and turns it to its own
-- join page (code box + home-network list) - the game's join screen is page 2 of the start menu. The start
-- menu's JOIN GAME button is hidden. Rollback: MS_JOIN_LAYOUT = false.
MS_JOIN_LAYOUT = true
function DA_smFindHandle()
  if DA_smHandle and DA_valid(DA_smHandle.label) then return DA_smHandle end
  local f = io.open(DA_modDir .. "/sm_handle.txt", "r")
  local lp, kind, val
  if f then lp, kind, val = f:read("l"), f:read("l"), f:read("l"); f:close()
  else
    -- 24 Dec 13:51: PC2 learned it as this fixed game asset on layer 1, so no Esc is needed first
    lp, kind, val = "/Game/_Code_CotH/tuqUI/ECS/PanelStack/Labels/Start_Menu_LB_Tuq_UI_ECS.Start_Menu_LB_Tuq_UI_ECS", "number", "1"
  end
  local label = StaticFindObject(lp or "")
  if not DA_valid(label) then return nil end
  local layer
  if kind == "object" then layer = StaticFindObject(val); if not DA_valid(layer) then return nil end
  else layer = tonumber(val) end
  if layer == nil then return nil end
  DA_smHandle = { label = label, layer = layer }; DA_smHandleSaved = true
  log("[msjoin] start menu's panel handle read from sm_handle.txt")
  return DA_smHandle
end
function DA_liveStartMenu()
  for _, sm in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
    if DA_valid(sm) then
      local full = sm:GetFullName()
      if full:find("/Engine/Transient", 1, true) and not full:find("Default__", 1, true) then
        local v = false; pcall(function() v = sm:IsVisible() end)
        if v then return sm end
      end
    end
  end
end
function DA_msJoinPressed()
  if DA_follow and DA_follow.active then DA_alreadyJoining("msjoin"); return end
  DA_suppressPrompts(30)
  ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 15, { "find", "session" }) end) end)
  ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 15, { "online services" }) end) end)
  local function turnToJoin(tries)
    local sm = DA_liveStartMenu()
    if not sm then
      if tries > 0 then ExecuteWithDelay(250, function() ExecuteInGameThread(function() pcall(turnToJoin, tries - 1) end) end)
      else log("[msjoin] the start menu didn't appear - press Esc once in camp so the mod can learn it, then try again") end
      return
    end
    local btn; pcall(function() btn = sm.JoinSession_Selection end)
    local ok, err = pcall(function() sm:OnJoinSession_Pressed(btn) end)
    log("[msjoin] start menu turned to its join page -> %s", ok and "ok" or tostring(err))
    -- 24 Dec 14:30: the mouse was gone on this page (opened by the mod, not by Esc). Show the cursor and give
    -- the game's own UI focus to the page, the way its menus do.
    pcall(function()
      local pc = firstLocalPC()
      local before = tostring(pc.bShowMouseCursor)
      pc.bShowMouseCursor = true
      local lib = StaticFindObject("/Script/CotH.Default__ArctosHelperLib")
      local idx = 0; pcall(function() idx = tonumber(tostring(pc.PlayerState._PlayerIndex)) or 0 end)
      local jp; pcall(function() jp = sm.W_Panel_JoinSession end)
      local okF = DA_valid(lib) and pcall(function() lib:SetInputFocusOnUI(idx, DA_valid(jp) and jp or sm) end)
      log("[msjoin] mouse cursor shown (was %s), game UI focus on the join page (player %s) -> %s", before, tostring(idx), tostring(okF))
    end)
    DA_joinPanelFilled = false; DA_joinPanelStatus = DA_JOIN_HINT
    ExecuteWithDelay(300, function() ExecuteInGameThread(function() pcall(DA_joinPanelTidy) end) end)
  end
  if DA_liveStartMenu() then return turnToJoin(0) end
  local h = DA_smFindHandle()
  if not h then log("[msjoin] can't open the join screen yet: press Esc once in camp so the mod can learn the start menu (remembered after that)"); return end
  local p1pc = findPlayers()
  local pawn; pcall(function() pawn = p1pc.Pawn end)
  if not DA_valid(pawn) then log("[msjoin] no hero yet - try again in a moment"); return end
  local ps = DA_msStacks(p1pc)[1]
  if not ps then log("[msjoin] no menu stack found"); return end
  local ok, err = pcall(function() ps:Add({ _BindActor = pawn, _Handle = { _Label = h.label, _Layer = h.layer } }, p1pc) end)
  log("[msjoin] JOIN GAME in Manage Session: opening the start menu -> %s", ok and "ok" or tostring(err))
  ExecuteWithDelay(300, function() ExecuteInGameThread(function() pcall(turnToJoin, 12) end) end)
end
function DA_msVisible()
  local v = false
  for _, r in pairs(FindAllOf("W_Panel_Matchmaking_Root_V2_C") or {}) do
    if DA_valid(r) and not r:GetFullName():find("Default__", 1, true) then
      pcall(function() if r:IsVisible() then v = true end end)
    end
  end
  return v
end
-- 22 Dec 01:45: W_PanelStack_Handler:Add is the screen side that the game's menu stack calls AFTER it
-- accepts a panel; calling it alone did nothing (01:40, PC2). The real request is the native
-- Tuq_UI_ECS_PanelStack_UE:Add(Request_Add{_BindActor, _Handle{_Label,_Layer}}, InContext) - the same
-- thing holding M does. Each menu stack is tried (player 1's first); Get_IsLabelShown confirms it.
function DA_msStacks(p1pc)
  local mine, rest = {}, {}
  local pcName, pawnName = "", ""
  pcall(function() pcName = p1pc:GetFName():ToString() end)
  pcall(function() pawnName = p1pc.Pawn:GetFName():ToString() end)
  for _, ps in pairs(FindAllOf("Tuq_UI_ECS_PanelStack_UE") or {}) do
    if DA_valid(ps) and not ps:GetFullName():find("Default__", 1, true) then
      local full = ps:GetFullName()
      if (pcName ~= "" and full:find(pcName, 1, true)) or (pawnName ~= "" and full:find(pawnName, 1, true)) then
        mine[#mine + 1] = ps
      else rest[#rest + 1] = ps end
    end
  end
  for _, x in ipairs(rest) do mine[#mine + 1] = x end
  return mine
end
function DA_openManageSession(step)
  step = step or 1
  if DA_msVisible() then log("[quickplay] Manage Session is on screen"); return true end
  local h = DA_msFindHandle()
  if not h then
    log("[quickplay] can't open Manage Session: hold M once on this PC so the mod can learn how (remembered after that)")
    if DA_qpNoGame then DA_qpNoGame.opened = true end
    return false
  end
  local p1pc = findPlayers()
  local pawn; pcall(function() pawn = p1pc.Pawn end)
  if not DA_valid(pawn) then return false end
  local stacks = DA_msStacks(p1pc)
  local ps = stacks[step]
  if not ps then log("[quickplay] Manage Session did not open from any of %d menu stacks - hold M", #stacks); return true end
  DA_msOpening = true
  local ok, err = pcall(function()
    ps:Add({ _BindActor = pawn, _Handle = { _Label = h.label, _Layer = h.layer } }, p1pc)
  end)
  DA_msOpening = false
  log("[quickplay] asked menu stack %d/%d (%s) for Manage Session -> %s", step, #stacks, ps:GetFullName(), ok and "ok" or tostring(err))
  ExecuteWithDelay(800, function() ExecuteInGameThread(function()
    local shown = false
    pcall(function() shown = ps:Get_IsLabelShown({ _Label = h.label, _Layer = h.layer }, p1pc) end)
    local v = DA_msVisible()
    log("[quickplay] 0.8 s later: stack says shown=%s, panel visible=%s", tostring(shown), tostring(v))
    if not v and not shown then pcall(DA_openManageSession, step + 1) end
  end) end)
  return true
end
function DA_qpNoGameTick()
  local st = DA_qpNoGame
  if not st or st.opened or st.searching then return end
  if os.time() - st.t0 > 60 then log("[quickplay] gave up opening Manage Session"); DA_qpNoGame = nil; return end
  if not st.closed and not PROMPT_SUPPRESS then
    local c = DA_closeLostPrompt(0, { "online", "services" }) or DA_closeLostPrompt(0, { "find", "session" })
    if c then st.closed = true; st.lastClose = os.time() end
  end
  -- open once in camp with a hero, after the box is closed (or 12 s with no box at all)
  local p1pc = findPlayers()
  local hasPawn = false
  pcall(function() hasPawn = DA_valid(p1pc.Pawn) end)
  local quiet = st.closed and (os.time() - (st.lastClose or 0) >= 1) or (os.time() - st.t0 >= 6)
  local otherMenu = false
  for _, sm in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
    if DA_valid(sm) and not sm:GetFullName():find("Default__", 1, true) then
      pcall(function() if sm:IsVisible() and sm:IsInViewport() then otherMenu = true end end)
    end
  end
  if hasPawn and quiet and not otherMenu then
    if DA_openManageSession() then st.opened = true; DA_qpNoGame = nil; return end
  end
  ExecuteWithDelay(1000, function() ExecuteInGameThread(function() pcall(DA_qpNoGameTick) end) end)
end
function DA_startMenuQuickplayHook()
  if not QUICKPLAY_LOCAL or DA_smqpHooked then return end
  local path = "/Game/_UI/Widgets/PANELS/Start_Screen/W_Panel_Start_Menu.W_Panel_Start_Menu_C:OnQuickplay_Pressed"
  if not DA_ufnExists(path) then return end
  local ok, err = pcall(function()
    RegisterHook(path, function() ExecuteInGameThread(function() pcall(DA_startMenuQuickplay) end) end)
  end)
  if ok then DA_smqpHooked = true end
  log("[quickplay] watch the start menu's Quickplay -> %s", ok and "on" or tostring(err))
end
function DA_joinMenuHooks()
  if DA_startMenuQuickplayHook then pcall(DA_startMenuQuickplayHook) end
  if DA_jmButtonHookPending and StaticFindObject("/Game/_Code/tuqUI/Base/Widgets/W_Tuq_UI_Button.W_Tuq_UI_Button_C:DoOnButtonPressed") then
    local okB = pcall(function()
      RegisterHook("/Game/_Code/tuqUI/Base/Widgets/W_Tuq_UI_Button.W_Tuq_UI_Button_C:DoOnButtonPressed", function(ctx)
        local b; pcall(function() b = ctx:get() end)
        if b then pcall(DA_jmButtonPressed, b) end
      end)
    end)
    if okB then DA_jmButtonHookPending = false; log("[joinmenu] watch button presses -> on") end
  end
  if not JOINMENU_WATCH then return end
  for _, path in ipairs(DA_JM_HOOKS) do
    if not DA_jm.hooked[path] and StaticFindObject(path) then
      local short = path:match(":(.+)$")
      local ok, err = pcall(function()
        RegisterHook(path, function(ctx, a1, a2, a3)
          DA_jm.count[short] = (DA_jm.count[short] or 0) + 1
          if DA_jm.count[short] > 30 then return end
          local who = "?"
          pcall(function() who = ctx:get():GetFName():ToString() end)
          local extra = ""
          if short == "OnDirectConnect_Pressed" then pcall(function() extra = " typed='" .. DA_joinMenuTypedText(ctx:get()) .. "'" end) end
          if short == "UpdateNetworkSessionStateText" then
            ExecuteWithDelay(50, function() ExecuteInGameThread(function() pcall(DA_joinPanelTidy) end) end)
          end
          log("[joinmenu] CALLED %s #%d on %s arg1=%s arg2=%s%s", short, DA_jm.count[short], who,
            DA_rwArg and DA_rwArg(a1) or "?", DA_rwArg and DA_rwArg(a2) or "?", extra)
        end)
      end)
      DA_jm.hooked[path] = ok
      log("[joinmenu] watch %s -> %s", short, ok and "on" or tostring(err))
    end
  end
end
COUCH_BUTTON = true
MENU_HIDE_IN_MISSION = true
local START_MENU = "/Game/_UI/Widgets/PANELS/Start_Screen/W_Panel_Start_Menu.W_Panel_Start_Menu_C"
DA_couchShownPanels = DA_couchShownPanels or {}
local function showCouchButton(panel, why)
  if not COUCH_BUTTON then return end
  local okV, valid = pcall(function() return panel ~= nil and panel:IsValid() end)
  if not (okV and valid) then return end
  if DA_joinedMenu and DA_joinedMenu(panel, why) then return end   -- joined PC: leave option instead
  -- 24 Dec 12:41 (approved): in a mission (state 3 on) the pause menu showed JOIN GAME and COUCH CO-OP.
  -- Joining elsewhere would drop the party mid-mission, and couch co-op is only tested in camp: hide both.
  -- Camp and main menu are unchanged. Rollback: MENU_HIDE_IN_MISSION = false.
  local mst = tonumber(DA_missionStatus or -1) or -1
  if MENU_HIDE_IN_MISSION and mst >= 3 then
    local res = {}
    for _, f in ipairs({ "JoinSession_Selection", "SwitchAccount_Selection" }) do
      local b; pcall(function() b = panel[f] end)
      res[#res + 1] = DA_valid(b) and (pcall(function() b:SetShowState(false) end) and "hidden" or "failed") or "none"
    end
    log("[menus] in a mission (state %d): JOIN GAME %s, COUCH CO-OP %s (%s)", mst, res[1], res[2], tostring(why))
    return
  end
  local b
  pcall(function() b = panel.SwitchAccount_Selection end)
  if not (b and b:IsValid()) then return end
  pcall(function() b.SelectionLabel = FText("COUCH CO-OP") end)
  pcall(function() b.T_SelectionLabel:SetText(FText("COUCH CO-OP")) end)
  pcall(function() b._IsNavigable = true end)
  local ok, err = pcall(function() b:SetShowState(true) end)
  local shown = "?"
  pcall(function() shown = tostring(b.bIsShown) end)
  if ok then pcall(function() DA_couchShownPanels[panel:GetFullName()] = true end) end
  log("[couch] COUCH CO-OP shown (%s): SetShowState -> %s, shown=%s", why, ok and "ok" or tostring(err), shown)
  pcall(DA_showJoinButton, panel, why)
end
local couchHooks = {}
COUCH_HOOK_CHECK = true
local function tryCouchHooks()
  if not COUCH_BUTTON then return true end
  for _, e in ipairs({
    { fn = START_MENU .. ":UpdateStartMenuContext", why = "menu refresh" },
    { fn = START_MENU .. ":BP_Initialize_InGame", why = "menu opened" },
  }) do
    -- 22 Dec 20:55: RegisterHook on a menu that isn't loaded yet cost ~130 ms every 2 s from launch to
    -- the title screen. A cheap existence check first. Rollback: COUCH_HOOK_CHECK = false
    if not couchHooks[e.fn] and (not COUCH_HOOK_CHECK or DA_ufnExists(e.fn)) then
      local ok = pcall(RegisterHook, e.fn, function() end, function(ctx)
        local panel = ctx:get()
        -- after the game's own refresh has run (it hides the button again each time)
        pcall(showCouchButton, panel, e.why)
      end)
      if ok then couchHooks[e.fn] = true; log("[couch] watching %s", e.fn:match(":(.+)$")) end
    end
  end
  -- the menu may already be open by the time the hooks go in (it refreshed before we were watching):
  -- show the button on it once, now
  if couchHooks[START_MENU .. ":UpdateStartMenuContext"] and not couchHooks["initial"] then
    couchHooks["initial"] = true
    for _, panel in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
      pcall(function()
        if panel:IsValid() and not panel:GetFullName():find("Default__", 1, true) then showCouchButton(panel, "already open") end
      end)
    end
  end
  if not couchHooks["press"] and (not COUCH_HOOK_CHECK or DA_ufnExists(START_MENU .. ":OnSwitchAccountPressed")) then
    local ok = pcall(RegisterHook, START_MENU .. ":OnSwitchAccountPressed", function()
      -- Touch nothing the game passes in: it presses this button by itself during startup on a
      -- half-built menu, and even reading that menu's name crashed the game at launch. A moment
      -- later, look for a menu we've already relabelled (found by FindAllOf, checked valid).
      ExecuteWithDelay(150, function() ExecuteInGameThread(function()
        local mine
        for _, panel in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
          pcall(function()
            if panel:IsValid() and DA_couchShownPanels[panel:GetFullName()] and panel:IsVisible() then mine = panel end
          end)
        end
        if not mine then log("[couch] switch-account press with no COUCH CO-OP menu showing - ignored"); return end
        DA_couchMenuPanel = mine
        log("[couch] COUCH CO-OP pressed")
        if DA_onCouchPressed then pcall(DA_onCouchPressed) end
      end) end)
    end)
    if ok then couchHooks["press"] = true end
  end
  return couchHooks[START_MENU .. ":UpdateStartMenuContext"] and couchHooks["press"]
end
-- The refresh hooks above never fire when the menu is rebuilt (e.g. back from a mission), so also
-- re-show the button whenever the main or pause menu panel opens.
-- 22 Dec 00:21 (read-only): when the Manage Session panel (panel label Matchmaking) opens, log which
-- widgets make it up: every user widget on screen (class), the functions of the new classes, and every
-- text on them - so its two buttons and the description card can be repurposed. Rollback: MANAGE_SESSION_WATCH = false.
MANAGE_SESSION_WATCH = false
function DA_logManageSession()
  local seenCls = {}
  local n = 0
  for _, w in pairs(FindAllOf("UserWidget") or {}) do
    if w:IsValid() then
      local inView = false
      pcall(function() inView = w:IsInViewport() end)
      local cls = ""
      pcall(function() cls = w:GetClass():GetFullName() end)
      local name = w:GetFName():ToString()
      if (inView or cls:lower():find("match", 1, true) or cls:lower():find("session", 1, true) or cls:lower():find("custom", 1, true) or cls:lower():find("quick", 1, true)) and not name:find("Default__", 1, true) then
        n = n + 1
        if n <= 60 then log("[manage] widget %s  class %s  inViewport=%s", name, cls, tostring(inView)) end
        if not seenCls[cls] and (cls:lower():find("match", 1, true) or cls:lower():find("session", 1, true) or cls:lower():find("custom", 1, true) or cls:lower():find("quick", 1, true)) then
          seenCls[cls] = true
          local fns = {}
          pcall(function() w:GetClass():ForEachFunction(function(f) fns[#fns + 1] = f:GetFName():ToString() end) end)
          log("[manage]   functions of %s: %s", cls, table.concat(fns, " "))
        end
      end
    end
  end
  local t = 0
  for _, tb in pairs(FindAllOf("TextBlock") or {}) do
    if tb:IsValid() then
      local vis = false
      pcall(function() vis = tb:IsVisible() end)
      local okT, txt = pcall(function() return tb:GetText():ToString() end)
      if vis and okT and txt and txt ~= "" then
        local full = tb:GetFullName()
        local l = full:lower()
        if l:find("match", 1, true) or l:find("session", 1, true) or l:find("custom", 1, true) or l:find("quick", 1, true) or txt:lower():find("quick play", 1, true) or txt:lower():find("custom game", 1, true) or txt:lower():find("online", 1, true) then
          t = t + 1
          if t <= 40 then log("[manage] text \"%s\"  %s", txt:sub(1, 80), full) end
        end
      end
    end
  end
  log("[manage] %d widgets, %d texts listed", n, t)
end
-- 22 Dec 00:48 (approved, step 2 of the menus): MANAGE SESSION (hold M) becomes local play.
--   QUICK PLAY (Online)  -> QUICK PLAY (Local): look for games on the network (3 s); join the first one
--                           found (the working join: closes the game's failure prompt, creates the hero);
--                           none found -> the card says so and points to HOST GAME.
--   CUSTOM GAME (Online) -> HOST GAME (Local): host as F8 does (this PC then announces itself).
--   Card (right) and button texts rewritten to match. The game's own handlers still run (they can't be
--   stopped from Lua); their online attempts fail as before and their prompts are closed for us.
-- Read-only extra: logs the parameters of the panel's functions, for the next round (privacy page).
-- Rollback: MANAGE_LOCAL = false.
MANAGE_LOCAL = true
DA_MS_ROOT = "/Game/_UI/Widgets/PANELS/Matchmaking/W_Panel_Matchmaking_Root_V2.W_Panel_Matchmaking_Root_V2_C"
DA_MS_TEXT = {
  W_Button_MS_QuickPlay = MS_JOIN_LAYOUT and { label = "JOIN GAME", title = "JOIN GAME",
    desc = "Join a friend's game\n\nOnline: type the host's 4-letter code.\n\nHome network: pick the game from the list.\n\nYou play with your current character." } or { label = "QUICK PLAY (Local)", title = "QUICK PLAY (Local)",
    desc = "Local Session\n\nJoin a game on your home network with your current character. If nobody is hosting yet, choose HOST GAME (Local) and the other PC's Quick Play will find you." },
  W_Button_MS_CustomMatch = { label = "HOST GAME", title = "HOST GAME",
    desc = "Local + Online Session\n\nYou are the Party leader. Home network: other PCs find you with QUICK PLAY (Local). Online: friends choose JOIN GAME on the main menu and type your code %CODE%. When your party is assembled, stand in the Teleportation Circle to begin." },
}
function DA_msRoot()
  for _, r in pairs(FindAllOf("W_Panel_Matchmaking_Root_V2_C") or {}) do
    if DA_valid(r) and not r:GetFullName():find("Default__", 1, true) then return r end
  end
end
function DA_msSetCard(root, title, desc)
  if not DA_valid(root) then return end
  local card; pcall(function() card = root.W_Panel_Matchmaking end)
  if DA_valid(card) then
    local n, d; pcall(function() n = card.txtName; d = card.txtDescription end)
    if DA_valid(n) then pcall(function() n:SetText(FText(title)) end) end
    if DA_valid(d) then pcall(function() d:SetText(FText(desc)) end) end
  end
  local t2; pcall(function() t2 = root.txtTitle_2 end)
  if DA_valid(t2) then pcall(function() t2:SetText(FText(title)) end) end
end
function DA_msRelabel(root)
  if not MANAGE_LOCAL then return end
  root = root or DA_msRoot()
  if not DA_valid(root) then return end
  local vis = false
  pcall(function() vis = root:IsVisible() end)
  if not vis then return end
  for field, t in pairs(DA_MS_TEXT) do
    local b; pcall(function() b = root[field] end)
    if DA_valid(b) then
      pcall(function() b.SelectionLabel = FText(t.label) end)
      local lb; pcall(function() lb = b.T_SelectionLabel end)
      if DA_valid(lb) then pcall(function() lb:SetText(FText(t.label)) end) end
    end
  end
  -- card follows the focused button
  local focused
  pcall(function()
    for field, _ in pairs(DA_MS_TEXT) do
      local b = root[field]
      if not DA_valid(b) then return end
      local f = false
      pcall(function() f = b:HasKeyboardFocus() or b:HasUserFocus(firstLocalPC()) end)
      if f then focused = field end
    end
  end)
  local t = DA_MS_TEXT[focused or DA_msLastFocus or "W_Button_MS_QuickPlay"]
  if DA_msCardOverride then DA_msSetCard(root, DA_msCardOverride.title, DA_msCardOverride.desc)
  elseif t then
    local d = t.desc
    if d:find("%CODE%", 1, true) then
      local c = "?"; pcall(function() c = (DA_br.role == "host" and DA_br.code) or DA_hostCode() end)
      d = d:gsub("%%CODE%%", c)
    end
    DA_msSetCard(root, t.title, d)
  end
end
function DA_msLogParams()
  if DA_msParamsLogged then return end
  if not DA_ufnExists(DA_MS_ROOT .. ":DoOnQuickPlay") then return end
  DA_msParamsLogged = true
  for _, fn in ipairs({ "Do_ShowFirstOrSecondScreen", "Do_SwitchToSecondScreen_CustomGame", "Do_RequestSessionChange",
      "ChangePrivacy", "OnCustomMatchTypeChoosen", "OnMissionButtonFocusChanged", "DoOnQuickPlay", "DoOnCustomMatch",
      "DoOnTutorialSelected", "SetupQuickPlay", "CanStartMatchmaking" }) do
    local f = StaticFindObject(DA_MS_ROOT .. ":" .. fn)
    local ps = {}
    pcall(function() f:ForEachProperty(function(p) ps[#ps + 1] = p:GetClass():GetFName():ToString() .. " " .. p:GetFName():ToString() end) end)
    log("[manage] %s(%s)", fn, table.concat(ps, ", "))
  end
end
-- From camp (a hero is standing here) the join must first save that hero as last-played (the Ctrl+J
-- pre-join save, with its backup) - the joined world builds the hero from disk. From the main menu
-- there is no hero yet: plain direct join.
function DA_quickJoin(addr)
  if DA_suppressPrompts then DA_suppressPrompts(45) end
  local inCamp = false
  pcall(function() local pc = firstLocalPC(); inCamp = pc:HasAuthority() and pc.Pawn ~= nil and pc.Pawn:IsValid() end)
  if not (inCamp and JOIN_PRESAVE and DA_joinPreSave) then return DA_directJoin(addr) end
  if DA_follow and DA_follow.active then DA_alreadyJoining("manage"); return end
  if HOST_JOIN_EXCLUSIVE then pcall(DA_stopHostingForJoin) end
  log("[manage] joining %s from camp: pre-join save first (with backup), then travel", addr)
  pcall(DA_writeJoinAddress, addr)
  local now = os.time()
  DA_follow = { active = true, direct = true, viaPresave = true, addr = addr, t0 = now, tries = 1, lastTry = now + 4, giveup = 45 }
  pcall(function() DA_follow.oldPC = firstLocalPC():GetFullName() end)
  ExecuteWithDelay(1000, function() ExecuteInGameThread(function() local ok, e = pcall(DA_followTick); if not ok then log("[manage] error: %s", tostring(e)) end end) end)
  DA_joinPresaved = nil
  local ok, e = pcall(DA_joinPreSave, addr)
  if not ok then log("[manage] pre-join save error: %s", tostring(e)) end
  -- if the pre-join save refused (wrong hero, backup failed...), don't travel without it
  ExecuteWithDelay(3500, function() ExecuteInGameThread(function()
    if DA_follow and DA_follow.viaPresave and DA_follow.active and not DA_joinPresaved and not DA_follow.connecting then
      DA_follow.active = false
      log("[manage] the pre-join save didn't happen - not joining (see [presave] lines)")
    end
  end) end)
end
function DA_quickPlayLocal()
  if not MANAGE_LOCAL then return end
  if DA_follow and DA_follow.active then log("[manage] already joining - Quick Play ignored"); return end
  local root = DA_msRoot()
  DA_msCardOverride = { title = "QUICK PLAY (Local)", desc = "Local Session\n\nLooking for games on your network..." }
  if root then DA_msRelabel(root) end
  -- the game's own (online) quick play also runs and fails: close its prompts for us
  ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 15, { "find", "session" }) end) end)
  ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 15, { "online services" }) end) end)
  DA_lanDiscover(function(list)
    list = DA_lanSameVersion(list)
    local r = DA_msRoot()
    if list and #list > 0 then
      local h = list[1]
      log("[manage] Quick Play (Local): joining %s '%s'", h.addr, h.name)
      DA_msCardOverride = { title = "QUICK PLAY (Local)", desc = "Local Session\n\nJoining " .. h.name .. "..." }
      if r then DA_msRelabel(r) end
      pcall(DA_quickJoin, h.addr)
    else
      log("[manage] Quick Play (Local): no games found")
      DA_msCardOverride = { title = "QUICK PLAY (Local)", desc = "Local Session\n\nNo games found on your network.\n\nTo host one, go BACK and choose HOST GAME (Local) - the other PC's Quick Play will then find you." }
      if r then DA_msRelabel(r) end
      ExecuteWithDelay(8000, function() DA_msCardOverride = nil end)
    end
  end)
end
function DA_ufnExists(path)
  local ok, v = pcall(function() local o = StaticFindObject(path); return o ~= nil and o:IsValid() end)
  return ok and v
end
DA_msHookedFns = DA_msHookedFns or {}
function DA_msHooks()
  if not MANAGE_LOCAL then return end
  local function hk(fn, pre)
    if DA_msHookedFns[fn] or not DA_ufnExists(DA_MS_ROOT .. ":" .. fn) then return end
    local ok, err = pcall(function() RegisterHook(DA_MS_ROOT .. ":" .. fn, function(ctx, a1, a2)
      local okP, e = pcall(pre, ctx, a1, a2); if not okP then log("[manage] %s error: %s", fn, tostring(e)) end
    end) end)
    if ok then DA_msHookedFns[fn] = true end
    log("[manage] watch %s -> %s", fn, ok and "on" or tostring(err))
  end
  hk("DoOnQuickPlay", function()
    if MS_JOIN_LAYOUT then log("[manage] JOIN GAME pressed"); ExecuteInGameThread(function() pcall(DA_msJoinPressed) end); return end
    log("[manage] QUICK PLAY (Local) pressed"); ExecuteInGameThread(function() pcall(DA_quickPlayLocal) end)
  end)
  hk("DoOnCustomMatch", function()
    log("[manage] HOST GAME (Local) pressed (hosting already: %s)", tostring(DA_hosting))
    if HOST_JOIN_EXCLUSIVE then pcall(DA_cancelJoin, "HOST GAME pressed") end
    if not DA_hosting then
      ExecuteInGameThread(function()
        pcall(DA_hostStart, "HOST GAME (Local)")
        ExecuteWithDelay(500, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 15, { "online services" }) end) end)
      end)
    end
  end)
  hk("OnMissionButtonFocusChanged", function(ctx, a1)
    pcall(function()
      local b = a1:get()
      local n = b:GetFName():ToString()
      if DA_MS_TEXT[n] then DA_msLastFocus = n end
    end)
    ExecuteWithDelay(30, function() ExecuteInGameThread(function() pcall(DA_msRelabel, nil) end) end)
  end)
  hk("OnCustomMatchTypeChoosen", function(ctx, a1, a2)
    log("[manage] privacy chosen arg1=%s arg2=%s (hosting: %s)", DA_rwArg and DA_rwArg(a1) or "?", DA_rwArg and DA_rwArg(a2) or "?", tostring(DA_hosting))
    -- 22 Dec 18:15: the choice now decides whether the game is announced on the network.
    -- Public = announced (Quick Play finds it); Invite Only = hidden (join by address);
    -- Friends Only = hidden for now (placeholder until online play). Rollback: LAN_PRIVACY = false.
    if LAN_PRIVACY then
      local bn = ""
      pcall(function() bn = a1:get():GetFName():ToString() end)
      local was = DA_lanPrivacy or "public"
      if bn:find("Public", 1, true) then DA_lanPrivacy = "public"
      elseif bn:find("InviteOnly", 1, true) or bn:find("FriendsOnly", 1, true) then DA_lanPrivacy = "private" end
      log("[lan] privacy: %s -> %s (%s)", was, tostring(DA_lanPrivacy), bn)
      if DA_lanPrivacy ~= "public" then pcall(DA_beaconTick) end   -- stop announcing straight away
    end
    ExecuteInGameThread(function()
      if not DA_hosting then pcall(DA_hostStart, "HOST GAME (Local) privacy") end
      for _, ms in ipairs({ 300, 1500 }) do
        ExecuteWithDelay(ms, function() ExecuteInGameThread(function() pcall(DA_closeLostPrompt, 10, { "online services" }) end) end)
      end
    end)
  end)
  for _, fn in ipairs({ "ChangePrivacy", "Do_RequestSessionChange", "Do_ShowFirstOrSecondScreen", "DoOnTutorialSelected" }) do
    hk(fn, function(ctx, a1, a2) log("[manage] game called %s arg1=%s arg2=%s", fn, DA_rwArg and DA_rwArg(a1) or "?", DA_rwArg and DA_rwArg(a2) or "?") end)
  end
end
LAN_PRIVACY = true
-- 22 Dec 18:15, read-only: find the camp's "current session" text so it can later say Online / Local /
-- Couch Co-op. When a panel opens in camp, any text containing "session" or "online" is logged once
-- per panel. Rollback/stop: SESSION_LABEL_WATCH = false.
SESSION_LABEL_WATCH = false   -- found it (18:18): HUD W_Mission_Map_Current_Game.txtName
DA_slwSeen = DA_slwSeen or {}
function DA_sessionLabelWatch(label)
  if not SESSION_LABEL_WATCH or DA_slwSeen[label] then return end
  DA_slwSeen[label] = true
  local n = 0
  for _, tb in pairs(FindAllOf("TextBlock") or {}) do
    if DA_valid(tb) and not tb:GetFullName():find("Default__", 1, true) then
      local okT, t = pcall(function() return tb:GetText():ToString() end)
      local low = okT and t and t:lower() or ""
      if low:find("session", 1, true) or low:find("online", 1, true) or low:find("offline", 1, true) then
        local vis = false; pcall(function() vis = tb:IsVisible() end)
        n = n + 1
        if n <= 25 then log("[slabel] (%s) visible=%s '%s' <- %s", label, tostring(vis), t:gsub("\n", " / "), tb:GetFullName()) end
      end
    end
  end
  log("[slabel] panel %s: %d session/online texts", label, n)
end
function DA_onPanelOpened(label)
  if MENU_NEWS and tostring(label):find("Start_Menu", 1, true) then   -- 24 Dec 23:04: "multiplayer is back" notice
    DA_news = DA_news or {}; DA_news.misses = 0
    ExecuteWithDelay(600, function() ExecuteInGameThread(function() pcall(DA_newsTick, true) end) end)
  end
  if LEAVE_WATCH and tostring(label):find("Start_Menu", 1, true) then
    pcall(DA_leaveWatchHooks)
    ExecuteWithDelay(800, function() ExecuteInGameThread(function() pcall(DA_leaveWatchMenu) end) end)
  end
  if SESSION_LABEL_WATCH then
    ExecuteWithDelay(700, function() ExecuteInGameThread(function() pcall(DA_sessionLabelWatch, tostring(label)) end) end)
  end
  if PROMPT_SUPPRESS and tostring(label):find("GenericPrompt", 1, true) and os.time() < (DA_suppressUntil or 0) then
    pcall(DA_fastClosePrompt, 0)
  end
  if MANAGE_LOCAL and tostring(label):find("Matchmaking", 1, true) then
    pcall(DA_msHooks); pcall(DA_msLogParams)
    for _, ms in ipairs({ 100, 600, 1500 }) do
      ExecuteWithDelay(ms, function() ExecuteInGameThread(function() pcall(DA_msHooks); pcall(DA_msLogParams); pcall(DA_msRelabel, nil) end) end)
    end
  end
  local lowLabel = tostring(label):lower()
  if MANAGE_SESSION_WATCH and (lowLabel:find("matchmaking", 1, true) or lowLabel:find("custom", 1, true) or lowLabel:find("session", 1, true) or lowLabel:find("lobby", 1, true)) then
    log("[manage] session-related panel opened: %s", tostring(label))
    ExecuteWithDelay(1500, function() ExecuteInGameThread(function() local ok, e = pcall(DA_logManageSession); if not ok then log("[manage] error: %s", tostring(e)) end end) end)
  end
  if DA_joinMenuHooks then pcall(DA_joinMenuHooks) end   -- 24 Dec 22:37: its logging part checks JOINMENU_WATCH itself
  DA_lastPanelOpenAt = os.clock()
  -- a select screen: run the save guard straight away a few times instead of waiting for its 1 s
  -- loop, so player 1's save greys out almost at once (16 Dec: it took about 2 s)
  if label and label:find("Character_Select", 1, true) then
    for _, ms in ipairs({ 150, 400, 700, 1000, 1500, 2200, 3000 }) do
      ExecuteWithDelay(ms, function() ExecuteInGameThread(function() pcall(guardTick) end) end)
    end
  end
  if not COUCH_BUTTON or not label then return end
  if not (label:find("Main_Menu", 1, true) or label:find("Start_Menu", 1, true)) then return end
  for _, ms in ipairs({ 300, 1200 }) do
    ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
      for _, panel in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
        pcall(function()
          if panel:IsValid() and not panel:GetFullName():find("Default__", 1, true) then showCouchButton(panel, label) end
        end)
      end
    end) end)
  end
end

if not tryCouchHooks() then
  LoopAsync(5000, function()   -- 22 Dec 21:15: was every 2 s; each try costs 80-330 ms until the title screen
    local done = false
    ExecuteInGameThread(function() done = tryCouchHooks() end)
    return done
  end)
end

------------------------------------------------------------------------
-- Couch co-op popup (option 1: buttons). COUCH CO-OP opens the game's own generic prompt with
-- ADD PLAYER / REMOVE PLAYER / DONE. Add creates the next local player (pads in order), Remove drops the
-- last one, Done closes it. The count is kept in couch.txt (DA_couchWanted) so the level-load re-add
-- respects it. Event-driven only: the prompt's own button presses drive it, no polling.
------------------------------------------------------------------------
local PROMPT_CLASS = "/Game/_UI/Widgets/Generic/GenericPrompt/GenericPrompt_CotH_UI_Navigable.GenericPrompt_CotH_UI_Navigable_C"
local HANDLER_CLASS = "/Game/_Code/tuqUI/ECS/PanelStack/Widgets/W_PanelStack_Handler_Tuq_UI_ECS.W_PanelStack_Handler_Tuq_UI_ECS_C"
local INPUT_ENUM = "/Game/_UI/Generic/Tuq_UI_Generic_Controller_Input_Types.Tuq_UI_Generic_Controller_Input_Types"
COUCH_INPUTS = COUCH_INPUTS or { "Accept", "Special", "Back" }   -- adjusted after the first test
local couch = { open = false, lastPress = 0, hooked = {} }
local couchListen   -- set further down: turns the native pad reader on/off
-- one button: player 1 (keyboard) presses Enter or Esc when everyone has joined. Pads join with A and
-- leave with B by themselves, so ADD / REMOVE buttons only confused things.
COUCH_LABELS = { "DONE" }
COUCH_DONE_ICON = 3   -- 0 = A, 1 = B, 2 = X (seen in testing); 3 should be Y, which no pad uses here

local function couchFile() return DA_modDir .. "/couch.txt" end
local function couchSave()
  local f = io.open(couchFile(), "w")
  if f then f:write(tostring(DA_couchWanted or "")); f:close() end
end
do
  local f = io.open(couchFile(), "r")
  if f then local n = tonumber(f:read("*l") or ""); f:close(); if n then DA_couchWanted = n end end
end

-- seats in use, from the engine's local players (seat = ControllerId + 1)
-- 17 Dec 00:42 (approved): FindFirstOf("GameInstance") took ~80 ms per call and the old couch lookups
-- (still used by the seat register's comparison and by several loops) called it every time: the
-- stutter. Same lookups, but the game instance is reused once found (validity-checked each call).
-- PERF_CACHE_GI = false puts the old search back.
PERF_CACHE_GI = true
function DA_gameInstance()
  if not PERF_CACHE_GI then return FindFirstOf("GameInstance") end
  local gi = DA_giCache
  local ok = false
  pcall(function() ok = gi ~= nil and gi:IsValid() end)
  if ok then return gi end
  gi = FindFirstOf("GameInstance")
  DA_giCache = gi
  return gi
end
function DA_couchSeatsLegacy()
  local seats, ok = {}, false
  pcall(function()
    local gi = DA_gameInstance()
    gi.LocalPlayers:ForEach(function(i, el)
      local lp = el:get()
      if lp and lp:IsValid() then
        local cid = lp.ControllerId
        if type(cid) == "number" then seats[cid + 1] = lp end
      end
    end)
    ok = true
  end)
  return ok and seats or nil
end
DA_couchSeatsExport = DA_couchSeatsLegacy   -- exported only for the seat register's comparison (stays the old lookup)
-- group 4: seat -> local player from the register, compared with the old list
local function couchSeats()
  local legacy = DA_couchSeatsLegacy()
  if not DA_g4() then return legacy end
  local reg = {}
  pcall(function() for seat, r in pairs(DA_seats.read()) do if r.lp then reg[seat] = r.lp end end end)
  DA_seats.compare("G4 couch seats", legacy or {}, reg)
  return reg
end

-- count from the engine's local-player list (updated at once by Create/RemovePlayer; controllers linger)
function DA_couchCountLegacy()
  local n
  pcall(function()
    local gi = DA_gameInstance()
    local c = 0
    gi.LocalPlayers:ForEach(function(i, el)
      local lp = el:get()
      if lp and lp:IsValid() then c = c + 1 end
    end)
    n = c
  end)
  if n and n > 0 then return n end
  n = 0
  for seat = 1, DA_MAX_LOCAL do if DA_localControllers()[seat] then n = n + 1 end end
  return n
end
-- group 4: how many seats, from the register, compared with the old count
local function couchCount()
  local old = DA_couchCountLegacy()
  if not DA_g4() then return old end
  local n = 0
  for _ in pairs(DA_seats.present()) do n = n + 1 end
  DA_seats.compareValue("G4 couch count", old, n)
  return n > 0 and n or old
end

local function couchHandler()
  for _, h in pairs(DA_findCached("W_PanelStack_Handler_Tuq_UI_ECS_C") or {}) do
    local ok, good = pcall(function() return h:IsValid() and not h:GetFullName():find("Default__", 1, true) end)
    if ok and good then return h end
  end
end

local function couchPrompt()
  local best
  for _, w in pairs(FindAllOf("GenericPrompt_CotH_UI_Navigable_C") or {}) do
    local ok, good = pcall(function()
      return w:IsValid() and not w:GetFullName():find("Default__", 1, true) and w ~= couch.closedWidget
    end)
    if ok and good then best = w end
  end
  return best
end

local function couchLogEnumOnce()
  if couch.enumLogged then return end
  couch.enumLogged = true
  pcall(function()
    local e = StaticFindObject(INPUT_ENUM)
    if not (e and e:IsValid()) then log("[couch] input enum not found"); return end
    local names = {}
    e:ForEachName(function(n, v) names[#names + 1] = string.format("%s=%s", n:ToString(), tostring(v)) end)
    log("[couch] button input types: %s", table.concat(names, ", "))
  end)
end

-- The prompt wants each button's input as a name; the game's enum only has internal names
-- (NewEnumerator0...), so read its friendly names and pick A / X / B style entries from them.
COUCH_ENUM_VALUES = COUCH_ENUM_VALUES or { 0, 2, 1 }   -- byte values used if we set the buttons ourselves
local couchFriendly = nil
function couchPickInputs()
  if couchFriendly then return end
  couchFriendly = {}
  pcall(function()
    local e = StaticFindObject(INPUT_ENUM)
    local lib = StaticFindObject("/Script/BlueprintGraph.Default__KismetNodeHelperLibrary")
    if not (e and e:IsValid() and lib and lib:IsValid()) then log("[couch] can't read friendly names (enum %s, lib %s)", tostring(e ~= nil), tostring(lib ~= nil)); return end
    local out = {}
    for v = 0, 15 do
      local okN, n = pcall(function() return lib:GetEnumeratorUserFriendlyName(e, v):ToString() end)
      couchFriendly[v] = okN and n or "?"
      out[#out + 1] = string.format("%d=%s", v, couchFriendly[v])
    end
    log("[couch] input friendly names: %s", table.concat(out, ", "))
  end)
  local function find(pats)
    for _, pat in ipairs(pats) do
      for v = 0, 15 do
        local n = couchFriendly[v]
        if n and n ~= "?" and n:lower():find(pat) then return v, n end
      end
    end
  end
  local picks = {
    { "^a$", "accept", "confirm", "bottom", "select" },
    { "^x$", "left", "special", "alt", "^y$", "top" },
    { "^b$", "back", "cancel", "right", "decline" },
  }
  for i, pats in ipairs(picks) do
    local v, n = find(pats)
    if v then COUCH_ENUM_VALUES[i] = v; COUCH_INPUTS[i] = n end
  end
  log("[couch] using inputs %s / %s / %s (values %d %d %d)", COUCH_INPUTS[1], COUCH_INPUTS[2], COUCH_INPUTS[3],
    COUCH_ENUM_VALUES[1], COUCH_ENUM_VALUES[2], COUCH_ENUM_VALUES[3])
end

local function couchMessage(n)
  -- short and scannable: one line of instructions, then one short line per seat
  local used = couchSeats and couchSeats() or {}
  -- step 2, group 1: the player list comes from the seat register, checked against the old list
  if MIGRATE_G1 and DA_seats and DA_seats.present then
    local okR, reg = pcall(DA_seats.present)
    if okR and reg then
      DA_seats.compare("G1 couch popup list", used, reg)
      used = reg
    end
  end
  local off = false
  pcall(function() off = StaticFindObject("/Script/EngineSettings.Default__GameMapsSettings").bOffsetPlayerGamepadIds == true end)
  local lines = { "A to join  -  B to leave", "" }
  for seat = 1, DA_MAX_LOCAL do
    local entry
    if seat == 1 then
      entry = off and "Keyboard" or "Controller 1"
    elseif used[seat] then
      if couch.needPick and couch.needPick[seat] then
        entry = "Joined - picks a hero in camp"
      else
        local prof = DA_seatProfile and DA_seatProfile(seat)
        entry = prof and (prof:gsub("_%x+$", "")) or "Joined"
      end
    else
      entry = "-"
    end
    lines[#lines + 1] = string.format("P%d   %s", seat, entry)
  end
  return table.concat(lines, "\n")
end

-- dress the popup text in the menu's own font (same face as PLAY / OPTIONS), keeping its size
local function couchStyle(w)
  pcall(function()
    local src
    for _, panel in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
      if not src and panel:IsValid() and not panel:GetFullName():find("Default__", 1, true) then
        local b = panel.Play_Selection
        if b and b:IsValid() and b.T_SelectionLabel:IsValid() then src = b.T_SelectionLabel end
      end
    end
    local dst = w.txtPromptText
    if not (src and dst and dst:IsValid()) then log("[couch] font: menu label or popup text not found"); return end
    local f = src.Font
    local size = dst.Font.Size
    local okF, errF = pcall(function()
      dst:SetFont({ FontObject = f.FontObject, FontMaterial = f.FontMaterial, TypefaceFontName = f.TypefaceFontName,
                    Size = size, LetterSpacing = f.LetterSpacing })
    end)
    if not couch.fontLogged then
      couch.fontLogged = true
      local face = "?"
      pcall(function() face = f.FontObject:GetFName():ToString() .. " / " .. f.TypefaceFontName:ToString() end)
      log("[couch] popup font -> menu font %s, size %s: %s", face, tostring(size), okF and "ok" or tostring(errF))
    end
  end)
end

local function couchShow()
  local p1pc = findPlayers()
  local h = couchHandler()
  if not (p1pc and h) then log("[couch] can't show the popup (player 1 %s, menu handler %s)", tostring(p1pc ~= nil), tostring(h ~= nil)); return end
  couchLogEnumOnce()
  local ps
  pcall(function() ps = p1pc.PlayerState end)
  local labels = COUCH_LABELS
  couchPickInputs()
  local buttons = {}
  for i, txt in ipairs(labels) do buttons[i] = { _InputType = COUCH_INPUTS[3], _ButtonText = FText(txt) } end
  local data = {
    _PromptID = { A = math.random(1, 0x7fffffff), B = math.random(1, 0x7fffffff), C = math.random(1, 0x7fffffff), D = 0x0DA0C0C0 },
    _BindActor = ps,
    _Message = FText(couchMessage(couchCount())),
    _Buttons = buttons,
    _ClosePromptOnInput = false,
  }
  local ok, err = pcall(function() h:OnShowGenericPrompt({ _Data = data }) end)
  couch.open = ok
  if ok and couchListen then couchListen(true) end
  log("[couch] popup shown -> %s", ok and "ok" or tostring(err))
  -- report what the game made of our button types (icons)
  ExecuteWithDelay(600, function() ExecuteInGameThread(function()
    couch.gameButtons = nil
    pcall(function()
      local out = {}
      local arr = h._GenericPromptButtonData
      arr:ForEach(function(i, el)
        local v = el:get()
        local t, b = "?", "?"
        pcall(function() t = v["Text_2_5E30AD8B42EA7C087590C793E7D3FC2E"]:ToString() end)
        pcall(function() b = tostring(v["InputType_10_18E04AC545FD3537A839088BFC73BC38"]) end)
        out[#out + 1] = string.format("%s=%s", t, b)
      end)
      log("[couch] game's button data: %s", table.concat(out, ", "))
      couch.gameButtons = #out
    end)
    local w = couchPrompt()
    couch.widget = w
    log("[couch] prompt widget %s", w and "found" or "not found")
    if w and (couch.gameButtons or 0) == 0 then
      local bd = {}
      for i, txt in ipairs(labels) do
        bd[i] = { ["Text_2_5E30AD8B42EA7C087590C793E7D3FC2E"] = FText(txt),
                  ["InputType_10_18E04AC545FD3537A839088BFC73BC38"] = COUCH_DONE_ICON }
      end
      local okS, errS = pcall(function() w:SetPrompt(FText(couchMessage(couchCount())), bd, ps, false) end)
      log("[couch] game dropped the buttons - set them on the popup directly -> %s", okS and "ok" or tostring(errS))
      couchStyle(w)
    end
  end) end)
end

local function couchClose()
  couch.open = false
  if couchListen then couchListen(false) end
  local w = couch.widget
  local okV = pcall(function() return w:IsValid() end)
  if not (w and okV and w:IsValid()) then w = couchPrompt() end
  couch.closedWidget = w
  couch.widget = nil
  local p1pc = findPlayers()
  if w then
    local ok, err = pcall(function() w:RemovePopup(p1pc and p1pc.PlayerState) end)
    log("[couch] popup closed -> %s", ok and "ok" or tostring(err))
  end
end

-- update the open popup in place (closing and reopening left the buttons on the old, dying popup)
local function couchRefresh()
  ExecuteWithDelay(250, function() ExecuteInGameThread(function()
    local w = couch.widget
    local okV = pcall(function() return w:IsValid() end)
    if not (w and okV and w:IsValid()) then couchShow(); return end
    local p1pc = findPlayers()
    local ps
    pcall(function() ps = p1pc.PlayerState end)
    local bd = {}
    for i, txt in ipairs(COUCH_LABELS) do
      bd[i] = { ["Text_2_5E30AD8B42EA7C087590C793E7D3FC2E"] = FText(txt),
                ["InputType_10_18E04AC545FD3537A839088BFC73BC38"] = COUCH_DONE_ICON }
    end
    local ok, err = pcall(function() w:SetPrompt(FText(couchMessage(couchCount())), bd, ps, false) end)
    log("[couch] popup updated (%d players) -> %s", couchCount(), ok and "ok" or tostring(err))
    couchStyle(w)
  end) end)
end

local function couchAdd()
  local pcs = DA_localControllers()
  local p1pc = pcs[1] or findPlayers()
  local used = couchSeats() or pcs   -- removed players' controllers linger; the local-player list doesn't
  local seat
  for s = 2, DA_MAX_LOCAL do if not used[s] then seat = s; break end end
  if not (p1pc and seat) then log("[couch] add: no free seat"); return end
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local ok, err = pcall(function() gs:CreatePlayer(p1pc, seat - 1, true) end)
  DA_couchWanted = math.max(couchCount(), seat); couchSave()
  log("[couch] added player %d (pad %d) -> %s; wanted %d", seat, seat, ok and "ok" or tostring(err), DA_couchWanted)
end

local function couchRemove()
  local pcs = DA_localControllers()
  local used = couchSeats() or pcs
  local seat
  for s = DA_MAX_LOCAL, 2, -1 do if used[s] and pcs[s] then seat = s; break end end
  if not seat then log("[couch] remove: only player 1 left"); DA_couchWanted = 1; couchSave(); return end
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local ok, err = pcall(function() gs:RemovePlayer(pcs[seat], true) end)
  DA_couchWanted = seat - 1; couchSave()
  log("[couch] removed player %d -> %s; wanted %d (their save pick is kept)", seat, ok and "ok" or tostring(err), DA_couchWanted)
end

-- one seat per controller. The engine ties each player to one pad. With bOffsetPlayerGamepadIds
-- (this game's Engine.ini) player 1 is keyboard only and pad 1 drives player 2, so seat = pad + 2;
-- without it seat = pad + 1.
local couchPadOffset
local function couchSeatForPad(pad)
  if couchPadOffset == nil then
    couchPadOffset = false
    pcall(function()
      local gm = StaticFindObject("/Script/EngineSettings.Default__GameMapsSettings")
      couchPadOffset = gm.bOffsetPlayerGamepadIds == true
    end)
    log("[couch] pads offset for player 2 (keyboard is player 1): %s", tostring(couchPadOffset))
  end
  return pad + (couchPadOffset and 2 or 1)
end
REJOIN_RESPAWN = true
local function couchJoinPad(pad)
  local seat = couchSeatForPad(pad)
  if seat < 2 or seat > DA_MAX_LOCAL then return false end
  local used = couchSeats() or DA_localControllers()
  if used[seat] then log("[couch] pad %d pressed A - already player %d", pad + 1, seat); return false end
  local p1pc = DA_localControllers()[1] or findPlayers()
  if not p1pc then return false end
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local created
  local ok, err = pcall(function() created = gs:CreatePlayer(p1pc, seat - 1, true) end)
  local cname = "nil"
  pcall(function() if created and created:IsValid() then cname = created:GetFName():ToString() end end)
  local function seatList()
    local t = {}
    for k in pairs(couchSeats() or {}) do t[#t + 1] = tostring(k) end
    table.sort(t); return table.concat(t, ",")
  end
  log("[couch] CreatePlayer(id %d) returned %s; seats now [%s]", seat - 1, cname, seatList())
  ExecuteWithDelay(100, function() ExecuteInGameThread(function() log("[couch] +100ms seats [%s]", seatList()) end) end)
  DA_couchWanted = math.max(couchCount(), seat); couchSave()
  log("[couch] pad %d pressed A - joined as player %d -> %s", pad + 1, seat, ok and "ok" or tostring(err))
  if ok then couch.needPick[seat] = true end
  -- 20 Dec 15:06 (approved): a rejoin in camp gets no hero if the once-per-level automatic spawn was
  -- already used this camp visit (black half-screen). Re-allow it for this level, so the normal spawn
  -- gives them their hero with their remembered save (it only loads that save onto the hero).
  -- Rollback: REJOIN_RESPAWN = false.
  if ok and REJOIN_RESPAWN and (DA_missionStatus == 1 or DA_missionStatus == 2) then
    pcall(function()
      local p1 = DA_localControllers()[1]
      local n1 = p1 and p1.Pawn and p1.Pawn:IsValid() and nameOf(p1.Pawn)
      if n1 and autoState.f5Done then autoState.f5Done[n1] = nil end
      if n1 and autoState.f5Seen then autoState.f5Seen[n1] = nil end
      log("[couch] player %d rejoined in camp - automatic spawn allowed again for this level", seat)
      -- 15:18: they get their hero and remembered save from that spawn, so don't also open their
      -- character select at the next camp load (it did, 15:17). Only with a remembered save; a new
      -- player without one still picks.
      if seat == 2 and p2CurrentProfile then
        couch.needPick[seat] = nil
        log("[couch] player 2 keeps their save %s - no character select needed at the next camp load", p2CurrentProfile)
      end
    end)
  end
  if ok and DA_rejoinTrace then pcall(DA_rejoinTrace, seat, "joined (pad A)") end
  return ok
end

local function couchLeavePad(pad)
  local seat = couchSeatForPad(pad)
  if seat < 2 or seat > DA_MAX_LOCAL then return false end
  local used = couchSeats() or {}
  local pc = DA_localControllers()[seat]
  if not (used[seat] and pc) then return false end
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local ok, err = pcall(function() gs:RemovePlayer(pc, true) end)
  local top = 1
  local after = couchSeats() or {}
  for s2 = 2, DA_MAX_LOCAL do if after[s2] then top = s2 end end
  DA_couchWanted = top; couchSave()
  log("[couch] pad %d pressed B - player %d left -> %s", pad + 1, seat, ok and "ok" or tostring(err))
  if ok and DA_rejoinTrace then pcall(DA_rejoinTrace, seat, "left (pad B)") end
  couch.needPick[seat] = nil
  return ok
end

-- the native helper (DASplitView.dll) reads the pads while couch_listen.txt exists and writes
-- "A <pad>" / "B <pad>" lines to couch_pads.txt; read them a few times a second while the popup is open
local padsFile = DA_modDir .. "/couch_pads.txt"
local listenFile = DA_modDir .. "/couch_listen.txt"
os.remove(listenFile); os.remove(padsFile)
local couchLoopOn = false
couchListen = function(on)
  if on then
    os.remove(padsFile)
    local f = io.open(listenFile, "w"); if f then f:write("1"); f:close() end
    if couchLoopOn then return end
    couchLoopOn = true
    log("[couch] listening for controllers (A join, B leave)")
    LoopAsync(100, function()
      if not couch.open then couchLoopOn = false; return true end
      local f2 = io.open(padsFile, "r")
      if not f2 then return false end
      local text = f2:read("*a") or ""
      f2:close()
      os.remove(padsFile)
      local events = {}
      for btn, pad in text:gmatch("([AB]) (%d)") do events[#events + 1] = { btn, tonumber(pad) } end
      if #events > 0 then couch.lastPadAt = os.clock() end
      if #events > 0 then
        ExecuteInGameThread(function()
          local changed, picking = false, false
          for _, e in ipairs(events) do
            if e[1] == "A" then
              local joined = couchJoinPad(e[2])
              changed = joined or changed
              if joined and COUCH_PICK_ON_JOIN and not picking then
                picking = couch.StartPick(couchSeatForPad(e[2]))
              end
            else changed = couchLeavePad(e[2]) or changed end
          end
          if changed and not picking then couchRefresh() end
        end)
      end
      return false
    end)
  else
    os.remove(listenFile)
  end
end

-- ---- pick a hero right after joining -------------------------------------------------------
-- Pressing A opens the game's character select for that player (on the main menu the select
-- screen sits under the menu, so the menu is hidden meanwhile). Once their pick is applied the
-- menu comes back and the couch popup reopens. Seat 2 only for now; seats 3-4 just join.
-- Picking on the main menu choked the game (the menu can't be hidden safely), so players who join
-- in the couch popup pick their hero in camp instead, one at a time (full screen, like Ctrl+B).
COUCH_PICK_ON_JOIN = false
COUCH_PICK_IN_CAMP = true
couch.needPick = couch.needPick or {}

function DA_onCampLoaded()
  if not COUCH_PICK_IN_CAMP then return end
  local seats = {}
  for seat = 2, DA_MAX_LOCAL do if couch.needPick[seat] then seats[#seats + 1] = seat end end
  if #seats == 0 then return end
  log("[couch] camp loaded - players to pick a hero: %s", table.concat(seats, ", "))
  if couch.needPick[2] then
    DA_couchPickPending = true
    -- Forget player 2's remembered save for now, so the normal "new player 2" path opens their
    -- character select instead of spawning and loading the old save (which raced the select last time).
    -- Nothing is saved for player 2 until they pick. Their pick sets it again.
    couch.oldP2Profile = p2CurrentProfile
    p2CurrentProfile = nil
    p2HeroOverride = nil
    for k in pairs(DA_seatHeroClass) do DA_seatHeroClass[k] = nil end
  end
  if couch.needPick[2] then
    -- A player who joined on the main menu comes into camp half set up: the game won't spawn them,
    -- and opening their select does nothing. Re-adding them in camp (same as Ctrl+Y) makes the game
    -- treat them as new, and the normal "new player 2" path then opens their character select.
    ExecuteWithDelay(4000, function() ExecuteInGameThread(function()
      local pcs = DA_localControllers()
      local p1pc = pcs[1]
      if not (pcs[2] and p1pc) then return end
      local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
      local okR, errR = pcall(function() gs:RemovePlayer(pcs[2], true) end)
      log("[couch] re-adding player 2 in camp: remove -> %s", okR and "ok" or tostring(errR))
      ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
        local p1 = DA_localControllers()[1]
        if not p1 then return end
        local okC, errC = pcall(function() gs:CreatePlayer(p1, 1, true) end)
        log("[couch] re-adding player 2 in camp: add -> %s", okC and "ok" or tostring(errC))
      end) end)
    end) end)
  end
  -- then open their select (Ctrl+Y's automatic version is off: AUTO_JOIN = false)
  ExecuteWithDelay(7500, function() ExecuteInGameThread(function()
    for _, seat in ipairs(seats) do
      couch.needPick[seat] = nil
      if seat == 2 then
        local busy = p2SelectBusyUntil and os.clock() < p2SelectBusyUntil
        if p2CurrentProfile then
          log("[couch] player 2 picked %s", p2CurrentProfile)
        elseif busy then
          log("[couch] player 2's select is open")
        elseif DA_localControllers()[2] then
          log("[couch] player 2's turn to choose a hero")
          local ok, err = pcall(openP2Select)
          if not ok then log("[couch] couldn't open player 2's select: %s", tostring(err)) end
        end
      else
        log("[couch] player %d: picking for players 3-4 isn't built yet", seat)
      end
    end
  end) end)
end
couch.hidden = {}
couch.HideMenus = function(hide)
  if hide then
    couch.hidden = {}
    for _, panel in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
      pcall(function()
        if panel:IsValid() and not panel:GetFullName():find("Default__", 1, true) and panel:IsVisible() then
          local was = panel:GetVisibility()
          panel:SetVisibility(2)
          couch.hidden[#couch.hidden + 1] = { panel, was }
        end
      end)
    end
    log("[couch] hid %d menu panel(s) while picking", #couch.hidden)
  else
    for _, e in ipairs(couch.hidden) do
      pcall(function() if e[1]:IsValid() then e[1]:SetVisibility(e[2] or 0) end end)
    end
    log("[couch] menu back (%d panel(s))", #couch.hidden)
    couch.hidden = {}
  end
end

-- one-time look at the select screen's layout (to colour it per player next)
couch.selectDumped = false
couch.DumpSelect = function()
  if couch.selectDumped then return end
  for _, r in pairs(FindAllOf("W_Character_Select_Root_C") or {}) do
    pcall(function()
      if couch.selectDumped or not r:IsValid() or r:GetFullName():find("Default__", 1, true) then return end
      couch.selectDumped = true
      log("[couch] select screen class %s", r:GetClass():GetFullName())
      local names = {}
      r:GetClass():ForEachProperty(function(prop)
        local n = prop:GetFName():ToString()
        local okV, v = pcall(function() return r[n] end)
        if okV and type(v) == "userdata" then
          local cls = ""
          pcall(function() if v:IsValid() then cls = v:GetClass():GetFName():ToString() end end)
          if cls ~= "" then names[#names + 1] = n .. ":" .. cls end
        end
      end)
      log("[couch] select screen parts: %s", table.concat(names, ", "))
    end)
  end
end

couch.StartPick = function(seat)
  if seat ~= 2 or not openP2Select then return false end
  couch.picking = seat
  couch.reopen = true
  -- Hide the menu first and keep the popup up a moment: closing it at once let the same A press
  -- land on the menu (it opened Options).
  couch.HideMenus(true)
  log("[couch] player %d joined - opening their character select", seat)
  ExecuteWithDelay(700, function() ExecuteInGameThread(function()
    couchClose()
    ExecuteWithDelay(200, function() ExecuteInGameThread(function()
      local ok, err = pcall(openP2Select)
      if not ok then log("[couch] couldn't open select: %s", tostring(err)) end
    end) end)
  end) end)
  return true
end

couch.EndPick = function(why)
  if not couch.picking then return end
  log("[couch] player %d's pick finished (%s) - back to the couch screen", couch.picking, why)
  couch.picking = nil
  couch.HideMenus(false)
  if couch.reopen then
    couch.reopen = false
    ExecuteWithDelay(1500, function() ExecuteInGameThread(couchShow) end)
  end
end

function DA_onSeatPicked(seat, profile)
  if seat == 2 then
    DA_selectOpenAt = nil
    DA_couchPickPending = nil
    if DA_p2SelectEnded then pcall(DA_p2SelectEnded, "picked") end
  end
  if couch.picking == seat then couch.EndPick(profile and ("picked " .. profile:gsub("_%x+$", "")) or "pick not loaded") end
end

-- DONE: on the main menu, press Play for you
couch.PressPlay = function()
  local panel = couch.MainMenuPanel()
  if not panel then log("[couch] DONE (pause menu - nothing to start)"); return false end
  local ok, err = pcall(function() panel:OnPlay_Pressed(panel.Play_Selection) end)
  log("[couch] pressing Play -> %s", ok and "ok" or tostring(err))
  return ok
end

couch.MainMenuPanel = function()
  if DA_missionStatus ~= nil and DA_missionStatus ~= 0 then return nil end   -- in camp/mission: pause menu
  local p = DA_couchMenuPanel
  local valid = false
  pcall(function() valid = p ~= nil and p:IsValid() end)
  if valid then return p end
  for _, panel in pairs(FindAllOf("W_Panel_Start_Menu_C") or {}) do
    local good = false
    pcall(function() good = panel:IsValid() and not panel:GetFullName():find("Default__", 1, true) and panel:IsVisible() end)
    if good then return panel end
  end
end

-- ---- player 2's select screen: pad icons, and no deleting saves ------------------------------
-- The select screen belongs to player 1's menu stack, so its prompts show keyboard keys. While
-- player 2 is choosing, force pad icons on the prompts inside the select screen, hide the
-- "delete save slot" prompt, and close any confirm popup that opens (that is the delete's
-- "are you sure?"). Undone when player 2 has picked, or after 3 minutes.
COUCH_P2_NO_DELETE = true
-- Forcing pad icons re-ran each prompt's input setup, which moved player 2's Select from A to B.
-- Off until there's a way to change only the icon.
COUCH_P2_PAD_ICONS = false
local p2sel = { on = false, forced = {}, hidden = {}, inputsLogged = false }
function DA_p2SelectStarted()
  p2sel.on = true
  -- Two passes only (once the screen is up), not a repeating scan: scanning every 1.5 s while she
  -- scrolled touched prompts the screen was rebuilding, and crashed the game.
  local function pass()
    if not p2sel.on then return end
    ExecuteInGameThread(function()
      local roots = {}
      for _, r in pairs(FindAllOf("W_Character_Select_Root_C") or {}) do
        pcall(function()
          if r:IsValid() and not r:GetFullName():find("Default__", 1, true) and r:IsVisible() then
            roots[#roots + 1] = r:GetFName():ToString()
          end
        end)
      end
      if #roots == 0 then return end
      local names = {}
      for _, b in pairs(FindAllOf("W_UI_Widget_Generic_Keybind_Button_C") or {}) do
        pcall(function()
          if not b:IsValid() then return end
          local full = b:GetFullName()
          local inside = false
          for _, rn in ipairs(roots) do if full:find(rn, 1, true) then inside = true end end
          if not inside then return end
          local input = b._InputName:ToString()
          names[#names + 1] = input
          if COUCH_P2_PAD_ICONS and not p2sel.forced[full] then
            p2sel.forced[full] = b
            b._ForceGamePadIcon = true
            b:DoUpdateInput()
          end
          if COUCH_P2_NO_DELETE and input:lower():find("delete") and not p2sel.hidden[full] then
            p2sel.hidden[full] = b:GetVisibility()
            b:SetVisibility(1)
          end
        end)
      end
      if not p2sel.inputsLogged and #names > 0 then
        p2sel.inputsLogged = true
        log("[p2select] prompts on the select screen: %s", table.concat(names, ", "))
      end
    end)
  end
  ExecuteWithDelay(4500, pass)
  ExecuteWithDelay(8000, pass)
  ExecuteWithDelay(180000, function() if p2sel.on then ExecuteInGameThread(function() DA_p2SelectEnded("timed out") end) end end)
  DA_p2Choosing = true
  log("[p2select] player 2 is choosing: pad icons on, deleting saves blocked")
end

function DA_p2SelectEnded(why)
  DA_p2Choosing = false
  if not p2sel.on then return end
  p2sel.on = false
  local n = 0
  for full, b in pairs(p2sel.forced) do
    pcall(function()
      if b:IsValid() then
        b._ForceGamePadIcon = false
        b:DoUpdateInput()
        if p2sel.hidden[full] then b:SetVisibility(p2sel.hidden[full]) end
        n = n + 1
      end
    end)
  end
  p2sel.forced = {}
  p2sel.hidden = {}
  DA_couchPickPending = nil
  log("[p2select] player 2 done choosing (%s) - %d prompt(s) put back", why, n)
  for _, ms in ipairs({ 2500, 6000 }) do
    ExecuteWithDelay(ms, function() ExecuteInGameThread(function() if DA_fixP2HudState then pcall(DA_fixP2HudState) end end) end)
  end
end

-- a confirm popup while player 2 is choosing can only be the delete's "are you sure?": close it
pcall(RegisterHook, HANDLER_CLASS .. ":OnShowGenericPrompt", function()
  if not (COUCH_P2_NO_DELETE and p2sel.on) or couch.open then return end
  ExecuteWithDelay(300, function() ExecuteInGameThread(function()
    local w = couchPrompt()
    if w then
      local p1pc = findPlayers()
      local ok = pcall(function() w:RemovePopup(p1pc and p1pc.PlayerState) end)
      log("[p2select] closed a confirm popup on player 2's select (deleting saves is blocked) -> %s", ok and "ok" or "failed")
    end
  end) end)
end)

-- DONE: player 1 picks first, on the game's own SELECT CHARACTER; when they confirm, press Play.
COUCH_P1_PICKS_FIRST = true
couch.OpenP1Select = function()
  local panel = couch.MainMenuPanel()
  if not panel then return false end
  local ok, err = pcall(function() panel:OnChangeHero_Pressed(panel.ChangeHero_Selection) end)
  log("[couch] DONE -> player 1 picks a hero first (SELECT CHARACTER) -> %s", ok and "ok" or tostring(err))
  if ok then couch.p1Picking = true end
  return ok
end

function DA_onP1Picked(pname)
  if not couch.p1Picking then return end
  couch.p1Picking = false
  log("[couch] player 1 confirmed %s - pressing Play", tostring(pname))
  -- give the select screen time to close and the main menu to come back
  ExecuteWithDelay(1500, function() ExecuteInGameThread(couch.PressPlay) end)
end

local function couchButton(i, why)
  if not couch.open then return end
  local now = os.clock()
  if now - couch.lastPress < 0.25 then return end   -- one press can arrive through two hooks
  couch.lastPress = now
  log("[couch] button %d pressed (%s)", i, why)
  if i == 1 then couchAdd(); couchRefresh()
  elseif i == 2 then couchRemove(); couchRefresh()
  else
    couchClose()
    ExecuteWithDelay(250, function() ExecuteInGameThread(function()
      if not (COUCH_P1_PICKS_FIRST and couch.OpenP1Select()) then couch.PressPlay() end
    end) end)
  end
end

local function couchHookPrompt()
  for i, fn in ipairs({ "OnButtonOnePressed", "OnButtonTwoPressed", "OnButtonThreePressed" }) do
    local key = PROMPT_CLASS .. ":" .. fn
    if not couch.hooked[key] then
      local ok = pcall(RegisterHook, key, function() ExecuteInGameThread(function() couchButton(i, fn) end) end)
      if ok then couch.hooked[key] = true end
    end
  end
  local key = HANDLER_CLASS .. ":OnGenericPromptResponse"
  if not couch.hooked[key] then
    local ok = pcall(RegisterHook, key, function(ctx, idx)
      local v = "?"
      pcall(function() v = tostring(idx:get()) end)
      log("[couch] handler response %s", v)
      local n = tonumber(v)
      if n and n >= 0 and n <= 2 and couch.open then
        local t = os.clock()
        couch.pending = couch.pending or { at = t, idx = {} }
        couch.pending.idx[n] = true
        if not couch.pendingTimer then
          couch.pendingTimer = true
          ExecuteWithDelay(350, function() ExecuteInGameThread(function()
            local p = couch.pending
            couch.pending = nil; couch.pendingTimer = nil
            if not p then return end
            if couch.lastPadAt and couch.lastPadAt >= p.at - 0.25 then
              log("[couch] popup press came from a joining pad - ignored (the pad reader handles it)")
              return
            end
            couchButton(3, "popup")
          end) end)
        end
      end
    end)
    if ok then couch.hooked[key] = true end
  end
end

-- Ctrl+Shift+Backspace: close the couch popup if it gets stuck
RegisterKeyBind(Key.BACKSPACE, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    couch.open = true
    couchClose()
    if couch.picking then couch.reopen = false; couch.EndPick("cancelled with Ctrl+Shift+Backspace") end
    pcall(function() local p1pc = findPlayers(); local h = couchHandler(); if h and p1pc then h:DoSetFocusOnTopMostOrBackToGame(p1pc) end end)
  end)
end)

function DA_onCouchPressed()
  couchHookPrompt()
  if couch.open and couchPrompt() then log("[couch] popup already open"); return end
  -- let the game's own (harmless) switch-account action finish first
  ExecuteWithDelay(200, function() ExecuteInGameThread(couchShow) end)
end
-- who removes players? (the game's own scripts would go through GameplayStatics:RemovePlayer)
pcall(RegisterHook, "/Script/Engine.GameplayStatics:RemovePlayer", function(ctx, pc)
  local n = "?"
  pcall(function() n = pc:get():GetFName():ToString() end)
  log("[couch] RemovePlayer called on %s (by the game or the mod)", n)
end)
log("couch co-op popup ready (wanted players: %s)", tostring(DA_couchWanted or "not set"))

------------------------------------------------------------------------
-- Ctrl+Shift+E: report how enemy bars and damage numbers are shown (read only). Stand near enemies
-- (and hit one, for damage numbers) before pressing it.
------------------------------------------------------------------------
RegisterKeyBind(Key.E, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    local function ownerSeat(w)
      local s = "?"
      pcall(function() s = tostring(DA_cidOf(w:GetOwningPlayer()) + 1) end)
      return s
    end
    local function outerChain(o)
      local t = {}
      pcall(function()
        local cur = o:GetOuter()
        for _ = 1, 4 do
          if not (cur and cur:IsValid()) then break end
          t[#t + 1] = cur:GetClass():GetFName():ToString()
          cur = cur:GetOuter()
        end
      end)
      return table.concat(t, " < ")
    end
    for _, cls in ipairs({ "W_Enemy_Info_Standard_Enemy_C", "W_Enemy_Info_LockOn_C", "W_Enemy_Info_Boss_Container_C" }) do
      local n, shown = 0, 0
      for _, w in pairs(FindAllOf(cls) or {}) do
        pcall(function()
          if not w:IsValid() or w:GetFullName():find("Default__", 1, true) then return end
          n = n + 1
          if n <= 3 then
            local vis = "?"
            pcall(function() vis = tostring(w:IsVisible()) .. "/inViewport=" .. tostring(w:IsInViewport()) end)
            log("[enemyui] %s #%d owner seat %s visible %s outers: %s", cls, n, ownerSeat(w), vis, outerChain(w))
          end
        end)
      end
      log("[enemyui] %s: %d", cls, n)
    end
    -- enemy-attached widget components
    local wc, shown = 0, 0
    for _, c in pairs(FindAllOf("WidgetComponent") or {}) do
      pcall(function()
        if not c:IsValid() or c:GetFullName():find("Default__", 1, true) then return end
        wc = wc + 1
        if shown < 6 then
          local wname, space, owner = "?", "?", "?"
          pcall(function() wname = c:GetUserWidgetObject():GetClass():GetFName():ToString() end)
          pcall(function() space = tostring(c:GetWidgetSpace()) end)
          pcall(function() owner = c:GetOwnerPlayer() and tostring(c:GetOwnerPlayer().ControllerId + 1) or "none" end)
          log("[enemyui] WidgetComponent on %s: widget %s, space %s (0 world, 1 screen), shown to seat %s",
              c:GetOwner():GetClass():GetFName():ToString(), wname, space, owner)
          shown = shown + 1
        end
      end)
    end
    log("[enemyui] WidgetComponents: %d", wc)
    -- damage numbers / text popups
    local tp = 0
    for _, w in pairs(FindAllOf("UserWidget") or {}) do
      pcall(function()
        local cn = w:GetClass():GetFName():ToString()
        if (cn:find("Popup") or cn:find("Damage") or cn:find("Spawnable")) and not w:GetFullName():find("Default__", 1, true) then
          tp = tp + 1
          if tp <= 4 then log("[enemyui] text popup %s owner seat %s outers: %s", cn, ownerSeat(w), outerChain(w)) end
        end
      end)
    end
    log("[enemyui] text-popup widgets: %d", tp)
    pcall(DA_markerReport)
  end)
end)
log("Ctrl+Shift+E = report how enemy bars / damage numbers are shown (read only)")

-- Ctrl+Shift+E also lists every on-screen marker component (not the enemy holders): what kind it is,
-- which actor carries it, whose screen it draws on. Read only; every object checked before reading.
DA_markerReport = function()
  local function ok(o) local v = false; pcall(function() v = o ~= nil and o:IsValid() end); return v end
  local function nm(o) if ok(o) then return o:GetFName():ToString() end return "none" end
  local function cls(o) if ok(o) then return o:GetClass():GetFName():ToString() end return "none" end
  local groups, order = {}, {}
  for _, c in pairs(FindAllOf("WidgetComponent") or {}) do
    pcall(function()
      if not ok(c) or c:GetFullName():find("Default__", 1, true) then return end
      local owner = c:GetOwner()
      local oc = cls(owner)
      if oc:find("WidgetComponentActor", 1, true) then return end   -- enemy holders: done already
      local w = c:GetUserWidgetObject()
      local key = cls(w) .. " on " .. oc
      if not groups[key] then
        groups[key] = { n = 0 }
        order[#order + 1] = key
        local lp, seat = nil, "none"
        pcall(function() lp = c:GetOwnerPlayer() end)
        if ok(lp) then pcall(function() seat = tostring(lp.ControllerId + 1) end) end
        local parent = "none"
        pcall(function() if ok(owner) then parent = cls(owner:GetAttachParentActor()) end end)
        local space = "?"
        pcall(function() space = tostring(c:GetWidgetSpace()) end)
        groups[key].info = string.format("space %s, shown to seat %s, actor attached to %s, comp class %s, e.g. %s",
          space, seat, parent, cls(c), nm(owner))
      end
      groups[key].n = groups[key].n + 1
    end)
  end
  for _, key in ipairs(order) do log("[markers] %s x%d: %s", key, groups[key].n, groups[key].info) end
  log("[markers] %d kinds of marker", #order)
end

------------------------------------------------------------------------
-- Enemy bars / damage numbers for every player. They sit on the game's own widget components
-- (Tuq_UI_WidgetComponent_UE, pooled by Tuq_UI_WidgetComponentActors_Manager), drawn in screen
-- space for player 1 only. Their params include _DrawOnAllScreens, so the developers planned for
-- this. Ctrl+Shift+W steps through: 1) turn on _DrawOnAllScreens, 2) draw them in the world
-- facing the camera (seen by every view), 3) put them back as the game had them.
------------------------------------------------------------------------
DA_wcTest = { step = 0, saved = {} }
function DA_eachTuqWC(fn)
  local n = 0
  for _, c in pairs(FindAllOf("Tuq_UI_WidgetComponent_UE") or {}) do
    pcall(function()
      if c:IsValid() and not c:GetFullName():find("Default__", 1, true) then n = n + 1; fn(c) end
    end)
  end
  return n
end
RegisterKeyBind(Key.W, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    ENEMY_BARS_P2 = not ENEMY_BARS_P2
    if not ENEMY_BARS_P2 and DA_eb then
      local n = 0
      for k in pairs(DA_eb.byEnemy) do DA_eb.release(k); n = n + 1 end
      log("[enemybars] off: gave back %d copy holder(s)", n)
    else
      log("[enemybars] on: new enemy bars get a copy for player 2")
    end
  end)
end)
log("Ctrl+Shift+W = player 2 enemy bars on/off")

------------------------------------------------------------------------
-- Watch (log only) how an enemy gets its bar: BindWidget / UnbindWidget on the enemy-info widget
-- component, and the pool manager handing actors out. First 12 of each, then quiet.
------------------------------------------------------------------------
DA_wcWatch = { n = {} }
function DA_wcWatchLog(kind, fmt, ...)
  DA_wcWatch.n[kind] = (DA_wcWatch.n[kind] or 0) + 1
  if DA_wcWatch.n[kind] <= 12 then log("[wcwatch] " .. kind .. ": " .. fmt, ...) end
end
function DA_wcDescribe(c)
  -- Every object is checked before its name is read: an empty answer (e.g. not attached to anything
  -- yet) comes back as an invalid object, and reading its name crashes the game.
  local function ok(o) local v = false; pcall(function() v = o ~= nil and o:IsValid() end); return v end
  local function nm(o) if ok(o) then return o:GetFName():ToString() end return "none" end
  if not ok(c) then return "gone" end
  local t = {}
  pcall(function() t[#t + 1] = "comp " .. nm(c) end)
  local owner
  pcall(function() owner = c:GetOwner() end)
  pcall(function() t[#t + 1] = "on " .. nm(owner) end)
  pcall(function() if ok(owner) then t[#t + 1] = "attached to " .. nm(owner:GetAttachParentActor()) end end)
  pcall(function() t[#t + 1] = "space " .. tostring(c:GetWidgetSpace()) end)
  pcall(function()
    local lp = c:GetOwnerPlayer()
    t[#t + 1] = "owner player " .. (ok(lp) and tostring(lp.ControllerId + 1) or "none")
  end)
  pcall(function() t[#t + 1] = "widget " .. nm(c:GetUserWidgetObject()) end)
  pcall(function() local l = c:K2_GetComponentLocation(); t[#t + 1] = string.format("at %.0f,%.0f,%.0f", l.X, l.Y, l.Z) end)
  return table.concat(t, ", ")
end
DA_wcWatch.done = {}
DA_wcWatch.hook = function()
  local targets = {
    { "/Game/_Code_CotH/UI/Enemy/BPW_CotH_UI_Enemy_Info.BPW_CotH_UI_Enemy_Info_C:BindWidget", "comp-bind" },
    { "/Game/_Code_CotH/UI/Enemy/BPW_CotH_UI_Enemy_Info.BPW_CotH_UI_Enemy_Info_C:UnbindWidget", "comp-unbind" },
    { "/Game/_UI/Widgets/HUD/Enemy_Info/Enemy/W_Enemy_Info_Standard_Enemy.W_Enemy_Info_Standard_Enemy_C:BP_BindToActor", "widget-bind" },
    { "/Game/_UI/Widgets/HUD/Enemy_Info/Enemy/W_Enemy_Info_Standard_Enemy.W_Enemy_Info_Standard_Enemy_C:BP_UnbindFromActor", "widget-unbind" },
  }
  local left = 0
  for _, t in ipairs(targets) do
    if not DA_wcWatch.done[t[1]] then
      local ok = pcall(RegisterHook, t[1], function(ctx, a1)
        local who, arg = "?", "-"
        pcall(function() local o = ctx:get(); who = o:GetFName():ToString() end)
        pcall(function() arg = a1:get():GetFName():ToString() end)
        local desc = ""
        -- Only look closer when a bar is handed OUT. On unbind the enemy is dying and its parts
        -- are being torn down: looking at them then crashed the game.
        if t[2]:find("unbind") or t[2] == "acquire" then DA_wcWatchLog(t[2], "%s(%s)", who, arg); return end
        if t[2]:find("^comp") then
          local comp = ctx:get()
          ExecuteWithDelay(500, function() ExecuteInGameThread(function()
            local d = "?"
            pcall(function() d = DA_wcDescribe(comp) end)
            DA_wcWatchLog(t[2] .. "+0.5s", "%s(%s) %s", who, arg, d)
          end) end)
          return
        end
        if t[2]:find("^widget") then
          pcall(function()
            local w = ctx:get()
            local seat = "?"
            pcall(function() seat = tostring(DA_cidOf(w:GetOwningPlayer()) + 1) end)
            local outer = "?"
            pcall(function() outer = w:GetOuter():GetClass():GetFName():ToString() end)
            desc = "owner seat " .. seat .. ", outer " .. outer .. ", in viewport " .. tostring(w:IsInViewport())
          end)
        end
        DA_wcWatchLog(t[2], "%s(%s) %s", who, arg, desc)
      end)
      if ok then DA_wcWatch.done[t[1]] = true; log("[wcwatch] hooked %s", t[2]) else left = left + 1 end
    end
  end
  return left == 0
end
-- The enemy classes only load in a dungeon, so keep trying until every hook is in, but never
-- during startup or a level load: hooking while the game was still loading crashed it at launch.
-- Only once in camp or a mission (mission state other than 0), and not in the first 10 s of it.
DA_wcWatch.since = nil
if false then LoopAsync(3000, function()
  local st = DA_missionStatus
  if st == nil or st == 0 then DA_wcWatch.since = nil; return false end
  DA_wcWatch.since = DA_wcWatch.since or os.clock()
  if os.clock() - DA_wcWatch.since < 10 then return false end
  local done = false
  ExecuteInGameThread(function() done = DA_wcWatch.hook() end)
  return done
end) end   -- watching done: see the enemy-bar twins below
-- (no hooks on the pool manager itself: those are native game code with an out-parameter, and the
-- acquire one crashed the game right after firing, twice)
if false then RegisterHook("/Script/tuqUI.Tuq_UI_WidgetComponentActors_Manager:Request_ReleaseWidgetComponentActor", function(ctx, a)
  local n = "?"
  pcall(function() n = a:get():GetFName():ToString() end)
  DA_wcWatchLog("release", "pool got back %s", n)
end) end
log("[wcwatch] watching how enemies get their bars (log only)")

------------------------------------------------------------------------
-- Enemy bars and damage numbers for player 2 ("twins").
-- Each enemy borrows a holder actor (Tuq_UI_WidgetComponentActor_BP_C) from the game's pool and calls
-- BindToNewActor(enemy) on it; the holder carries the health bar, boss bar, lock-on marker and damage
-- numbers, all drawn on screen for player 1. For each such bind, borrow a second holder from the same
-- pool, bind it to the same enemy, and point its displays at player 2's screen. When the enemy's own
-- holder is reset (given back), give the twin back too. Lock-on markers stay player 1's only.
-- Ctrl+Shift+W toggles it.
------------------------------------------------------------------------
ENEMY_BARS_P2 = true
DA_eb = { twins = {}, isTwin = {}, binding = false, hooked = false, n = 0 }
DA_eb.HOLDER = "/Game/_Code/tuqUI/Tuq_UI_WidgetComponentActor_BP.Tuq_UI_WidgetComponentActor_BP_C"

function DA_eb.valid(o) local v = false; pcall(function() v = o ~= nil and o:IsValid() end); return v end
function DA_eb.manager()
  if DA_eb.valid(DA_eb.mgr) then return DA_eb.mgr end
  for _, m in pairs(FindAllOf("Tuq_UI_WidgetComponentActors_Manager") or {}) do
    if DA_eb.valid(m) and not m:GetFullName():find("Default__", 1, true) then DA_eb.mgr = m end
  end
  return DA_eb.mgr
end
function DA_eb.p2LocalPlayer()
  local pc = DA_g3Controllers("G3 enemy bars owner", DA_localControllers())[2]
  local lp
  pcall(function() lp = pc.Player end)
  if DA_eb.valid(lp) then return lp end
end

-- take a holder from the pool's unused list (the same list the pool hands out from)
function DA_eb.borrow()
  local m = DA_eb.manager()
  if not m then return nil, "no pool manager" end
  local got, err
  local ok, e = pcall(function()
    local out = {}
    local r = m:Request_AcquireWidgetComponentActor(out)
    if DA_eb.valid(r) then got = r end
  end)
  if not ok then err = tostring(e) end
  if not got then
    -- pool empty: ask it to make more, then try once more
    pcall(function() m:Request_PopulateWidgetComponentActors() end)
    pcall(function() local r = m:Request_AcquireWidgetComponentActor({}); if DA_eb.valid(r) then got = r end end)
  end
  return got, err or (got and nil or "pool gave nothing")
end

-- 15 Dec fix: a holder used to go back to the pool still pointed at player 2 (and with its lock-on
-- hidden), so the game reused it for an enemy near player 1 and the bar drew on player 2's half.
-- Before giving it back, point it at player 1 again and put the lock-on back as it was.
-- Rollback: EB_GIVE_BACK_TO_P1 = false.
EB_GIVE_BACK_TO_P1 = true
DA_eb.lockWas = {}          -- [holder full name] = lock-on visibility before we hid it
DA_eb.bossWas = {}          -- [holder full name] = boss-bar visibility before we hid it

-- 15 Dec: one boss bar for everyone. Player 2's copies don't show the boss bar; player 1's boss bar
-- (drawn in player 1's part of the screen) is slid over so it sits at the top centre of the whole
-- screen. Whether it can draw past player 1's part of the screen is the thing to check (it may be cut
-- off at the edge). Rollback: BOSS_BAR_SHARED = false.
BOSS_BAR_SHARED = true
BOSS_BAR_COMPONENTS = false   -- the 21:05 attempt on the enemy-bar holders; the real boss bar is in the HUD
function DA_eb.centreBossBar()
  if not BOSS_BAR_COMPONENTS then return end
  local n = 0
  for seat in pairs(DA_localControllers()) do if seat > n then n = seat end end
  local dx = 0
  local fullW = 0
  if BOSS_BAR_SHARED and n >= 2 then
    local area
    pcall(function() area = DA_seats and DA_seats.rectOf(1) end)
    area = area or (DA_layout(n))[1] or { 0, 0, 1, 1 }
    pcall(function()
      local p1pc = DA_localControllers()[1]
      local wll = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
      local vs, sc = wll:GetViewportSize(p1pc), wll:GetViewportScale(p1pc)
      sc = (sc and sc > 0) and sc or 1
      fullW = vs.X / sc
    end)
    dx = (0.5 - (area[1] + area[3] / 2)) * fullW
  end
  local moved = 0
  for _, h in pairs(FindAllOf("Tuq_UI_WidgetComponentActor_BP_C") or {}) do
    local okV = false
    pcall(function() okV = h:IsValid() end)
    if okV then
      local hk; pcall(function() hk = h:GetFullName() end)
      if hk and not hk:find("Default__", 1, true) and DA_eb.bossWas[hk] == nil then   -- not one of player 2's copies
        pcall(function()
          local c = h.BPW_CotH_UI_Enemy_Info_Boss
          if c and c:IsValid() then
            local w = c:GetUserWidgetObject()
            if w and w:IsValid() then w:SetRenderTranslation({ X = dx, Y = 0 }); moved = moved + 1 end
          end
        end)
      end
    end
  end
  if DA_eb.bossDx ~= dx then
    DA_eb.bossDx = dx
    log("[bossbar] player 1's boss bar moved %.0f to the screen centre (%d holder(s))", dx, moved)
  end
end
function DA_eb.pointAtP1(holder)
  local lp
  pcall(function() lp = DA_localControllers()[1].Player end)
  if not DA_eb.valid(lp) then return false end
  local key; pcall(function() key = holder:GetFullName() end)
  for _, name in ipairs({ "BPW_CotH_UI_Enemy_Info", "BPW_CotH_UI_Enemy_Info_Boss", "BPW_Coth_UI_Text", "BPW_CotH_UI_LockOn" }) do
    pcall(function()
      local c = holder[name]
      if DA_eb.valid(c) then
        c:SetOwnerPlayer(lp)
        if name == "BPW_CotH_UI_LockOn" and key and DA_eb.lockWas[key] ~= nil then
          c:SetVisibility(DA_eb.lockWas[key], true)
        end
        if name == "BPW_CotH_UI_Enemy_Info_Boss" and key and DA_eb.bossWas[key] ~= nil then
          c:SetVisibility(DA_eb.bossWas[key], true)
        end
      end
    end)
  end
  if key then DA_eb.lockWas[key] = nil; DA_eb.bossWas[key] = nil end
  return true
end

function DA_eb.giveBack(holder)
  local m = DA_eb.manager()
  if not (m and DA_eb.valid(holder)) then return end
  if EB_GIVE_BACK_TO_P1 then pcall(DA_eb.pointAtP1, holder) end
  pcall(function() holder:ResetWidgetComponentActor() end)
  pcall(function() m:Request_ReleaseWidgetComponentActor(holder) end)
end

function DA_eb.pointAtP2(holder)
  local lp = DA_eb.p2LocalPlayer()
  if not lp then return false end
  for _, name in ipairs({ "BPW_CotH_UI_Enemy_Info", "BPW_CotH_UI_Enemy_Info_Boss", "BPW_Coth_UI_Text", "BPW_CotH_UI_LockOn" }) do
    pcall(function()
      local c = holder[name]
      if DA_eb.valid(c) then
        c:SetOwnerPlayer(lp)
        if name == "BPW_CotH_UI_LockOn" then                                  -- lock-on is player 1's
          pcall(function() DA_eb.lockWas[holder:GetFullName()] = c:IsVisible() end)
          c:SetVisibility(false, true)
        end
        if name == "BPW_CotH_UI_Enemy_Info_Boss" and BOSS_BAR_COMPONENTS then      -- one shared boss bar (player 1's)
          pcall(function() DA_eb.bossWas[holder:GetFullName()] = c:IsVisible() end)
          c:SetVisibility(false, true)
        end
      end
    end)
  end
  return true
end

-- Player 2's own rule: the game hands out holders only for enemies near player 1 (an overlap zone
-- around player 1), so copies of player 1's holders only showed near player 1. Instead, about once a
-- second, give every enemy near player 2 its own holder pointed at player 2's screen, and give it
-- back when the enemy is gone or out of range. No hooks into the game's own hand-out code.
DA_eb.RANGE = 3000          -- about 30 m
DA_eb.MAX = 20              -- never hold more than this many copies
DA_eb.byEnemy = {}          -- [enemy full name] = { enemyPath, twinPath } (paths, looked up fresh each time)

function DA_eb.dist(a, b)
  local d = 1e12
  pcall(function()
    local p, q = a:K2_GetActorLocation(), b:K2_GetActorLocation()
    local dx, dy, dz = p.X - q.X, p.Y - q.Y, p.Z - q.Z
    d = math.sqrt(dx * dx + dy * dy + dz * dz)
  end)
  return d
end

function DA_eb.release(key, why)
  local e = DA_eb.byEnemy[key]
  DA_eb.byEnemy[key] = nil
  local twin = e and DA_resolve(e.twinPath)
  if twin then DA_eb.giveBack(twin) end
end

function DA_eb.beat(fmt, ...)
  -- what the scan sees, at most every 30 s (diagnostic for "player 2 has no bars")
  if os.clock() - (DA_eb.beatAt or -100) < 30 then return end
  DA_eb.beatAt = os.clock()
  log("[enemybars] scan: " .. fmt, ...)
end
-- 16 Dec: every enemy in the level. GetAllActorsOfClass walks only the level's actors, much faster than
-- FindAllOf (every object in the game, ~70 ms). Falls back to FindAllOf if it doesn't work here.
function DA_eb.monsters()
  -- the class is kept as its path and looked up each time (a class can be unloaded between levels)
  -- 20 Dec 14:50: the base class's path is known (14:48 log); look it up directly first, and only fall
  -- back to the object search every 5 s (it ran every second until the first enemy appeared)
  DA_eb.monClsPath = DA_eb.monClsPath or "/Game/_Character/Monsters/_Base/Base_BP_Tuq_Character_Monsters_Base.Base_BP_Tuq_Character_Monsters_Base_C"
  local cls = DA_resolve(DA_eb.monClsPath)
  if not cls then
    pcall(function()
      local c = StaticFindObject(DA_eb.monClsPath)
      if c and c:IsValid() then cls = c; DA_pathOf(c) end
    end)
  end
  if not cls and os.clock() - (DA_eb.clsSearchAt or -100) < 5 then return {} end
  if not cls then
    DA_eb.clsSearchAt = os.clock()
    for _, m in pairs(FindAllOf("Base_BP_Tuq_Character_Monsters_Base_C") or {}) do
      pcall(function()
        if m:IsValid() and not m:GetFullName():find("Default__", 1, true) then
          local c = m:GetClass()
          if c and c:IsValid() then
            -- the base enemy class, not this enemy's own subclass
            while c and c:IsValid() and c:GetFName():ToString() ~= "Base_BP_Tuq_Character_Monsters_Base_C" do c = c:GetSuperStruct() end
            if c and c:IsValid() then cls = c; DA_eb.monClsPath = DA_pathOf(c) end
          end
        end
      end)
      if cls then break end
    end
    if not cls then return {} end
  end
  DA_eb.monCls = cls
  -- 20 Dec 14:41: the level's actor list never works through UE4SS here, so every scan fell back to the
  -- full object search (FindAllOf, 80-95 ms, once a second: the mission stutter). Instead keep a running
  -- list of enemies as the game creates them (NotifyOnNewObject on the enemy base class; the callback only
  -- notes the new enemy's path). The full search stays as a safety net: at the start of each mission,
  -- then every 30 s once the notices are seen to work (every 5 s until then).
  -- Rollback: EB_EVENT_LIST = false (back to the full search every second).
  if EB_EVENT_LIST then return DA_eb.knownMonsters(cls) end
  if DA_eb.useGAAOC ~= false then
    local res
    local ok, err = pcall(function()
      local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
      local pc = DA_localControllers()[1]
      local out = {}
      local rv = gs:GetAllActorsOfClass(pc, DA_eb.monCls, out)
      DA_eb.lastOut, DA_eb.lastRv = out, rv
      res = {}
      local arr = out.OutActors or out[1] or out
      if type(arr) == "userdata" and arr.ForEach then
        arr:ForEach(function(i, el) res[#res + 1] = el:get() end)
      elseif type(arr) == "table" then
        for _, a in pairs(arr) do res[#res + 1] = a end
      end
    end)
    if ok and res then
      if DA_eb.useGAAOC == nil then
        -- first use: check it against the full search once, so an empty answer can't silently
        -- leave player 2 without enemy bars
        local full = 0
        for _, m in pairs(FindAllOf("Base_BP_Tuq_Character_Monsters_Base_C") or {}) do
          -- (the class's default object always exists and isn't an enemy: 16 Dec the check counted
          -- it, saw "0 vs 1" and wrongly gave up on the fast list)
          pcall(function() if m:IsValid() and not m:GetFullName():find("Default__", 1, true) then full = full + 1; DA_eb.lastFullName = DA_eb.lastFullName or m:GetFullName() end end)
        end
        if #res == 0 and full > 0 then
          ok, err = false, string.format("it found 0 enemies, the full search %d", full)
          -- what came back, to work out how this UE4SS hands back the list (16 Dec: always empty)
          pcall(function()
            local keys = {}
            for k, v in pairs(DA_eb.lastOut or {}) do keys[#keys + 1] = tostring(k) .. "=" .. type(v) end
            log("[enemybars] actor list call gave back: table with {%s}, return value %s; first enemy found by the full search: %s",
              table.concat(keys, ", "), type(DA_eb.lastRv), tostring(DA_eb.lastFullName))
          end)
        elseif full == 0 then
          return res              -- nothing to compare yet (no enemies spawned): check again next time
        else
          DA_eb.useGAAOC = true
          log("[enemybars] using the level's actor list (%d enemies; full search %d)", #res, full)
          return res
        end
      else
        return res
      end
    end
    DA_eb.useGAAOC = false
    log("[enemybars] actor list not available (%s) - searching all objects instead", tostring(err))
  end
  return FindAllOf("Base_BP_Tuq_Character_Monsters_Base_C") or {}
end

EB_EVENT_LIST = true
DA_eb.known = {}            -- [enemy path] = true
function DA_eb.fullSearch()
  local t0, added = os.clock(), 0
  for _, m in pairs(FindAllOf("Base_BP_Tuq_Character_Monsters_Base_C") or {}) do
    pcall(function()
      if m:IsValid() then
        local p = DA_pathOf(m)
        if p and not p:find("Default__", 1, true) and not DA_eb.known[p] then DA_eb.known[p] = true; added = added + 1 end
      end
    end)
  end
  DA_eb.fullAt = os.clock()
  DA_eb.fullMs = math.floor((os.clock() - t0) * 1000)
  DA_eb.fullAdded = added
end
function DA_eb.knownMonsters(cls)
  -- the creation notice, registered once per session: it goes by the class's path, so it keeps working
  -- when the class is reloaded (the results-panel notice registered before its class loaded, and fired)
  local ckey = DA_eb.monClsPath
  if ckey and DA_eb.notifyKey ~= ckey then
    DA_eb.notifyKey = ckey
    local ok, err = pcall(NotifyOnNewObject, DA_eb.monClsPath, function(obj)
      pcall(function()
        local p = DA_pathOf(obj)
        if p and not p:find("Default__", 1, true) then DA_eb.known[p] = true; DA_eb.notifySeen = (DA_eb.notifySeen or 0) + 1 end
      end)
    end)
    log("[enemybars] watching for new enemies (%s): %s", DA_eb.monClsPath, ok and "ok" or tostring(err))
  end
  local every = (DA_eb.notifySeen or 0) > 0 and 30 or 5
  if not DA_eb.fullAt or os.clock() - DA_eb.fullAt > every then DA_eb.fullSearch() end
  local res = {}
  for p in pairs(DA_eb.known) do
    local o = DA_resolve(p)
    if o then res[#res + 1] = o else DA_eb.known[p] = nil end
  end
  return res
end

function DA_eb.scan()
  if not ENEMY_BARS_P2 then return DA_eb.beat("switched off") end
  local st = DA_missionStatus
  if st ~= 6 then DA_eb.fullAt = nil; return end   -- in a mission only; a new mission starts with a full search
  pcall(DA_eb.centreBossBar)
  local pc2 = DA_g3Controllers("G3 enemy bars hero", DA_localControllers())[2]
  local pawn2
  pcall(function() pawn2 = pc2.Pawn end)
  if not DA_eb.valid(pawn2) then return DA_eb.beat("no player 2 hero (controller %s)", tostring(pc2 ~= nil)) end
  -- tidy up first: gone, or out of range
  local count = 0
  for key, e in pairs(DA_eb.byEnemy) do
    local en, tw = DA_resolve(e.enemyPath), DA_resolve(e.twinPath)
    if not (en and tw) or DA_eb.dist(en, pawn2) > DA_eb.RANGE * 1.25 then
      DA_eb.release(key)
    else
      count = count + 1
    end
  end
  -- new enemies near player 2
  local monsters = DA_eb.monsters()
  local nm, near = 0, 0
  for _, m in pairs(monsters) do
    nm = nm + 1
    if DA_eb.valid(m) and DA_eb.dist(m, pawn2) <= DA_eb.RANGE then near = near + 1 end
  end
  DA_eb.beat("%d enemies in the level, %d within range of player 2, %d holders held for player 2%s", nm, near, count,
    EB_EVENT_LIST and string.format(" (enemy list: %d creation notices so far; last full search %d ms, found %d the notices missed)",
      DA_eb.notifySeen or 0, DA_eb.fullMs or -1, DA_eb.fullAdded or 0) or "")
  for _, m in pairs(monsters) do
    if count >= DA_eb.MAX then break end
    local key
    pcall(function()
      if DA_eb.valid(m) and not m:GetFullName():find("Default__", 1, true) then key = m:GetFullName() end
    end)
    if key and not DA_eb.byEnemy[key] and DA_eb.dist(m, pawn2) <= DA_eb.RANGE then
      local twin, err = DA_eb.borrow()
      if twin then
        local ok, e2 = pcall(function() twin:BindToNewActor(m) end)
        local okP = DA_eb.pointAtP2(twin)
        DA_eb.byEnemy[key] = { enemyPath = DA_pathOf(m), twinPath = DA_pathOf(twin) }
        count = count + 1
        if DA_eb.n < 6 then
          log("[enemybars] %s near player 2: own holder -> %s, on player 2's screen -> %s",
              m:GetFName():ToString(), ok and "ok" or tostring(e2), tostring(okP))
        end
        DA_eb.n = DA_eb.n + 1
      else
        if DA_eb.n < 6 then log("[enemybars] couldn't borrow a holder: %s", tostring(err)) end
        DA_eb.n = DA_eb.n + 1
        break
      end
    end
  end
end

LoopAsync(1000, function()
  if DA_eb.pending and os.clock() - (DA_eb.pendingAt or 0) < 5 then return false end   -- don't pile up jobs; a dropped job frees this after 5 s
  DA_eb.pending = true
  DA_eb.pendingAt = os.clock()
  ExecuteInGameThread(function()
    DA_eb.pending = false
    local ok, err = pcall(DA_eb.scan)
    if not ok and DA_eb.lastErr ~= tostring(err) then
      DA_eb.lastErr = tostring(err)
      log("[enemybars] scan error: %s", tostring(err))
    end
  end)
  return false
end)
log("[enemybars] player 2 gets bars and damage numbers for enemies near them (Ctrl+Shift+W on/off)")

------------------------------------------------------------------------
-- Camp banners (Trophy, Map, Merchant, loot chest): BP_Tuq_LD_UI_POIMarker_Actor_C carries a world-space
-- marker (BPW_Tuq_LD_UI_CompUE_POIMarker_C) that the game turns to face player 1's camera. With two
-- or more local players, stop that and turn each one to face the middle of all the players' cameras
-- instead, so every player sees it about front-on. Only in camp/missions, only while 2+ players, and
-- only on markers found and checked valid. Ctrl+Shift+N toggles it.
------------------------------------------------------------------------
POI_SHARED_FACING = true
DA_poi = { comps = {}, foundAt = -100, saved = {} }
function DA_poi.valid(o) local v = false; pcall(function() v = o ~= nil and o:IsValid() end); return v end
-- Only names are kept between ticks. Holding the banner objects themselves for seconds crashed the
-- game when it rebuilt them as you walked about: each tick looks each one up again by name
-- (StaticFindObject: a quick lookup that comes back empty if it's gone).
-- 21:53: StaticFindObject by name took 50+ ms per banner in some sessions; with the loop on the game
-- thread that was a lag fest. Use the checked object cache instead (DA_resolve: IsValid before use).
function DA_poi.get(name)
  return DA_resolve(name)
end
function DA_poi.find()
  DA_poi.comps = {}
  for _, c in pairs(FindAllOf("BPW_Tuq_LD_UI_CompUE_POIMarker_C") or {}) do
    pcall(function()
      if DA_poi.valid(c) and not c:GetFullName():find("Default__", 1, true) then
        local key = DA_pathOf(c)   -- path without the class name; also caches the object for DA_resolve
        if DA_poiSkip and key:find(DA_poiSkip, 1, true) then return end   -- 17 Dec: banner handled per player
        DA_poi.comps[#DA_poi.comps + 1] = key
        if DA_poi.saved[key] == nil then
          DA_poi.saved[key] = c._Params._AlwaysFaceCamera
          c._Params._AlwaysFaceCamera = false   -- stop the game turning it to player 1
        end
      end
    end)
  end
  DA_poi.foundAt = os.clock()
end
function DA_poi.restore()
  for _, key in ipairs(DA_poi.comps) do
    pcall(function()
      local c = DA_poi.get(key)
      local v = DA_poi.saved[key]
      if c and v ~= nil then c._Params._AlwaysFaceCamera = v end
    end)
  end
  DA_poi.saved = {}
  DA_poi.comps = {}
end
function DA_poi.tick()
  local st = DA_missionStatus
  -- camp only (1 = camp, 2 = mission picked): the banners are camp banners
  if not POI_SHARED_FACING or st == nil or (st ~= 1 and st ~= 2) then
    if #DA_poi.comps > 0 then DA_poi.restore() end
    return
  end
  -- The game lays each banner flat to the camera: banner = (pitch -camPitch, yaw camYaw+180, roll 180)
  -- (measured: camera P-20 Y-25 -> banner P20 Y155 R180). Use the average of all players' camera
  -- angles instead (yaw averaged as a direction so -170 and 170 average to 180, not 0).
  local sx, sy, sp, n = 0, 0, 0, 0
  for _, pc in pairs(DA_localControllers()) do
    pcall(function()
      local r = pc.PlayerCameraManager:GetCameraRotation()
      local yaw = math.rad(r.Yaw)
      sx, sy, sp, n = sx + math.cos(yaw), sy + math.sin(yaw), sp + r.Pitch, n + 1
    end)
  end
  if n < 2 then
    if #DA_poi.comps > 0 then DA_poi.restore() end
    return
  end
  local yaw = math.deg(math.atan(sy, sx))
  local rot = { Pitch = -(sp / n), Yaw = yaw + 180, Roll = 180 }
  if os.clock() - DA_poi.foundAt > 15 then DA_poi.find() end
  for _, key in ipairs(DA_poi.comps) do
    pcall(function()
      local c = DA_poi.get(key)
      if c then c:K2_SetWorldRotation(rot, false, {}, false) end
    end)
  end
end
-- The loop only runs while the feature is on (a busy loop left running across a Ctrl+R reload
-- froze the game). It stops itself when switched off.
function DA_poi.start()
  if DA_poi.looping then return end
  DA_poi.looping = true
  LoopAsync(100, function()
    if not POI_SHARED_FACING then
      DA_poi.looping = false
      ExecuteInGameThread(function() pcall(DA_poi.restore) end)
      return true
    end
    -- never queue a new job while the last one is still waiting: during loads the game runs these
    -- late, and 20 queued a second piled up until the game froze
    if DA_poi.pending then return false end
    DA_poi.pending = true
    ExecuteInGameThread(function() DA_poi.pending = false; pcall(DA_poi.tick) end)
    return false
  end)
end
if POI_SHARED_FACING then DA_poi.start() end
RegisterKeyBind(Key.N, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    POI_SHARED_FACING = not POI_SHARED_FACING
    if POI_SHARED_FACING then DA_poi.start() end
    if not POI_SHARED_FACING then
      DA_poi.restore()
      -- measure how the game itself points a banner at player 1's camera (a second later)
      ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
        pcall(function()
          local pc1 = DA_localControllers()[1]
          local cm = pc1.PlayerCameraManager
          local camL, camR = cm:GetCameraLocation(), cm:GetCameraRotation()
          local km = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
          for _, c in pairs(FindAllOf("BPW_Tuq_LD_UI_CompUE_POIMarker_C") or {}) do
            if DA_poi.valid(c) and not c:GetFullName():find("Default__", 1, true) then
              local r = c:K2_GetComponentRotation()
              local at = c:K2_GetComponentLocation()
              local look = km:FindLookAtRotation(at, camL)
              log("[poi] %s: game's rotation P%.0f Y%.0f R%.0f | p1 camera P%.0f Y%.0f R%.0f | look-at-camera P%.0f Y%.0f",
                c:GetOwner():GetFName():ToString(), r.Pitch, r.Yaw, r.Roll, camR.Pitch, camR.Yaw, camR.Roll, look.Pitch, look.Yaw)
            end
          end
        end)
      end) end)
    end
    log("[poi] camp banners face %s", POI_SHARED_FACING and "between all players' cameras" or "player 1 (game's own)")
  end)
end)
log("Ctrl+Shift+N = camp banners face all players / player 1 only")

-- Seat register (step 1, shadow mode): its own file, so it can be rolled back by deleting
-- Scripts/seats.lua or setting this to false. Nothing in this file depends on it yet.
SEATS_ENABLED = true
if SEATS_ENABLED then
  DA_seatsLoad = { pcall(dofile, DA_modDir .. "/Scripts/seats.lua") }
  if not DA_seatsLoad[1] then log("[seats] not loaded: %s", tostring(DA_seatsLoad[2])) end
end
log("couch co-op main-menu button: %s", COUCH_BUTTON and "on" or "off")



-- 16 Dec 21:40 (approved): add player 2 to the game's own local-player list. The 21:37 trace showed the
-- chest asks that list (Get_Members) who pressed and quits when Zoe isn't on it. Ctrl+Shift+Q:
-- save backup, report the list, then ask the list itself to sign in user 1 on Zoe's controller and mark
-- that controller connected, then report again. Ctrl+Shift+Q again signs user 1 back out.
-- Runtime only; a restart also undoes it.
DA_p2Member = false
function DA_p2MemberReport(tag)
  pcall(DA_localMembersReport)
  local comp, ctx = DA_membersComp, DA_membersCtx
  if not comp then return end
  pcall(function() log("[p2member] %s: unclaimed controllers = %s", tag, tostring(comp:Get_NumberOfUnclaimedControllers(ctx or comp))) end)
  for _, cid in ipairs({ 0, 1 }) do
    pcall(function()
      local res = {}
      comp:Get_MemberIsValid({ _ID = cid }, res, ctx or comp)
      local v = res
      pcall(function() if type(res) == "table" then v = res.OutResult or res[1] end end)
      pcall(function() if type(v) == "userdata" and v.get then v = v:get() end end)
      log("[p2member] %s: member valid for controller %d = %s", tag, cid, tostring(v))
    end)
  end
end
function DA_p2MemberSet(on)
  if not DA_membersComp then pcall(DA_localMembersReport) end
  local comp, ctx = DA_membersComp, DA_membersCtx
  if not comp then log("[p2member] list not found"); return false end
  local signed = enumValues("/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_Request_SetMemberSignedState")
  local ctrlE = enumValues("/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_Request_SetMemberControllerState")
  local sIn = pickEnum(signed._MemberSignedState, "SignedIn") or 1
  local sOut = pickEnum(signed._MemberSignedState, "SignedOut") or pickEnum(signed._MemberSignedState, "None") or 0
  local cOn = pickEnum(ctrlE._MemberControllerState, "Connected", "Disconnected") or 2
  local cid = 1
  pcall(function() cid = DA_cidOf(DA_localControllers()[2]) or 1 end)
  local ok, err = pcall(function()
    comp:Request_SetMemberSignedState({ _UserID = { _ID = 1 }, _ControllerID = { _ID = cid }, _MemberSignedState = on and sIn or sOut }, ctx or comp)
  end)
  log("[p2member] user 1 on controller %d -> %s: %s", cid, on and "signed in" or "signed out", ok and "requested" or tostring(err))
  if on then
    local ok2, err2 = pcall(function()
      comp:Request_SetMemberControllerState({ _UserID = { _ID = 1 }, _MemberControllerState = cOn }, ctx or comp)
    end)
    log("[p2member] user 1 controller connected: %s", ok2 and "requested" or tostring(err2))
  end
  return ok
end
RegisterKeyBind(Key.Q, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    if not DA_p2Member then
      local la = os.getenv("LOCALAPPDATA")
      if not la then log("[p2member] no save folder - not changing anything without a backup"); return end
      local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeP2Member"
      local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
      log("[p2member] backup -> %s (%s)", dst, tostring(rc))
      if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then log("[p2member] backup failed - stopping"); return end
      DA_p2MemberReport("before")
      if DA_p2MemberSet(true) then DA_p2Member = true end
    else
      DA_p2MemberSet(false)
      DA_p2Member = false
    end
    ExecuteWithDelay(700, function() ExecuteInGameThread(function() DA_p2MemberReport("after") end) end)
  end)
end)

-- 16 Dec 21:45 (approved, read-only): who asks the game's player list, and can the mod see the answer?
-- Ctrl+Shift+V toggles. Hooks the list's questions (Get_Members and its relatives). For each different
-- asker (the context object) it logs the first few calls, and for the first call of each question it
-- logs what the hook receives after the call (to see whether the returned list is reachable).
-- Changes nothing. Zoe opens her stats screen and presses at the chest while it is on.
DA_mq = DA_mq or { on = false, hooked = false, seen = {}, inspected = {} }
DA_MQ_FUNCS = { "Get_Members", "Get_SignedInMembers", "Get_PawnCreatedMembers", "Get_ControllerClaimedMembers", "Get_MemberIsValid", "Get_NumberOfUnclaimedControllers" }
function DA_mqDescribe(a)
  local t = type(a)
  local d = t
  pcall(function()
    local v = a
    if t == "userdata" and a.get then v = a:get() end
    d = d .. " -> " .. type(v)
    if type(v) == "userdata" then
      pcall(function() d = d .. " name=" .. v:GetFName():ToString() end)
      pcall(function() d = d .. " num=" .. tostring(v:GetArrayNum()) end)
      pcall(function() d = d .. " len=" .. tostring(#v) end)
      pcall(function()
        local n = 0
        v:ForEach(function(i, el)
          n = n + 1
          local e = el
          pcall(function() e = el:get() end)
          local s = "?"
          pcall(function() s = string.format("user=%s ctrl=%s", tostring(e._UserID._ID), tostring(e._ControllerID._ID)) end)
          d = d .. " [" .. n .. ": " .. s .. "]"
        end)
      end)
    else
      d = d .. " " .. tostring(v)
    end
  end)
  return d
end
function DA_mqHooks()
  if DA_mq.hooked then return end
  DA_mq.hooked = true
  for _, fn in ipairs(DA_MQ_FUNCS) do
    local path = "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:" .. fn
    local ok, err = pcall(RegisterHook, path, function(ctx, ...)
      if not DA_mq.on then return end
      local args = { ... }
      local asker = "?"
      pcall(function() asker = args[#args]:get():GetFName():ToString() end)
      pcall(function() if fn == "Get_MemberIsValid" then asker = asker .. " ctrl=" .. tostring(args[1]:get()._ID) end end)
      local key = fn .. "|" .. asker:gsub("_%d+$", "")
      DA_mq.seen[key] = (DA_mq.seen[key] or 0) + 1
      if DA_mq.seen[key] <= 3 then log("[mq] %s asked by %s (#%d)", fn, asker, DA_mq.seen[key]) end
    end, function(ctx, ...)
      if not DA_mq.on or DA_mq.inspected[fn] then return end
      DA_mq.inspected[fn] = true
      local n = select("#", ...)
      local parts = {}
      for i = 1, n do
        local a = select(i, ...)
        parts[#parts + 1] = string.format("param %d: %s", i, DA_mqDescribe(a))
      end
      log("[mq] after %s the hook sees %d value(s): %s", fn, n, table.concat(parts, " | "))
    end)
    log("[mq] hook %s -> %s", fn, ok and "ok" or tostring(err))
  end
end
RegisterKeyBind(Key.V, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    pcall(DA_mqHooks)
    DA_mq.on = not DA_mq.on
    if DA_mq.on then DA_mq.seen = {}; DA_mq.inspected = {} end
    log("[mq] player-list question trace %s", DA_mq.on and "ON - Zoe: stats screen, then the chest" or "OFF")
  end)
end)

-- 16 Dec 21:49 (approved, step 2): add player 2 to the ANSWER of the game's player list. Every time
-- Get_Members answers (and the answer holds only player 1), the hook adds a second entry after his:
-- user 1, player 2's controller id, the same states as player 1's entry, pointing at her controller.
-- The game's real list is untouched (input routing reads that one). Ctrl+Shift+Z toggles; the first
-- switch-on backs up the saves. Each step is guarded and logged once so a failure shows where it was.
DA_p2ans = DA_p2ans or { on = false, hooked = false, added = 0, failed = 0, said = {} }
function DA_p2ansSay(key, fmt, ...)
  if DA_p2ans.said[key] then return end
  DA_p2ans.said[key] = true
  log("[p2answer] " .. fmt, ...)
end
function DA_p2ansTarget()
  local t = DA_p2ans.target
  if t and t.pc and os.clock() - t.at < 2 then
    local ok = false
    pcall(function() ok = t.pc:IsValid() end)
    if ok then return t end
  end
  local pc = DA_localControllers()[2]
  if not pc then DA_p2ans.target = nil; return nil end
  local cid = 1
  pcall(function() cid = DA_cidOf(pc) end)
  DA_p2ans.target = { pc = pc, cid = cid, at = os.clock() }
  return DA_p2ans.target
end
function DA_p2ansAdd(arr)
  local num = arr:GetArrayNum()
  if num ~= 1 then DA_p2ansSay("num" .. num, "answer had %d entries - left alone", num); return end
  local t = DA_p2ansTarget()
  if not t then DA_p2ansSay("nop2", "no player 2 controller - left alone"); return end
  local first = arr[1]
  pcall(function() if first.get then local g = first:get(); if g ~= nil then first = g end end end)
  if first._UserID._ID ~= 0 then DA_p2ansSay("notp1", "first entry isn't player 1 - left alone"); return end
  local st = first._MemberStates
  local entry = {
    _UserID = { _ID = 1 }, _PlatformUserID = { _ID = 1 }, _ControllerID = { _ID = t.cid },
    _MemberStates = { _PreviousSignedState = st._PreviousSignedState, _SignedState = st._SignedState,
                      _ControllerState = st._ControllerState, _PawnState = st._PawnState },
    _PlayerController = t.pc,
  }
  local ok, err = pcall(function() arr[2] = entry end)
  if not ok then
    DA_p2ansSay("full", "adding the full entry failed (%s); trying without the controller pointer", tostring(err))
    entry._PlayerController = nil
    ok, err = pcall(function() arr[2] = entry end)
    if ok then
      local okP, errP = pcall(function() arr[2]._PlayerController = t.pc end)
      DA_p2ansSay("ptr", "setting the controller pointer separately: %s", okP and "ok" or tostring(errP))
    end
  end
  if not ok then
    DA_p2ans.failed = DA_p2ans.failed + 1
    DA_p2ansSay("fail", "couldn't add player 2 to the answer: %s", tostring(err))
    return
  end
  DA_p2ans.added = DA_p2ans.added + 1
  if not DA_p2ans.said.check then
    DA_p2ans.said.check = true
    local parts = { "entries now " .. tostring(arr:GetArrayNum()) }
    pcall(function()
      local e = arr[2]
      pcall(function() if e.get then local g = e:get(); if g ~= nil then e = g end end end)
      parts[#parts + 1] = string.format("entry 2: user=%s ctrl=%s signed=%s controller=%s hero=%s",
        tostring(e._UserID._ID), tostring(e._ControllerID._ID), tostring(e._MemberStates._SignedState),
        tostring(e._MemberStates._ControllerState), tostring(e._MemberStates._PawnState))
      local pc = e._PlayerController:Get()
      parts[#parts + 1] = "points at " .. ((pc and pc:IsValid()) and pc:GetFName():ToString() or "nothing")
    end)
    log("[p2answer] first add: %s", table.concat(parts, "; "))
  end
end
function DA_p2ansHook()
  if DA_p2ans.hooked then return end
  DA_p2ans.hooked = true
  local ok, err = pcall(RegisterHook, "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Get_Members", function() end, function(ctx, ret)
    if not DA_p2ans.on then return end
    local okA, errA = pcall(function() DA_p2ansAdd(ret:get()) end)
    if not okA then DA_p2ansSay("err", "hook error: %s", tostring(errA)) end
  end)
  log("[p2answer] hook -> %s", ok and "ok" or tostring(err))
end
RegisterKeyBind(Key.Z, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    if DA_p2auto and not DA_p2auto.manual then DA_p2auto.manual = true; log("[p2fix] Ctrl+Shift+Z pressed - automatic switching off until restart") end
    if not DA_p2ans.on and not DA_p2ans.backedUp then
      local la = os.getenv("LOCALAPPDATA")
      if not la then log("[p2answer] no save folder - not switching on without a backup"); return end
      local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeP2Answer"
      local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
      log("[p2answer] backup -> %s (%s)", dst, tostring(rc))
      if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then log("[p2answer] backup failed - not switching on"); return end
      DA_p2ans.backedUp = true
    end
    pcall(DA_p2ansHook)
    DA_p2ans.on = not DA_p2ans.on
    DA_p2ans.said = {}
    log("[p2answer] player 2 in the player-list answer: %s (added %d times so far, %d failures)",
      DA_p2ans.on and "ON" or "OFF", DA_p2ans.added, DA_p2ans.failed)
  end)
end)

-- 16 Dec 21:59 (approved, read-only): the character/stats screen shows Zoe's name but Drizzt's level
-- and stats. Ctrl+Shift+B toggles a trace of how the screen picks a character: every "give me player N /
-- my owner / its pawn" question, and every component lookup on a hero, with who asked. Each different
-- (question, hero, asker) is logged at most twice. Changes nothing.
DA_st = DA_st or { on = false, hooked = false, seen = {} }
DA_ST_FUNCS = {
  { "/Script/Engine.GameplayStatics:GetPlayerCharacter", "statics" },
  { "/Script/Engine.GameplayStatics:GetPlayerPawn", "statics" },
  { "/Script/Engine.GameplayStatics:GetPlayerController", "statics" },
  { "/Script/Engine.GameplayStatics:GetPlayerState", "statics" },
  { "/Script/UMG.UserWidget:GetOwningPlayer", "widget" },
  { "/Script/UMG.UserWidget:GetOwningPlayerPawn", "widget" },
  { "/Script/UMG.UserWidget:GetOwningLocalPlayer", "widget" },
  { "/Script/Engine.Controller:K2_GetPawn", "widget" },
  { "/Script/tuqECS.Tuq_ECS_Utils_UE_Lib:GetComponentInCrate", "crate" },
  { "/Script/tuqECS.Tuq_ECS_Utils_UE_Lib:GetComponentInCrateIsValid", "crate" },
}
function DA_stName(o)
  local s = "?"
  pcall(function() if o and o.get then o = o:get() end end)
  pcall(function() s = o:GetFName():ToString() end)
  if s == "?" then pcall(function() s = tostring(o) end) end
  return s
end
function DA_stLog(key, fmt, ...)
  DA_st.seen[key] = (DA_st.seen[key] or 0) + 1
  if DA_st.seen[key] <= 2 then log("[stats] " .. fmt, ...) end
end
function DA_stHooks()
  if DA_st.hooked then return end
  DA_st.hooked = true
  for _, f in ipairs(DA_ST_FUNCS) do
    local path, kind = f[1], f[2]
    local short = path:match(":(.*)$")
    local ok, err = pcall(RegisterHook, path, function(ctx, ...)
      if not DA_st.on then return end
      local a = { ... }
      if kind == "statics" then
        local asker, idx = DA_stName(a[1]), "?"
        pcall(function() idx = tostring(a[2]:get()) end)
        DA_stLog(short .. idx .. asker:gsub("_%d+$", ""), "%s(player %s) asked by %s", short, idx, asker)
      elseif kind == "widget" then
        local who = DA_stName(ctx)
        DA_stLog(short .. who:gsub("_%d+$", ""), "%s on %s", short, who)
      else
        local actor = DA_stName(a[1])
        if not actor:find("Character_Player", 1, true) and not actor:find("Auralla", 1, true) and not actor:find("Drizzt", 1, true) then return end
        local comp, asker = DA_stName(a[2]), DA_stName(a[#a])
        local hero = actor:find("Drizzt", 1, true) and "Drizzt" or (actor:find("Auralla", 1, true) and "Auralla" or actor)
        DA_stLog(short .. hero .. comp .. asker:gsub("_%d+$", ""), "%s on %s for %s asked by %s", short, hero, comp, asker)
      end
    end)
    log("[stats] hook %s -> %s", short, ok and "ok" or tostring(err))
  end
end
RegisterKeyBind(Key.B, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    pcall(DA_stHooks)
    DA_st.on = not DA_st.on
    DA_st.seen = {}
    log("[stats] stats-screen trace %s", DA_st.on and "ON - Zoe: open your character screen, wait a few seconds, close it" or "OFF")
  end)
end)

-- 16 Dec 22:03 (approved direction; part of the Ctrl+Shift+Z player-2 fix): the 21:59 trace showed the
-- character screen reads Zoe's hero almost everywhere, but two sheet panels (W_Panel_Character_Sheet_Main
-- and _Section_Add) ask for "player 0's controller" and then read Drizzt; their child stat widgets follow.
-- While a Character menu has focus on player 2 (DA_menuOwner == 2), those panels' "player 0" question is
-- answered with player 2's index instead. Any other widget asking "player 0" during her Character menu is
-- only logged (once each), so we can see whether more need it.
DA_P2SHEET_ASKERS = { "W_Panel_Character_Sheet" }
MENU_ADD_FN_P2SHEET = "/Game/_Code/tuqUI/ECS/PanelStack/Widgets/W_PanelStack_Handler_Tuq_UI_ECS.W_PanelStack_Handler_Tuq_UI_ECS_C:Add"
DA_p2sheet = DA_p2sheet or { hooked = false, said = {}, swapped = 0 }
function DA_p2sheetHook()
  if DA_p2sheet.hooked then return end
  DA_p2sheet.hooked = true
  local ok, err = pcall(RegisterHook, "/Script/Engine.GameplayStatics:GetPlayerController", function(ctx, wco, idx)
    if not DA_p2ans.on or DA_charMenuFor ~= 2 then return end
    local i = -1
    pcall(function() i = idx:get() end)
    if i ~= 0 then return end
    local asker = "?"
    pcall(function() asker = wco:get():GetFName():ToString() end)
    local hit = false
    for _, p in ipairs(DA_P2SHEET_ASKERS) do if asker:find(p, 1, true) == 1 then hit = true end end
    local base = asker:gsub("_C_%d+$", ""):gsub("_%d+$", "")
    if not hit then
      if not DA_p2sheet.said[base] then DA_p2sheet.said[base] = true; log("[p2sheet] %s asks for player 0 during Zoe's character menu (left alone)", asker) end
      return
    end
    local t = DA_p2ansTarget()
    if not t then return end
    local okS, errS = pcall(function() idx:set(t.cid) end)
    DA_p2sheet.swapped = DA_p2sheet.swapped + 1
    if not DA_p2sheet.said["hit" .. base] then
      DA_p2sheet.said["hit" .. base] = true
      log("[p2sheet] %s: player 0 -> player %d (%s)", asker, t.cid, okS and "ok" or tostring(errS))
    end
  end)
  log("[p2sheet] hook -> %s", ok and "ok" or tostring(err))
  -- 22:09: the focus owner (DA_menuOwner) is only set after the sheet has already asked, so a reopen used
  -- the previous menu's owner. The menu's own Add call names the actor it is opened for: decide there.
  local okA, errA = pcall(RegisterHook, MENU_ADD_FN_P2SHEET, function(ctx, info, handle)
    local label = ""
    pcall(function() label = handle:get()._Label:GetFName():ToString() end)
    if label:find("Character_Select", 1, true) then DA_selectOpenAt = os.clock()
    elseif label ~= "" and not label:find("GenericPrompt", 1, true) then DA_selectOpenAt = nil end
    if label:find("Character_Select", 1, true) and DA_p2ans.on and DA_p2auto and not DA_p2auto.manual then
      DA_p2ans.on = false
      log("[p2fix] player 2 fix OFF: a character select screen opened")
    end
    if not label:find("Character_LB", 1, true) then
      if DA_charMenuFor and not label:find("Character", 1, true) and label ~= "" then DA_charMenuFor = nil end
      return
    end
    local who, aname = 1, "?"
    pcall(function()
      local actor = info:get()._Actor:Get()
      aname = actor:GetFName():ToString()
      local p2 = DA_localControllers()[2]
      if p2 and p2:IsValid() then
        local p2name = p2:GetFName():ToString()
        local pawnName = ""
        pcall(function() pawnName = p2.Pawn:GetFName():ToString() end)
        if aname == p2name or (pawnName ~= "" and aname == pawnName) then who = 2 end
        pcall(function() if actor.Controller and actor.Controller:GetFName():ToString() == p2name then who = 2 end end)
      end
    end)
    DA_charMenuFor = who
    log("[p2sheet] character menu opened for player %d (%s)", who, aname)
  end)
  log("[p2sheet] menu-open hook -> %s", okA and "ok" or tostring(errA))
end
DA_p2ansHookOrig = DA_p2ansHookOrig or DA_p2ansHook
function DA_p2ansHook()
  pcall(DA_p2ansHookOrig)
  pcall(DA_p2sheetHook)
end

-- 16 Dec 22:13 (approved): switch the player-2 fix (player-list answer + character sheet) on by itself
-- once player 2 has a hero, and off when she leaves. One save backup per game session, before the first
-- switch-on. Ctrl+Shift+Z still works; pressing it hands control to the key until the next restart.
P2FIX_AUTO = true
DA_p2auto = DA_p2auto or { manual = false }
function DA_p2HasHero()
  local p2 = DA_localControllers()[2]
  if not p2 then return false end
  local has = false
  pcall(function()
    if not p2:IsValid() then return end
    local pawn = p2.Pawn
    if pawn and pawn:IsValid() and pawn:GetFullName():find("Character_Player", 1, true) then has = true end
  end)
  return has
end
function DA_p2SelectBusy()
  if DA_couchPickPending or DA_p2Choosing then return true end
  -- a select screen opened and nothing since has said it ended (a pick, or another menu opening)
  if DA_selectOpenAt and os.clock() - DA_selectOpenAt < 180 then return true end
  return false
end
function DA_p2autoTick()
  if not P2FIX_AUTO or DA_p2auto.manual then return end
  if not DA_p2sheet.hooked and DA_localControllers()[2] then pcall(DA_p2sheetHook) end   -- menu-open watcher, once a 2nd player exists
  -- 22:31: player 2 has a placeholder hero while she is still choosing; the fix must stay off until she
  -- has picked, or her select screen stops taking her pick
  local want = DA_p2HasHero() and not DA_p2SelectBusy()
  if want == DA_p2ans.on then return end
  if want and not DA_p2ans.backedUp then
    local la = os.getenv("LOCALAPPDATA")
    if not la then return end
    local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeP2Fix"
    local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
    log("[p2fix] backup -> %s (%s)", dst, tostring(rc))
    if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then
      log("[p2fix] backup failed - not switching on; trying again later"); return
    end
    DA_p2ans.backedUp = true
  end
  pcall(DA_p2ansHook)
  DA_p2ans.on = want
  DA_p2ans.said = {}
  if not want then DA_charMenuFor = nil end
  log("[p2fix] player 2 fix %s by itself (player 2 %s)", want and "ON" or "OFF", want and "has a hero" or "has no hero")
end
LoopAsync(2000, function()
  local ok, err = pcall(DA_p2autoTick)
  if not ok then log("[p2fix] tick error: %s", tostring(err)) end
  return false
end)

-- 16 Dec 22:30 (audit milestone, read-only): registry-consumer recorder. Ctrl+Shift+C toggles.
-- Records every distinct asker of the player list (Get_Members, Get_PawnCreatedMembers,
-- Get_SignedInMembers) and of the game's "which local player is this" helper (GetLocalControllerPosition
-- and ...FromActor, with the position it answered), plus every progression request on any hero
-- (Request_Raise, Request_ConsumeProgressionPoints, Request_GainProgressionPoints, Request_GainXP,
-- Request_SyncProgression). Distinct askers are logged on first sight; switching it off writes a summary
-- (asker, count, and for Get_Members whether player 2 had been added). Changes nothing.
DA_audit = DA_audit or { on = false, hooked = false, seen = {}, order = {} }
DA_AUDIT_LIB = "/Game/_Code/tuqCharacter/Gameplay/Tuq_Character_LocalPlayersManager_FunctionLibrary.Tuq_Character_LocalPlayersManager_FunctionLibrary_C:"
DA_AUDIT_FUNCS = {
  { "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Get_Members", "list" },
  { "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Get_PawnCreatedMembers", "list" },
  { "/Script/tuqGameplay.Tuq_Gameplay_ECS_LocalPlayer_UE:Get_SignedInMembers", "list" },
  { DA_AUDIT_LIB .. "GetLocalControllerPosition", "pos" },
  { DA_AUDIT_LIB .. "GetLocalControllerPositionFromActor", "pos" },
}
(function()
  for _, fn in ipairs({ "Request_Raise", "Request_ConsumeProgressionPoints", "Request_GainProgressionPoints", "Request_GainXP", "Request_SyncProgression" }) do
    DA_AUDIT_FUNCS[#DA_AUDIT_FUNCS + 1] = { "/Script/tuqCharacter.Tuq_Character_ECS_CharacterAttributes_UE:" .. fn, "prog" }
  end
end)()
function DA_auditNote(key, line)
  local e = DA_audit.seen[key]
  if not e then
    e = { n = 0, line = line }
    DA_audit.seen[key] = e
    DA_audit.order[#DA_audit.order + 1] = key
    log("[audit] new: %s", line)
  end
  e.n = e.n + 1
  return e
end
function DA_auditHooks()
  if DA_audit.hooked then return end
  DA_audit.hooked = true
  for _, f in ipairs(DA_AUDIT_FUNCS) do
    local path, kind = f[1], f[2]
    local short = path:match(":([^:]*)$")
    local ok, err = pcall(RegisterHook, path, function(ctx, ...)
      if not DA_audit.on or kind ~= "prog" then return end
      local a = { ... }
      local owner, asker = "?", "?"
      pcall(function() owner = ctx:get():GetFullName() end)
      pcall(function() asker = DA_stName(a[#a]) end)
      local hero = owner:find("Auralla", 1, true) and "Auralla" or (owner:find("Drizzt", 1, true) and "Drizzt" or owner)
      log("[audit] progression %s on %s asked by %s", short, hero, asker)
      DA_auditNote(short .. "|" .. hero .. "|" .. asker:gsub("_%d+$", ""), string.format("%s on %s asked by %s", short, hero, asker))
    end, function(ctx, ...)
      if not DA_audit.on or kind == "prog" then return end
      local a = { ... }
      local asker = "?"
      pcall(function() asker = DA_stName(a[#a]) end)
      local base = asker:gsub("_C_%d+$", ""):gsub("_%d+$", "")
      if kind == "list" then
        local num = "?"
        pcall(function() num = tostring(a[1]:get():GetArrayNum()) end)
        local e = DA_auditNote(short .. "|" .. base, string.format("%s asked by %s (entries %s)", short, asker, num))
        e.last = num
      else
        local subject, pos = "?", "?"
        pcall(function() subject = DA_stName(a[1]) end)
        pcall(function() pos = tostring(a[2]:get()) end)
        local sbase = subject:gsub("_C_%d+$", ""):gsub("_%d+$", "")
        local e = DA_auditNote(short .. "|" .. base .. "|" .. sbase .. "|" .. pos,
          string.format("%s for %s asked by %s -> position %s", short, subject, asker, pos))
        e.last = pos
      end
    end)
    log("[audit] hook %s -> %s", short, ok and "ok" or tostring(err))
  end
end
function DA_auditSummary()
  log("[audit] ===== summary: %d distinct askers =====", #DA_audit.order)
  for _, k in ipairs(DA_audit.order) do
    local e = DA_audit.seen[k]
    log("[audit]   x%-5d %s%s", e.n, e.line, e.last and (" | last answer " .. tostring(e.last)) or "")
  end
  log("[audit] player-2 fix on at summary: %s; P2 adds so far %d", tostring(DA_p2ans and DA_p2ans.on), DA_p2ans and DA_p2ans.added or 0)
end
RegisterKeyBind(Key.C, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    pcall(DA_auditHooks)
    DA_audit.on = not DA_audit.on
    if DA_audit.on then
      DA_audit.seen = {}; DA_audit.order = {}
      log("[audit] registry-consumer recorder ON")
    else
      pcall(DA_auditSummary)
      log("[audit] registry-consumer recorder OFF")
    end
  end)
end)

-- 16 Dec 23:03 (approved): save player 2 when HER character menu closes. The game saves only when
-- player 1's character menu closes, so a point or gear change of player 2's was lost if no save of
-- player 1's came before the next level load (22:51). Hooks the menu handler's OnRemoved; when the
-- removed panel was opened for seat 2's hero or controller: Character menu -> run the normal seat-2
-- save (DA_seatSavePlan + DA_saveSeats: backup, copy her hero into her own profile, write the profile).
-- Any other menu closed for her is only logged once by name, to learn which others may need it.
P2_SAVE_ON_MENU_CLOSE = true
DA_P2_SAVE_LABELS = { "Character_LB", "Merchant_LB", "Loot_Ceremony_LB" }   -- 23:11: merchant + chest added
function DA_p2SaveNow(why)
  -- 23:20: the game keeps no rewards from an unfinished mission (leaving early discards the run), so
  -- these extra saves happen only in camp (1 = camp, 2 = mission picked); the mission-end save is separate
  if DA_missionStatus ~= 1 and DA_missionStatus ~= 2 then
    log("[p2close] not saving (%s): not in camp (mission status %s)", why, tostring(DA_missionStatus)); return
  end
  local plan, whyNot = DA_seatSavePlan(2)
  if not plan then log("[p2close] not saving (%s): %s", why, tostring(whyNot)); return end
  DA_saveSeats({ plan }, why)
end
DA_p2close = DA_p2close or { hooked = false, said = {} }
function DA_isSeat2Actor(actor)
  local p2 = DA_localControllers()[2]
  if not (p2 and p2:IsValid() and actor and actor:IsValid()) then return false end
  local an = actor:GetFullName()
  if an == p2:GetFullName() then return true end
  local same = false
  pcall(function() same = p2.Pawn:IsValid() and p2.Pawn:GetFullName() == an end)
  return same
end
function DA_p2closeHook()
  if DA_p2close.hooked then return end
  DA_p2close.hooked = true
  local ok, err = pcall(RegisterHook, HANDLER_CLASS .. ":OnRemoved", function(ctx, payload)
    if not P2_SAVE_ON_MENU_CLOSE then return end
    local label, mine = "", false
    pcall(function()
      local p = payload:get()
      label = p._Handle._Label:GetFName():ToString()
      mine = DA_isSeat2Actor(p._BasicInfo._Actor:Get())
    end)
    if not mine then return end
    local saves = false
    for _, l in ipairs(DA_P2_SAVE_LABELS) do if label:find(l, 1, true) then saves = true end end
    if not saves then
      if not DA_p2close.said[label] then DA_p2close.said[label] = true; log("[p2close] player 2 closed %s (no save)", label) end
      return
    end
    log("[p2close] player 2 closed %s - saving her hero", label)
    ExecuteWithDelay(500, function() ExecuteInGameThread(function() DA_p2SaveNow("player 2 closed " .. label) end) end)
  end)
  log("[p2close] hook -> %s", ok and "ok" or tostring(err))
  -- 23:11 (approved): the game's own save on travel comes after player 2's hero is gone, so save her
  -- when the mission map opens (whoever opens it), while her hero still exists.
  local okW, errW = pcall(RegisterHook, HANDLER_CLASS .. ":Add", function(ctx, info, handle)
    if not P2_SAVE_ON_MENU_CLOSE then return end
    local label = ""
    pcall(function() label = handle:get()._Label:GetFName():ToString() end)
    if not label:find("WorldMap_LB", 1, true) then return end
    if not DA_p2HasHero() then return end
    log("[p2close] mission map opened - saving player 2 before travel")
    ExecuteWithDelay(300, function() ExecuteInGameThread(function() DA_p2SaveNow("mission map opened") end) end)
  end)
  log("[p2close] mission-map hook -> %s", okW and "ok" or tostring(errW))
end
LoopAsync(3000, function()
  if not DA_p2close.hooked and DA_localControllers()[2] then pcall(DA_p2closeHook) end
  return DA_p2close.hooked
end)

-- 16 Dec 23:45 (approved: camp-banner investigation, read-only). The camp banners are
-- BPW_Tuq_LD_UI_CompUE_POIMarker_C, a Tuq_UI_WidgetComponent_UE. Its native params include
-- _SwitchToScreenSpaceAtRuntime and _DrawOnAllScreens besides _AlwaysFaceCamera, so the game's own
-- widget component may already know how to draw one copy per local screen. Ctrl+Shift+T reports, for
-- every Tuq widget-component class: how many exist, each combination of those params, the widget space
-- (0 = world, 1 = screen), the owner player, and for banners the hero their inner widget is bound to.
-- Changes nothing.
DA_WC_CLASSES = { "BPW_Tuq_LD_UI_CompUE_POIMarker_C", "BPW_Tuq_LD_UI_CompUE_ObjectiveMarker_C", "BPW_CotH_UI_Enemy_Info_C",
  "BPW_CotH_UI_Enemy_Info_Boss_C", "BPW_CotH_UI_LockOn_C", "BPW_CotH_UI_Bark_Info_C", "BPW_Coth_UI_Text_C", "BPW_Coth_UI_DPS_Tracker_C" }
function DA_wcReport()
  -- 23:53: crashed in a dungeon while walking the lock-on widgets (pooled enemy widgets come and go).
  -- Camp only now, and only the banner and text widgets.
  if DA_missionStatus ~= 1 and DA_missionStatus ~= 2 then log("[wcomp] camp only - report skipped"); return end
  -- 17 Dec 00:10: crashed again, this time in camp, while walking the pooled text widgets. The pooled
  -- widget components are not safe to inspect; banners only.
  DA_WC_CLASSES = { "BPW_Tuq_LD_UI_CompUE_POIMarker_C" }
  log("[wcomp] ===== widget-component report (mission status %s) =====", tostring(DA_missionStatus))
  for _, cls in ipairs(DA_WC_CLASSES) do
    local combos, order, n = {}, {}, 0
    for _, c in pairs(FindAllOf(cls) or {}) do
      pcall(function()
        if not c:IsValid() or c:GetFullName():find("Default__", 1, true) then return end
        n = n + 1
        local p = c._Params
        local key = string.format("face=%s screenAtRuntime=%s drawSize=%s allScreens=%s",
          tostring(p._AlwaysFaceCamera), tostring(p._SwitchToScreenSpaceAtRuntime), tostring(p._HasDrawSize), tostring(p._DrawOnAllScreens))
        local space, owner, pawn, vis = "?", "none", "-", "?"
        pcall(function() space = tostring(c:GetWidgetSpace()) end)
        pcall(function() local lp = c:GetOwnerPlayer(); if lp and lp:IsValid() then owner = lp:GetFName():ToString() end end)
        pcall(function() vis = tostring(c:IsVisible()) end)
        pcall(function()
          local w = c:GetUserWidgetObject()
          if w and w:IsValid() then
            local pp = w.PlayerPawn
            pawn = (pp and pp:IsValid()) and pp:GetFName():ToString() or "none"
          end
        end)
        key = key .. string.format(" space=%s owner=%s", space, owner)
        if not combos[key] then combos[key] = { n = 0, ex = {} }; order[#order + 1] = key end
        local e = combos[key]
        e.n = e.n + 1
        if #e.ex < 3 then
          local actor = "?"
          pcall(function() actor = c:GetOwner():GetFName():ToString() end)
          e.ex[#e.ex + 1] = string.format("%s (visible=%s, bound to %s)", actor, vis, pawn)
        end
      end)
    end
    log("[wcomp] %s: %d", cls, n)
    for _, k in ipairs(order) do
      log("[wcomp]    x%d %s | e.g. %s", combos[k].n, k, table.concat(combos[k].ex, "; "))
    end
  end
  log("[wcomp] ===== end =====")
end
RegisterKeyBind(Key.T, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(DA_wcReport)
    if not ok then log("[wcomp] report error: %s", tostring(err)) end
  end)
end)

-- 16 Dec 23:55 (approved experiment): camp banners through the engine's own "draw on all screens" path.
-- Ctrl+Shift+Y toggles, camp only. On: pause the shared-facing loop (it puts the banners' face-camera
-- setting back as it was), then for each banner save its space and params, set _DrawOnAllScreens and
-- switch it to screen space (SetWidgetSpace 1), and log what it reports afterwards. Off: put every banner
-- back exactly as saved and restart the shared-facing loop. Banners are found fresh and validity-checked.
DA_poiScr = DA_poiScr or { on = false, saved = {} }
DA_POI_SCREEN_SCALE = 0.35
function DA_poiScrRescale(f)
  DA_POI_SCREEN_SCALE = math.max(0.05, math.min(1.5, DA_POI_SCREEN_SCALE * f))
  if DA_poiScr.on then
    for key in pairs(DA_poiScr.saved) do
      pcall(function() DA_resolve(key):GetUserWidgetObject():SetRenderScale({ X = DA_POI_SCREEN_SCALE, Y = DA_POI_SCREEN_SCALE }) end)
    end
  end
  log("[poiscreen] banner scale %.2f", DA_POI_SCREEN_SCALE)
end
RegisterKeyBind(Key.D, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function() ExecuteInGameThread(function() DA_poiScrRescale(1 / 1.2) end) end)
RegisterKeyBind(Key.F, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function() ExecuteInGameThread(function() DA_poiScrRescale(1.2) end) end)
function DA_poiScrOn()
  if DA_missionStatus ~= 1 and DA_missionStatus ~= 2 then log("[poiscreen] camp only"); return false end
  if POI_SHARED_FACING then
    POI_SHARED_FACING = false   -- its loop stops by itself and restores the face-camera setting
    pcall(DA_poi.restore)
    DA_poiScr.pausedFacing = true
  end
  DA_poiScr.saved = {}
  local n = 0
  for _, c in pairs(FindAllOf("BPW_Tuq_LD_UI_CompUE_POIMarker_C") or {}) do
    pcall(function()
      if not c:IsValid() or c:GetFullName():find("Default__", 1, true) then return end
      local key = DA_pathOf(c)
      local p = c._Params
      local space = 0
      pcall(function() space = c:GetWidgetSpace() end)
      DA_poiScr.saved[key] = { space = space, all = p._DrawOnAllScreens, face = p._AlwaysFaceCamera }
      -- 23:59: in screen space they drew at their full world draw size ("huge"): shrink the inner widget
      pcall(function()
        local w = c:GetUserWidgetObject()
        if w and w:IsValid() then
          DA_poiScr.saved[key].scale = { X = 1, Y = 1 }
          pcall(function() local rs = w.RenderTransform.Scale; DA_poiScr.saved[key].scale = { X = rs.X, Y = rs.Y } end)
          w:SetRenderScale({ X = DA_POI_SCREEN_SCALE, Y = DA_POI_SCREEN_SCALE })
        end
      end)
      pcall(function() local ds = c:GetDrawSize(); log("[poiscreen] draw size %.0f x %.0f", ds.X, ds.Y) end)
      p._DrawOnAllScreens = true
      local okS, errS = pcall(function() c:SetWidgetSpace(1) end)
      local after, owner = "?", "none"
      pcall(function() after = tostring(c:GetWidgetSpace()) end)
      pcall(function() local lp = c:GetOwnerPlayer(); if lp and lp:IsValid() then owner = lp:GetFName():ToString() end end)
      local actor = "?"
      pcall(function() actor = c:GetOwner():GetFName():ToString() end)
      log("[poiscreen] %s: was space %s -> SetWidgetSpace(screen) %s; now space %s, all screens %s, owner %s",
        actor, tostring(space), okS and "ok" or tostring(errS), after, tostring(p._DrawOnAllScreens), owner)
      n = n + 1
    end)
  end
  log("[poiscreen] ON for %d banner(s). Look at both halves: where are the banners, what size, on which screens?", n)
  return n > 0
end
function DA_poiScrOff()
  local n = 0
  for key, s in pairs(DA_poiScr.saved) do
    pcall(function()
      local c = DA_resolve(key)
      if not c then return end
      c._Params._DrawOnAllScreens = s.all
      if s.scale then pcall(function() c:GetUserWidgetObject():SetRenderScale(s.scale) end) end
      c._Params._AlwaysFaceCamera = s.face
      c:SetWidgetSpace(s.space)
      n = n + 1
    end)
  end
  DA_poiScr.saved = {}
  if DA_poiScr.pausedFacing then
    DA_poiScr.pausedFacing = false
    POI_SHARED_FACING = true
    pcall(DA_poi.start)
  end
  log("[poiscreen] OFF: %d banner(s) put back; shared facing %s", n, POI_SHARED_FACING and "back on" or "off")
end
RegisterKeyBind(Key.Y, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    if not DA_poiScr.on then
      local ok, res = pcall(DA_poiScrOn)
      if not ok then log("[poiscreen] error: %s", tostring(res)) end
      DA_poiScr.on = ok and res or false
    else
      pcall(DA_poiScrOff)
      DA_poiScr.on = false
    end
  end)
end)

-- 17 Dec 00:08 (approved: per-player banners, read-only check). Unreal can draw a world object for one
-- player only: a component with bOnlyOwnerSee is drawn only in views whose view target is its actor or
-- an owner of it. Ctrl+Shift+T now (in camp) also reports, per banner: the marker actor's owner, the
-- widget component's bOnlyOwnerSee / bOwnerNoSee, its POI type, and the inner widget's bound hero; and
-- per player: the camera's view target (the actor the owner test is made against). Changes nothing.
function DA_poiOwnerReport()
  if DA_missionStatus ~= 1 and DA_missionStatus ~= 2 then return end
  log("[poiowner] ===== per-player visibility check =====")
  for seat, pc in pairs(DA_localControllers()) do
    pcall(function()
      local vt = "?"
      pcall(function() vt = pc.PlayerCameraManager:GetViewTarget():GetFName():ToString() end)
      local pawn = "?"
      pcall(function() pawn = pc.Pawn:GetFName():ToString() end)
      log("[poiowner] seat %d: view target %s, pawn %s", seat, vt, pawn)
    end)
  end
  for _, c in pairs(FindAllOf("BPW_Tuq_LD_UI_CompUE_POIMarker_C") or {}) do
    pcall(function()
      if not c:IsValid() or c:GetFullName():find("Default__", 1, true) then return end
      local a = c:GetOwner()
      local parts = { a:GetFName():ToString() }
      pcall(function() local o = a:GetOwner(); parts[#parts + 1] = "actor owner=" .. ((o and o:IsValid()) and o:GetFName():ToString() or "none") end)
      pcall(function() parts[#parts + 1] = "onlyOwnerSee=" .. tostring(c.bOnlyOwnerSee) .. " ownerNoSee=" .. tostring(c.bOwnerNoSee) end)
      pcall(function() parts[#parts + 1] = "POIType=" .. tostring(c.POIType) end)
      pcall(function() parts[#parts + 1] = "shown=" .. tostring(c._IsShown) end)
      pcall(function() parts[#parts + 1] = "actor class=" .. a:GetClass():GetFName():ToString() end)
      pcall(function()
        local w = c:GetUserWidgetObject()
        parts[#parts + 1] = "widget POIType=" .. tostring(w.POIType)
        local pp = w.PlayerPawn
        parts[#parts + 1] = "bound to " .. ((pp and pp:IsValid()) and pp:GetFName():ToString() or "none")
      end)
      log("[poiowner] %s", table.concat(parts, " | "))
    end)
  end
  log("[poiowner] ===== end =====")
end
DA_wcReportOrig = DA_wcReportOrig or DA_wcReport
function DA_wcReport()
  pcall(DA_wcReportOrig)
  local ok, err = pcall(DA_poiOwnerReport)
  if not ok then log("[poiowner] error: %s", tostring(err)) end
end

-- 17 Dec 00:15 (approved test): per-player visibility on ONE banner (Loot). Ctrl+Shift+A steps:
--   1: Loot banner's actor owned by player 1's hero, its widget "only owner sees" on
--   2: owned by player 1's controller instead (in case the cameras follow the controller)
--   3: back as it was (no owner, "only owner sees" off)
-- At each step say who can see the Loot banner. Camp only.
DA_vis = DA_vis or { step = 0 }
function DA_visLoot()
  for _, c in pairs(FindAllOf("BPW_Tuq_LD_UI_CompUE_POIMarker_C") or {}) do
    local found
    pcall(function()
      if c:IsValid() and c:GetOwner():GetFName():ToString():find("POIMarker_Loot", 1, true) then found = c end
    end)
    if found then return found, found:GetOwner() end
  end
end
function DA_visStep()
  if DA_missionStatus ~= 1 and DA_missionStatus ~= 2 then log("[vistest] camp only"); return end
  local comp, actor = DA_visLoot()
  if not comp then log("[vistest] Loot banner not found"); return end
  local pc1 = DA_localControllers()[1]
  DA_vis.step = DA_vis.step % 3 + 1
  local ok, err
  if DA_vis.step == 1 then
    ok, err = pcall(function() actor:SetOwner(pc1.Pawn); comp:SetOnlyOwnerSee(true) end)
    log("[vistest] step 1: Loot banner owned by %s, only owner sees ON -> %s. Who sees it?", tostring(DA_stName(pc1.Pawn)), ok and "ok" or tostring(err))
  elseif DA_vis.step == 2 then
    ok, err = pcall(function() actor:SetOwner(pc1); comp:SetOnlyOwnerSee(false); comp:SetOnlyOwnerSee(true) end)
    log("[vistest] step 2: Loot banner owned by %s (controller), only owner sees ON -> %s. Who sees it?", tostring(DA_stName(pc1)), ok and "ok" or tostring(err))
  else
    ok, err = pcall(function() comp:SetOnlyOwnerSee(false); actor:SetOwner(nil) end)
    log("[vistest] step 3: Loot banner back to no owner, only owner sees OFF -> %s", ok and "ok" or tostring(err))
  end
  pcall(function()
    local o = actor:GetOwner()
    log("[vistest]   now: owner %s, onlyOwnerSee %s", (o and o:IsValid()) and o:GetFName():ToString() or "none", tostring(comp.bOnlyOwnerSee))
  end)
end
RegisterKeyBind(Key.A, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(DA_visStep)
    if not ok then log("[vistest] error: %s", tostring(err)) end
  end)
end)

-- 17 Dec 00:20 (approved): per-player camp banners. The 00:18 one-banner test worked; this covers all
-- four (Loot, Map, Merchant, Trophy) and switches itself on in camp once player 2 has a hero.
-- Each original banner: owned by player 1's hero, "only owner sees", turned to player 1's camera by the
-- game's own face-camera setting. Each gets a copy (same class, transform and POI type): owned by player
-- 2's hero, "only owner sees", widget owned by player 2's local player, widget's hero and storage set to
-- player 2's (for the "new item" badge); the mod turns it to player 2's camera and copies the original's
-- shown/hidden state. The shared-facing loop is paused while this runs. Off (leaving camp, player 2 gone,
-- or the key): copies destroyed, originals put back, shared facing back on.
-- POI_PER_PLAYER = false goes back to shared facing; Ctrl+Shift+F10 toggles by hand (then no automatic
-- switching until restart).
POI_PER_PLAYER = true
BANNER_ONCE_PER_VISIT = true
DA_pb = DA_pb or { on = false, items = {}, copies = {}, manual = false }
function DA_pbStorageOf(hero)
  local lib = StaticFindObject("/Script/tuqECS.Default__Tuq_ECS_Utils_UE_Lib")
  local cls = StaticFindObject("/Script/tuqGameplay.Tuq_Gameplay_ECS_Item_Storage_UE")
  return lib:GetComponentInCrate(hero, cls, hero)
end
function DA_pbOn()
  if DA_missionStatus ~= 1 and DA_missionStatus ~= 2 then return false, "not in camp" end
  local pcs = DA_localControllers()
  local pc1, pc2 = pcs[1], pcs[2]
  if not (pc1 and pc2) then return false, "needs two players" end
  local hero1, hero2 = pc1.Pawn, pc2.Pawn
  if not (hero1 and hero1:IsValid() and hero2 and hero2:IsValid()) then return false, "both players need a hero" end
  local origs = {}
  for _, c in pairs(FindAllOf("BPW_Tuq_LD_UI_CompUE_POIMarker_C") or {}) do
    pcall(function()
      local ownerName = c:GetOwner():GetFullName()
      -- 20 Dec 15:06: DA_pb.ever keeps every copy ever made (DA_pb.copies is cleared when switched off,
      -- and a destroyed copy can linger a moment: the 15:04 crash was the restart copying those)
      if c:IsValid() and not c:GetFullName():find("Default__", 1, true) and not DA_pb.copies[ownerName]
         and not (DA_pb.ever and DA_pb.ever[ownerName]) then
        origs[#origs + 1] = c
      end
    end)
  end
  if #origs == 0 then return false, "no camp banners" end
  if POI_SHARED_FACING then
    POI_SHARED_FACING = false      -- its loop stops by itself
    pcall(DA_poi.restore)          -- face-camera back as the game had it
    DA_pb.pausedShared = true
  end
  local storage2
  pcall(function() storage2 = DA_pbStorageOf(hero2) end)
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  DA_pb.items = {}
  for _, comp in ipairs(origs) do
    local item = { name = "?" }
    local okI, errI = pcall(function()
      local actor = comp:GetOwner()
      item.name = actor:GetFName():ToString():gsub("BP_Tuq_LD_UI_POIMarker_", "")
      comp._Params._AlwaysFaceCamera = true
      actor:SetOwner(hero1)
      comp:SetOnlyOwnerSee(true)
      item.origPath = DA_pathOf(comp)
      local xf = actor:GetTransform()
      local copy = gs:BeginDeferredActorSpawnFromClass(actor, actor:GetClass(), xf, 1, hero2)
      copy = gs:FinishSpawningActor(copy, xf)
      DA_pb.copies[copy:GetFullName()] = true
      DA_pb.ever = DA_pb.ever or {}
      DA_pb.ever[copy:GetFullName()] = true
      item.copyPath = DA_pathOf(copy)
      local cc = copy.BPW_Tuq_LD_UI_CompUE_POIMarker
      item.copyCompPath = DA_pathOf(cc)
      local steps = {}
      local function step(n, fn) local ok, err = pcall(fn); if not ok then steps[#steps + 1] = n .. ": " .. tostring(err) end end
      step("owner", function() copy:SetOwner(hero2) end)
      step("onlyOwnerSee", function() cc:SetOnlyOwnerSee(true) end)
      step("noFace", function() cc._Params._AlwaysFaceCamera = false end)
      step("type", function() cc.POIType = comp.POIType; cc:UpdatePOIMarkerInfo(comp.POIType) end)
      step("ownerPlayer", function() cc:SetOwnerPlayer(pc2.Player) end)
      step("widgetType", function() cc:GetUserWidgetObject():SetPOIMarkerType(comp.POIType) end)
      step("hero", function() cc:GetUserWidgetObject().PlayerPawn = hero2 end)
      step("storage", function() if storage2 then cc:GetUserWidgetObject().ItemStorageComp = storage2 else error("no storage found") end end)
      step("badge", function() cc:GetUserWidgetObject():UpdateNewIcon() end)
      local bound = "?"
      pcall(function() local pp = cc:GetUserWidgetObject().PlayerPawn; bound = (pp and pp:IsValid()) and pp:GetFName():ToString() or "none" end)
      item.note = string.format("copy bound to %s%s", bound, #steps > 0 and ("; failed: " .. table.concat(steps, ", ")) or "")
    end)
    if okI then DA_pb.items[#DA_pb.items + 1] = item
    else log("[pbanner] %s: setup failed: %s", item.name, tostring(errI)) end
    log("[pbanner] %s: %s", item.name, okI and item.note or "skipped")
  end
  log("[pbanner] per-player banners ON: %d of %d", #DA_pb.items, #origs)
  return #DA_pb.items > 0
end
function DA_pbOff(why)
  local n = 0
  for _, item in ipairs(DA_pb.items or {}) do
    pcall(function() local c = DA_resolve(item.copyPath); if c then c:K2_DestroyActor() end end)
    pcall(function()
      local comp = DA_resolve(item.origPath)
      if comp then
        comp:SetOnlyOwnerSee(false)
        comp:GetOwner():SetOwner(nil)
        n = n + 1
      end
    end)
  end
  DA_pb.items = {}
  DA_pb.copies = {}
  DA_pb.on = false
  if DA_pb.pausedShared then
    DA_pb.pausedShared = false
    POI_SHARED_FACING = true
    DA_poi.saved = {}          -- so it switches the game's facing off again on each banner
    DA_poi.foundAt = -100
    pcall(DA_poi.start)
  end
  log("[pbanner] per-player banners OFF (%s): %d original(s) put back", tostring(why), n)
end
function DA_pbTick()
  if not DA_pb.on then return end
  if (DA_missionStatus ~= 1 and DA_missionStatus ~= 2) or not DA_localControllers()[2] then
    if BANNER_ONCE_PER_VISIT and (DA_missionStatus == 1 or DA_missionStatus == 2) then
      DA_pb.blockedThisVisit = true
      log("[pbanner] player 2 left in camp - per-player banners stay off until the next camp visit")
    end
    DA_pbOff("left camp or player 2 gone"); return
  end
  local pc2 = DA_localControllers()[2]
  local r = pc2.PlayerCameraManager:GetCameraRotation()
  local rot = { Pitch = -r.Pitch, Yaw = r.Yaw + 180, Roll = 180 }
  for _, item in ipairs(DA_pb.items) do
    local cc = DA_resolve(item.copyCompPath)
    local orig = DA_resolve(item.origPath)
    if cc and orig then
      cc:K2_SetWorldRotation(rot, false, {}, false)
      local v = orig:IsVisible()
      if v ~= cc:IsVisible() then cc:SetVisibility(v, true) end
    end
  end
end
function DA_pbStartLoop()
  if DA_pb.looping then return end
  DA_pb.looping = true
  LoopAsync(100, function()
    if not DA_pb.on then DA_pb.looping = false; return true end
    if DA_pb.pending then return false end
    DA_pb.pending = true
    ExecuteInGameThread(function()
      DA_pb.pending = false
      local okT, errT = pcall(DA_pbTick)
      if not okT then log("[pbanner] tick error: %s", tostring(errT)); pcall(DA_pbOff, "tick error") end
    end)
    return false
  end)
end
function DA_pbSwitch(on, why)
  if on == DA_pb.on then return end
  if on then
    local ok, res, whyNot = pcall(DA_pbOn)
    if not ok then log("[pbanner] error: %s", tostring(res)); pcall(DA_pbOff, "setup error"); return end
    if not res then
      DA_pb.failAt = os.clock()
      if whyNot and (DA_pb.manual or DA_pb.lastWhy ~= whyNot) then log("[pbanner] not switching on: %s", whyNot) end
      DA_pb.lastWhy = whyNot
      return
    end
    DA_pb.lastWhy = nil
    DA_pb.on = true
    DA_pbStartLoop()
  else
    pcall(DA_pbOff, why)
  end
end
-- automatic: in camp, two players with heroes, player 2 not choosing
LoopAsync(2000, function()
  ExecuteInGameThread(function()
    if not POI_PER_PLAYER or DA_pb.manual then return end
    local want = false
    pcall(function()
      want = (DA_missionStatus == 1 or DA_missionStatus == 2) and DA_p2HasHero() and not DA_p2SelectBusy()
    end)
    -- 20 Dec 15:06: wait until player 2's current hero has been there 5 s (the 15:04 crash came half a
    -- second after a new hero appeared, while its save was still being loaded onto it)
    pcall(function()
      local p2 = DA_localControllers()[2]
      local hn = p2 and p2.Pawn and p2.Pawn:IsValid() and nameOf(p2.Pawn) or nil
      if hn ~= DA_pb.heroName then DA_pb.heroName = hn; DA_pb.heroSince = os.clock() end
      if want and hn and os.clock() - (DA_pb.heroSince or 0) < 5 then want = nil end
    end)
    if want == nil then return end
    -- 20 Dec 15:13 (approved): switching the banners on a second time in one camp visit crashed twice
    -- (15:04, 15:11), both after player 2 left and rejoined. Once player 2 leaves in camp, keep the
    -- per-player banners off (shared banners) until the next camp visit. Rollback: BANNER_ONCE_PER_VISIT = false.
    local inCamp = DA_missionStatus == 1 or DA_missionStatus == 2
    if not inCamp then DA_pb.blockedThisVisit = nil end
    if BANNER_ONCE_PER_VISIT and inCamp and DA_pb.on and not want then
      local gone = true
      pcall(function() gone = not DA_p2HasHero() end)
      if gone then
        DA_pb.blockedThisVisit = true
        log("[pbanner] player 2 left in camp - per-player banners stay off until the next camp visit")
      end
    end
    if want and DA_pb.blockedThisVisit then return end
    if want and not DA_pb.on and DA_pb.failAt and os.clock() - DA_pb.failAt < 15 then return end   -- back off after a failed try
    DA_pbSwitch(want, want and "auto" or "auto: not camp with two heroes")
  end)
  return false
end)
-- 18:08: Ctrl+Shift+S was already the seat register's report key; the banner toggle moves to Ctrl+Shift+F10
RegisterKeyBind(Key.F10, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    if not DA_pb.manual then DA_pb.manual = true; log("[pbanner] Ctrl+Shift+F10 - automatic switching off until restart") end
    DA_pbSwitch(not DA_pb.on, "Ctrl+Shift+F10")
  end)
end)

-- 17 Dec 00:43 (approved experiment): objective markers for player 2. Dungeon objective markers
-- (BPW_Tuq_LD_UI_CompUE_ObjectiveMarker_C) are screen-space widgets drawn only on player 1's screen; a few
-- of the game's own already use the engine's _DrawOnAllScreens. Ctrl+Shift+R, in a mission: set
-- _DrawOnAllScreens on every objective marker that exists now (only that param is touched: walking pooled
-- widgets crashed the game twice); press again to put each back as it was. Markers that appear later are
-- not covered until the key is pressed again (one search per press: the search is slow).
DA_om = DA_om or { on = false, saved = {} }
DA_OM_REREGISTER = true
function DA_omOn()
  if DA_missionStatus ~= 6 then log("[objmark] in a mission only (status %s)", tostring(DA_missionStatus)); return false end
  DA_om.saved = {}
  local n, already = 0, 0
  for _, c in pairs(FindAllOf("BPW_Tuq_LD_UI_CompUE_ObjectiveMarker_C") or {}) do
    pcall(function()
      if not c:IsValid() or c:GetFullName():find("Default__", 1, true) then return end
      local p = c._Params
      -- 18:07: after a mod reload the param was still set from the last press, so those markers were
      -- skipped and never put back on screen. Re-add every marker; remember only ones we switched.
      if p._DrawOnAllScreens then already = already + 1
      else
        DA_om.saved[DA_pathOf(c)] = false
        p._DrawOnAllScreens = true
      end
      -- 17 Dec 18:05: setting the param alone did nothing (read only when the widget is put on screen).
      -- Take it off the screen and put it back so the engine adds it again, now to every screen.
      if DA_OM_REREGISTER then
        local space = 1
        pcall(function() space = c:GetWidgetSpace() end)
        if space == 1 then
          pcall(function() c:SetWidgetSpace(0) end)
          pcall(function() c:SetWidgetSpace(1) end)
        end
      end
      n = n + 1
    end)
  end
  log("[objmark] ON: %d marker(s) put back on screen with draw on all screens (%d already had the setting). Can player 2 see them?", n, already)
  return true
end
function DA_omOff()
  local n = 0
  for key, v in pairs(DA_om.saved) do
    pcall(function()
      local c = DA_resolve(key)
      if c then
        c._Params._DrawOnAllScreens = v
        if DA_OM_REREGISTER then pcall(function() c:SetWidgetSpace(0) end); pcall(function() c:SetWidgetSpace(1) end) end
        n = n + 1
      end
    end)
  end
  DA_om.saved = {}
  log("[objmark] OFF: %d marker(s) put back", n)
end
RegisterKeyBind(Key.R, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    if DA_om.on then pcall(DA_omOff); DA_om.on = false; return end
    local ok, res = pcall(DA_omOn)
    if not ok then log("[objmark] error: %s", tostring(res)) end
    DA_om.on = ok and res or false
  end)
end)

-- 17 Dec 18:12 (read-only): where does the visible objective marker come from? The marker components'
-- widget may be W_Hud_Indicator_Spawner_ObjectiveMarker, which spawns a "screen bound widget" somewhere
-- (probably into player 1's HUD only). Logs (first 12) every DoSpawnScreenBoundWidget: the spawner, and
-- the widget it spawned with its outer chain (which HUD / player it went to). Ctrl+Shift+R now also lists
-- what widget each objective-marker ACTOR's component holds. Changes nothing.
DA_ospawn = DA_ospawn or { n = 0, hooked = false }
function DA_outerChain(o)
  local parts = {}
  pcall(function()
    local cur = o
    for _ = 1, 6 do
      if not cur then break end
      parts[#parts + 1] = cur:GetFName():ToString()
      cur = cur:GetOuter()
    end
  end)
  return table.concat(parts, " < ")
end
function DA_ospawnHook()
  if DA_ospawn.hooked then return end
  DA_ospawn.hooked = true
  local ok, err = pcall(RegisterHook, "/Game/_UI/Widgets/HUD/Indicators/W_Hud_Indicator_Spawner_Base.W_Hud_Indicator_Spawner_Base_C:DoSpawnScreenBoundWidget",
    function(ctx) end,
    function(ctx)
      DA_ospawn.n = DA_ospawn.n + 1
      if DA_ospawn.n > 12 then return end
      local sp, w = "?", nil
      pcall(function() sp = DA_outerChain(ctx:get()) end)
      pcall(function() w = ctx:get():Get_SpawnedWidget() end)
      local wd = "none"
      pcall(function() if w and w:IsValid() then wd = w:GetClass():GetFName():ToString() .. " in " .. DA_outerChain(w) end end)
      log("[objspawn] #%d spawner %s -> %s", DA_ospawn.n, sp, wd)
    end)
  log("[objspawn] hook -> %s", ok and "ok" or tostring(err))
end
LoopAsync(5000, function()
  if DA_ospawn.hooked then return true end
  ExecuteInGameThread(function() if DA_missionStatus == 6 then pcall(DA_ospawnHook) end end)
  return false
end)
DA_omOnOrig = DA_omOnOrig or DA_omOn
function DA_omOn()
  pcall(function()
    local shown = 0
    for _, a in pairs(FindAllOf("BP_Tuq_LD_UI_ObjectiveMarker_Actor_C") or {}) do
      pcall(function()
        if not a:IsValid() or a:GetFullName():find("Default__", 1, true) then return end
        shown = shown + 1
        if shown > 6 then return end
        local c = a.BPW_Tuq_LD_UI_CompUE_ObjectiveMarker
        local wcls, space, vis = "none", "?", "?"
        pcall(function() local w = c:GetUserWidgetObject(); if w and w:IsValid() then wcls = w:GetClass():GetFName():ToString() end end)
        pcall(function() space = tostring(c:GetWidgetSpace()) end)
        pcall(function() vis = tostring(c:IsVisible()) end)
        log("[objspawn] marker actor %s: widget %s, space %s, visible %s", a:GetFName():ToString(), wcls, space, vis)
        -- 18:15: the spawn happens before the trace hook exists; ask the spawner what it made
        pcall(function()
          local w = c:GetUserWidgetObject()
          local sw = w:Get_SpawnedWidget()
          if sw and sw:IsValid() then
            local par = "?"
            pcall(function() par = DA_outerChain(sw:GetParent()) end)
            local own = "?"
            pcall(function() own = sw:GetOwningPlayer():GetFName():ToString() end)
            log("[objspawn]   spawned %s | outers %s | parent %s | owning player %s | visible %s",
              sw:GetClass():GetFName():ToString(), DA_outerChain(sw), par, own, tostring(sw:IsVisible()))
          else
            log("[objspawn]   spawner has no spawned widget")
          end
        end)
      end)
    end
    log("[objspawn] %d objective-marker actor(s)", shown)
  end)
  return DA_omOnOrig()
end

-- 17 Dec 18:25 (approved experiment): player 2's own objective markers. The on-screen objective marker is
-- made by W_Hud_Indicator_Spawner_ObjectiveMarker inside each objective-marker actor's widget component,
-- for the component's owner player only (player 1), so draw-on-all-screens can't help (18:09).
-- Ctrl+Shift+R (in a mission) now: for every objective-marker actor, spawn a copy of the same class at the
-- same place; give the copy's component player 2's local player, rebuild its widget for her (SetWidget nil
-- + InitWidget), bind it to the copy and ask it to spawn its marker; log each step and whose screen the
-- marker went to. While on, the copy's marker follows the original's shown/hidden state. Press again (or
-- leave the mission, or player 2 leaves) to remove every copy and its marker.
DA_om2 = DA_om2 or { on = false, items = {}, copies = {} }
function DA_om2Spawned(w)
  local sb
  pcall(function() sb = w.ScreenBoundWidget end)
  if sb and sb:IsValid() then return sb end
end
function DA_omOn()
  if DA_missionStatus ~= 6 then log("[objp2] in a mission only (status %s)", tostring(DA_missionStatus)); return false end
  local pc2 = DA_localControllers()[2]
  if not (pc2 and pc2:IsValid()) then log("[objp2] needs player 2"); return false end
  local lp2 = pc2.Player
  local hero2 = pc2.Pawn
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  DA_om2.items = {}
  DA_om2.saidInd = nil
  -- copies left behind by an earlier try (a mod reload forgets them): they are the only marker actors
  -- with an owner (the game's own have none)
  local stray = 0
  for _, a in pairs(FindAllOf("BP_Tuq_LD_UI_ObjectiveMarker_Actor_C") or {}) do
    pcall(function()
      if a:IsValid() and not a:GetFullName():find("Default__", 1, true) then
        local o = a:GetOwner()
        local on = ""
        pcall(function() on = o:GetFullName() end)
        if o and o:IsValid() and (on:find("Character_Player", 1, true) or on:find("Auralla", 1, true)) then   -- owned by a hero: ours
          pcall(function() local sb = DA_om2Spawned(a.BPW_Tuq_LD_UI_CompUE_ObjectiveMarker:GetUserWidgetObject()); if sb then sb:RemoveFromParent() end end)
          a:K2_DestroyActor()
          stray = stray + 1
        end
      end
    end)
  end
  if stray > 0 then log("[objp2] removed %d copies left from an earlier try", stray) end
  local made, first = 0, true
  for _, a in pairs(FindAllOf("BP_Tuq_LD_UI_ObjectiveMarker_Actor_C") or {}) do
    local okA, errA = pcall(function()
      if not a:IsValid() or a:GetFullName():find("Default__", 1, true) or DA_om2.copies[a:GetFullName()] or (DA_om2.ever or {})[a:GetFullName()] then return end
      local ow = ""
      pcall(function() ow = a:GetOwner():GetFullName() end)
      ow = type(ow) == "string" and ow or ""
      if ow:find("Character_Player", 1, true) or ow:find("Auralla", 1, true) then return end   -- 19:22: never copy a copy
      local xf = a:GetTransform()
      local copy = gs:BeginDeferredActorSpawnFromClass(a, a:GetClass(), xf, 1, hero2)
      copy = gs:FinishSpawningActor(copy, xf)
      DA_om2.copies[copy:GetFullName()] = true
      DA_om2.ever = DA_om2.ever or {}
      DA_om2.ever[copy:GetFullName()] = true
      local cc = copy.BPW_Tuq_LD_UI_CompUE_ObjectiveMarker
      local steps = {}
      local function step(n, fn) local ok, err = pcall(fn); steps[#steps + 1] = n .. (ok and "" or ("!(" .. tostring(err) .. ")")) end
      step("clearOld", function() local sb = DA_om2Spawned(cc:GetUserWidgetObject()); if sb then sb:RemoveFromParent() end end)
      step("ownerPlayer", function() cc:SetOwnerPlayer(lp2) end)
      -- 18:29: InitWidget isn't callable from Lua. Build the widget ourselves for player 2's controller
      -- (WidgetBlueprintLibrary Create = "Create Widget" with an owning player) and hand it to the component.
      step("rebuild", function()
        local cls = cc:GetUserWidgetObject():GetClass()
        local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        local nw = wbl:Create(copy, cls, pc2)
        if not (nw and nw:IsValid()) then error("Create gave nothing") end
        cc:SetWidget(nw)
      end)
      step("postInit", function() cc:BP_Post_InitWidget() end)   -- 18:36: the component's own wiring after a new widget
      step("bind", function() cc:GetUserWidgetObject():BP_BindToActor(copy) end)
      step("root", function() cc:GetUserWidgetObject():SetIndicatorRootComponent(cc) end)
      step("spawn", function()
        local w = cc:GetUserWidgetObject()
        if not DA_om2Spawned(w) then w:DoSpawnScreenBoundWidget() end
      end)
      -- 18:36: the copy never got the level's "show" event; show/hide it as the original is now
      step("show", function()
        local oc = a.BPW_Tuq_LD_UI_CompUE_ObjectiveMarker
        if oc._IsShown then cc:DisplayObjectiveMarker(false) else cc:HideObjectiveMarker(false) end
      end)
      -- 18:41: the copy's marker sat in player 2's top-left corner: the native indicator positions itself
      -- from its player, controller ids and root component, which were set up for nobody. Give it player
      -- 2's, mirroring how the original's indicator is set up for player 1.
      step("indicator", function()
        local osb = DA_om2Spawned(a.BPW_Tuq_LD_UI_CompUE_ObjectiveMarker:GetUserWidgetObject())
        local csb = DA_om2Spawned(cc:GetUserWidgetObject())
        if not csb then error("copy has no marker widget") end
        local function desc(w)
          local t = {}
          pcall(function() t[#t + 1] = "setup=" .. tostring(w._HasBeenSetup) end)
          pcall(function() t[#t + 1] = "player=" .. DA_stName(w._Player) end)
          pcall(function() t[#t + 1] = "root=" .. DA_stName(w._RootComponent) end)
          pcall(function() t[#t + 1] = "tuqId=" .. tostring(w._ControllerID_Tuq) end)
          pcall(function() t[#t + 1] = "unrealPos=" .. tostring(w.ControllerPositionUnreal) end)
          pcall(function() t[#t + 1] = "direct=" .. tostring(w._IsDirectlyInViewport) end)
          return table.concat(t, " ")
        end
        if osb and not DA_om2.saidInd then log("[objp2] original indicator: %s", desc(osb)) end
        -- 18:44: player 1's indicator uses tuqId 1 / unrealPos 1, so these numbers count from 1 here;
        -- giving the copy 1 put player 2's markers on player 1's screen. Player 2 = player 1's + 1.
        local tq, up = 2, 2
        pcall(function() if osb then tq = osb._ControllerID_Tuq + 1; up = osb.ControllerPositionUnreal + 1 end end)
        local alt = DA_OM2_IDX[DA_om2.idx or 1]
        if alt then up, tq = alt[1], alt[2] end
        pcall(function() csb:SetPlayer(hero2) end)
        pcall(function() csb:SetPlayerControllerIndexs(up, tq) end)
        pcall(function() csb:SetRootBindComponent(copy:K2_GetRootComponent()) end)
        pcall(function() if osb then csb:SetIndicatorShowState(osb.bIndicatorWantsShown); csb:SetVisibility(osb:GetVisibility()) end end)
        if not DA_om2.saidInd then DA_om2.saidInd = true; log("[objp2] copy indicator after setup: %s", desc(csb)) end
      end)
      local whose = "none"
      pcall(function()
        local sb = DA_om2Spawned(cc:GetUserWidgetObject())
        if sb then whose = sb:GetOwningPlayer():GetFName():ToString() end
      end)
      DA_om2.items[#DA_om2.items + 1] = { orig = DA_pathOf(a), copy = DA_pathOf(copy), ccPath = DA_pathOf(cc) }
      made = made + 1
      if first then
        first = false
        local wo = "?"
        pcall(function() wo = cc:GetUserWidgetObject():GetOwningPlayer():GetFName():ToString() end)
        log("[objp2] first copy %s: %s; copy widget owned by %s; marker on screen of %s (player 2 is %s)", copy:GetFName():ToString(),
          table.concat(steps, ", "), wo, whose, pc2:GetFName():ToString())
      end
    end)
    if not okA then log("[objp2] copy failed: %s", tostring(errA)) end
  end
  log("[objp2] ON: %d copies for player 2", made)
  return made > 0
end
function DA_omOff()
  local n = 0
  for _, it in ipairs(DA_om2.items) do
    pcall(function()
      local cc = DA_resolve(it.ccPath)
      if cc then local sb = DA_om2Spawned(cc:GetUserWidgetObject()); if sb then sb:RemoveFromParent() end end
    end)
    pcall(function() local c = DA_resolve(it.copy); if c then c:K2_DestroyActor(); n = n + 1 end end)
  end
  DA_om2.items = {}
  DA_om2.copies = {}
  log("[objp2] OFF: %d copies removed", n)
end
function DA_om2Tick()
  if not DA_om.on then return end
  DA_om2.shownNow = {}
  if DA_missionStatus ~= 6 or not DA_localControllers()[2] then pcall(DA_omOff); DA_om.on = false; return end
  for _, it in ipairs(DA_om2.items) do
    pcall(function()
      local o = DA_resolve(it.orig)
      local cc = DA_resolve(it.ccPath)
      if not (o and cc) then return end
      local oc = o.BPW_Tuq_LD_UI_CompUE_ObjectiveMarker
      if oc._IsShown ~= cc._IsShown then
        if oc._IsShown then cc:DisplayObjectiveMarker(false) else cc:HideObjectiveMarker(false) end
        if not DA_om2.saidShow then DA_om2.saidShow = true; log("[objp2] copy shown state follows original: %s", tostring(oc._IsShown)) end
      end
      local osb = DA_om2Spawned(oc:GetUserWidgetObject())
      local csb = DA_om2Spawned(cc:GetUserWidgetObject())
      if not DA_om2.saidVis and osb and csb then
        DA_om2.saidVis = true
        local function d(w) local v, op = "?", "?"; pcall(function() v = tostring(w:GetVisibility()) end); pcall(function() op = tostring(w:GetRenderOpacity()) end)
          local inv = "?"; pcall(function() inv = tostring(w:IsInViewport()) end); return string.format("vis %s opacity %s inViewport %s", v, op, inv) end
        log("[objp2] marker widgets: original %s | copy %s | shown %s / %s", d(osb), d(csb), tostring(oc._IsShown), tostring(cc._IsShown))
      end
      if osb and csb then
        -- 18:44: copy the indicator's own show state (the widget re-shows itself if only its visibility is set)
        local want = osb.bIndicatorWantsShown
        if csb.bIndicatorWantsShown ~= want then pcall(function() csb:SetIndicatorShowState(want) end) end
        if want then DA_om2.shownNow[#DA_om2.shownNow + 1] = it end
        local v = osb:GetVisibility()
        if csb:GetVisibility() ~= v then csb:SetVisibility(v) end
      end
    end)
  end
end
LoopAsync(300, function()
  if not DA_om.on then return false end
  if DA_om2.pending then return false end
  DA_om2.pending = true
  ExecuteInGameThread(function()
    DA_om2.pending = false
    local ok, err = pcall(DA_om2Tick)
    if not ok then log("[objp2] tick error: %s", tostring(err)) end
  end)
  return false
end)

-- 17 Dec 18:48: player 2's marker still doesn't show with indexes 2/2. Ctrl+Alt+R (while the copies are
-- on) tries the next (unreal position, tuq id) pair on every copy's indicator and logs it, and logs where
-- the shown original and its copy are drawn, so one session can try them all.
DA_OM2_IDX = { { 2, 2 }, { 1, 2 }, { 2, 1 }, { 0, 1 }, { 1, 0 }, { 0, 0 }, { 1, 1 } }
function DA_om2Desc(w)
  local t = {}
  pcall(function() t[#t + 1] = "vis " .. tostring(w:GetVisibility()) end)
  pcall(function() t[#t + 1] = "wants " .. tostring(w.bIndicatorWantsShown) end)
  pcall(function() local tr = w.RenderTransform.Translation; t[#t + 1] = string.format("at %.0f,%.0f", tr.X, tr.Y) end)
  pcall(function() t[#t + 1] = "type " .. tostring(w._IndicatorPositionType) end)
  pcall(function() t[#t + 1] = "edge " .. string.format("%.2f,%.2f", w._ScreenEdgePercentX, w._ScreenEdgePercentY) end)
  return table.concat(t, ", ")
end
-- 19:22: Ctrl+Alt+R also fired Ctrl+Shift+R (UE4SS matched both), so the index cycler is removed.

-- 17 Dec 19:23 (same experiment): player 2's marker is created on her screen but never positioned (it sits
-- in her top-left corner): the game's indicator finds its player through the game's own local-player
-- manager, which only knows player 1. So the mod positions her copies itself: every 50 ms, for each copy
-- whose original is showing, project the marker's world position with player 2's controller (relative to
-- her view) and place the copy there. Logged once.
DA_om2.shownNow = DA_om2.shownNow or {}
function DA_om2Place()
  if not DA_om.on or not DA_OM2_SELFPLACE then return end
  local pc2 = DA_localControllers()[2]
  if not pc2 then return end
  for _, it in ipairs(DA_om2.shownNow) do
    local cc = DA_resolve(it.ccPath)
    local copy = DA_resolve(it.copy)
    if cc and copy then
      local csb = DA_om2Spawned(cc:GetUserWidgetObject())
      if csb then
        local loc = copy:K2_GetActorLocation()
        local out = {}
        local onScreen = pc2:ProjectWorldLocationToScreen(loc, out, true)
        local x, y = out.X, out.Y
        if (x == nil) then pcall(function() x = out[1].X; y = out[1].Y end) end
        if x and y then
          csb:SetPositionInViewport({ X = x, Y = y }, true)
          if not DA_om2.saidPlace then
            DA_om2.saidPlace = true
            log("[objp2] placing player 2's marker myself: on her screen %s at %.0f,%.0f", tostring(onScreen), x, y)
          end
        elseif not DA_om2.saidPlaceFail then
          DA_om2.saidPlaceFail = true
          log("[objp2] couldn't read the projected position (out = %s)", tostring(next(out)))
        end
      end
    end
  end
end
LoopAsync(50, function()
  if not DA_om.on or #DA_om2.shownNow == 0 then return false end
  if DA_om2.placing then return false end
  DA_om2.placing = true
  ExecuteInGameThread(function()
    DA_om2.placing = false
    local ok, err = pcall(DA_om2Place)
    if not ok and not DA_om2.saidPlaceErr then DA_om2.saidPlaceErr = true; log("[objp2] place error: %s", tostring(err)) end
  end)
  return false
end)

-- 17 Dec 19:30 (approved, read-only): the game's native local-player manager. Ctrl+Shift+1 reports what it
-- knows (player count, secondary players, ordered position of controller ids 0-3), and how many of the
-- per-player UI pieces exist and whom they belong to (menu handlers, HUDs, indicator spawners). Changes
-- nothing. Run in camp and in a dungeon with both players.
function DA_lpmReport()
  log("[lpm] ===== local-player manager report (mission status %s) =====", tostring(DA_missionStatus))
  local mgr = FindFirstOf("Tuq_Gameplay_LocalPlayers_LocalPlayersManager_UE")
  if not (mgr and mgr:IsValid()) then log("[lpm] manager not found") else
    log("[lpm] manager %s", mgr:GetFullName())
    pcall(function() log("[lpm] GetNumberOfLocalPlayers = %s", tostring(mgr:GetNumberOfLocalPlayers())) end)
    pcall(function()
      local sec = mgr:GetSecondaryLocalPlayers()
      local names = {}
      pcall(function() sec:ForEach(function(i, e) local o = e:get(); names[#names + 1] = (o and o:IsValid()) and o:GetFName():ToString() or "?" end) end)
      log("[lpm] GetSecondaryLocalPlayers = %d [%s]", #names, table.concat(names, ", "))
    end)
    for cid = 0, 3 do
      pcall(function() log("[lpm] GetOrderedControllerPosition(%d) = %s", cid, tostring(mgr:GetOrderedControllerPosition(cid))) end)
    end
  end
  for seat, pc in pairs(DA_localControllers()) do
    pcall(function()
      local cid = "?"
      pcall(function() cid = tostring(pc.Player.ControllerId) end)
      log("[lpm] seat %d: %s, engine controller id %s", seat, pc:GetFName():ToString(), cid)
    end)
  end
  for _, cls in ipairs({ "W_PanelStack_Handler_Tuq_UI_ECS_C", "W_CotH_UI_HUD_C" }) do
    local n, owners = 0, {}
    for _, w in pairs(FindAllOf(cls) or {}) do
      pcall(function()
        if not w:IsValid() or w:GetFullName():find("Default__", 1, true) then return end
        n = n + 1
        local o = "?"
        pcall(function() o = w:GetOwningPlayer():GetFName():ToString() end)
        owners[#owners + 1] = o
      end)
    end
    log("[lpm] %s: %d, owned by [%s]", cls, n, table.concat(owners, ", "))
  end
  log("[lpm] ===== end =====")
end
RegisterKeyBind(Key.ONE, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    local ok, err = pcall(DA_lpmReport)
    if not ok then log("[lpm] error: %s", tostring(err)) end
  end)
end)

-- 17 Dec 19:55 (approved experiment): let the game place player 2's indicators itself. W_Hud_Indicator's
-- FitLocalPlayerScreen asks the native local-player manager how many players there are and where this
-- player's controller is; for player 2 it gets 1 / -1 and never places her indicator (19:48 report).
-- While (and only while) FitLocalPlayerScreen runs for an indicator owned by player 2, the manager's two
-- answers are corrected: number of players = seats in the game, ordered position of her controller id =
-- her seat - 1. Everything else (player 1's indicators, the game's HUD fitting) sees the real answers.
-- P2_INDICATOR_FIT = false switches it off. The objective-marker copies (Ctrl+Shift+R) no longer place
-- themselves (DA_OM2_SELFPLACE) so the game's own placement can be seen.
P2_INDICATOR_FIT = true
DA_OM2_SELFPLACE = false
DA_ifit = DA_ifit or { depth = 0, hooked = false, said = {} }
function DA_ifitSay(k, fmt, ...) if not DA_ifit.said[k] then DA_ifit.said[k] = true; log("[indfit] " .. fmt, ...) end end
function DA_ifitHooks()
  if DA_ifit.hooked then return end
  DA_ifit.hooked = true
  local okF, errF = pcall(RegisterHook, "/Game/_UI/Widgets/HUD/Indicators/W_Hud_Indicator.W_Hud_Indicator_C:FitLocalPlayerScreen",
    function(ctx)
      if not P2_INDICATOR_FIT then return end
      local mine = false
      pcall(function()
        local p2 = DA_localControllers()[2]
        mine = p2 ~= nil and ctx:get():GetOwningPlayer():GetFullName() == p2:GetFullName()
      end)
      if mine then DA_ifit.depth = DA_ifit.depth + 1 end
      DA_ifit.lastMine = mine
    end,
    function(ctx)
      if DA_ifit.lastMine and DA_ifit.depth > 0 then DA_ifit.depth = DA_ifit.depth - 1 end
      DA_ifit.lastMine = false
    end)
  log("[indfit] FitLocalPlayerScreen hook -> %s", okF and "ok" or tostring(errF))
  if not okF then DA_ifit.hooked = false; return end   -- class not loaded yet: try again later
  local M = "/Script/tuqGameplay.Tuq_Gameplay_LocalPlayers_LocalPlayersManager_UE:"
  local okN, errN = pcall(RegisterHook, M .. "GetNumberOfLocalPlayers", function() end, function(ctx, ret)
    if DA_ifit.depth <= 0 then return end
    local n = 0
    for _ in pairs(DA_localControllers()) do n = n + 1 end
    local before = "?"
    pcall(function() before = tostring(ret:get()) end)
    local ok, err = pcall(function() ret:set(n) end)
    DA_ifitSay("n", "player 2's indicator: number of players %s -> %d (%s)", before, n, ok and "ok" or tostring(err))
  end)
  log("[indfit] GetNumberOfLocalPlayers hook -> %s", okN and "ok" or tostring(errN))
  local okP, errP = pcall(RegisterHook, M .. "GetOrderedControllerPosition", function() end, function(ctx, cid, ret)
    if DA_ifit.depth <= 0 then return end
    local id, before = -9, "?"
    pcall(function() id = cid:get() end)
    pcall(function() before = tostring(ret:get()) end)
    local want
    for seat, pc in pairs(DA_localControllers()) do
      pcall(function() if pc.Player.ControllerId == id then want = seat - 1 end end)
    end
    if want == nil then DA_ifitSay("nf" .. tostring(id), "player 2's indicator asked about controller %s, which no seat has", tostring(id)); return end
    local ok, err = pcall(function() ret:set(want) end)
    DA_ifitSay("p" .. tostring(id), "player 2's indicator: position of controller %s %s -> %d (%s)", tostring(id), before, want, ok and "ok" or tostring(err))
  end)
  log("[indfit] GetOrderedControllerPosition hook -> %s", okP and "ok" or tostring(errP))
end
-- hooks go in once a mission or camp is running with two players
LoopAsync(3000, function()
  if DA_ifit.hooked then return true end
  ExecuteInGameThread(function()
    if DA_missionStatus == 6 and DA_localControllers()[2] then pcall(DA_ifitHooks) end
  end)
  return false
end)

-- 17 Dec 20:20 (approved, read-only): the results screen shows 0 for every player-2 combat stat. The
-- stats come from the analytics player-session component (Tuq_Analytics_ECS_PlayerSession_UE:
-- Request_ChangeStat, Request_DispatchStats) and reach the tally screen through PartyManagement
-- Request_UpdatePlayerStats. Ctrl+Shift+2 toggles a trace: on switch-on it lists every player-session
-- component and whose it is; while on it counts stat changes per component and asker (first two of each
-- logged), and logs every dispatch and tally update. Switching off writes the counts. Changes nothing.
DA_ast = DA_ast or { on = false, hooked = false, counts = {}, order = {} }
function DA_astOwner(comp)
  -- 21:15: both components sit in a crate on a player state; name the seat whose player state it is
  local ps = "?"
  pcall(function()
    local cur = comp
    for _ = 1, 4 do
      cur = cur:GetOuter()
      local n = cur:GetFName():ToString()
      if n:find("PlayerState", 1, true) then ps = n; break end
    end
  end)
  if ps ~= "?" then
    for seat, pc in pairs(DA_localControllers()) do
      local okN, pn = pcall(function() return pc.PlayerState:GetFName():ToString() end)
      if okN and pn == ps then return "seat " .. seat .. " (" .. ps .. ")" end
    end
    return "no local seat (" .. ps .. ")"
  end
  local s = "?"
  pcall(function() s = comp:GetOuter():GetFName():ToString() end)
  pcall(function() local o = comp:GetOwner(); if o and o:IsValid() then s = o:GetFName():ToString() end end)
  return s
end
function DA_astList()
  local n = 0
  for _, c in pairs(FindAllOf("Tuq_Analytics_ECS_PlayerSession_UE") or {}) do
    pcall(function()
      if not c:IsValid() or c:GetFullName():find("Default__", 1, true) then return end
      n = n + 1
      log("[stats2] player-session component %s | owner %s | outer chain %s", c:GetFName():ToString(), DA_astOwner(c), DA_outerChain(c))
    end)
  end
  log("[stats2] %d player-session component(s)", n)
end
function DA_astHooks()
  if DA_ast.hooked then return end
  DA_ast.hooked = true
  local A = "/Script/tuqAnalytics.Tuq_Analytics_ECS_PlayerSession_UE:"
  for _, fn in ipairs({ "Request_ChangeStat", "Request_DispatchStats", "Request_ResetStat" }) do
    local ok, err = pcall(RegisterHook, A .. fn, function(ctx, ...)
      if not DA_ast.on then return end
      local a = { ... }
      local owner, asker = "?", "?"
      pcall(function() owner = DA_astOwner(ctx:get()) end)
      pcall(function() asker = DA_stName(a[#a]) end)
      local key = fn .. "|" .. owner .. "|" .. asker:gsub("_C_%d+$", ""):gsub("_%d+$", "")
      if not DA_ast.counts[key] then DA_ast.counts[key] = 0; DA_ast.order[#DA_ast.order + 1] = key end
      DA_ast.counts[key] = DA_ast.counts[key] + 1
      if DA_ast.counts[key] <= 2 or fn ~= "Request_ChangeStat" then
        log("[stats2] %s on %s's session, asked by %s", fn, owner, asker)
      end
    end)
    log("[stats2] hook %s -> %s", fn, ok and "ok" or tostring(err))
  end
  local okU, errU = pcall(RegisterHook, "/Script/tuqGameplay.Tuq_Gameplay_ECS_PartyManagement_UE:Request_UpdatePlayerStats", function(ctx, req, context)
    if not DA_ast.on then return end
    local n, who = "?", "?"
    pcall(function() n = tostring(req:get()._PlayerStats:GetArrayNum()) end)
    pcall(function() who = DA_stName(context) end)
    log("[stats2] tally update: %s stat(s), sent by %s", n, who)
    -- 21:28 (read-only): who sent it, and what the party holds per member afterwards
    pcall(function()
      local own = "?"
      pcall(function() own = context:get():GetOwningPlayer():GetFName():ToString() end)
      log("[stats2]   sender's owning player: %s", own)
    end)
    pcall(function()
      local cells = {}
      req:get()._PlayerStats:ForEach(function(i, e)
        local c = e:get()
        cells[#cells + 1] = DA_stName(c._StatLB) .. "=" .. tostring(c._StatValue)
      end)
      log("[stats2]   cells: %s", table.concat(cells, ", "))
    end)
    local pm = ctx:get()
    ExecuteWithDelay(300, function() ExecuteInGameThread(function() pcall(DA_astParty, pm) end) end)
  end)
  log("[stats2] hook Request_UpdatePlayerStats -> %s", okU and "ok" or tostring(errU))
end
RegisterKeyBind(Key.TWO, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  ExecuteInGameThread(function()
    pcall(DA_astHooks)
    DA_ast.on = not DA_ast.on
    if DA_ast.on then
      DA_ast.counts, DA_ast.order = {}, {}
      log("[stats2] combat-stat trace ON")
      pcall(DA_astList)
    else
      log("[stats2] ===== counts =====")
      for _, k in ipairs(DA_ast.order) do log("[stats2]   x%-5d %s", DA_ast.counts[k], k) end
      log("[stats2] combat-stat trace OFF")
    end
  end)
end)

-- 17 Dec 21:08: Ctrl+Shift+2 never showed up in the log, so the combat-stat trace now runs by itself:
-- on when a mission starts (lists the player-session components), off with its counts written when
-- the mission ends. Still read-only. DA_AST_AUTO = false stops it.
DA_AST_AUTO = false   -- 24 Dec 22:37 clean-up: combat-stat trace
LoopAsync(3000, function()
  ExecuteInGameThread(function()
    if not DA_AST_AUTO then return end
    local inMission = DA_missionStatus == 6
    if inMission and not DA_ast.on then
      pcall(DA_astHooks)
      DA_ast.on = true
      DA_ast.counts, DA_ast.order = {}, {}
      log("[stats2] combat-stat trace ON (mission started)")
      pcall(DA_astList)
    elseif not inMission and DA_ast.on and DA_ast.autoLeft == nil then
      DA_ast.autoLeft = os.clock()
    end
    -- keep it on for 60 s after the mission state ends, so the results screen's updates are caught
    if DA_ast.on and not inMission and DA_ast.autoLeft and os.clock() - DA_ast.autoLeft > 60 then
      log("[stats2] ===== counts =====")
      for _, k in ipairs(DA_ast.order) do log("[stats2]   x%-5d %s", DA_ast.counts[k], k) end
      log("[stats2] combat-stat trace OFF (mission over)")
      DA_ast.on = false
      DA_ast.autoLeft = nil
    end
    if inMission then DA_ast.autoLeft = nil end
  end)
  return false
end)

function DA_astParty(pm)
  local ok, err = pcall(function()
    local members = pm:Get_PartyMembers(pm)
    local n = 0
    members:ForEach(function(i, e)
      local m = e:get()
      n = n + 1
      local ps = "?"
      pcall(function() ps = m._Actor._PlayerState:Get():GetFName():ToString() end)
      local seat = "not local"
      for s2, pc in pairs(DA_localControllers()) do
        pcall(function() if pc.PlayerState:GetFName():ToString() == ps then seat = "seat " .. s2 end end)
      end
      local stats = "?"
      pcall(function()
        local t = {}
        m._PlayerStats:ForEach(function(j, c) local cc = c:get(); t[#t + 1] = DA_stName(cc._StatLB) .. "=" .. tostring(cc._StatValue) end)
        stats = #t .. " [" .. table.concat(t, ", ") .. "]"
      end)
      log("[stats2]   party member %d: %s (%s), type %s, stats %s", n, ps, seat, tostring(m._MemberType), stats)
    end)
    log("[stats2]   party members: %d", n)
  end)
  if not ok then log("[stats2] party read failed: %s", tostring(err)) end
end

-- 17 Dec 21:38 (fix): player 2's XP from the results screen was not saved (she reached level 7, came back
-- to camp at 6). The mission-end saves run when the results screen opens (state 8), but the XP is granted
-- a little later, while the tally plays; the game's own save after that comes when her hero is gone.
-- Now: when XP or progression points are granted to seat 2's hero at the outro / results screen (state
-- 7 or 8, never inside a dungeon), save her 4 s after the last grant (clear of the 3 s guard between saves). Same save routine and backup.
P2_SAVE_AFTER_XP = true
DA_xps = DA_xps or { hooked = false, n = 0 }
function DA_xpsHook()
  if DA_xps.hooked then return end
  DA_xps.hooked = true
  for _, fn in ipairs({ "Request_GainXP", "Request_GainProgressionPoints" }) do
    local ok, err = pcall(RegisterHook, "/Script/tuqCharacter.Tuq_Character_ECS_CharacterAttributes_UE:" .. fn, function(ctx)
      if not P2_SAVE_AFTER_XP then return end
      if DA_missionStatus ~= 7 and DA_missionStatus ~= 8 then return end
      local mine = false
      pcall(function()
        local hero = DA_localControllers()[2].Pawn:GetFName():ToString()
        mine = ctx:get():GetFullName():find(hero, 1, true) ~= nil
      end)
      if not mine then return end
      DA_xps.n = DA_xps.n + 1
      local my = DA_xps.n
      log("[p2xp] %s on player 2's hero at mission end - saving her in 4 s", fn)
      ExecuteWithDelay(4000, function() ExecuteInGameThread(function()
        if my ~= DA_xps.n then return end   -- a later grant will save
        local plan, why = DA_seatSavePlan(2)
        if not plan then log("[p2xp] not saving: %s", tostring(why)); return end
        DA_saveSeats({ plan }, "after XP at mission end")
      end) end)
    end)
    log("[p2xp] hook %s -> %s", fn, ok and "ok" or tostring(err))
  end
end
LoopAsync(3000, function()
  if DA_xps.hooked then return true end
  ExecuteInGameThread(function() if DA_localControllers()[2] then pcall(DA_xpsHook) end end)
  return false
end)

-- 24 Dec 14:50 (approved, read-only): XP AUDIT. Solo vs multiplayer XP looks wrong, and a +6 Quick Play
-- bonus shows only on the host's summary. Logs (never changes): every XP / progression-point grant to any
-- hero (hero, amount, who asked, mission state, on the host or a joined PC), every progression sync, each
-- hero's level and XP at mission start / results / back in camp, and the summary screen's text lines.
-- Rollback/stop: XP_AUDIT = false.
XP_AUDIT = false   -- 24 Dec 22:37 clean-up: the XP top-up has its own hook now
function DA_xpHeroOf(obj)
  local name = "?"
  pcall(function()
    local o, d = obj, 0
    while o and o:IsValid() and d < 8 do
      local n = o:GetFName():ToString()
      local h = n:match("Character_Player_(%a+)") or n:match("Player_(%a+)_CotH")
      if h then name = h .. "#" .. (n:match("_(%d+)$") or "?"); break end
      o = o:GetOuter(); d = d + 1
    end
  end)
  return name
end
function DA_xpWhere()
  local role = "?"
  pcall(function() role = DA_isJoined() and "joined PC" or "host/solo" end)
  return string.format("state %s, %s", tostring(DA_missionStatus), role)
end
function DA_xpProg(comp)
  local out = "?"
  pcall(function()
    local p = comp:Get_Current()._Progression   -- 24 Dec 15:01: Get_ProgressionData gave nothing
    out = string.format("level %s, xp %s (level starts %s, next %s), points %s/%s",
      tostring(p._CurrentLevel), tostring(p._CurrentExperience), tostring(p._CurrentLevelExperience),
      tostring(p._NextLevelExperience), tostring(p._AbilityScorePointsAvailable), tostring(p._SkillPointsAvailable))
  end)
  return out
end
function DA_xpSnapshot(tag)
  if not XP_AUDIT then return end
  local n = 0
  for _, c in pairs(FindAllOf("Tuq_Character_ECS_CharacterAttributes_UE") or {}) do
    if DA_valid(c) and c:GetFullName():find("/Engine/Transient", 1, true) == nil and not c:GetFullName():find("Default__", 1, true) then
      local hero = DA_xpHeroOf(c)
      if hero ~= "?" then n = n + 1; log("[xp] %s: %s %s", tag, hero, DA_xpProg(c)) end
    end
  end
  if n == 0 then log("[xp] %s: no heroes found", tag) end
end
function DA_xpTally(tag)
  if not XP_AUDIT then return end
  local lines = {}
  for _, tb in pairs(FindAllOf("TextBlock") or {}) do
    pcall(function()
      local full = tb:GetFullName()
      if full:find("Tally", 1, true) and full:find("/Engine/Transient", 1, true) and tb:IsVisible() then
        local t = tb:GetText():ToString():gsub("%s+", " ")
        if t ~= "" and t ~= " " and t ~= "0" and t ~= "+" then
          local nm, par = tb:GetFName():ToString(), "?"
          pcall(function() par = tb:GetParent():GetFName():ToString() end)
          local panelName = full:match("(W_Panel_Tally[%w_]-_C_%d+)") or full:match("(w_Panel_Tally[%w_]-_C_%d+)") or "?"
          lines[#lines + 1] = panelName .. " / " .. par .. " / " .. nm .. ": " .. t
        end
      end
    end)
  end
  table.sort(lines)
  log("[xp] summary screen %s: %d lines", tag, #lines)
  for i, l in ipairs(lines) do if i <= 80 then log("[xp]   %s", l:sub(1, 160)) end end
end
function DA_xpAuditHooks()
  if DA_xpHooked then return end
  DA_xpHooked = true
  local base = "/Script/tuqCharacter.Tuq_Character_ECS_CharacterAttributes_UE:"
  local function asker(a) local s = "?"; pcall(function() s = DA_stName(a) end); if s == "?" then pcall(function() s = a:get():GetFName():ToString() end) end; return s end
  local ok1, e1 = pcall(RegisterHook, base .. "Request_GainXP", function(ctx, req, cx)
    if not XP_AUDIT then return end
    local amt = "?"; pcall(function() amt = tostring(req:get()._ExperienceGained) end)
    local hero = DA_xpHeroOf(ctx:get())
    log("[xp] GAIN %s xp -> %s, asked by %s (%s); before: %s", amt, hero, asker(cx), DA_xpWhere(), DA_xpProg(ctx:get()))
    pcall(DA_xpTopupRecord, tonumber(amt), asker(cx))
    local c = ctx:get()
    ExecuteWithDelay(300, function() ExecuteInGameThread(function() if DA_valid(c) then log("[xp]   after: %s %s", hero, DA_xpProg(c)) end end) end)
  end)
  local ok2, e2 = pcall(RegisterHook, base .. "Request_GainProgressionPoints", function(ctx, req, cx)
    if not XP_AUDIT then return end
    local ty, amt = "?", "?"
    pcall(function() local r = req:get(); ty = tostring(r._Type); amt = tostring(r._Amount) end)
    log("[xp] POINTS %s of type %s -> %s, asked by %s (%s)", amt, ty, DA_xpHeroOf(ctx:get()), asker(cx), DA_xpWhere())
  end)
  local ok3, e3 = pcall(RegisterHook, base .. "Request_SyncProgression", function(ctx, req, cx)
    if not XP_AUDIT then return end
    local d = "?"
    pcall(function()
      local p = req:get()._Progression
      d = string.format("level %s, xp %s", tostring(p._CurrentLevel), tostring(p._CurrentExperience))
    end)
    log("[xp] SYNC %s set to %s, asked by %s (%s)", DA_xpHeroOf(ctx:get()), d, asker(cx), DA_xpWhere())
  end)
  log("[xp] audit hooks: gain %s, points %s, sync %s", ok1 and "on" or tostring(e1), ok2 and "on" or tostring(e2), ok3 and "on" or tostring(e3))
end
if XP_AUDIT then
  ExecuteWithDelay(8000, function() ExecuteInGameThread(function() pcall(DA_xpAuditHooks) end) end)
end

-- 19 Dec (approved: read-only results-screen investigation). Runs by itself when the results screen
-- (mission state 8) starts, once per mission. Changes nothing; never calls a Request_ function.
--   1. Reflection of the results panel class(es): every function and the calls it makes (its CallFunc_
--      locals), written to tally_reflection.txt in the mod folder.
--   2. The party: Get_PartyMembers - each member's player state, which seat (or remote), member type.
--   3. The game state's player list (PlayerArray) - each player state and which seat.
--   4. While state 8 lasts: who asks the party (Get_PartyMembers / Get_PartyMember) and the analytics
--      sessions (Get_Current), and for every Request_UpdatePlayerStats which player it is FOR
--      (_PlayerToUpdate) and who sent it. Each distinct asker logged once.
DA_res = DA_res or { hooked = false, done = {}, seen = {} }
function DA_resSeatOfPS(ps)
  local n = "?"
  pcall(function() n = ps:GetFName():ToString() end)
  for seat, pc in pairs(DA_localControllers()) do
    local ok, pn = pcall(function() return pc.PlayerState:GetFName():ToString() end)
    if ok and pn == n then return n .. " (seat " .. seat .. ")" end
  end
  return n .. " (not a local seat)"
end
function DA_resReflect(cls, f)
  local cname = "?"
  pcall(function() cname = cls:GetFullName() end)
  f:write("== class " .. cname .. "\n")
  pcall(function()
    cls:ForEachFunction(function(fn)
      local fname = "?"
      pcall(function() fname = fn:GetFName():ToString() end)
      local calls = {}
      pcall(function()
        fn:ForEachProperty(function(p)
          local pn = p:GetFName():ToString()
          local called = pn:match("^CallFunc_(.+)_[%w]+$")
          if called then calls[called] = true end
        end)
      end)
      local list = {}
      for k in pairs(calls) do list[#list + 1] = k end
      table.sort(list)
      f:write("  " .. fname .. ": " .. table.concat(list, ", ") .. "\n")
    end)
  end)
  pcall(function()
    local props = {}
    cls:ForEachProperty(function(p) props[#props + 1] = p:GetFName():ToString() end)
    f:write("  properties: " .. table.concat(props, ", ") .. "\n")
  end)
end
function DA_resInvestigate()
  -- 1. reflection of the results panels that exist now
  local f = io.open(DA_modDir .. "/tally_reflection.txt", "w")
  if f then
    local done = {}
    -- 20 Dec 13:51: also the summary rows and the XP screen, to see why the XP screen shows player 2's
    -- numbers and the summary rows don't
    for _, cname in ipairs({ "W_Panel_Tally_v2_C", "W_Panel_Tally_Root_v2_C", "W_Panel_Tally_Root_Base_C",
                             "W_Panel_Tally_Player_C", "w_Panel_Tally_Progression_XP_v2_C", "W_Panel_Tally_Progression_v2_C",
                             "w_Panel_Tally_Progression_v2_C" }) do
      for _, w in pairs(FindAllOf(cname) or {}) do
        pcall(function()
          if not w:IsValid() or w:GetFullName():find("Default__", 1, true) then return end
          local cls = w:GetClass()
          local key = cls:GetFullName()
          if done[key] then return end
          done[key] = true
          DA_resReflect(cls, f)
          -- its parent class too (the game may keep the logic there)
          pcall(function() local sup = cls:GetSuperStruct(); if sup and sup:IsValid() and not done[sup:GetFullName()] then done[sup:GetFullName()] = true; DA_resReflect(sup, f) end end)
        end)
      end
    end
    f:close()
    log("[results] reflection written to tally_reflection.txt")
  end
  -- 2. the party
  pcall(function()
    local pm = FindFirstOf("Tuq_Gameplay_ECS_PartyManagement_UE")
    if not (pm and pm:IsValid()) then log("[results] party component not found"); return end
    log("[results] party component %s", pm:GetFullName())
    local okM, res = pcall(function() return pm:Get_PartyMembers(pm) end)
    log("[results] Get_PartyMembers returned %s (%s)", tostring(okM), type(res))
    local arr = res
    pcall(function() if type(res) == "table" then arr = res.ReturnValue or res[1] end end)
    local n = 0
    pcall(function()
      arr:ForEach(function(i, e)
        local m = e:get()
        n = n + 1
        local ps = "?"
        pcall(function() ps = DA_resSeatOfPS(m._Actor._PlayerState:Get()) end)
        log("[results]   member %d: %s, type %s, leader %s", n, ps, tostring(m._MemberType), tostring(m._IsLeader._IsLeader))
      end)
    end)
    log("[results]   %d party member(s) read", n)
  end)
  -- 3. the game state's player list
  pcall(function()
    local gs = FindFirstOf("GameStateBase")
    local n = 0
    gs.PlayerArray:ForEach(function(i, e)
      n = n + 1
      log("[results]   PlayerArray %d: %s", n, DA_resSeatOfPS(e:get()))
    end)
    log("[results]   %d player state(s) in PlayerArray", n)
  end)
end
function DA_resHooks()
  if DA_res.hooked then return end
  DA_res.hooked = true
  local P = "/Script/tuqGameplay.Tuq_Gameplay_ECS_PartyManagement_UE:"
  for _, fn in ipairs({ "Get_PartyMembers", "Get_PartyMember", "Get_PartySize" }) do
    pcall(RegisterHook, P .. fn, function(ctx, ...)
      if DA_missionStatus ~= 8 then return end
      local a = { ... }
      local asker = "?"
      pcall(function() asker = DA_stName(a[#a]) end)
      local extra = ""
      pcall(function() if fn == "Get_PartyMember" then extra = " for " .. DA_resSeatOfPS(a[1]:get()) end end)
      local key = fn .. asker:gsub("_C_%d+$", "") .. extra
      if DA_res.seen[key] then return end
      DA_res.seen[key] = true
      log("[results] %s asked by %s%s", fn, asker, extra)
    end)
  end
  pcall(RegisterHook, "/Script/tuqAnalytics.Tuq_Analytics_ECS_PlayerSession_UE:Get_Current", function(ctx, ...)
    if DA_missionStatus ~= 8 then return end
    local a = { ... }
    local owner, asker = "?", "?"
    pcall(function() owner = DA_astOwner(ctx:get()) end)
    pcall(function() asker = DA_stName(a[#a]) end)
    local key = "cur" .. owner .. asker:gsub("_C_%d+$", "")
    if DA_res.seen[key] then return end
    DA_res.seen[key] = true
    log("[results] analytics Get_Current on %s's session, asked by %s", owner, asker)
  end)
  pcall(RegisterHook, P .. "Request_UpdatePlayerStats", function(ctx, req, context)
    local forWho, sender, own = "?", "?", "?"
    pcall(function() forWho = DA_resSeatOfPS(req:get()._PlayerToUpdate._PlayerState:Get()) end)
    pcall(function() sender = DA_stName(context) end)
    pcall(function() own = context:get():GetOwningPlayer():GetFName():ToString() end)
    log("[results] Request_UpdatePlayerStats FOR %s, sent by %s (owned by %s)", forWho, sender, own)
  end)
  log("[results] read-only results hooks in")
end
RESULTS_TRACE = false   -- 24 Dec 22:37 clean-up: results-screen investigation (19-20 Dec) done
SLABEL_DIAG = false     -- 24 Dec 22:37 clean-up: camp banner checks on a joined PC (the fix itself stays)
LoopAsync(1000, function()
  ExecuteInGameThread(function()
    if not RESULTS_TRACE then return end
    if DA_missionStatus == 6 then pcall(DA_resHooks); DA_res.ran = false; DA_res.seen = {} end
    if DA_missionStatus == 8 and not DA_res.ran then
      DA_res.ran = true
      ExecuteWithDelay(2500, function() ExecuteInGameThread(function()
        local ok, err = pcall(DA_resInvestigate)
        if not ok then log("[results] investigate error: %s", tostring(err)) end
      end) end)
    end
  end)
  return false
end)

-- 20 Dec (read-only, results investigation part 2). The 11:12 run showed: player 1's results panel
-- (W_Panel_Tally_v2) sends one Request_UpdatePlayerStats FOR seat 1; back in camp the gameflow resets the
-- stats FOR seat 1 AND seat 2 (so both are party members). The panel's own calls don't name the request,
-- so this traces the ORDER of things while the results panel works (states 7-8):
--   * entry/exit of every function of W_Panel_Tally_v2 and of its per-player rows (W_Panel_Tally_Player),
--     with nesting depth, so the function that sends the request is the one open when it fires
--   * IsLocallyControlled / IsActorLocallyOwned: which actor is asked about and the answer
--   * the analytics Get_Current: whose session is read, and by whom (every call, first 40)
-- Also reflects W_Panel_Tally_Player into tally_reflection2.txt. Changes nothing.
DA_res2 = DA_res2 or { hooked = {}, depth = 0, lines = 0 }
function DA_res2Log(fmt, ...)
  if DA_res2.lines > 900 then return end
  DA_res2.lines = DA_res2.lines + 1
  log("[results2] " .. string.rep("  ", DA_res2.depth) .. fmt, ...)
end
function DA_res2Active() return DA_missionStatus == 7 or DA_missionStatus == 8 or os.clock() < (DA_res2.untilT or 0) end
function DA_res2HookClass(cls)
  local cname = cls:GetFName():ToString()
  local key = cname .. "@" .. tostring(cls:GetAddress())   -- a reloaded class is a new object: hook it again
  if DA_res2.hooked[key] then return end
  local n = 0
  cls:ForEachFunction(function(fn)
    local fname = fn:GetFName():ToString()
    if fname == "Tick" or fname:find("^ExecuteUbergraph") then return end
    local path = cls:GetFullName():gsub("^%S+%s+", "") .. ":" .. fname
    if fname == "SetActInformation" or fname == "BP_Initialize_InGame" then   -- 20 Dec: log inputs' names and types once
      pcall(function()
        local parts = {}
        fn:ForEachProperty(function(prop)
          local pn, pc = "?", "?"
          pcall(function() pn = prop:GetFName():ToString() end)
          pcall(function() pc = prop:GetClass():GetFName():ToString() end)
          table.insert(parts, pn .. ":" .. pc)
        end)
        log("[results2] %s parameters: %s", fname, table.concat(parts, ", "))
      end)
    end
    local ok = pcall(RegisterHook, path, function(ctx, ...)
      if not DA_res2Active() then return end
      if fname == "SetActInformation" or fname == "BP_Initialize_InGame" then    -- 20 Dec: the values passed (read-only)
        local a, vals = { ... }, {}
        for i = 1, #a do
          local d = "?"
          pcall(function() d = DA_res2Desc(a[i]:get()) end)
          pcall(function()
            local v = a[i]:get()
            if type(v) ~= "userdata" then return end
            local fields = {}
            for _, k in ipairs({ "_Actor", "_PlayerState", "_Character", "_ID", "_ActID", "_Name", "_Index", "_Act", "_Quest" }) do
              pcall(function() local fv = v[k]; if fv ~= nil then table.insert(fields, k .. "=" .. DA_res2Desc(fv)) end end)
            end
            if #fields > 0 then d = d .. " {" .. table.concat(fields, " ") .. "}" end
          end)
          table.insert(vals, d)
        end
        DA_res2Log("%s called with %d input(s): %s", fname, #a, table.concat(vals, " | "))
        -- 20 Dec 12:27: the inputs are the mission and act names (display text). Keep the game's own text
        -- so the player 2 experiment can pass the same values.
        if fname == "SetActInformation" then pcall(function()
          local t = {}
          for i = 1, #a do t[i] = a[i]:get():ToString() end
          DA_res2.saiText = t
          DA_res2Log("  (mission name \"%s\", act name \"%s\")", tostring(t[1]), tostring(t[2]))
        end) end
      end
      local who = "?"
      pcall(function() who = ctx:get():GetFName():ToString() end)
      DA_res2Log("> %s.%s", who, fname)
      if fname == "SetActInformation" or fname == "VariableSetup" then
        pcall(function() DA_res2.panel = ctx:get() end)
        pcall(DA_res2PanelVars, "at " .. fname)
        -- 20 Dec 11:55: the first SetActInformation picks the player itself (BindPlayerState is empty on the
        -- way in and seat 1 at the send). Open a short window that logs every "who is the player" lookup.
        if fname == "SetActInformation" then
          local bound = true
          pcall(function() bound = ctx:get().BindPlayerState:IsValid() end)
          if not bound then DA_res2.win = os.clock(); DA_res2.winN = 0; DA_res2Log("[pick] window open") end
        end
      end
      DA_res2.depth = DA_res2.depth + 1
      DA_res2.stack = DA_res2.stack or {}
      table.insert(DA_res2.stack, cname:gsub("_C$", "") .. "." .. fname)
    end, function(ctx)
      if not DA_res2Active() then return end
      if DA_res2.depth > 0 then DA_res2.depth = DA_res2.depth - 1 end
      if DA_res2.stack and #DA_res2.stack > 0 then table.remove(DA_res2.stack) end
      if DA_res2.depth == 0 and DA_res2.q and next(DA_res2.q) then   -- 20 Dec: totals of the local-control answers
        for k, c in pairs(DA_res2.q) do log("[results2]   (%s answered %d times)", k, c) end
        DA_res2.q = {}
      end
    end)
    if ok then n = n + 1 end
  end)
  -- 20 Dec 11:29: a class caught at creation listed 0 functions and was then marked done. Mark it only
  -- when its functions were actually hooked, so a later look tries again.
  if n > 0 then DA_res2.hooked[key] = true; DA_res2.hooked[cname] = true end
  log("[results2] traced %d functions of %s", n, cname)
end
-- 20 Dec 11:44: read-only. Which player the results panel thinks is its own: its BindPlayerState,
-- Players, L_PlayerIndex, L_SinglePlayer and PLAYERCOUNT, read at VariableSetup, SetActInformation and
-- the moment it sends. Only plain reads of the panel's own variables.
function DA_res2Desc(v)
  if v == nil then return "nil" end
  local t = type(v)
  if t ~= "userdata" then return tostring(v) end
  local out = "?"
  if pcall(function() if v.IsValid and not v:IsValid() then out = "invalid" return end
      out = DA_stName(v)
      if out:find("PlayerState", 1, true) and DA_resSeatOfPS then out = DA_resSeatOfPS(v) end end) then return out end
  return out
end
function DA_res2PanelVars(when)
  local w = DA_res2.panel
  if not (w and w:IsValid()) then DA_res2Log("panel vars %s: panel not valid", when) return end
  local parts = {}
  for _, k in ipairs({ "BindPlayerState", "L_PlayerIndex", "L_SinglePlayer", "PLAYERCOUNT" }) do
    local d = "unreadable"
    pcall(function() d = DA_res2Desc(w[k]) end)
    table.insert(parts, k .. "=" .. d)
  end
  pcall(function()
    local arr, names = w.Players, {}
    arr:ForEach(function(i, e) table.insert(names, DA_res2Desc(e:get())) end)
    table.insert(parts, "Players=[" .. table.concat(names, ", ") .. "]")
  end)
  pcall(function()
    local own = w:GetOwningPlayer()
    table.insert(parts, "owner=" .. DA_res2Desc(own))
  end)
  DA_res2Log("panel vars %s: %s", when, table.concat(parts, "  "))
end
function DA_res2Setup()
  for _, cname in ipairs({ "W_Panel_Tally_v2_C", "W_Panel_Tally_Player_C" }) do
    local w = FindFirstOf(cname)
    if w and w:IsValid() then pcall(DA_res2HookClass, w:GetClass()) end
  end
  pcall(function()
    local w = FindFirstOf("W_Panel_Tally_Player_C")
    if w and w:IsValid() then
      local f = io.open(DA_modDir .. "/tally_reflection2.txt", "w")
      if f then DA_resReflect(w:GetClass(), f); f:close() end
    end
  end)
  if not DA_res2.otherHooks then
    DA_res2.otherHooks = true
    for _, path in ipairs({ "/Script/Engine.Pawn:IsLocallyControlled", "/Script/CotH.ArctosHelperLib:IsActorLocallyOwned", "/Script/tuqGNet.Tuq_GNet_Lib:IsActorLocallyOwned" }) do
      pcall(RegisterHook, path, function(ctx, ...) end, function(ctx, ...)
        if not DA_res2Active() or DA_res2.depth <= 0 then return end   -- 11:24: only inside the panel's own steps
        local a = { ... }
        local subject, ans = "?", "?"
        pcall(function() subject = path:find("Pawn:", 1, true) and ctx:get():GetFName():ToString() or DA_stName(a[1]) end)
        pcall(function() ans = tostring(a[#a]:get()) end)
        -- 20 Dec: the panel asks this for every actor in the level (401 lines at 11:22). Log the first
        -- few of each answer, count the rest, and print the totals when the outer step ends.
        local qk = path:match(":(.*)$") .. " -> " .. ans
        DA_res2.q = DA_res2.q or {}
        DA_res2.q[qk] = (DA_res2.q[qk] or 0) + 1
        if DA_res2.q[qk] <= 4 or path:find("Pawn:", 1, true) then
          DA_res2Log("%s(%s) -> %s", path:match(":(.*)$"), subject, ans)
        end
      end)
    end
    pcall(RegisterHook, "/Script/tuqAnalytics.Tuq_Analytics_ECS_PlayerSession_UE:Get_Current", function(ctx, ...)
      if not DA_res2Active() or DA_res2.depth <= 0 then return end
      DA_res2.cur = (DA_res2.cur or 0) + 1
      if DA_res2.cur > 40 then return end
      local owner = "?"
      pcall(function() owner = DA_astOwner(ctx:get()) end)
      DA_res2Log("analytics Get_Current on %s%s", owner, DA_res4ArgText and DA_res4ArgText({ ... }) or "")
    end, function(ctx, ...)    -- 20 Dec 13:34: the "current stats" record it gives back, once per seat (read-only)
      if not DA_res2Active() or DA_res2.depth <= 0 then return end
      local owner = "?"
      pcall(function() owner = DA_astOwner(ctx:get()) end)
      DA_res4.curSeen = DA_res4.curSeen or {}
      if DA_res4.curSeen[owner] then return end
      DA_res4.curSeen[owner] = true
      local a = { ... }
      local parts = {}
      pcall(function()
        local v = a[#a]:get()
        local st
        if not pcall(function() st = v:GetStruct() end) or not st then
          st = StaticFindObject("/Script/tuqAnalytics.Tuq_Analytics_ECS_PlayerSession_Current")
        end
        st:ForEachProperty(function(prop)
          local nm = prop:GetFName():ToString()
          local d = "?"
          pcall(function() d = DA_res2Desc(v[nm]) end)
          table.insert(parts, nm .. "=" .. d)
        end)
      end)
      log("[layout] Current record for %s: %s", owner, #parts > 0 and table.concat(parts, "  ") or "fields not readable")
    end)
    pcall(RegisterHook, "/Script/tuqGameplay.Tuq_Gameplay_ECS_PartyManagement_UE:Request_UpdatePlayerStats", function(ctx, req)
      local forWho = "?"
      pcall(function() forWho = DA_resSeatOfPS(req:get()._PlayerToUpdate._PlayerState:Get()) end)
      local inside = (DA_res2.stack and #DA_res2.stack > 0) and table.concat(DA_res2.stack, " > ") or "no traced step open"
      DA_res2Log("*** Request_UpdatePlayerStats FOR %s, sent inside: %s", forWho, inside)
      pcall(DA_res2PanelVars, "at the send")
      if DA_res4Dump then pcall(DA_res4Dump, req, forWho) end
      local panelFirstSend = DA_res2.win ~= nil
      if DA_res2.win then DA_res2Log("[pick] window closed at the send (%d lookups)", DA_res2.winN or 0) end
      DA_res2.win = nil
      if panelFirstSend and forWho:find("(seat 1)", 1, true) and DA_res3Schedule then pcall(DA_res3Schedule) end
    end)
  end
end
-- the panel classes only exist once the results screen is built: look at the outro and results states
LoopAsync(500, function()
  ExecuteInGameThread(function()
    if not RESULTS_TRACE then return end
    if DA_missionStatus == 6 then
      DA_res2.lines = 0; DA_res2.depth = 0; DA_res2.cur = 0
      -- if an earlier results screen already loaded the classes, hook them before this run ends
      if not DA_res2.triedEarly then
        DA_res2.triedEarly = true
        for _, path in ipairs({ "/Game/_UI/Widgets/PANELS/Tally/W_Panel_Tally_v2.W_Panel_Tally_v2_C",
                                "/Game/_UI/Widgets/PANELS/Tally/W_Panel_Tally_Player.W_Panel_Tally_Player_C" }) do
          pcall(function()
            local cls = StaticFindObject(path)
            if cls and cls:IsValid() then DA_res2HookClass(cls) end
          end)
        end
        pcall(DA_res2Setup)   -- the other hooks (local-control questions, analytics, the request)
      end
    end
    -- 20 Dec 11:44: this searched for the panel every 500 ms through the whole results screen (about
    -- 200 ms each time, a stutter). Now at most once every 5 s, and only 4 times per results screen.
    if DA_missionStatus == 6 then DA_res2.setupTries = 0 end
    if DA_res2Active() and not DA_res2.hooked["W_Panel_Tally_v2_C"]
       and (DA_res2.setupTries or 0) < 4 and os.clock() - (DA_res2.setupAt or 0) > 5 then
      DA_res2.setupTries = (DA_res2.setupTries or 0) + 1
      DA_res2.setupAt = os.clock()
      pcall(DA_res2Setup)
    end
  end)
  return false
end)

-- 20 Dec 11:25: the panel's class is loaded only when the results screen is built and its stats message
-- goes out at once, before a polling loop can hook it (11:22). Hook its functions the moment the panel
-- object is created instead (UE4SS NotifyOnNewObject), so its very first steps are traced.
pcall(function()
  NotifyOnNewObject("/Game/_UI/Widgets/PANELS/Tally/W_Panel_Tally_v2.W_Panel_Tally_v2_C", function(obj)
    if not RESULTS_TRACE then return end
    pcall(function()
      if obj:GetFullName():find("Default__", 1, true) then return end
      DA_res2.lines = 0; DA_res2.depth = 0; DA_res2.cur = 0
      DA_res2.untilT = os.clock() + 120   -- trace for two minutes from creation, whatever the state reads
      DA_res2HookClass(obj:GetClass())
      pcall(DA_res2Setup)
      log("[results2] results panel created - traced from the start")
    end)
  end)
  NotifyOnNewObject("/Game/_UI/Widgets/PANELS/Tally/W_Panel_Tally_Player.W_Panel_Tally_Player_C", function(obj)
    if not RESULTS_TRACE then return end
    pcall(function()
      if obj:GetFullName():find("Default__", 1, true) then return end
      DA_res2HookClass(obj:GetClass())
    end)
  end)
  log("[results2] watching for the results panel to be created")
end)


-- 20 Dec 11:35: EARLY LOAD (read-only). The results panel's code was never hookable before its stats
-- message went out. Load the panel classes into memory part-way through the mission (the same level the
-- results screen is built in, never during a load), and hook them then. Loading creates no panel and
-- runs none of its steps. Checked again every 5 s, in case the engine unloaded and reloaded them.
-- Rollback: RES2_EARLY_LOAD = false.
RES2_EARLY_LOAD = false   -- 20 Dec 11:44: the classes were never found this way; not needed
DA_RES2_CLASSES = {
  "/Game/_UI/Widgets/PANELS/Tally/W_Panel_Tally_v2.W_Panel_Tally_v2_C",
  "/Game/_UI/Widgets/PANELS/Tally/W_Panel_Tally_Player.W_Panel_Tally_Player_C",
  "/Game/_UI/Widgets/PANELS/Tally/W_Panel_Tally_Root_v2.W_Panel_Tally_Root_v2_C",
}
LoopAsync(5000, function()
  ExecuteInGameThread(function()
    if not RES2_EARLY_LOAD then return end
    if DA_missionStatus ~= 6 then DA_res2.inMissionSince = nil; return end
    DA_res2.inMissionSince = DA_res2.inMissionSince or os.clock()
    if os.clock() - DA_res2.inMissionSince < 20 then return end   -- let the level settle first
    for _, path in ipairs(DA_RES2_CLASSES) do
      pcall(function()
        local cls = StaticFindObject(path)
        if not (cls and cls:IsValid()) then
          DA_res2.loads = (DA_res2.loads or 0) + 1
          if DA_res2.loads > 12 then return end    -- don't keep forcing loads if it never sticks
          pcall(LoadAsset, path)
          cls = StaticFindObject(path)
          log("[results2] early load %s: %s", path:match("([^/.]+)_C$") or path,
              (cls and cls:IsValid()) and "loaded" or "not found")
        end
        if cls and cls:IsValid() then DA_res2HookClass(cls) end
      end)
    end
    if not DA_res2.otherHooks then pcall(DA_res2Setup) end   -- once only: it searches for objects
  end)
  return false
end)
log("[results2] early load of the results panel is on")


-- 20 Dec 11:55: READ-ONLY. While the results panel's first SetActInformation runs (until it sends, at most
-- 3 s), log every lookup it could use to choose its player: owning player / pawn / local player, the
-- GameplayStatics player getters, and the crate lookups (which actor's components it reads). Post-hooks,
-- logging only; nothing is changed. Rollback: RES2_PICK_TRACE = false.
RES2_PICK_TRACE = false   -- 20 Dec 13:02: off. Its hooks on very busy functions ran 2.5 million times before the mid-mission crash
function DA_res2WinOpen()
  if not DA_res2.win then return false end
  if os.clock() - DA_res2.win > 3 then DA_res2.win = nil; return false end
  DA_res2.winN = (DA_res2.winN or 0) + 1
  return DA_res2.winN <= 80
end
if RES2_PICK_TRACE then (function()
  for _, path in ipairs({
      "/Script/UMG.UserWidget:GetOwningPlayer", "/Script/UMG.UserWidget:GetOwningPlayerPawn",
      "/Script/UMG.UserWidget:GetOwningLocalPlayer",
      "/Script/Engine.GameplayStatics:GetPlayerController", "/Script/Engine.GameplayStatics:GetPlayerPawn",
      "/Script/Engine.GameplayStatics:GetPlayerCharacter", "/Script/Engine.GameplayStatics:GetPlayerState",
      "/Script/Engine.Pawn:GetController", "/Script/Engine.Controller:K2_GetPawn",
      "/Script/tuqECS.Tuq_ECS_Utils_UE_Lib:GetComponentInCrate",
      "/Script/tuqECS.Tuq_ECS_Utils_UE_Lib:GetComponentInCrateIsValid" }) do
    local ok = pcall(RegisterHook, path, function(ctx, ...) end, function(ctx, ...)
      if not DA_res2WinOpen() then return end
      local a = { ... }
      local self, arg1, ans = "?", "-", "?"
      pcall(function() self = DA_res2Desc(ctx:get()) end)
      pcall(function() if #a >= 2 then arg1 = DA_res2Desc(a[1]:get()) end end)
      pcall(function() ans = DA_res2Desc(a[#a]:get()) end)
      DA_res2Log("[pick] %s  on %s  arg %s  -> %s", path:match("[%.:]([%w_]+:[%w_]+)$") or path, self, arg1, ans)
    end)
    if not ok then log("[results2] pick trace: could not hook %s", path) end
  end
  log("[results2] pick trace is on")
end)() end


-- 20 Dec 12:07 (approved): P2 RESULTS EXPERIMENT. The results panel sends one stats message, for the player
-- who owns it (player 1). Right after that send, outside any hook: hand the panel to player 2's controller,
-- clear its BindPlayerState, run its own SetActInformation once, then hand it back and restore
-- BindPlayerState. Expected: a second Request_UpdatePlayerStats FOR seat 2 and her row filled. Nothing here
-- grants XP, loot or gold or touches saves; the saves folder is backed up when each mission starts while
-- this is on. Two local players only. Rollback: RES3_P2_RESULTS = false.
RES3_P2_RESULTS = false   -- 20 Dec 13:21: OFF - re-running BP_Initialize_InGame added a duplicate row and froze the MVP reveal
DA_res3 = DA_res3 or {}
function DA_res3Schedule()
  if not RES3_P2_RESULTS or DA_res3.busy then return end
  if not DA_p2HasHero() then return end
  DA_res3.busy = true            -- once per results screen; cleared when the next mission starts
  ExecuteWithDelay(250, function() ExecuteInGameThread(function()
    local ok, err = pcall(DA_res3Run)
    if not ok then log("[p2results] error: %s", tostring(err)) end
  end) end)
end
function DA_res3Run()
  local w = DA_res2.panel
  if not (w and w:IsValid()) then log("[p2results] skipped: the results panel is gone") return end
  local pcs = DA_localControllers()
  local pc2 = pcs[2]
  if not (pc2 and pc2:IsValid()) then log("[p2results] skipped: no player 2 controller") return end
  local count = 0
  pcall(function() count = w.PLAYERCOUNT end)
  if (tonumber(count) or 0) < 2 then log("[p2results] skipped: panel player count is %s", tostring(count)) return end
  local owner0, bound0
  pcall(function() owner0 = w:GetOwningPlayer() end)
  pcall(function() bound0 = w.BindPlayerState end)
  if not (owner0 and owner0:IsValid()) then log("[p2results] skipped: can't read the panel's owner") return end
  log("[p2results] panel owner %s, bound %s -> running its send step for player 2 (%s)",
      DA_res2Desc(owner0), DA_res2Desc(bound0), DA_res2Desc(pc2))
  local okA, errA = pcall(function() w:SetOwningPlayer(pc2) end)
  local okB, errB = pcall(function() w.BindPlayerState = nil end)
  local cleared = false
  pcall(function() cleared = not w.BindPlayerState:IsValid() end)
  local okC, errC = false, "not run"
  if okA and cleared then
    -- 20 Dec 12:56 (approved): the send is in BP_Initialize_InGame after SetActInformation (12:38 run).
    -- It takes no inputs. Run the whole setup step once as player 2.
    okC, errC = pcall(function() w:BP_Initialize_InGame() end)
  end
  -- always put both back
  local okR1 = pcall(function() w:SetOwningPlayer(owner0) end)
  local okR2 = pcall(function() w.BindPlayerState = bound0 end)
  local ownerNow, boundNow = "?", "?"
  pcall(function() ownerNow = DA_res2Desc(w:GetOwningPlayer()) end)
  pcall(function() boundNow = DA_res2Desc(w.BindPlayerState) end)
  log("[p2results] owner->p2 %s, clear bound %s (cleared=%s), BP_Initialize_InGame %s; restored owner %s (%s), bound %s (%s)",
      okA and "ok" or tostring(errA), okB and "ok" or tostring(errB), tostring(cleared),
      okC and "ran" or tostring(errC), okR1 and "ok" or "FAILED", ownerNow, okR2 and "ok" or "FAILED", boundNow)
end
LoopAsync(1000, function()
  if DA_missionStatus == 6 and DA_res3.lastState ~= 6 then
    DA_res3.busy = false
    if RES3_P2_RESULTS and os.time() - (DA_res3.backupAt or 0) > 600 then
      DA_res3.backupAt = os.time()
      ExecuteInGameThread(function()
        pcall(function()
          local la = os.getenv("LOCALAPPDATA")
          if not la then return end
          local src = la .. "\\CotH\\Saved\\SaveGames"
          local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeResultsTest"
          log("[p2results] backup -> %s (%s)", dst, tostring(DA_copyTree(src, dst)))
        end)
      end)
    end
  end
  DA_res3.lastState = DA_missionStatus
  return false
end)
log("[p2results] player 2 results experiment is on")


-- 20 Dec 13:23 (approved): READ-ONLY LAYOUT DUMP of the stats message. When Request_UpdatePlayerStats is
-- sent (the panel's send for player 1, and the camp reset for player 2 to compare), log its fields'
-- offsets and sizes, then have DASplitView.dll (da_memdump, called directly) hex-dump the message and
-- the memory its pointers lead to, into memdump.txt. Reads only. At most 3 dumps per game session.
-- Rollback: RES4_DUMP = false.
RES4_DUMP = false   -- 20 Dec 13:49: off. UE4SS only gives the address of the type definition, not the message
DA_res4 = DA_res4 or { n = 0 }
function DA_res4ArgText(a)
  local parts = {}
  for i = 1, #a do
    local d = "?"
    pcall(function()
      local v = a[i]:get()
      d = DA_res2Desc(v)
      if type(v) == "userdata" then
        local f = {}
        for _, k in ipairs({ "_Key", "_Name", "_StatName", "_StatType", "_Stat", "_ID", "_Id", "_Value", "_Type", "TagName" }) do
          pcall(function() local fv = v[k]; if fv ~= nil then
            local fd = DA_res2Desc(fv)
            pcall(function() fd = fv:ToString() end)
            table.insert(f, k .. "=" .. fd) end end)
        end
        if #f > 0 then d = d .. " {" .. table.concat(f, " ") .. "}" end
      end
    end)
    table.insert(parts, d)
  end
  return " (" .. table.concat(parts, " | ") .. ")"
end
function DA_res4Fn()
  if DA_res4.fn ~= nil then return DA_res4.fn end
  DA_res4.fn = false
  local path = (DA_modDir .. "\\DASplitView.dll"):gsub("/", "\\")
  local ok, fn, err = pcall(package.loadlib, path, "da_memdump")
  if ok and type(fn) == "function" then DA_res4.fn = fn
  else log("[layout] da_memdump not available (%s) - is the new DASplitView.dll in place?", tostring(err or fn)) end
  return DA_res4.fn
end
function DA_res4Dump(req, forWho)
  if not RES4_DUMP or DA_res4.n >= 3 then return end
  local fromPanel = DA_res2.win ~= nil
  local isSeat2 = forWho:find("(seat 2)", 1, true) ~= nil
  if not (fromPanel or (isSeat2 and DA_res4.n >= 1)) then return end
  local v = req:get()
  local base = DA_res4Address(req)
  local fields = {}
  pcall(function()
    v:GetStruct():ForEachProperty(function(prop)
      local nm, off, sz, cl = "?", "?", "?", "?"
      pcall(function() nm = prop:GetFName():ToString() end)
      pcall(function() off = prop:GetOffset_Internal() end)
      pcall(function() sz = prop:GetSize() end)
      pcall(function() cl = prop:GetClass():GetFName():ToString() end)
      table.insert(fields, string.format("%s %s @%s size %s", cl, nm, tostring(off), tostring(sz)))
    end)
  end)
  -- the inner structs: who it's for, and one stats cell
  pcall(function()
    v._PlayerToUpdate:GetStruct():ForEachProperty(function(prop)
      table.insert(fields, string.format("  _PlayerToUpdate.%s @%s size %s", prop:GetFName():ToString(),
        tostring(prop:GetOffset_Internal()), tostring(prop:GetSize())))
    end)
  end)
  pcall(function()
    local cell = StaticFindObject("/Script/tuqUI.TallyScreenCell") or StaticFindObject("/Script/tuqGameplay.TallyScreenCell")
    if cell and cell:IsValid() then
      cell:ForEachProperty(function(prop)
        table.insert(fields, string.format("  TallyScreenCell.%s (%s) @%s size %s", prop:GetFName():ToString(),
          prop:GetClass():GetFName():ToString(), tostring(prop:GetOffset_Internal()), tostring(prop:GetSize())))
      end)
    else table.insert(fields, "  TallyScreenCell struct not found by name") end
  end)
  DA_res4.n = DA_res4.n + 1
  log("[layout] message FOR %s (%s): base %s", forWho, fromPanel and "panel's send" or "camp reset",
      base and string.format("%x", base) or "unknown")
  for _, f in ipairs(fields) do log("[layout]   %s", f) end
  if not base then return end
  local fn = DA_res4Fn()
  if not fn then return end
  local rf = io.open(DA_modDir .. "/dump_req.txt", "w")
  if not rf then log("[layout] can't write dump_req.txt") return end
  rf:write(string.format("request_%d %x 96\n", DA_res4.n, base))
  rf:close()
  local ok, err = pcall(fn)
  log("[layout] dump %s -> memdump.txt", ok and "written" or ("failed: " .. tostring(err)))
end
log("[layout] stats-message layout dump is on")


-- 20 Dec 13:34: READ-ONLY STATIC LAYOUT. The instance dump got no address (this UE4SS has no
-- GetBaseAddress on struct values). The same layout comes from the game's own type information,
-- available at load: the stats message's fields (offsets, sizes, the set's element struct and its fields)
-- and the "current stats" record that Get_Current returns. Written to layout.txt in the mod folder.
-- Also tries the other ways UE4SS might give the message's address, and logs each error.
function DA_res4Describe(out, prop, indent, depth)
  local nm, cl, off, sz = "?", "?", "?", "?"
  pcall(function() nm = prop:GetFName():ToString() end)
  pcall(function() cl = prop:GetClass():GetFName():ToString() end)
  pcall(function() off = string.format("0x%x", prop:GetOffset_Internal()) end)
  pcall(function() sz = string.format("0x%x", prop:GetSize()) end)
  local extra = ""
  local sub
  if cl == "StructProperty" then
    pcall(function() sub = prop:GetStruct(); extra = " struct " .. sub:GetFName():ToString() end)
  elseif cl == "SetProperty" then
    pcall(function() sub = prop:GetElementProp(); extra = " elements:" end)
  elseif cl == "ArrayProperty" then
    pcall(function() sub = prop:GetInner(); extra = " items:" end)
  elseif cl == "MapProperty" then
    pcall(function() sub = { prop:GetKeyProp(), prop:GetValueProp() }; extra = " key/value:" end)
  elseif cl == "ObjectProperty" or cl == "WeakObjectProperty" then
    pcall(function() extra = " of " .. prop:GetPropertyClass():GetFName():ToString() end)
  elseif cl == "ByteProperty" or cl == "EnumProperty" then
    pcall(function() extra = " enum " .. prop:GetEnum():GetFName():ToString() end)
  end
  table.insert(out, string.format("%s%s %s @%s size %s%s", indent, cl, nm, off, sz, extra))
  if depth <= 0 or not sub then return end
  if cl == "StructProperty" then
    pcall(function() sub:ForEachProperty(function(p2) DA_res4Describe(out, p2, indent .. "    ", depth - 1) end) end)
  elseif cl == "MapProperty" then
    for _, p2 in ipairs(sub) do pcall(DA_res4Describe, out, p2, indent .. "    ", depth - 1) end
  else
    pcall(DA_res4Describe, out, sub, indent .. "    ", depth - 1)
  end
end
function DA_res4Static()
  local out = {}
  for _, path in ipairs({ "/Script/tuqGameplay.Tuq_Gameplay_ECS_PartyManagement_UE:Request_UpdatePlayerStats",
                          "/Script/tuqAnalytics.Tuq_Analytics_ECS_PlayerSession_UE:Get_Current",
                          "/Script/tuqAnalytics.Tuq_Analytics_ECS_PlayerSession_UE:Request_ChangeStat" }) do
    local fn = StaticFindObject(path)
    if fn and fn:IsValid() then
      local psz = "?"
      pcall(function() psz = string.format("0x%x", fn:GetPropertiesSize()) end)
      table.insert(out, "== " .. path .. " (parameters size " .. psz .. ")")
      local ok, err = pcall(function() fn:ForEachProperty(function(prop) DA_res4Describe(out, prop, "  ", 4) end) end)
      if not ok then table.insert(out, "  error: " .. tostring(err)) end
    else table.insert(out, "== " .. path .. ": not found") end
  end
  local f = io.open(DA_modDir .. "/layout.txt", "w")
  if f then f:write(table.concat(out, "\n"), "\n"); f:close() end
  for _, l in ipairs(out) do log("[layout] %s", l) end
end
ExecuteWithDelay(8000, function() ExecuteInGameThread(function()
  if not RESULTS_TRACE then return end
  local ok, err = pcall(DA_res4Static)
  if not ok then log("[layout] static layout error: %s", tostring(err)) end
end) end)

-- the address attempts, with their errors (replaces the silent tries)
function DA_res4Address(req)
  local tries = {
    { "req:get():GetBaseAddress()", function() return req:get():GetBaseAddress() end },
    { "req:GetAddress()", function() return req:GetAddress() end },
    { "req:get():GetAddress()", function() return req:get():GetAddress() end },
    { "req:get():GetPropertyAddress()", function() return req:get():GetPropertyAddress() end },
  }
  for _, t in ipairs(tries) do
    local ok, v = pcall(t[2])
    log("[layout] %s -> %s", t[1], ok and tostring(v) or ("error: " .. tostring(v)))
    if ok and type(v) == "number" and v > 0x10000 then return v end
  end
  pcall(function() log("[layout] the value is %s (%s)", tostring(req:get()), type(req:get())) end)
  return nil
end


-- 20 Dec 13:51 (approved): READ-ONLY NATIVE LOOK AT THE STORED STATS. After the panel's send, player 1's
-- stats sit on player 1's party record (party component's member list), and each player's tracker keeps
-- its stats map. Once per session, 4 s into the results screen: log the party component's and the trackers'
-- fields (offsets), the stat label objects (name + address, to decode the keys), then have DASplitView.dll
-- dump those fields' memory 3 pointer-levels deep into memdump.txt. Reads only. Rollback: RES5_NATIVE_READ = false.
RES5_NATIVE_READ = false   -- 20 Dec 14:20: OFF - second crash (this time before the summary screen)
DA_res5 = DA_res5 or {}
function DA_res5Fields(obj, tag, out, reqs)
  local addr = obj:GetAddress()
  table.insert(out, string.format("== %s %s @%x", tag, obj:GetFullName(), addr))
  local c, guard = obj:GetClass(), 0
  while c and c:IsValid() and guard < 8 do
    local cname = "?"
    pcall(function() cname = c:GetFName():ToString() end)
    table.insert(out, "  class " .. cname .. ":")
    pcall(function()
      c:ForEachProperty(function(p)
        DA_res4Describe(out, p, "    ", 3)
        local cl, off, sz = "?", nil, nil
        pcall(function() cl = p:GetClass():GetFName():ToString() end)
        pcall(function() off = p:GetOffset_Internal() end)
        pcall(function() sz = p:GetSize() end)
        if off and (cl == "ArrayProperty" or cl == "MapProperty" or cl == "SetProperty") then
          table.insert(reqs, string.format("%s.%s %x %d 3", tag, p:GetFName():ToString(), addr + off, math.max(sz or 0x50, 0x10)))
        end
      end)
    end)
    local ok, sup = pcall(function() return c:GetSuperStruct() end)
    if not ok then break end
    c = sup; guard = guard + 1
  end
end
function DA_res5Collect()
  if not RES5_NATIVE_READ or DA_res5.done then return end
  DA_res5.done = true
  local out, reqs = {}, {}
  local pm = FindFirstOf("Tuq_Gameplay_ECS_PartyManagement_UE")
  if pm and pm:IsValid() then
    pcall(DA_res5Fields, pm, "party", out, reqs)
    -- 20 Dec 14:02: the member list is nested: _Params @0x58 > _Party @0x100 > _Players @0x0 (a TArray)
    -- 14:11: that list was empty (all zero), so the real members live in a field reflection doesn't
    -- show. Dump the whole party object (first 0x400 bytes), 2 pointer-levels deep, to find them.
    pcall(function()
      local a = pm:GetAddress()
      table.insert(reqs, string.format("party.obj+000 %x 512 2", a))
      table.insert(reqs, string.format("party.obj+200 %x 512 2", a + 0x200))
    end)
  else table.insert(out, "party component not found") end
  for _, sess in pairs(FindAllOf("Tuq_Analytics_ECS_PlayerSession_UE") or {}) do
    pcall(function()
      if not sess:IsValid() or sess:GetFullName():find("Default__", 1, true) then return end
      local seat = DA_astOwner(sess)
      local tag = (seat:match("seat (%d)") and ("tracker" .. seat:match("seat (%d)"))) or "tracker?"
      DA_res5Fields(sess, tag, out, reqs)
      -- 14:11: UE4SS can't walk the map Get_Current returns. Instead find the stat entry objects themselves:
      -- the tracker's _DefaultStats lists {label, entry class}; each entry object answers Get_ValueAsInt.
      pcall(function()
        local classes = {}
        sess._Params._DefaultStats:ForEach(function(i, e)
          pcall(function()
            local ec = e:get()._EntryClass
            local cn = ec:GetFName():ToString()
            classes[cn] = true
          end)
        end)
        local names = {}
        for cn in pairs(classes) do names[#names + 1] = cn end
        table.insert(out, "  " .. tag .. " entry classes: " .. table.concat(names, ", "))
        DA_res5.entryClasses = DA_res5.entryClasses or {}
        for cn in pairs(classes) do DA_res5.entryClasses[cn] = true end
      end)
    end)
  end
  -- the entry objects of every class the trackers use: owner seat, name, value, and any label field
  pcall(function()
    local perSeat, count = {}, 0
    for cn in pairs(DA_res5.entryClasses or {}) do
      for _, obj in pairs(FindAllOf(cn) or {}) do
        pcall(function()
          if not obj:IsValid() or obj:GetFullName():find("Default__", 1, true) then return end
          count = count + 1
          if count > 200 then return end
          local seat = "?"
          pcall(function() seat = DA_astOwner(obj) end)
          local v, lb = "?", ""
          pcall(function() v = tostring(obj:Get_ValueAsInt()) end)
          for _, k in ipairs({ "_StatLB", "_LB", "_Stat", "StatLB" }) do
            pcall(function() local x = obj[k]; if x and x:IsValid() then lb = " " .. x:GetFName():ToString():gsub("_LB_Tuq_Analytics_Dispatcher_Event$", "") end end)
          end
          local key = seat:match("seat %d") or "no seat"
          perSeat[key] = perSeat[key] or {}
          table.insert(perSeat[key], string.format("%s%s=%s@%x", obj:GetFName():ToString(), lb, v, obj:GetAddress()))
        end)
      end
    end
    for seat, list in pairs(perSeat) do
      table.insert(out, "  entries for " .. seat .. ": " .. table.concat(list, ", "))
      log("[native] entries for %s (%d): %s", seat, #list, table.concat(list, ", "))
    end
    if count == 0 then log("[native] no entry objects found") end
  end)
  -- the stat labels: names and addresses, to read the keys in the dump
  pcall(function()
    for _, lb in pairs(FindAllOf("Tuq_Analytics_Dispatcher_Event_LB") or {}) do
      pcall(function() table.insert(out, string.format("label %x %s", lb:GetAddress(), lb:GetFName():ToString())) end)
    end
  end)
  local f = io.open(DA_modDir .. "/native_layout.txt", "w")
  if f then f:write(table.concat(out, "\n"), "\n"); f:close() end
  log("[native] %d lines written to native_layout.txt, %d memory regions to dump", #out, #reqs)
  local fn = DA_res4Fn()
  if not fn or #reqs == 0 then return end
  local rf = io.open(DA_modDir .. "/dump_req.txt", "w")
  if not rf then return end
  rf:write(table.concat(reqs, "\n"), "\n")
  rf:close()
  local ok, err = pcall(fn)
  log("[native] dump %s -> memdump.txt", ok and "written" or ("failed: " .. tostring(err)))
end
LoopAsync(1000, function()
  if DA_missionStatus == 8 and RES5_NATIVE_READ and not DA_res5.done and not DA_res5.pending then
    DA_res5.pending = true
    ExecuteWithDelay(4000, function() ExecuteInGameThread(function()
      local ok, err = pcall(DA_res5Collect)
      if not ok then log("[native] error: %s", tostring(err)) end
    end) end)
  end
  return false
end)
log("[native] stored-stats read is on")


-- 20 Dec 14:21 (approved): SAFE READ-ONLY NATIVE READ. The 14:11 and 14:20 crashes came from the mod calling
-- into game objects on the results screen (Get_Current, the stat list walk, Get_ValueAsInt). This version
-- makes NO calls into game objects: it only finds them and takes their addresses (FindFirstOf / FindAllOf /
-- GetAddress, all used safely before), then DASplitView.dll reads their memory with ReadProcessMemory
-- (a bad address is logged as unreadable, never a crash). Once per session, 4 s into the results screen.
-- Objects: the party component, each player's tracker and player state. Plus the stat label objects'
-- addresses, to recognise stat keys in the dump. Output: memdump.txt. Rollback: RES6_SAFE_READ = false.
RES6_SAFE_READ = false   -- 20 Dec 14:31: off, done. Trackers and party object hold no stored stats (see doc 22)
DA_res6 = DA_res6 or {}
function DA_res6Collect()
  if not RES6_SAFE_READ or DA_res6.done then return end
  DA_res6.done = true
  local fn = DA_res4Fn()
  if not fn then return end
  local objs = {}
  pcall(function()
    local pm = FindFirstOf("Tuq_Gameplay_ECS_PartyManagement_UE")
    if pm and pm:IsValid() then table.insert(objs, { "party", pm:GetAddress() }) end
  end)
  pcall(function()
    for _, sess in pairs(FindAllOf("Tuq_Analytics_ECS_PlayerSession_UE") or {}) do
      pcall(function()
        if not sess:IsValid() or sess:GetFullName():find("Default__", 1, true) then return end
        local seat = (DA_astOwner(sess) or ""):match("seat (%d)") or "x"
        table.insert(objs, { "tracker" .. seat, sess:GetAddress() })
      end)
    end
  end)
  pcall(function()
    local gs = FindFirstOf("GameStateBase")   -- same lookup the results report uses
    if gs and gs:IsValid() then
      local i = 0
      gs.PlayerArray:ForEach(function(_, e)   -- PlayerArray walk: used every results screen since 19 Dec
        i = i + 1
        pcall(function() table.insert(objs, { "playerstate" .. i, e:get():GetAddress() }) end)
      end)
    end
  end)
  local labels = {}
  pcall(function()
    for _, lb in pairs(FindAllOf("Tuq_Analytics_Dispatcher_Event_LB") or {}) do
      pcall(function() table.insert(labels, string.format("%x=%s", lb:GetAddress(),
        lb:GetFName():ToString():gsub("_LB_Tuq_Analytics_Dispatcher_Event$", ""))) end)
    end
  end)
  local lf = io.open(DA_modDir .. "/memdump.txt", "a")
  if lf then
    lf:write("==== labels: " .. table.concat(labels, ", ") .. "\n")
    for _, o in ipairs(objs) do lf:write(string.format("==== object %s @%x\n", o[1], o[2])) end
    lf:close()
  end
  log("[native2] %d objects, %d labels; dumping", #objs, #labels)
  for _, o in ipairs(objs) do   -- one dump call per object, so each gets its own 400-region budget
    local rf = io.open(DA_modDir .. "/dump_req.txt", "w")
    if rf then
      rf:write(string.format("%s %x 512 2\n%s+200 %x 512 2\n", o[1], o[2], o[1], o[2] + 0x200))
      rf:close()
      local ok, err = pcall(fn)
      log("[native2] %s dump %s", o[1], ok and "written" or ("failed: " .. tostring(err)))
    end
  end
end
LoopAsync(1000, function()
  if DA_missionStatus == 8 and RES6_SAFE_READ and not DA_res6.done and not DA_res6.pending then
    DA_res6.pending = true
    ExecuteWithDelay(4000, function() ExecuteInGameThread(function()
      local ok, err = pcall(DA_res6Collect)
      if not ok then log("[native2] error: %s", tostring(err)) end
    end) end)
  end
  return false
end)
log("[native2] safe native read is on")


-- 20 Dec 14:50: register the enemy creation notice at load (by path; it fires once the class loads), so
-- enemies created while a mission level loads are on the list from the start.
pcall(function()
  if not EB_EVENT_LIST then return end
  DA_eb.monClsPath = "/Game/_Character/Monsters/_Base/Base_BP_Tuq_Character_Monsters_Base.Base_BP_Tuq_Character_Monsters_Base_C"
  DA_eb.notifyKey = DA_eb.monClsPath
  NotifyOnNewObject(DA_eb.monClsPath, function(obj)
    pcall(function()
      local p = DA_pathOf(obj)
      if p and not p:find("Default__", 1, true) then DA_eb.known[p] = true; DA_eb.notifySeen = (DA_eb.notifySeen or 0) + 1 end
    end)
  end)
  log("[enemybars] watching for new enemies from load")
end)


-- 20 Dec 15:01: READ-ONLY REJOIN TRACE (black screen for player 2 after leaving and rejoining in camp).
-- After a couch join or leave, look at that seat at +1 s, +3 s, +6 s and +10 s: its controller, hero,
-- camera view target and camera manager, its local player and screen area, HUD count, and what the mod's
-- own spawn/pick logic thinks (couch pick pending, remembered save, the once-per-level spawn flag).
-- Only reads. Rollback: REJOIN_TRACE = false.
REJOIN_TRACE = false   -- 24 Dec 22:37 clean-up
function DA_rejoinTrace(seat, why)
  if not REJOIN_TRACE then return end
  log("[rejoin] seat %d %s (mission state %s)", seat, why, tostring(DA_missionStatus))
  for _, ms in ipairs({ 1000, 3000, 6000, 10000 }) do
    ExecuteWithDelay(ms, function() ExecuteInGameThread(function()
      pcall(function()
        local pc = DA_localControllers()[seat]
        local parts = {}
        local function add(k, f) local v = "?"; pcall(function() v = f() end); parts[#parts + 1] = k .. "=" .. tostring(v) end
        add("controller", function() return pc and pc:IsValid() and pc:GetFName():ToString() or "none" end)
        if pc and pc:IsValid() then
          add("hero", function() local p = pc.Pawn; return (p and p:IsValid()) and p:GetFName():ToString() or "none" end)
          add("viewTarget", function() local t = pc:GetViewTarget(); return (t and t:IsValid()) and t:GetFName():ToString() or "none" end)
          add("camMgr", function() local c = pc.PlayerCameraManager; return (c and c:IsValid()) and c:GetFName():ToString() or "none" end)
          add("localPlayer", function() local lp = pc.Player; return (lp and lp:IsValid()) and lp:GetFName():ToString() or "none" end)
          add("screen", function()
            local lp = pc.Player
            return string.format("origin %.2f,%.2f size %.2f,%.2f", lp.Origin.X, lp.Origin.Y, lp.Size.X, lp.Size.Y)
          end)
        end
        add("huds", function()
          local n = 0
          for _, w in pairs(DA_findCached and DA_findCached("W_CotH_UI_HUD_C") or {}) do
            pcall(function() if w:IsValid() and not w:GetFullName():find("Default__", 1, true) then n = n + 1 end end)
          end
          return n
        end)
        add("needPick", function() return tostring(couch.needPick and couch.needPick[seat]) end)
        add("pickPending", function() return tostring(DA_couchPickPending) end)
        add("p2Save", function() return tostring(p2CurrentProfile) end)
        add("autoJoin", function() return tostring(AUTO_JOIN) end)
        add("spawnDoneThisLevel", function()
          local p1 = DA_localControllers()[1]
          local n1 = p1 and p1.Pawn and nameOf(p1.Pawn)
          return tostring(autoState and autoState.f5Done and n1 and autoState.f5Done[n1])
        end)
        log("[rejoin] seat %d +%ds: %s", seat, ms // 1000, table.concat(parts, "  "))
      end)
    end) end)
  end
end
log("[rejoin] leave/rejoin trace is on")


-- 20 Dec 15:36: READ-ONLY VERSION FINGERPRINT AND NETWORK CHECK (online across stores, step 0).
-- Writes to fingerprint.txt in the mod folder and the log: the project's name/version/id, the engine's
-- configured net drivers (and fallbacks), the net driver the world is actually using, then (DASplitView.dll,
-- da_fingerprint) the exe's version, build timestamp and size, the ports this game process has open, and
-- the game's own log lines about build and network. Runs 10 s after camp first loads, and 5 s after F8 host.
-- Only reads. Rollback: NET_CHECK = false.
NET_CHECK = false   -- 24 Dec 22:37 clean-up
function DA_netCheck(why)
  if not NET_CHECK then return end
  local lines = { "---- mod side (" .. why .. ")" }
  local function add(k, f) local v = "?"; local ok, e = pcall(function() v = f() end); lines[#lines + 1] = k .. ": " .. tostring(ok and v or ("unreadable: " .. tostring(e))) end
  local gps = StaticFindObject("/Script/EngineSettings.Default__GeneralProjectSettings")
  add("project name", function() return gps.ProjectName:ToString() end)
  add("project version", function() return gps.ProjectVersion:ToString() end)
  add("project id", function() local g = gps.ProjectID; return string.format("%08x-%08x-%08x-%08x", g.A, g.B, g.C, g.D) end)
  add("company", function() return gps.CompanyName:ToString() end)
  add("configured net drivers", function()
    local eng = FindFirstOf("GameEngine")
    local t = {}
    eng.NetDriverDefinitions:ForEach(function(_, e)
      local d = e:get()
      t[#t + 1] = string.format("%s = %s (fallback %s)", d.DefName:ToString(), d.DriverClassName:ToString(), d.DriverClassNameFallback:ToString())
    end)
    return #t > 0 and table.concat(t, "; ") or "none listed"
  end)
  add("driver in use", function()
    local pc = DA_localControllers()[1]
    local nd = pc:GetWorld().NetDriver
    if not (nd and nd:IsValid()) then return "none (not hosting or joined)" end
    return nd:GetClass():GetFName():ToString() .. " (" .. nd:GetFName():ToString() .. ")"
  end)
  add("is server", function()
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    return tostring(ksl:IsServer(DA_localControllers()[1])) .. ", standalone " .. tostring(ksl:IsStandalone(DA_localControllers()[1]))
  end)
  local f = io.open(DA_modDir .. "/fingerprint.txt", "a")
  if f then f:write(table.concat(lines, "\n"), "\n"); f:close() end
  for _, l in ipairs(lines) do log("[netcheck] %s", l) end
  local okL, fn = pcall(package.loadlib, (DA_modDir .. "\\DASplitView.dll"):gsub("/", "\\"), "da_fingerprint")
  if okL and type(fn) == "function" then
    local ok, err = pcall(fn)
    log("[netcheck] native fingerprint %s -> fingerprint.txt", ok and "written" or ("failed: " .. tostring(err)))
  else
    log("[netcheck] native fingerprint not available - is the new DASplitView.dll in place?")
  end
end
LoopAsync(2000, function()
  if NET_CHECK and not DA_netChecked and (DA_missionStatus == 1) then
    DA_netChecked = true
    ExecuteWithDelay(10000, function() ExecuteInGameThread(function() pcall(DA_netCheck, "camp, 10 s after load") end) end)
  end
  return false
end)
log("[netcheck] version fingerprint and network check is on")


-- 20 Dec 20:59: READ-ONLY "IS JOINING ALLOWED?" CHECK. A LAN join gets through the engine's opening
-- handshake, then the host goes silent (pktmon capture). The game's TuqNet manager has Set_IsJoiningAllowed,
-- never called in a hosting session. List the manager's join/session-related functions and fields, and
-- call only its no-input getters (Get_*/Is*/Can* with "Join", "Session", "Allow" or "Host" in the name).
-- Nothing is set. Runs 5 s after F8. Rollback: JOIN_CHECK = false.
JOIN_CHECK = false   -- 24 Dec 22:37 clean-up
function DA_joinCheck(why)
  if not JOIN_CHECK then return end
  local nm = FindFirstOf("Tuq_Net_Manager_UE")
  if not (nm and nm:IsValid()) then log("[joincheck] TuqNet manager not found") return end
  log("[joincheck] ---- %s: %s", why, nm:GetFullName())
  local function interesting(n)
    local l = n:lower()
    return l:find("join") or l:find("session") or l:find("allow") or l:find("host") or l:find("invite") or l:find("private") or l:find("public")
  end
  pcall(function()
    local c = nm:GetClass()
    c:ForEachFunction(function(fn)
      local fname = fn:GetFName():ToString()
      if not interesting(fname) then return end
      local nparams = 0
      pcall(function() fn:ForEachProperty(function() nparams = nparams + 1 end) end)
      local getter = (fname:match("^Get_") or fname:match("^Get") or fname:match("^Is") or fname:match("^Can") or fname:match("^Has"))
      if getter and nparams <= 1 then
        local ok, v = pcall(function() return nm[fname](nm) end)
        local d = "?"
        pcall(function() d = tostring(v); if type(v) == "userdata" then d = DA_res2Desc(v) end end)
        log("[joincheck]   %s() -> %s", fname, ok and d or ("error: " .. tostring(v)))
      else
        log("[joincheck]   function %s (%d params)", fname, nparams)
      end
    end)
  end)
  pcall(function()
    nm:GetClass():ForEachProperty(function(prop)
      local pn = prop:GetFName():ToString()
      if not interesting(pn) then return end
      local d = "?"
      pcall(function() local v = nm[pn]; d = type(v) == "userdata" and DA_res2Desc(v) or tostring(v) end)
      log("[joincheck]   field %s = %s", pn, d)
    end)
  end)
end
log("[joincheck] join-allowed check is on (runs 5 s after F8)")

-- 24 Dec 15:31 (approved: read-only XP probe). PC2 gave its hero only "Act Completed" (55 of 77): its
-- results screen showed Monsters Defeated 0 and Quick Join Bonus 0 for both heroes. The XP panel
-- (w_Panel_Tally_Progression_XP_v2) works these out itself: CalculateMonstersKilled (Get_MonsterKilled,
-- analytics Get_Current, GetAllActorsOfClass) and CalculateQuickJoinXP (HasMultiplayerSession,
-- GetQuickJoinBonus, Get_PartyMember). This logs, on both PCs, WHEN each step runs (and the mission state),
-- the panel's own numbers after each step, whether the game thinks it is in a multiplayer session, and
-- writes the steps' inner calls with their types to xp_reflection.txt. It never calls a Request_ function
-- and never changes XP. Rollback: XP_PROBE = false.
XP_PROBE = false   -- 24 Dec 22:37 clean-up
DA_xpp = DA_xpp or { hooked = {}, lines = 0 }
DA_XPP_STEPS = { CalculateMonstersKilled = true, CalculateQuickJoinXP = true, CalculateDifficultyXP = true,
  CalculateOptionalObjectives = true, CalculateXPLevels = true, SetInitialProgression = true, SetupXP = true,
  GiveXp = true, StartPanel = true, BP_BindToActor = true, BP_Initialize_InGame = true }
DA_XPP_SIMPLE = { IntProperty = true, FloatProperty = true, BoolProperty = true, ByteProperty = true,
  StrProperty = true, NameProperty = true, TextProperty = true }
function DA_xppLog(fmt, ...)
  if DA_xpp.lines > 400 then return end
  DA_xpp.lines = DA_xpp.lines + 1
  log("[xpprobe] " .. fmt, ...)
end
function DA_xppVars(w, tag)
  local parts = {}
  pcall(function()
    w:GetClass():ForEachProperty(function(prop)
      local pcn = prop:GetClass():GetFName():ToString()
      if DA_XPP_SIMPLE[pcn] and #parts < 50 then
        local n = prop:GetFName():ToString()
        if n ~= "UberGraphFrame" then
          local v = "?"
          pcall(function() local x = w[n]; v = tostring(x); pcall(function() if type(x) == "userdata" and x.ToString then v = x:ToString() end end) end)
          if v ~= "0" and v ~= "false" and v ~= "" and v ~= "0.0" then parts[#parts + 1] = n .. "=" .. v end
        end
      end
    end)
  end)
  -- the score rows' shown numbers (Monsters Defeated, Quick Join)
  for _, row in ipairs({ "W_Panel_Score_C_EnemiesKilled", "W_Panel_Score_C_QuickJoin", "W_Panel_Score_Mission" }) do
    pcall(function()
      local r = w[row]
      if not DA_valid(r) then return end
      local texts = {}
      r:GetClass():ForEachProperty(function(prop)
        if prop:GetClass():GetFName():ToString() == "ObjectProperty" then
          pcall(function()
            local tb = r[prop:GetFName():ToString()]
            if DA_valid(tb) and tb.GetText then
              local t = tb:GetText():ToString()
              if t ~= "" then texts[#texts + 1] = t end
            end
          end)
        end
      end)
      parts[#parts + 1] = row:gsub("W_Panel_Score_C_", ""):gsub("W_Panel_Score_", "") .. "=[" .. table.concat(texts, "|") .. "]"
    end)
  end
  DA_xppLog("  %s vars: %s", tag, table.concat(parts, " "):sub(1, 1400))
end
function DA_xppSession(tag)
  local h = StaticFindObject("/Script/CotH.Default__ArctosHelperLib")
  local mp, net = "?", "?"
  pcall(function() mp = tostring(h:HasMultiplayerSession()) end)
  pcall(function() net = tostring(h:IsNetworkingEnabled()) end)
  DA_xppLog("%s: HasMultiplayerSession=%s IsNetworkingEnabled=%s (%s)", tag, mp, net, DA_xpWhere and DA_xpWhere() or "?")
end
function DA_xppReflect(cls)
  local f = io.open(DA_modDir .. "/xp_reflection.txt", "w")
  if not f then return end
  f:write("== " .. cls:GetFullName() .. "\n")
  pcall(function()
    cls:ForEachFunction(function(fn)
      local fname = fn:GetFName():ToString()
      if not DA_XPP_STEPS[fname] then return end
      f:write("  " .. fname .. ":\n")
      pcall(function()
        fn:ForEachProperty(function(p)
          local pn, pc, extra = p:GetFName():ToString(), p:GetClass():GetFName():ToString(), ""
          pcall(function() local c = p:GetPropertyClass(); if c and c:IsValid() then extra = " -> " .. c:GetFName():ToString() end end)
          pcall(function() local s = p:GetStruct(); if s and s:IsValid() then extra = " -> " .. s:GetFName():ToString() end end)
          f:write("      " .. pn .. " : " .. pc .. extra .. "\n")
        end)
      end)
    end)
  end)
  f:close()
  DA_xppLog("wrote xp_reflection.txt")
end
function DA_xppHook(cls)
  local key = cls:GetFName():ToString() .. "@" .. tostring(cls:GetAddress())
  if DA_xpp.hooked[key] then return 1 end
  local n = 0
  cls:ForEachFunction(function(fn)
    local fname = fn:GetFName():ToString()
    if not DA_XPP_STEPS[fname] then return end
    local path = cls:GetFullName():gsub("^%S+%s+", "") .. ":" .. fname
    local ok = pcall(RegisterHook, path, function(ctx)
      if not XP_PROBE then return end
      DA_xppLog("> %s (%s)", fname, DA_xpWhere and DA_xpWhere() or "?")
    end, function(ctx)
      if not XP_PROBE then return end
      local w; pcall(function() w = ctx:get() end)
      if DA_valid(w) and (fname:find("^Calculate") or fname == "GiveXp" or fname == "SetupXP") then pcall(DA_xppVars, w, "after " .. fname) end
    end)
    if ok then n = n + 1 end
  end)
  if n > 0 then DA_xpp.hooked[key] = true; DA_xppLog("watching %d steps of the XP panel", n) end
  -- 24 Dec 20:44: the reflection file write crashed both games when it ran on the half-built panel
  -- class (0 functions, inside the creation callback). Reflection is off; it is not needed.
  return n
end
XP_PROBE_STEPS = false   -- 24 Dec 21:04: the step trace answered its question; the session check stays
pcall(function()
  NotifyOnNewObject("/Game/_UI/Widgets/PANELS/Tally/w_Panel_Tally_Progression_XP_v2.w_Panel_Tally_Progression_XP_v2_C", function(obj)
    if not (XP_PROBE and XP_PROBE_STEPS) then return end
    -- 24 Dec 20:44: do NOTHING inside the creation callback (the object is half built there - the 15:31
    -- version crashed both games at this point). Note it and hook the class a moment later, from the
    -- game thread, once the class has its functions (tries every 100 ms, up to 3 s).
    local name = "?"
    pcall(function() name = obj:GetFName():ToString() end)
    DA_xpp.lines = 0
    DA_xppLog("XP panel created: %s", name)
    local tries = 0
    local function attempt()
      tries = tries + 1
      ExecuteWithDelay(100, function() ExecuteInGameThread(function()
        local n = 0
        pcall(function()
          local cls = StaticFindObject("/Game/_UI/Widgets/PANELS/Tally/w_Panel_Tally_Progression_XP_v2.w_Panel_Tally_Progression_XP_v2_C")
          if cls and cls:IsValid() then n = DA_xppHook(cls) or 0 end
        end)
        if n == 0 and tries < 30 then attempt() end
      end) end)
    end
    attempt()
  end)
end)
-- the session flag at each mission state change during and after the mission
DA_xpp.lastSt = nil
LoopAsync(1000, function()
  if not XP_PROBE then return false end
  ExecuteInGameThread(function()
    local st = DA_missionStatus
    if st ~= DA_xpp.lastSt then
      DA_xpp.lastSt = st
      if st and st >= 3 then pcall(DA_xppSession, "mission state " .. tostring(st)) end
    end
  end)
  return false
end)


-- 24 Dec 21:04 (approved): XP TOP-UP for a joined PC. Each PC's own results screen gives its own hero XP.
-- On a joined PC the game thinks there is no multiplayer session (no Quick Join Bonus) and has no monster
-- kill count (kills are counted on the host), so it gives only part of the XP (21:01: host 75, joined 56).
-- The host's results screen works out the full figure, and every hero in the party gets the same rows.
--   Host: remembers the XP its results screen gave (first grant of that results screen) and the act name,
--         and puts it in its camp announcement for 15 minutes: "|xp=STAMP~TOTAL~ACT".
--   Joined PC: remembers what its own results screen gave. Back in camp it looks for its host's
--         announcement (+10, +30, +60, +120 s) and gives its OWN hero only the difference, once, with the
--         game's own Request_GainXP. Refuses: another host, another act, results more than 5 minutes
--         apart, a difference below 1 or above 1000 or above the host's total, a host figure already
--         used (xp_topup_used.txt), its own hero not found. Every decision is logged ([xptopup]) and
--         every top-up is added to xp_topup_log.txt.
-- Rollback: XP_TOPUP = false.
XP_TOPUP = true
DA_XPT_MAX = 1000
function DA_xptLog(fmt, ...) log("[xptopup] " .. fmt, ...) end
-- 24 Dec 21:23: PC2 read 'ACT' - the design-time placeholder of a TXT_ActName that isn't the live one.
-- Only a visible, live (/Engine/Transient) TXT_ActName counts, and 'ACT' never does.
function DA_xpActName()
  local act = ""
  for _, tb in pairs(FindAllOf("TextBlock") or {}) do
    pcall(function()
      if act == "" and tb:GetFName():ToString() == "TXT_ActName"
         and tb:GetFullName():find("/Engine/Transient", 1, true) and tb:IsVisible() then
        local t = tb:GetText():ToString()
        if t ~= "" and t:upper() ~= "ACT" then act = t end
      end
    end)
    if act ~= "" then break end
  end
  return (act:gsub("[^%w ']", ""):sub(1, 40))
end
function DA_xptRealAct(a) return a and a ~= "" and a:upper() ~= "ACT" end
function DA_xpTopupRecord(amt, askedBy)
  if not XP_TOPUP or not amt then return end
  if not tostring(askedBy):find("Tally", 1, true) then return end          -- only the results screen's grant
  if DA_missionStatus ~= 7 and DA_missionStatus ~= 8 then return end
  local now = os.time()
  if DA_isJoined() then
    if DA_xpJoinRec and now - DA_xpJoinRec.t < 60 then return end          -- first grant of this results screen
    DA_xpJoinRec = { amount = amt, t = now, act = "", done = false }
    DA_xptLog("this PC's results screen gave its hero %d XP - will compare with the host back in camp", amt)
    ExecuteWithDelay(3000, function() ExecuteInGameThread(function()
      pcall(function() DA_xpJoinRec.act = DA_xpActName() end)
      DA_xptLog("  act: '%s'", tostring(DA_xpJoinRec.act))
    end) end)
  else
    if DA_xpHostRec and now - DA_xpHostRec.stamp < 60 then return end
    DA_xpHostRec = { total = amt, stamp = now, act = "" }
    DA_xptLog("host results screen gave %d XP - offering it to joined PCs in the camp announcement", amt)
    ExecuteWithDelay(3000, function() ExecuteInGameThread(function()
      pcall(function() DA_xpHostRec.act = DA_xpActName() end)
      DA_xptLog("  act: '%s'", tostring(DA_xpHostRec.act))
    end) end)
  end
end
function DA_xptUsed(key)
  local f = io.open(DA_modDir .. "/xp_topup_used.txt", "r")
  if not f then return false end
  local used = false
  for line in f:lines() do if line == key then used = true end end
  f:close()
  return used
end
function DA_xptOwnHero()
  local pc = firstLocalPC()
  local pawnName
  pcall(function() pawnName = pc.Pawn:GetFullName() end)
  if not pawnName then return nil, pc end
  for _, c in pairs(FindAllOf("Tuq_Character_ECS_CharacterAttributes_UE") or {}) do
    local hit = false
    pcall(function()
      if c:GetFullName():find("Default__", 1, true) then return end
      local o, d = c, 0
      while o and o:IsValid() and d < 8 do
        if o:GetFullName() == pawnName then hit = true; break end
        local ow; pcall(function() ow = o:GetOwner() end)
        if ow and ow:IsValid() and ow:GetFullName() == pawnName then hit = true; break end
        o = o:GetOuter(); d = d + 1
      end
    end)
    if hit then return c, pc end
  end
  return nil, pc
end
function DA_xptTry(attempt)
  local r = DA_xpJoinRec
  if not (XP_TOPUP and r and not r.done) then return end
  if DA_missionStatus ~= 1 or not DA_isJoined() then return end
  local hostIp = tostring(readAddress()):match("^(%d+%.%d+%.%d+%.%d+)")
  DA_lanDiscover(function(list)
    ExecuteInGameThread(function()
      if r.done then return end
      local found, offers = nil, 0
      for _, h in ipairs(list or {}) do
        local st, tot, act = tostring(h.raw or ""):match("|xp=(%d+)~(%d+)~([^|]*)")
        if st then
          offers = offers + 1
          if (hostIp and h.ip == hostIp) or (not hostIp) then found = { ip = h.ip, stamp = tonumber(st), total = tonumber(tot), act = act } end
        end
      end
      if not found then
        if not hostIp and offers > 1 then DA_xptLog("attempt %d: %d hosts offer XP and this PC's host address isn't an IP - not guessing", attempt, offers)
        else DA_xptLog("attempt %d: no XP figure from the host (%s) yet (%d offer(s) seen)", attempt, tostring(hostIp), offers) end
        return
      end
      local key = found.ip .. "/" .. found.stamp
      local missing = found.total - r.amount
      local why
      if DA_xptUsed(key) then why = "that host figure was already used"
      elseif DA_xptRealAct(r.act) and DA_xptRealAct(found.act) and r.act ~= found.act then why = string.format("different act (host '%s', this PC '%s')", found.act, r.act)
      elseif math.abs(found.stamp - r.t) > 300 then why = string.format("results %d s apart (host %d, this PC %d)", math.abs(found.stamp - r.t), found.stamp, r.t)
      elseif missing < 1 then why = string.format("nothing missing (host %d, this PC %d)", found.total, r.amount)
      elseif missing > DA_XPT_MAX or missing > found.total then why = string.format("difference %d is too large (host %d, this PC %d)", missing, found.total, r.amount) end
      if why then
        DA_xptLog("no top-up: %s", why)
        r.done = true
        return
      end
      local comp, pc = DA_xptOwnHero()
      if not comp then DA_xptLog("attempt %d: this PC's own hero not found - will try again", attempt); return end
      local hero, before = DA_xpHeroOf(comp), DA_xpProg(comp)
      r.done = true   -- never twice, even if the call below fails
      local fu = io.open(DA_modDir .. "/xp_topup_used.txt", "a"); if fu then fu:write(key .. "\n"); fu:close() end
      local ok, err = pcall(function() comp:Request_GainXP({ _ExperienceGained = missing }, pc) end)
      DA_xptLog("host gave %d, this PC's results screen gave %d -> topping up %s by %d XP: %s (before: %s)",
        found.total, r.amount, hero, missing, ok and "ok" or ("FAILED " .. tostring(err)), before)
      local fl = io.open(DA_modDir .. "/xp_topup_log.txt", "a")
      if fl then
        fl:write(string.format("%s act='%s' host=%s host_total=%d this_pc=%d topup=%d %s\n", os.date("%Y-%m-%d %H:%M:%S"),
          tostring(found.act), found.ip, found.total, r.amount, missing, ok and "ok" or ("FAILED " .. tostring(err))))
        fl:close()
      end
      ExecuteWithDelay(1000, function() ExecuteInGameThread(function()
        if DA_valid(comp) then DA_xptLog("  after: %s %s", hero, DA_xpProg(comp)) end
      end) end)
    end)
  end, true)
end
DA_xpt = { lastSt = nil }
LoopAsync(1000, function()
  if not XP_TOPUP then return false end
  ExecuteInGameThread(function()
    local st = DA_missionStatus
    if st ~= DA_xpt.lastSt then
      DA_xpt.lastSt = st
      if st == 1 and DA_xpJoinRec and not DA_xpJoinRec.done then
        pcall(DA_isJoined)
        DA_xptLog("back in camp with a results screen to compare - checking the host's figure at +10, +30, +60, +120 s")
        for i, d in ipairs({ 10000, 30000, 60000, 120000 }) do
          ExecuteWithDelay(d, function() ExecuteInGameThread(function() pcall(DA_xptTry, i) end) end)
        end
      end
    end
  end)
  return false
end)

-- 24 Dec 21:41 (approved: spawn players 3 and 4 just to lay out the HUDs). TEST ONLY.
--   Ctrl+Shift+F11 = add test players up to 4 local players (in camp, on the host/solo PC only), then fit
--                    every HUD to its seat's area (DA_layout: 3 = one on top + two below, 4 = 2x2) and log it.
--   Ctrl+Shift+F12 = take the test players off again (only the ones this key added).
-- Test players never pick a save, so the mod never saves them (DA_seatSavePlan refuses a seat without a
-- picked profile). They have no controller. Rollback: HUD_TEST_KEYS = false.
HUD_TEST_KEYS = false   -- release build: test keys off
HUD_TEST_SPAWN = true   -- 24 Dec 22:07: give test players heroes with the game's spawn step
DA_hudTest = DA_hudTest or { seats = {} }
-- 24 Dec 22:01: test hotkeys are switched off for players (DEBUG_KEYS = false) - only keys listed in
-- DA_PLAYER_KEYS are registered. Let the HUD test keys through while HUD_TEST_KEYS is on.
function DA_hudTestAllowKeys()
  if not HUD_TEST_KEYS then return end
  for _, k in ipairs({ Key.THREE, Key.FOUR, Key.FIVE, Key.F11, Key.F12 }) do
    local m = { tostring(ModifierKey.CONTROL), tostring(ModifierKey.SHIFT) }
    table.sort(m)
    DA_PLAYER_KEYS[tostring(k) .. "|" .. table.concat(m, ",")] = "HUD layout test (temporary)"
  end
end
DA_hudTestAllowKeys()
function DA_hudTestAdd(upTo)
  if not HUD_TEST_KEYS then return end
  upTo = upTo or DA_MAX_LOCAL
  if DA_missionStatus ~= 1 then log("[hudtest] only in camp (mission state is %s)", tostring(DA_missionStatus)); return end
  if DA_isJoined() then log("[hudtest] not on a joined PC - do this on the host or a solo game"); return end
  local pcs = DA_localControllers()
  local p1 = pcs[1]
  if not p1 then log("[hudtest] player 1 not found"); return end
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local added = {}
  for seat = 2, upTo do
    if not pcs[seat] then
      local created, ok, err
      ok, err = pcall(function() created = gs:CreatePlayer(p1, seat - 1, true) end)
      local cn = "nil"
      pcall(function() if created and created:IsValid() then cn = created:GetFName():ToString() end end)
      log("[hudtest] added test player %d -> %s (%s)", seat, ok and "ok" or tostring(err), cn)
      if ok then DA_hudTest.seats[seat] = true; added[#added + 1] = seat end
    end
  end
  if #added == 0 then log("[hudtest] already %d players - nothing to add", upTo) end
  -- 24 Dec 22:07 (approved, test only): the test players had no hero (a hero is made after a save is
  -- picked). Run the game's own "spawn the party's heroes" step (as the rehost fix does) and see what it
  -- gives them. Logs player 1's and 2's heroes before and after, in case it replaces them.
  if #added > 0 and HUD_TEST_SPAWN then
    local before = {}
    for s5, pc5 in pairs(DA_localControllers()) do pcall(function() before[s5] = pc5.Pawn:GetFullName() end) end
    ExecuteWithDelay(1500, function() ExecuteInGameThread(function()
      local comp = liveLocalPlayerComp()
      if not comp then log("[hudtest] spawn heroes: player component not found"); return end
      local ok, err = pcall(function() comp:Request_SpawnAllMemberPawns({}, p1) end)
      log("[hudtest] spawn the party's heroes -> %s", ok and "requested" or tostring(err))
      ExecuteWithDelay(2000, function() ExecuteInGameThread(function()
        for s6, pc6 in pairs(DA_localControllers()) do
          local now = "none"
          pcall(function() now = pc6.Pawn:GetFullName() end)
          log("[hudtest]   seat %d hero %s%s", s6, now:match("[^.]+$") or now,
            before[s6] and (before[s6] == now and " (same as before)" or " (REPLACED)") or "")
        end
      end) end)
    end) end)
  end
  ExecuteWithDelay(6000, function() ExecuteInGameThread(function()
    local n = 0
    for s, pc in pairs(DA_localControllers()) do
      n = math.max(n, s)
      local pawn = "none"
      pcall(function() if pc.Pawn and pc.Pawn:IsValid() then pawn = pc.Pawn:GetClass():GetFName():ToString() end end)
      log("[hudtest] seat %d: hero %s", s, pawn)
    end
    log("[hudtest] %d local players - fitting the HUDs", n)
    local ok, err = pcall(fitHuds)
    if not ok then log("[hudtest] fit error: %s", tostring(err)) end
  end) end)
end
function DA_hudTestRemove()
  if not HUD_TEST_KEYS then return end
  local pcs = DA_localControllers()
  local gs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
  for seat = DA_MAX_LOCAL, 2, -1 do
    -- 24 Dec 22:08: a Ctrl+R reload forgets which seats this key added, so also take any seat 3-4 that
    -- never picked a save (only test players are like that).
    local isTest = DA_hudTest.seats[seat]
    if not isTest and seat >= 3 then local okp, prof = pcall(DA_seatProfile, seat); isTest = okp and not prof end
    if isTest and pcs[seat] then
      local ok, err = pcall(function() gs:RemovePlayer(pcs[seat], true) end)
      log("[hudtest] removed test player %d -> %s", seat, ok and "ok" or tostring(err))
    end
    DA_hudTest.seats[seat] = nil
  end
  ExecuteWithDelay(2000, function() ExecuteInGameThread(function() pcall(fitHuds) end) end)
end
RegisterKeyBind(Key.F11, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  log("Ctrl+Shift+F11 pressed: add test players for the HUD layout")
  ExecuteInGameThread(function() local ok, e = pcall(DA_hudTestAdd); if not ok then log("[hudtest] error: %s", tostring(e)) end end)
end)
RegisterKeyBind(Key.F12, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  log("Ctrl+Shift+F12 pressed: remove the test players")
  ExecuteInGameThread(function() local ok, e = pcall(DA_hudTestRemove); if not ok then log("[hudtest] error: %s", tostring(e)) end end)
end)

-- 24 Dec 21:58: Ctrl+Shift+F11 never reached the game on PC1 (no log line) - something on the PC takes
-- that key. Number keys instead: Ctrl+Shift+3 = up to 3 players, Ctrl+Shift+4 = up to 4,
-- Ctrl+Shift+5 = remove the test players.
function DA_hudTestKey(n)
  log("Ctrl+Shift+%d pressed: add test players up to %d", n, n)
  ExecuteInGameThread(function() local ok, e = pcall(DA_hudTestAdd, n); if not ok then log("[hudtest] error: %s", tostring(e)) end end)
end
RegisterKeyBind(Key.THREE, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function() DA_hudTestKey(3) end)
RegisterKeyBind(Key.FOUR, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function() DA_hudTestKey(4) end)
RegisterKeyBind(Key.FIVE, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
  log("Ctrl+Shift+5 pressed: remove the test players")
  ExecuteInGameThread(function() local ok, e = pcall(DA_hudTestRemove); if not ok then log("[hudtest] error: %s", tostring(e)) end end)
end)
log("[hudtest] HUD test keys: Ctrl+Shift+3 = 3 players, Ctrl+Shift+4 = 4 players, Ctrl+Shift+5 = remove test players (camp only)")

-- 24 Dec 22:21: the bridge reads this PC's mod version from mod_version.txt (see DATOOLS_VERSION)
pcall(function()
  local f = io.open(DA_modDir .. "/mod_version.txt", "w")
  if f then f:write((VERSION_CHECK and DATOOLS_VERSION or "") .. "\n"); f:close() end
  log("[version] DATools %s%s", DATOOLS_VERSION, VERSION_CHECK and "" or " (version check off)")
end)

-- 24 Dec 22:37 (approved clean-up): the XP top-up used to hear XP grants through the XP audit's hook. The
-- audit is off now, so the top-up has its own small hook (records the results screen's grant only).
function DA_xptHook()
  if DA_xptHooked then return end
  DA_xptHooked = true
  local ok, err = pcall(RegisterHook, "/Script/tuqCharacter.Tuq_Character_ECS_CharacterAttributes_UE:Request_GainXP", function(ctx, req, cx)
    if not XP_TOPUP or XP_AUDIT then return end   -- with the audit on, its hook already records it
    local amt, who
    pcall(function() amt = tonumber(tostring(req:get()._ExperienceGained)) end)
    pcall(function() who = cx:get():GetFName():ToString() end)
    pcall(DA_xpTopupRecord, amt, who or "?")
  end)
  log("[xptopup] XP grant hook -> %s", ok and "on" or tostring(err))
end
if XP_TOPUP then
  ExecuteWithDelay(8000, function() ExecuteInGameThread(function() pcall(DA_xptHook) end) end)
end

-- 24 Dec 23:04 (approved): MAIN MENU NOTICE. Without the old server addresses in Engine.ini the game shows
-- "Dark Alliance servers were shut down ... Offline single player remains available" on the main menu.
-- Replace that text with news that multiplayer is back, so players also see at a glance that DATools is
-- running. Only the text of that one box changes. Rollback: MENU_NEWS = false.
MENU_NEWS = true
DA_NEWS_TEXT = "MULTIPLAYER IS BACK!\nDATools %s is running - online co-op with game codes, home-network play and couch co-op."
DA_news = DA_news or { misses = 0 }
-- 30 Dec 00:55 (approved, Steam Deck host never created a session): at startup, check that the Engine.ini the
-- game reads has DATools' online settings. Without them the game refuses to host. Only reads the file (the
-- game rewrites Engine.ini on exit, so the mod never edits it). If they're missing: logged, and the main menu
-- notice says to run the installer again. Rollback: INI_CHECK = false.
INI_CHECK = true
DA_INI_NEEDED = { "tuqnet.ServersOutOfService=0", "tuqnet.UseKeyService=0",
  -- 30 Dec 02:15: hosting needs these two as well (without them the session is created but the game never
  -- opens to other players: "HOSTING ON YOUR NETWORK" forever, no code). PC1 had them; the installer didn't.
  "OSS.SteamInitServerOnClient=1", "bInitServerOnClient=true",
  -- 30 Dec 02:25 (confirmed on PC2): the game must look for its online service on this PC (nothing answers,
  -- which it accepts) instead of the shut-down official servers, or it refuses to create a session at all.
  'ServiceAddress="http://127.0.0.1:8080/api"' }
function DA_iniCheck()
  local la = os.getenv("LOCALAPPDATA")
  local cands = {}
  if la then cands[#cands + 1] = la .. "\\CotH\\Saved\\Config\\WindowsNoEditor\\Engine.ini" end
  cands[#cands + 1] = DA_modDir .. "/../../../../../Saved/Config/WindowsNoEditor/Engine.ini"   -- game folder's own Saved (rare)
  local found, missing = nil, {}
  for i, path in ipairs(cands) do
    local f = io.open(path, "r")
    if f then
      local body = (f:read("a") or ""):lower():gsub("[ \t]", "")
      f:close()
      if i == 1 or not found then
        found = path
        missing = {}
        for _, need in ipairs(DA_INI_NEEDED) do
          if not body:find(need:lower(), 1, true) then missing[#missing + 1] = need end
        end
      end
      log("[ini] %s found%s", path, i == 1 and " (the one the game uses)" or "")
    else
      log("[ini] %s not found", path)
    end
  end
  if not found then
    DA_iniProblem = "no Engine.ini found"
  elseif #missing > 0 then
    DA_iniProblem = "Engine.ini is missing " .. table.concat(missing, ", ")
  end
  log("[ini] online settings: %s", DA_iniProblem or "ok")
end
if INI_CHECK then pcall(DA_iniCheck) end
function DA_newsText()
  local t = string.format(DA_NEWS_TEXT, DATOOLS_VERSION or "")
  if INI_CHECK and DA_iniProblem then
    t = t .. "\nSETUP INCOMPLETE - hosting won't work (" .. DA_iniProblem .. "). Close the game and run the DATools installer again."
  end
  if DA_update and DA_update.newer then
    t = t .. string.format("\nNEW VERSION %s AVAILABLE - github.com/Cambotz/Dark-Alliance-Resurrection", DA_update.newer)
  end
  return t
end
function DA_newsTick(force)
  if not MENU_NEWS then return end
  local st = DA_missionStatus
  if st ~= nil and st ~= 0 then DA_news.wasAway = true; return end
  -- 24 Dec 23:54: the 6 tries were used up while the game was still loading (the box comes later), so the
  -- notice never changed. Now: back at the menu = a fresh set of tries, up to 2 minutes of looking.
  if DA_news.wasAway then DA_news.wasAway = false; DA_news.misses = 0; DA_news.tb = nil end
  if DA_valid(DA_news.tb) then          -- already found: keep our text there (the game may set it again)
    local t = ""
    pcall(function() t = DA_news.tb:GetText():ToString() end)
    if t ~= DA_newsText() then pcall(function() DA_news.tb:SetText(FText(DA_newsText())) end) end
    return
  end
  if (DA_news.misses or 0) >= 24 then return end          -- no such box on this menu visit (2 minutes)
  if not force and os.clock() - (DA_news.lastSearch or 0) < 5 then return end
  DA_news.lastSearch = os.clock()
  local hit
  -- 29 Dec: look in the main menu's message panel first (W_Panel_DLC_Message - where the notice lives),
  -- whatever its words: the English match missed on PC2 today and in other languages, and scanning every
  -- text on screen took ~100 ms each time (a stutter every 6 s on the menu).
  pcall(function()
    for _, panel in pairs(FindAllOf("W_Panel_DLC_Message_C") or {}) do
      if DA_valid(panel) and not panel:GetFullName():find("Default__", 1, true) then
        local tb
        pcall(function() tb = panel.WidgetTree:FindWidget(FName("TextBlock_99")) end)
        if DA_valid(tb) then
          local t = ""
          pcall(function() t = tb:GetText():ToString() end)
          if t:gsub("%s", "") ~= "" then
            if not DA_news.origLogged then DA_news.origLogged = true; log("[news] the menu message said: %s", t:sub(1, 200)) end
            hit = tb; return
          end
        end
      end
    end
  end)
  if not hit and (DA_news.misses or 0) % 4 == 3 then      -- the old way, now and then, in case the panel changes
    for _, tb in pairs(FindAllOf("TextBlock") or {}) do
      local t = ""
      pcall(function() t = tb:GetText():ToString() end)
      if t:lower():find("servers were shut down", 1, true) then hit = tb; break end
    end
  end
  if not hit then DA_news.misses = (DA_news.misses or 0) + 1; return end
  local ok = pcall(function() hit:SetText(FText(DA_newsText())) end)
  DA_news.tb = hit
  local nm = "?"; pcall(function() nm = hit:GetFullName() end)
  log("[news] main menu notice replaced -> %s (%s)", ok and "ok" or "failed", nm)
end
LoopAsync(1500, function()
  if not MENU_NEWS then return true end
  ExecuteInGameThread(function() pcall(DA_newsTick) end)
  return false
end)

-- 25 Dec 09:23 (approved): UPDATE CHECK. At start-up the helper DLL asks GitHub once for the project's newest
-- release (pre-releases included) and writes it to update_latest.txt. If it is newer than DATOOLS_VERSION,
-- the main menu notice adds "NEW VERSION ... AVAILABLE". Offline or no releases: nothing is shown.
-- Rollback: UPDATE_CHECK = false.
UPDATE_CHECK = true
DA_update = DA_update or {}
if UPDATE_CHECK then
  ExecuteWithDelay(5000, function()
    os.remove(DA_modDir .. "/update_latest.txt")
    local ok, err = DA_dllCall("da_update_check")
    if not ok then log("[update] check not available (%s) - an older DASplitView.dll?", tostring(err)); return end
    local tries = 0
    local function look()
      tries = tries + 1
      local f = io.open(DA_modDir .. "/update_latest.txt", "r")
      if not f then
        if tries < 10 then ExecuteWithDelay(2000, look) else log("[update] no answer from GitHub") end
        return
      end
      local line = f:read("l") or ""; f:close()
      local tag, st = line:match("^([^|]*)|(.*)$")
      local latest = tostring(tag or ""):gsub("^[vV]", "")
      if st == "ok" and latest:match("^%d+%.%d+%.%d+") then
        if latest > (DATOOLS_VERSION or "") then
          DA_update.newer = latest
          log("[update] DATools %s is available (this PC has %s) - shown on the main menu", latest, DATOOLS_VERSION)
        else
          log("[update] up to date (newest release %s, this PC %s)", latest, DATOOLS_VERSION)
        end
      else
        log("[update] couldn't read the newest release (%s)", line)
        -- 29 Dec: PC2 got error 12007 (name not found) right after start-up - the network wasn't ready yet.
        -- Try again after 1 and 5 minutes.
        DA_update.retries = (DA_update.retries or 0) + 1
        if DA_update.retries <= 2 then
          ExecuteWithDelay(DA_update.retries == 1 and 60000 or 240000, function()
            os.remove(DA_modDir .. "/update_latest.txt")
            local okr = DA_dllCall("da_update_check_again")
            if okr then tries = 0; ExecuteWithDelay(3000, look) end
          end)
        end
      end
    end
    ExecuteWithDelay(2000, look)
  end)
end

-- 29 Dec 20:02 (approved: read-only achievement investigation). A player asked about Steam achievements
-- that can't be earned since the servers closed. The game unlocks them itself: each achievement is a row in
-- a data table (an achievement label + the game "metrics" it needs, e.g. a count to reach), and the game
-- calls Request_WriteAchievements on its achievements component when progress changes. This only LOGS:
--   * the achievement table once (achievements_table.txt: each achievement and the metrics it needs)
--   * every Request_WriteAchievements call: which achievement, for whom, how far, host or joined PC
-- It never calls Request_WriteAchievements and never changes progress. Rollback: ACH_TRACE = false.
ACH_TRACE = true
DA_ach = DA_ach or { writes = 0 }
function DA_achName(o)
  local n = "?"
  pcall(function() if o and o:IsValid() then n = o:GetFName():ToString() end end)
  return n
end
function DA_achDumpTable()
  if DA_ach.dumped then return end
  local comp
  for _, c in pairs(FindAllOf("Tuq_Gameplay_ECS_Achievements_UE") or {}) do
    if DA_valid(c) and not c:GetFullName():find("Default__", 1, true) then comp = c; break end
  end
  if not comp then return end
  DA_ach.dumped = true
  local dt
  pcall(function() dt = comp._Params._DataTable end)
  if not DA_valid(dt) then log("[ach] achievements component found, but no data table on it"); return end
  local f = io.open(DA_modDir .. "/achievements_table.txt", "w")
  local rows = 0
  local ok, err = pcall(function()
    dt:ForEachRow(function(rowName, row)
      rows = rows + 1
      local line = tostring(rowName) .. "  label=" .. DA_achName(row._AchievementLabel) .. "  op=" .. tostring(row._Operator)
      pcall(function()
        row._RequirementGroups:ForEach(function(_, g)
          local grp = g:get()
          local reqs = {}
          pcall(function()
            grp._Requirements:ForEach(function(_, r)
              local req = r:get()
              reqs[#reqs + 1] = DA_achName(req._MetricLabel) .. ">=" .. tostring(req._ValueNeededToUnlock)
              local an = DA_achName(row._AchievementLabel)
              if an:find("LOREOBJECT", 1, true) then
                DA_ach.lore = DA_ach.lore or {}
                DA_ach.lore[an] = DA_ach.lore[an] or {}
                table.insert(DA_ach.lore[an], req._MetricLabel)
              end
            end)
          end)
          line = line .. "  [" .. tostring(grp._Operator) .. ": " .. table.concat(reqs, ", ") .. "]"
        end)
      end)
      if f then f:write(line .. "\n") end
    end)
  end)
  if f then f:close() end
  log("[ach] achievement table %s: %d rows written to achievements_table.txt%s", DA_achName(dt), rows,
    ok and "" or (" (stopped: " .. tostring(err) .. ")"))
end
function DA_achHooks()
  if DA_ach.hooked then return end
  DA_ach.hooked = true
  local ok, err = pcall(RegisterHook, "/Script/tuqGameplay.Tuq_Gameplay_ECS_Achievements_UE:Request_WriteAchievements", function(ctx, req, cx)
    if not ACH_TRACE then return end
    DA_ach.writes = DA_ach.writes + 1
    if DA_ach.writes > 200 then return end
    local id, who, prog = "?", "?", "?"
    pcall(function()
      local r = req:get()
      id = DA_achName(r._AchievementID)
      who = DA_achName(r._Instigator)
      pcall(function() prog = string.format("%.3f", r._NewProgress._Value or r._NewProgress.Value) end)
      if prog == "?" then pcall(function() prog = tostring(r._NewProgress) end) end
    end)
    log("[ach] WRITE %s for %s progress %s (mission state %s, %s)", id, who, prog, tostring(DA_missionStatus),
      DA_isJoined() and "joined PC" or "host/solo")
  end)
  log("[ach] watching the game's achievement writes -> %s", ok and "on" or tostring(err))
end
if ACH_TRACE then
  ExecuteWithDelay(9000, function() ExecuteInGameThread(function() pcall(DA_achHooks) end) end)
  LoopAsync(5000, function()
    if not ACH_TRACE or DA_ach.dumped then return true end
    ExecuteInGameThread(function()
      if DA_missionStatus == 1 then
        local ok, err = pcall(DA_achDumpTable)
        if not ok then DA_ach.dumped = true; log("[ach] table dump failed: %s", tostring(err)) end
      end
    end)
    return false
  end)
end


-- 30 Dec 01:15 (approved): the lore achievements never unlock for some players who have every piece (Reddit,
-- and Cameron). Each needs ~140 separate lore counters ("metrics", one per piece) at 1 or more; picking a
-- lore piece up adds it to the inventory, and that is what raises its counter. This READ-ONLY check asks the
-- game for each lore counter (Metrics_BF_Tuq_Analytics_Libs:GetMetricInfo) once in camp and writes
-- lore_report.txt: how many counters are set and exactly which are still 0. It never changes a counter.
-- Rollback: LORE_CHECK = false.
LORE_CHECK = true
function DA_loreNum(v)
  if type(v) == "number" then return v end
  local n
  pcall(function() n = v._StatCount end)
  if type(n) == "number" then return n end
  pcall(function() n = v._MetricInfo._StatCount end)
  if type(n) == "number" then return n end
  pcall(function() n = v:get()._StatCount end)
  if type(n) == "number" then return n end
end
function DA_loreCount(lib, metric, who, wc)
  if DA_ach.metricsComp then
    -- the native metrics component: Get_MetricValue({_Metric, _Instigator}, context)
    local rets = { pcall(function() return DA_ach.metricsComp:Get_MetricValue({ _Metric = metric, _Instigator = who }, who) end) }
    if rets[1] then
      for i = 2, #rets do local n = DA_loreNum(rets[i]); if n then return n end end
      if not lib then return nil, "component gave no number (" .. tostring(rets[2]) .. ")" end
    elseif not lib then return nil, "component error " .. tostring(rets[2]) end
  end
  local out = {}
  local rets = { pcall(function() return lib:GetMetricInfo(metric, who, wc, out) end) }
  if not rets[1] then return nil, "error " .. tostring(rets[2]) end
  if type(out.StatCount) == "number" then return out.StatCount end
  for _, v in pairs(out) do if type(v) == "number" then return v end end
  for i = 2, #rets do if type(rets[i]) == "number" then return rets[i] end end
  local raw = {}
  for k, v in pairs(out) do raw[#raw + 1] = tostring(k) .. "=" .. tostring(v) end
  for i = 2, #rets do raw[#raw + 1] = "ret" .. i .. "=" .. tostring(rets[i]) end
  return nil, "no number (" .. table.concat(raw, " ") .. ")"
end
function DA_loreReport()
  if DA_ach.loreDone or not DA_ach.lore then return end
  local lib
  for _, o in pairs(FindAllOf("Metrics_BF_Tuq_Analytics_Libs_C") or {}) do lib = o; break end
  if not lib then
    pcall(function() lib = StaticFindObject("/Game/_Code_Tuq/Analytics/Metrics_BF_Tuq_Analytics_Libs.Default__Metrics_BF_Tuq_Analytics_Libs_C") end)
  end
  if not DA_valid(lib) then lib = nil end
  for _, c in pairs(FindAllOf("Tuq_Analytics_ECS_Metrics_UE") or {}) do
    if DA_valid(c) and not c:GetFullName():find("Default__", 1, true) then DA_ach.metricsComp = c; break end
  end
  if not lib and not DA_ach.metricsComp then
    DA_ach.loreTries = (DA_ach.loreTries or 0) + 1
    if DA_ach.loreTries == 1 or DA_ach.loreTries % 10 == 0 then log("[lore] neither the metrics library nor the metrics component is loaded yet - trying again later") end
    if DA_ach.loreTries >= 40 then DA_ach.loreDone = true; log("[lore] giving up: no way to read the counters found") end
    return
  end
  log("[lore] reading counters via %s", DA_ach.metricsComp and ("component " .. DA_achName(DA_ach.metricsComp)) or "library")
  local pc = firstLocalPC()
  local who = {}
  pcall(function() if DA_valid(pc.Pawn) then who[#who + 1] = { "hero", pc.Pawn } end end)
  pcall(function() if DA_valid(pc.PlayerState) then who[#who + 1] = { "player state", pc.PlayerState } end end)
  if DA_valid(pc) then who[#who + 1] = { "controller", pc } end
  if #who == 0 then return end
  DA_ach.loreDone = true
  local f = io.open(DA_modDir .. "/lore_report.txt", "w")
  local function w(line) if f then f:write(line .. "\n") end end
  w("DATools lore check " .. os.date("%Y-%m-%d %H:%M") .. " (read-only)")
  for _, wh in ipairs(who) do
    local anyErr
    local summary = {}
    for ach, metrics in pairs(DA_ach.lore) do
      local have, missing = 0, {}
      for _, m in ipairs(metrics) do
        local n, err = DA_loreCount(lib, m, wh[2], wh[2])
        if n == nil then anyErr = anyErr or err; missing[#missing + 1] = DA_achName(m) .. " (?)"
        elseif n >= 1 then have = have + 1
        else missing[#missing + 1] = DA_achName(m):gsub("_LB_Tuq_Analytics$", "") end
      end
      summary[#summary + 1] = string.format("%s: %d of %d set", ach:gsub("_LB_Tuq_Gameplay_Achievement$", ""), have, #metrics)
      w(string.format("\n[%s] %s: %d of %d lore counters set", wh[1], ach, have, #metrics))
      for _, mname in ipairs(missing) do w("  still 0: " .. mname) end
    end
    log("[lore] counters read for this PC's %s: %s%s", wh[1], table.concat(summary, "; "), anyErr and (" - " .. anyErr) or "")
  end
  if f then f:close() end
  log("[lore] full list written to lore_report.txt")
  local ps
  pcall(function() ps = pc.PlayerState end)
  if LORE_JOURNAL and DA_valid(ps) then
    local ok, err = pcall(DA_loreJournal, lib, ps)
    if not ok then log("[lore] journal comparison failed: %s", tostring(err)) end
  end
end
-- 30 Dec 02:10 (approved): compare the lore counters with the lore pieces the player actually holds (the
-- journal is built from those pieces: each collected tablet/tome/relief is an item with a lore component).
-- Writes lore_journal.txt: every collected piece, and for each counter that is still 0 whether the journal
-- has that piece. LORE_SYNC (off until the matching is confirmed on a real save) then raises ONLY those
-- counters to 1 - pieces the player really collected - after backing up the saves. Never touches a counter
-- for a piece the player doesn't have. Host/solo, in camp, this PC's own player only.
-- Rollback: LORE_JOURNAL = false / LORE_SYNC = false.
LORE_JOURNAL = true
LORE_SYNC = false
function DA_loreNorm(n) return tostring(n):lower():gsub("_lb_tuq_analytics_metric$", ""):gsub("_lb_tuq_analytics$", ""):gsub("[^%w]", "") end
function DA_loreJournal(lib, ps)
  -- 1. the game's own label -> counter table, if it is loaded (exact mapping)
  local exact = {}   -- metric object name -> piece label name
  local nExact = 0
  for _, da in pairs(FindAllOf("FTuq_Analytics_ECS_Metrics_CoreLabelToMetricInfo_DA") or {}) do
    pcall(function()
      da._CoreLabelsToMetrics:ForEach(function(k, v)
        local key, val = k:get(), v:get()
        local mn, kn = DA_achName(val), DA_achName(key)
        if mn ~= "?" then exact[mn] = kn; nExact = nExact + 1 end
      end)
    end)
  end
  -- 2. the lore pieces this player holds
  local pieceOf = {}
  for _, pc2 in pairs(FindAllOf("Tuq_Gameplay_ECS_Item_Piece_UE") or {}) do
    pcall(function()
      local ow = pc2:GetOwner()
      if DA_valid(ow) then pieceOf[ow:GetFullName()] = pc2 end
    end)
  end
  local held, byOwner = {}, {}
  for _, lc in pairs(FindAllOf("Tuq_Gameplay_ECS_Item_Piece_Lore_UE") or {}) do
    pcall(function()
      if lc:GetFullName():find("Default__", 1, true) then return end
      local ow = lc:GetOwner()
      local pc2 = DA_valid(ow) and pieceOf[ow:GetFullName()]
      if not pc2 then return end
      local idn = DA_achName(pc2._Params._ID)
      local idx = -1
      pcall(function() idx = pc2._Params._Ownership._ItemOwnerPlayerIndex end)
      byOwner[idx] = (byOwner[idx] or 0) + 1
      held[#held + 1] = { name = idn, norm = DA_loreNorm(idn), owner = idx }
    end)
  end
  local owners = {}
  for k, v in pairs(byOwner) do owners[#owners + 1] = string.format("player %s: %d", tostring(k), v) end
  log("[lore] journal: %d lore pieces held (%s); the game's label table gave %d exact matches",
    #held, table.concat(owners, ", "), nExact)
  -- 3. compare every lore counter with the pieces held
  local f = io.open(DA_modDir .. "/lore_journal.txt", "w")
  local function w(line) if f then f:write(line .. "\n") end end
  w("DATools lore journal check " .. os.date("%Y-%m-%d %H:%M"))
  w(string.format("%d lore pieces held; %d exact label matches from the game", #held, nExact))
  for _, h in ipairs(held) do w("  held: " .. h.name .. " (player " .. tostring(h.owner) .. ")") end
  local toSync, matched, total = {}, 0, 0
  for ach, metrics in pairs(DA_ach.lore) do
    w("")
    w(ach)
    for _, m in ipairs(metrics) do
      total = total + 1
      local mn = DA_achName(m)
      local n = DA_loreCount(lib, m, ps, ps)
      local found, how
      if exact[mn] then
        for _, h in ipairs(held) do if h.name == exact[mn] then found, how = h.name, "exact" end end
      end
      if not found then
        local mnorm = DA_loreNorm(mn)
        for _, h in ipairs(held) do
          if h.norm:find(mnorm, 1, true) or (#h.norm > 6 and mnorm:find(h.norm, 1, true)) then found, how = h.name, "name"; break end
        end
      end
      if found then matched = matched + 1 end
      local state
      if n and n >= 1 then state = found and "ok" or "counter set, piece not found by name"
      elseif found then state = "COUNTER MISSING - piece is in the journal"; toSync[#toSync + 1] = { m = m, name = mn }
      else state = "not collected" end
      w(string.format("  %-70s counter=%s journal=%s (%s)", mn:gsub("_LB_Tuq_Analytics$", ""), tostring(n), found and how or "no", state))
    end
  end
  if f then f:close() end
  log("[lore] journal vs counters: %d of %d counters matched to a held piece; %d counter(s) missing for pieces in the journal - lore_journal.txt",
    matched, total, #toSync)
  if #toSync == 0 then return end
  if not LORE_SYNC then log("[lore] LORE_SYNC is off - not changing anything"); return end
  if DA_isJoined() then log("[lore] joined PC - not changing counters here"); return end
  local la = os.getenv("LOCALAPPDATA")
  if not la then log("[lore] save folder not found - not changing anything without a backup"); return end
  local dst = la .. "\\CotH\\Saved\\SaveGames_backup_" .. os.date("%Y%m%d_%H%M%S") .. "_beforeLoreSync"
  local rc = DA_copyTree(la .. "\\CotH\\Saved\\SaveGames", dst)
  log("[lore] backup -> %s (%s)", dst, tostring(rc))
  if not (tostring(rc):find("ok", 1, true) or tostring(rc):find("robocopy", 1, true)) then
    log("[lore] backup failed - not changing anything"); return
  end
  local comp = DA_ach.metricsComp
  for _, t in ipairs(toSync) do
    local ok, err = pcall(function()
      comp:Request_SetMetric({ _Metric_LB = t.m, _Instigator = ps, _NewMetricValue = 1, _ShouldSendPayload = true }, ps)
    end)
    log("[lore] raised %s to 1 (the piece is in this player's journal): %s", t.name, ok and "ok" or tostring(err))
  end
end
-- 30 Dec 01:25: run again on every return to camp (so a lore piece picked up in a mission shows), and log
-- every counter the game raises (read-only hook on the metrics component; capped) - lore pieces, revives, etc.
function DA_metricHooks()
  if DA_ach.metricHooked then return end
  DA_ach.metricHooked = true
  DA_ach.metricLogs = 0
  for _, fn in ipairs({ "Request_Increment", "Request_SetMetric" }) do
    local ok, err = pcall(RegisterHook, "/Script/tuqAnalytics.Tuq_Analytics_ECS_Metrics_UE:" .. fn, function(ctx, req)
      if not ACH_TRACE or DA_ach.metricLogs >= 400 then return end
      DA_ach.metricLogs = DA_ach.metricLogs + 1
      local m, who, v = "?", "?", "?"
      pcall(function()
        local r = req:get()
        m = DA_achName(r._Metric_LB)
        pcall(function() who = DA_achName(r._Instigator:Get()) end)
        if who == "?" then pcall(function() who = DA_achName(r._Instigator) end) end
        pcall(function() v = tostring(r._IncrementValue) end)
        if v == "nil" or v == "?" then pcall(function() v = "set " .. tostring(r._NewMetricValue) end) end
      end)
      log("[metric] %s %s +%s for %s (mission state %s, %s)", fn == "Request_SetMetric" and "SET" or "ADD", m, v, who,
        tostring(DA_missionStatus), DA_isJoined() and "joined PC" or "host/solo")
    end)
    log("[metric] watching %s -> %s", fn, ok and "on" or tostring(err))
  end
end
if ACH_TRACE then ExecuteWithDelay(9500, function() ExecuteInGameThread(function() pcall(DA_metricHooks) end) end) end
if LORE_CHECK then
  LoopAsync(7000, function()
    if not LORE_CHECK then return true end
    if DA_missionStatus ~= 1 then DA_ach.loreDone = nil; DA_ach.loreTries = nil; return false end
    if DA_ach.loreDone then return false end
    ExecuteInGameThread(function()
      if DA_missionStatus == 1 and DA_ach.lore then
        local ok, err = pcall(DA_loreReport)
        if not ok then DA_ach.loreDone = true; log("[lore] check failed: %s", tostring(err)) end
      end
    end)
    return false
  end)
end
