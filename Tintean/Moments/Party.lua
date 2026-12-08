-- The party moment and the gate for every other (formats/moments/README.md section 1 and 3; decisions.md, 2026-11-15, M23.2).
-- A moment is noted only while the switch is on and only for a circle with a party in effect. Any party or raid with
-- someone else in it records (Q290): a circle with another of its own in the group records it (the guild, or a group in no
-- guild; decisions.md, 2026-11-29, "A group is a circle of its own", section 9), and with nobody any circle knows, the
-- guild does, or with no guild each such group. Each circle has its own party, stream and moments. `Party.build` is pure:
-- the caller passes the game's calls (`env`) for one circle. The party is never read in combat (a roster change there
-- marks it dirty and it is read at PLAYER_REGEN_ENABLED); a value `issecretvalue` flags is counted in `unnamed`.
local _, ns = ...
ns = ns or {}
ns.Moments = ns.Moments or {}

local Ids, Json = ns.Ids, ns.Json
local Store, Clock = ns.Moments.Store, ns.Moments.Clock

local Party = {}
ns.Moments.Party = Party

Party.MAX_KEYS, Party.MAX_OTHERS = 40, 38

-- The roster key of a name the game gave, or nil when it is not a usable "First Second" key (same rules as the roster report).
local function keyOf(name)
  local key = Ids.rosterKey(name)
  if #key < 3 or #key > 64 or not key:find(" ", 1, true) or key:find("[:|]") then return nil end
  return key
end

