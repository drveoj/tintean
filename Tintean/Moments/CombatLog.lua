-- Combat logging in dungeons and raids (docs/decisions.md, M23.10, Q277), only with the setting on (it starts off).
-- Logging goes on when the player goes in and off when they leave, and only what Tinteán started is ever stopped: that
-- is kept in `db.combatLogOurs`, so a /reload inside doesn't lose it. A login clears it (the game forgets logging at
-- logout). Logging the player stops inside stays off until they next go in. Advanced Combat Logging is never touched.
local _, ns = ...
ns = ns or {}
ns.Moments = ns.Moments or {}

local CombatLog = {}
ns.Moments.CombatLog = CombatLog

local inside = false -- in a dungeon or raid at the last look

local function db() return ns.state and ns.state.db end

local function here()
  local _, kind = ns.collect(GetInstanceInfo) -- too many values for a bare pcall
  return not ns.secret(kind) and (kind == "party" or kind == "raid")
end

-- Whether the game is logging; with `on`, sets it first. nil when the game won't say.
local function logging(on)
  local ok, now
  if on == nil then
    ok, now = ns.call("combat log", LoggingCombat)
  else
    ok, now = ns.call("combat log", LoggingCombat, on)
  end
  if not ok or ns.secret(now) then return nil end
  return now and true or false
end

-- Looks at where the player is and starts or stops logging. `entering` is true to start again while already inside.
function CombatLog.update(entering)
  local d = db()
  if not d then return end
  local was = inside
  inside = here()
  local on = logging()
  if on == nil then return end
  if not on then d.combatLogOurs = nil end
  if inside and d.settings.combatLog == true then
    if not on and (entering or not was) and logging(true) ~= nil then d.combatLogOurs = true end
  elseif d.combatLogOurs and logging(false) == false then
    d.combatLogOurs = nil
  end
end

local frame = type(CreateFrame) == "function" and CreateFrame("Frame") or nil
if frame then
  frame:RegisterEvent("PLAYER_ENTERING_WORLD")
  frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
  ns.onEvent(frame, "combat log", function(_, _, initial)
    if initial == true and db() then db().combatLogOurs = nil end
    CombatLog.update()
  end)
end

local baseCheck = ns.check
function ns.check()
  if baseCheck then baseCheck() end
  local on = logging()
  ns.out(ns.tag .. " combat logging: " .. (on == nil and "unknown" or on and "on" or "off") ..
    ", started by Tinteán: " .. (db() and db().combatLogOurs and "yes" or "no") .. ".")
end

return CombatLog
