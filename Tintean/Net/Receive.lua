-- Receiving (formats/game.md section 6): CHAT_MSG_ADDON on prefix Tintean, channel GUILD or a group's own chat channel
-- (Net/Channels.lua), through reassembly and decoding to a message table, handed to
-- Receive.handlers[type](sender, message, circle), `circle` nil for the guild's.
-- Messages wait while the player is in combat or an encounter (at most 200 and 256 KiB, as raw text; decoded when they are applied).
-- It runs inside the event's and the ticker's guards; each waiting message has its own, so one can't cost the rest.
local _, ns = ...
ns = ns or {}

local Receive = {}
ns.Receive = Receive

Receive.PREFIX = "Tintean"
Receive.WAIT_MAX = 200         -- messages waiting out a fight
Receive.WAIT_BYTES = 262144    -- and the text they hold: 200 full messages would be 1.5 MB
Receive.WAIT_AGE = 600         -- seconds; game.md gives no number, so 10 minutes: older is a catch-up's work
Receive.SWEEP_EVERY = 5

Receive.counters = {}   -- reason -> count, for this session
Receive.handlers = {}   -- type -> function(sender, message, circle); added by later tasks
Receive.mine = function() return nil end -- my Tintean guild slug, or nil
Receive.echoTap = nil   -- function(text): sees each chunk of my own messages (the debug echo)
Receive.waiting = {}    -- { sender, text (raw, reassembled), at, from (a group's: { slug, channel }) }
Receive.waitBytes = 0

local function count(name)
  Receive.counters[name] = (Receive.counters[name] or 0) + 1
end

local secret = ns.secret

-- Every form my own name can take as a GUILD sender. On Forever it is "First Surname" (space, no realm):
-- UnitName gives the first name, UnitFullName the first name and the surname in the realm slot,
-- GetUnitName(unit, true) the whole of it. Other clients may send "Name-Realm".
local function myForms()
  local forms, seen = {}, {}
  local function add(f)
    if not secret(f) and type(f) == "string" and f ~= "" and not seen[f] then
      seen[f] = true
      forms[#forms + 1] = f
    end
  end
  add((GetUnitName("player", true)))
  local name, second = UnitFullName("player")
  if type(name) ~= "string" then name, second = UnitName("player"), nil end
  add(name)
  if type(name) == "string" and type(second) == "string" and second ~= "" then
    add(name .. " " .. second)
    add(name .. "-" .. second)
  end
  local realm = GetNormalizedRealmName()
  if type(name) == "string" and type(realm) == "string" and realm ~= "" then add(name .. "-" .. realm) end
  return forms
end

-- Byte-exact, or equal with spaces and hyphens swapped in either direction.
local function fold(s) return (s:gsub(" ", "-")) end

local function isSelf(sender)
  if type(sender) ~= "string" then return false end
  local folded = fold(sender)
  for _, f in ipairs(myForms()) do
    if sender == f or folded == fold(f) then return true end
  end
  return false
end

Receive.isSelf = isSelf
-- My name as the game gives it to guildmates ("First Surname" on Forever), or nil.
function Receive.myName() return myForms()[1] end
-- My roster key, only when the name the game gives is whole ("First Surname"); nil otherwise. For what must fail shut:
-- half a name would match nobody on a roster, mine included.
function Receive.myKey()
  local name = myForms()[1]
  local key = name and ns.Ids.rosterKey(name) or nil
  if key and key:find(" ", 1, true) then return key end
  return nil
end

-- Letters masked, so a report can show the shape of a name and never the name.
local function mask(s)
  if type(s) ~= "string" then return tostring(s) end
  return (s:gsub("[\128-\255]", "x"):gsub("%l", "x"):gsub("%u", "X"))
end

Receive.stats = { received = 0, mine = 0 }

-- In combat or an encounter nothing is applied (design section 7). Fails shut.
function Receive.busy()
  if InCombatLockdown() ~= false then return true end
  local ok, on = ns.Gate.restriction("Encounter")
  return not (ok and on == false)
end

local function dispatch(sender, message, circle)
  local fn = Receive.handlers[message.t]
  if fn then fn(sender, message, circle) end
end

-- Whether a group's channel may be read from this sender now; counts why not.
local function fromMember(from, sender)
  if not (ns.Channels and ns.Channels.holds(from.slug, from.channel)) then
    count("left_channel")
  elseif not ns.Channels.member(from.slug, sender) then
    count("stranger")
  else
    return true
  end
  return false
end

-- `from`: nil for the guild's, else the group whose channel it came on. A group's message must name that group (it is
-- asked again here: a message that waited out a fight may find the channel left or the sender gone).
local function apply(sender, text, from)
  if from and not fromMember(from, sender) then return end
  local mine = nil
  if not from then mine = Receive.mine() end
  local message, why = ns.Wire.decode(text, mine)
  if not message then
    count(why)
    return
  end
  if not from then return dispatch(sender, message) end
  if message.g ~= from.slug then return count("wrong_group") end
  dispatch(sender, message, ns.Sync.circle("group", from.slug))
end

-- Applies what waited, oldest first, once nothing is busy. Held text older than WAIT_AGE is dropped.
function Receive.flush()
  if #Receive.waiting == 0 or Receive.busy() then return end
  local list = Receive.waiting
  Receive.waiting, Receive.waitBytes = {}, 0
  local t, unnamed = GetTime(), {}
  for _, w in ipairs(list) do
    local now = w.guild and ns.Sync.guildKey()
    if t - w.at > Receive.WAIT_AGE then
      count("expired")
    elseif w.guild and not now then
      unnamed[#unnamed + 1] = w -- the game names no guild for the moment: it waits on, its age still counting
    elseif w.guild and w.guild ~= now then
      count("other_guild") -- heard in a guild the character is no longer in: never read as the present one's
    else
      ns.guard("Receive waiting", apply, w.sender, w.text, w.from) -- they have left the list: one can't cost the rest
    end
  end
  for i, w in ipairs(unnamed) do -- back at the front, as the oldest
    table.insert(Receive.waiting, i, w)
    Receive.waitBytes = Receive.waitBytes + #w.text
  end
end

-- A completed message's raw text: waits (as text, decoded later) while busy, else applied after
-- anything that waited before it.
local function complete(sender, text, from)
  if Receive.busy() then
    local w = Receive.waiting
    w[#w + 1] = { sender = sender, text = text, at = GetTime(), from = from,
      guild = not from and ns.Sync and ns.Sync.guildKey() or nil }
    Receive.waitBytes = Receive.waitBytes + #text
    while #w > Receive.WAIT_MAX or Receive.waitBytes > Receive.WAIT_BYTES do
      Receive.waitBytes = Receive.waitBytes - #table.remove(w, 1).text
      count("dropped_full")
    end
    return
  end
  Receive.flush()
  apply(sender, text, from)
end

-- `localID` and `name` are the chat channel's number and name, for a message on one.
function Receive.onAddonMessage(prefix, text, channel, sender, _, _, localID, name)
  if secret(prefix) or prefix ~= Receive.PREFIX then return end
  if secret(channel) or (channel ~= "GUILD" and channel ~= "CHANNEL") then return end
  local from
  if channel == "CHANNEL" then
    if secret(localID) or secret(name) then return count("secret") end
    local slug, held
    if ns.Channels then slug, held = ns.Channels.from(localID, name) end
    if not slug then return end -- another channel's: not mine to read
    from = { slug = slug, channel = held }
  end
  if secret(text) or secret(sender) then
    count("secret")
    return
  end
  if type(text) ~= "string" or type(sender) ~= "string" then return end
  local mine = isSelf(sender)
  local st = Receive.stats
  st.received = st.received + 1
  if mine then st.mine = st.mine + 1 end
  st.lastSender = mask(sender)
  local masked = {}
  for i, f in ipairs(myForms()) do masked[i] = mask(f) end
  st.lastForms = masked
  -- A group's channel is read from its own people only, and a stranger's chunks never reach the reassembly buffers.
  if from and not mine and not fromMember(from, sender) then return end
  local whole = Receive.reassembly:feed(sender, text, false, from and from.channel or nil)
  if mine and ns.Send then ns.Send.onEcho(text) end
  if mine and Receive.echoTap then Receive.echoTap(text) end
  if whole then complete(sender, whole, from) end
end

Receive.reassembly = ns.Reassembly.new({
  now = function() return GetTime() end,
  isSelf = isSelf,
  counters = Receive.counters,
})

function Receive.reportLines()
  local st = Receive.stats
  local forms = st.lastForms and table.concat(st.lastForms, " | ") or "none"
  return { "Messages: " .. st.received .. " on the prefix, " .. st.mine .. " from me. Last sender looked like "
    .. (st.lastSender or "none") .. "; my forms: " .. forms .. "." }
end
ns.reportExtra = ns.reportExtra or {}
ns.reportExtra[#ns.reportExtra + 1] = Receive.reportLines

-- A registration that fails is recorded and sync stays off (game.md section 4).
do
  local ok, res = ns.call("addon prefix", C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix, Receive.PREFIX)
  local success = Enum and Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.Success
  Receive.prefixOk = ok and (res == true or res == success)
  Receive.prefixResult = res
end

local frame = type(CreateFrame) == "function" and CreateFrame("Frame") or nil
if frame then
  frame:RegisterEvent("CHAT_MSG_ADDON")
  frame:RegisterEvent("PLAYER_REGEN_ENABLED")
  frame:RegisterEvent("ENCOUNTER_END")
  frame:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED")
  frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
  ns.onEvent(frame, "Receive", function(_, event, ...)
    if event == "CHAT_MSG_ADDON" then
      Receive.onAddonMessage(...)
    else
      Receive.flush()
    end
  end)
end

if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(Receive.SWEEP_EVERY, ns.guarded("Receive sweep", function()
    Receive.reassembly:sweep()
    if #Receive.waiting > 0 then Receive.flush() end -- a restriction can lift with no event
  end))
end

return Receive