-- env: grouped() -> bool; raid() -> bool; units() -> the other members' unit tokens; name(unit) -> the whole name;
-- guild(unit) -> true, false or nil (true makes a guildmate; false or nil defers to `roster`, which can still make one);
-- roster() -> a set of roster keys, or nil or empty when not known (then a member not reported true is counted in
-- `unnamed`, never named as an outsider); secret(v). `me` is this character's name.
-- Returns { keys, others, unnamed, raid }, or nil and why ("alone", "self").
function Party.build(env, me)
  if not env.grouped() then return nil, "alone" end
  local mine = type(me) == "string" and not env.secret(me) and keyOf(me) or nil
  if not mine then return nil, "self" end
  local keys, others, unnamed, seen = { mine }, {}, 0, { [mine] = true }
  local roster
  for _, unit in ipairs(env.units()) do
    local name = env.name(unit)
    local shown = type(name) == "string" and not env.secret(name) and Store.text(name, 64) or nil
    local key = shown and keyOf(shown) or nil
    local guild = env.guild(unit)
    local unknown = false
    -- UnitIsInMyGuild is true for a guildmate near us but false for one who is not in our group's zone or range, so a plain
    -- false never makes a roster-listed member an outsider: the roster is asked unless the game said true.
    if guild ~= true and key then
      if roster == nil then
        roster = env.roster()
        if type(roster) ~= "table" or next(roster) == nil then roster = false end
      end
      if roster and roster[key] == true then
        guild = true
      elseif not roster then
        unknown, guild = true, false -- no roster to check: not a stranger, just not known
      else
        guild = false
      end
    end
    if not shown or unknown then
      unnamed = unnamed + 1
    elseif guild then
      if not key then
        unnamed = unnamed + 1
      elseif not seen[key] and #keys < Party.MAX_KEYS then
        seen[key] = true
        keys[#keys + 1] = key
      end
    elseif not seen[shown] and #others < Party.MAX_OTHERS then
      seen[shown] = true
      others[#others + 1] = shown
    end
  end
  if #keys + #others + unnamed < 2 then return nil, "alone" end
  unnamed = math.min(unnamed, Party.MAX_OTHERS, Party.MAX_KEYS - #keys - #others)
  return { keys = keys, others = others, unnamed = math.max(0, unnamed), raid = env.raid() == true }
end

---------------------------------------------------------------------------------------------- the game

local function plain(v) return Clock.plain(v) end

local call = ns.collect

function Party.gameEnv()
  return {
    grouped = function() return call(IsInGroup) == true end,
    raid = function() return call(IsInRaid) == true end,
    units = function()
      local n, units, raid = call(GetNumGroupMembers), {}, call(IsInRaid) == true
      if type(n) ~= "number" or not plain(n) then return units end
      for i = 1, raid and math.min(n, 40) or math.min(n - 1, 4) do
        local u = (raid and "raid" or "party") .. i
        if call(UnitExists, u) ~= false and not (raid and call(UnitIsUnit, u, "player") == true) then units[#units + 1] = u end
      end
      return units
    end,
    name = function(unit) return call(GetUnitName, unit, true) end,
    guild = function(unit)
      local v = call(UnitIsInMyGuild, unit)
      if type(v) == "boolean" and plain(v) then return v end
      return nil
    end,
    roster = function()
      local g = ns.Sync and ns.Sync.guild and ns.Sync.guild()
      local set = {}
      for _, m in ipairs(g and g.report and g.report.members or {}) do
        if type(m) == "table" and type(m.name) == "string" then set[Ids.rosterKey(m.name)] = true end
      end
      return set
    end,
    secret = function(v) return not plain(v) end,
  }
end

-- `circles[<circle key>]` is a party in effect: { id, ckey, group, seq, sig, keys, others }, `seq` its `party` moment's.
Party.state = { circles = {}, dirty = false }
local state = Party.state

-- Whether anything may be noted: the switch (on unless saved off) and writable saved data.
function Party.enabled()
  local st = ns.state
  return st and st.db and not st.readOnly and type(st.db.settings) == "table" and st.db.settings.moments ~= false or false
end

-- The circles this character can record for now, each { id, ckey, me, group }: the game guild's first (its id is the CRC
-- of the guild's name, as a string), then by slug each group that counts (Sync.myGroups) and is in no guild: a group in
-- a guild gets its nights from the guild's moments.
function Party.circles()
  local out = {}
  local me = ns.Receive and ns.Receive.myName()
  local ckey = me and keyOf(me)
  if not ckey then return out end
  local gname = call(GetGuildInfo, "player")
  if type(gname) == "string" and gname ~= "" and ns.Inbox then
    out[1] = { id = tostring(ns.Inbox.key(gname)), ckey = ckey, me = me }
  end
  for _, c in ipairs(ns.Sync and ns.Sync.myGroups(ckey) or {}) do
    if c.g.guild == nil then out[#out + 1] = { id = Store.groupKey(c.slug), ckey = ckey, me = me, group = c.g } end
  end
  return out
end

-- The env `Party.build` takes for a circle: the game's as it is for the guild. For a group, being a guildmate means
-- nothing, and its live roster records alone say who belongs.
local function envFor(circle, base)
  if not circle.group then return base end
  local env = {}
  for k, v in pairs(base) do env[k] = v end
  env.guild = function() return nil end
  env.roster = function() return ns.Store.rosterKeys(circle.group) end
  return env
end

-- Whether any circle has a party in effect.
function Party.active() return next(state.circles) ~= nil end

-- The parties in effect whose circle still counts, in `Party.circles` order.
function Party.current()
  local out = {}
  if not Party.active() then return out end
  for _, c in ipairs(Party.circles()) do
    out[#out + 1] = state.circles[c.id]
  end
  return out
end

-- The place and level a moment carries: map id, zone, subzone, level. Anything secret or missing is nil.
local function stamp()
  local map, zone, sub = nil, call(GetRealZoneText), call(GetSubZoneText)
  if type(C_Map) == "table" then map = call(C_Map.GetBestMapForUnit, "player") end
  local lvl = call(UnitLevel, "player")
  return { map = type(map) == "number" and plain(map) and map or nil, zone = plain(zone) and zone or nil,
    sub = plain(sub) and sub or nil, lvl = type(lvl) == "number" and plain(lvl) and lvl or nil }
end

-- The time, clock and place as they are now, for a moment that is held back and noted later (M23.3b: nothing is stored
-- during a boss encounter). `lvl` overrides the level read.
function Party.snapshot(lvl)
  local at, clock = Clock.now()
  local s = stamp()
  s.at, s.clock = at, clock
  if lvl then s.lvl = lvl end
  return s
end

-- Stores one moment in a circle's stream (`circle`: { id, ckey }).
local function put(kind, what, p, circle, snap)
  local at, clock = Clock.now()
  if snap then at, clock = snap.at, snap.clock end
  if not at then return nil, "no_clock" end
  local s = snap or stamp()
  return Store.note(ns.state.db, circle.id, circle.ckey,
    { at = at, kind = kind, p = p, map = s.map, zone = s.zone, sub = s.sub, lvl = s.lvl, what = what }, clock, ns.state.counters)
end

-- The gate for every moment but the party's own (the events, M23.3b): nothing unless the switch is on, and then one for
-- each circle with a party in effect. `what` is a table, or a function of the circle's party giving its table (nil: not
-- for that circle). `done(circle)` is called for each that took it. Returns the first seq, or nil and why.
function Party.note(kind, what, snap, done)
  if not Party.enabled() then return nil, "off" end
  local first, why = nil, "alone"
  for _, circle in ipairs(Party.current()) do
    local noted = ns.guard("Party note", function() -- one circle's failure leaves the others theirs
      local w = what or {}
      if type(what) == "function" then w = what(circle) end
      if not w then return end
      local seq, refused = put(kind, w, circle.seq, circle, snap)
      if seq then
        first = first or seq
        if done then done(circle) end
      else
        why = refused
      end
    end)
    if not noted then why = "error" end
  end
  if first then return first end
  return nil, why
end

local function finish(party)
  state.circles[party.id] = nil -- first: a party_end that fails must not be tried at every later read
  put("party_end", {}, party.seq, party)
end

-- Notes what one circle makes of the group (`p`, nil when it records nothing now): a `party` (membership changed) or a
-- `party_end`. True when a `party` was noted.
local function read(circle, p)
  local was = state.circles[circle.id]
  if not p then
    if was then finish(was) end
    return false
  end
  local sig = table.concat(p.keys, "|") .. "#" .. table.concat(p.others, "|") .. "#" .. p.unnamed .. (p.raid and "r" or "")
  if was and sig == was.sig then return false end
  local what = { keys = p.keys, others = Json.array(), unnamed = p.unnamed, raid = p.raid }
  for _, o in ipairs(p.others) do what.others[#what.others + 1] = o end
  local seq = put("party", what, nil, circle)
  if not seq then return false end
  state.circles[circle.id] = { id = circle.id, ckey = circle.ckey, group = circle.group ~= nil, seq = seq, sig = sig,
    keys = p.keys, others = p.others }
  return true
end

-- Reads the game's group once for each circle. Never in combat.
function Party.update(env)
  if not Party.enabled() then return end
  if InCombatLockdown() ~= false then state.dirty = true; return end
  state.dirty = false
  local circles, counts = Party.circles(), {}
  for _, c in ipairs(circles) do counts[c.id] = true end
  for id, party in pairs(state.circles) do
    if not counts[id] then
      -- Left the guild or the game gives no name: the guild's party ends, under the keys it was noted with. A group that
      -- no longer counts gets nothing more, not even that.
      if party.group then state.circles[id] = nil else ns.guard("Party finish", finish, party) end
    end
  end
  local built, known, hasGuild = {}, false, false
  for _, c in ipairs(circles) do
    env = env or Party.gameEnv()
    hasGuild = hasGuild or not c.group
    ns.guard("Party build", function()
      local p = Party.build(envFor(c, env), c.me)
      built[c.id] = { p = p }
      known = known or (p ~= nil and #p.keys > 1)
    end)
  end
  local started = false
  for _, c in ipairs(circles) do
    local b = built[c.id]
    if b then
      local p = b.p
      -- Nobody any circle knows: the guild records, or with no guild the groups.
      if p and #p.keys < 2 and (known or (c.group and hasGuild)) then p = nil end
      ns.guard("Party read", function()
        if read(c, p) then started = true end
      end)
    end
  end
  local Events = ns.Moments.Events
  if started and Events then Events.noteDungeon() end
end

-- The switch pressed off: held moments go and nothing more is noted. Pressed on: the group is read at once.
function Party.switched(on)
  local st = ns.state
  if not (st and st.db) then return end
  if not on then
    Store.clear(st.db)
    state.circles, state.dirty = {}, false
  else
    Party.update()
  end
end

Party.DELAY = 1

-- Roster events come in bursts: one read, a second after the first of them. Without C_Timer it reads at once.
function Party.later()
  if state.pending then return end
  if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
    state.pending = true
    C_Timer.After(Party.DELAY, ns.guarded("Party later", function()
      state.pending = false
      Party.update()
    end))
  else
    Party.update()
  end
end

local frame = type(CreateFrame) == "function" and CreateFrame("Frame") or nil
if frame then
  for _, e in ipairs({ "PLAYER_LOGIN", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do
    frame:RegisterEvent(e)
  end
  ns.onEvent(frame, "Party", function(_, event)
    if event == "PLAYER_LOGIN" then
      if ns.state and ns.state.db then -- the party is read even if the prune fails
        ns.guard("Party prune", Store.prune, ns.state.db, Clock.now() or 0, ns.state.counters)
      end
      Party.update()
    elseif event == "PLAYER_REGEN_ENABLED" then
      if state.dirty then Party.update() end
    else
      Party.later()
    end
  end)
end

-- /tintean check
function Party.lines()
  local st = ns.state
  if not (st and st.db) then return {} end
  if not Party.enabled() then return { ns.tag .. " moments: off." } end
  local s = Store.summary(st.db)
  if s.streams == 0 then return { ns.tag .. " moments: nothing noted." } end
  local clocks = {}
  for c in pairs(s.clocks) do clocks[#clocks + 1] = c end
  table.sort(clocks)
  local out = { string.format("%s moments: %d stream%s, %d held, %d dropped, clock %s.", ns.tag, s.streams,
    s.streams == 1 and "" or "s", s.held, s.dropped, table.concat(clocks, " and ")) }
  for gk, g in pairs(st.db.moments) do
    for ck, e in pairs(type(g) == "table" and g or {}) do
      if type(e) == "table" and type(e.list) == "table" then
        local parties = 0
        for _, m in ipairs(e.list) do if m.kind == "party" then parties = parties + 1 end end
        out[#out + 1] = string.format("%s moments %s/%s: stream %s, next seq %d, %d held (%d party), %d dropped.", ns.tag, gk, ck,
          e.stream, (e.seq or 0) + 1, #e.list, parties, e.dropped or 0)
      end
    end
  end
  return out
end

local baseCheck = ns.check
function ns.check()
  if baseCheck then baseCheck() end
  for _, l in ipairs(Party.lines()) do ns.out(l) end
end

return Party
