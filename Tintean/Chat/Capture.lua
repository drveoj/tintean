-- Live guild chat (formats/chat/README.md section 1; decisions.md, 29 Nov, M24 section 3; the game's held history is
-- History.lua). CHAT_MSG_GUILD and no other
-- chat event: officer chat, whispers and every other channel are never listened to. A line is noted only while the
-- addon's setting is on and the game guild's held store says the website keeps its chat. A value the game flags secret
-- is dropped unread. Nothing is stored during a boss fight: lines wait for its end. Every line not noted is counted by
-- why, for /tintean check.
local _, ns = ...
ns = ns or {}
ns.Chat = ns.Chat or {}

local Store, Clock, Streams = ns.Chat.Store, ns.Moments.Clock, ns.Streams

local Capture = {}
ns.Chat.Capture = Capture

Capture.EVENTS = { "CHAT_MSG_GUILD", "ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_ENTERING_WORLD" }
Capture.skipped = {} -- why -> lines not noted this session
local fighting = false

local function skip(why)
  Streams.bump(Capture.skipped, why)
  Streams.bump(ns.state.counters, "chat_" .. why)
end

-- The saved data and the key to hold lines under, or nil while nothing may be noted.
function Capture.target()
  local st = ns.state
  if not (st and st.db) or st.readOnly or not Store.enabled(st.db) then return nil end
  local g = ns.Sync.guild()
  if not (g and g.chatOn == true) then return nil end
  local gkey = ns.Export.circleKey(g)
  if not gkey then return nil end
  return st.db, gkey
end

-- The sender's roster key. A suffix naming my own realm is no part of it (the game may add one).
function Capture.key(name)
  local realm = GetNormalizedRealmName()
  if not ns.secret(realm) and type(realm) == "string" and realm ~= "" and name:sub(-#realm - 1) == "-" .. realm then
    name = name:sub(1, -#realm - 2)
  end
  return ns.Ids.rosterKey(name)
end

-- A line as it is kept, { by, name, text, src }, from the game's text and sender; nil when counted as not noted.
function Capture.read(text, sender, src)
  -- Asked before anything else touches either: a secret value can't be compared, joined or indexed.
  if ns.secret(text) or ns.secret(sender) then return skip("secret") end
  if type(text) ~= "string" or type(sender) ~= "string" then return skip("unreadable") end
  local name = Store.clean(sender, Store.NAME_MAX)
  local by = Capture.key(name)
  if not ns.Validate.is.rosterKey(by) then return skip("sender") end
  local said = Store.clean(text, Store.TEXT_MAX)
  if said == "" then return skip("empty") end
  return { by = by, name = name, text = said, src = src }
end

-- The player's own roster key, or nil, counted.
function Capture.me()
  return ns.Receive.myKey() or skip("no_name")
end

function Capture.fighting() return fighting end

function Capture.line(text, sender)
  local db, gkey = Capture.target()
  if not db then return end
  local ckey = Capture.me()
  if not ckey then return end
  local line = Capture.read(text, sender, "live")
  if not line then return end
  local at, clock = Clock.now()
  if not at then return skip("no_clock") end
  line.at = at
  if fighting then return Store.hold(gkey, ckey, line, clock) end
  Store.note(db, gkey, ckey, line, clock, ns.state.counters)
end

local function fightOver()
  fighting = false
  local st = ns.state
  if st and st.db then Store.flush(st.db, st.counters) end
end

function Capture.dispatch(event, ...)
  if event == "CHAT_MSG_GUILD" then
    Capture.line(...)
  elseif event == "ENCOUNTER_START" then
    fighting = true
  else -- ENCOUNTER_END, or a loading screen, which no encounter outlives
    fightOver()
    if event == "PLAYER_ENTERING_WORLD" then ns.Chat.History.entered(...) end
  end
end

local frame = type(CreateFrame) == "function" and CreateFrame("Frame") or nil
if frame then
  for _, e in ipairs(Capture.EVENTS) do ns.call("Chat register", frame.RegisterEvent, frame, e) end
  ns.onEvent(frame, "Chat", function(_, event, ...) Capture.dispatch(event, ...) end)
end

---------------------------------------------------------------------------------------------- /tintean check

-- One line for each guild held, and what was not noted this session when anything wasn't.
function Capture.checkLines(db)
  local out = {}
  local all = type(db.chat) == "table" and db.chat or {}
  for _, slug in ipairs(ns.Store.sortedKeys(db.guilds or {})) do
    local gkey = ns.Export.circleKey(db.guilds[slug])
    local s = Streams.summary({ gkey and all[gkey] })
    out[#out + 1] = string.format("%s Guild chat: %d held, %d dropped", ns.tag, s.held, s.dropped)
  end
  local h = ns.Chat.History.totals
  if h then
    out[#out + 1] = string.format("%s guild chat history this session: %d read, %d noted.", ns.tag, h.read, h.noted)
  end
  local why = {}
  for _, k in ipairs(ns.Store.sortedKeys(Capture.skipped)) do why[#why + 1] = k .. " " .. Capture.skipped[k] end
  if #why > 0 then
    out[#out + 1] = ns.tag .. " guild chat lines not noted this session: " .. table.concat(why, ", ") .. "."
  end
  return out
end

local baseCheck = ns.check
function ns.check()
  if baseCheck then baseCheck() end
  if not (ns.state and ns.state.db) then return end
  for _, l in ipairs(Capture.checkLines(ns.state.db)) do ns.out(l) end
end

return Capture
