-- The groups' chat channels (formats/game.md section 4, A group's channel; fixture game/channel.json; decisions.md
-- 29 Nov, "A group is a circle of its own", section 8). Each group that counts for the logged-in character
-- (Sync.myGroups) has its channel joined and kept out of the chat windows. A channel the addon itself joined that no
-- such group names is left, and no other. The password goes to the game's join calls and nowhere else: nothing here prints, records or shows it, or the
-- channel's name. Nothing here changes a channel's password, owner or members.
local _, ns = ...
ns = ns or {}

local Channels = {}
ns.Channels = Channels

Channels.FIRST = 20  -- seconds after login: the game's own channels have their numbers by then
Channels.CHECK = 3   -- after the first join call, before the second
Channels.AGAIN = 10  -- from one round of joining to the next
Channels.ROUNDS = 7  -- the first and six retries
Channels.SWEEP = 5
Channels.WINDOWS = 10 -- chat windows, where the game doesn't say

Channels.held = {}   -- slug -> { slug, name, password, state ("joining", "joined" or "failed"), run }
Channels.ready = false

Channels.TEXT = { -- for Joe to read
  joined = "group %s channel: joined.",
  joining = "group %s channel: not joined yet.",
  failed = "Couldn't join the channel for %s, so changes pass between members through the desktop app only. "
    .. "If your chat channels are full, leave one and type /reload.",
  ignored = "ignored on group channels: %d from people not in the group, %d naming another group.",
}

local secret = ns.secret

local function after(delay, fn)
  if C_Timer and C_Timer.After then C_Timer.After(delay, ns.guarded("Channels timer", function() fn() end)) end
end

-- The game's number for a channel the character is in, or nil. Read afresh each time: it is never assumed to stay put.
function Channels.number(name)
  local n = GetChannelName(name)
  if not secret(n) and type(n) == "number" and n > 0 then return n end
  return nil
end

---------------------------------------------------------------------------------------------- what I have joined

-- `db.channels[<my roster key>]` lists the channels this character has asked the game to join (Q208), written before the
-- asking and saved with the rest. Only a channel on the list is ever left: one the player set up is never on it.

local function has(list, name)
  for i, n in ipairs(list) do
    if n == name then return i end
  end
  return nil
end

-- Puts `name` on my list. False when it can't be kept, and then the channel isn't asked for. A full list gives up its
-- oldest name the character isn't in; a full table of characters gives up another's list, whose channels then stay.
local function remember(name)
  local st, key = ns.state, ns.Receive.myKey()
  if not (st and st.db and not st.readOnly and key) then return false end
  if type(st.db.channels) ~= "table" then st.db.channels = {} end
  local all = st.db.channels
  local list = all[key]
  if not list then
    local keys = ns.Store.sortedKeys(all)
    if #keys >= ns.SavedVars.CHANNEL_CHARACTERS then all[keys[1]] = nil end
    list = {}
    all[key] = list
  end
  if has(list, name) then return true end
  if #list >= ns.SavedVars.CHANNEL_NAMES then
    local gone
    for i, n in ipairs(list) do
      if not Channels.number(n) then
        gone = i
        break
      end
    end
    if not gone then return false end
    table.remove(list, gone)
  end
  list[#list + 1] = name
  return true
end

Channels.goneAt = {} -- name -> when an unwanted one was first seen not to be there

-- Leaves each of my listed channels that `keep` lacks, and takes it off the list once it has stayed gone for a round
-- of joining (a join asked for just before may still arrive).
local function leaveOthers(keep)
  local db, key = ns.state.db, ns.Receive.myKey()
  local list = type(db.channels) == "table" and db.channels[key]
  if not list then return end
  local now = GetTime()
  for i = #list, 1, -1 do
    local name = list[i]
    if keep[name] then
      Channels.goneAt[name] = nil
    elseif Channels.number(name) then
      Channels.goneAt[name] = nil
      ns.call("channel leave", LeaveChannelByName, name)
    elseif not Channels.goneAt[name] then
      Channels.goneAt[name] = now
    elseif now - Channels.goneAt[name] >= Channels.AGAIN then
      Channels.goneAt[name] = nil
      table.remove(list, i)
    end
  end
  if #list == 0 then db.channels[key] = nil end
end

---------------------------------------------------------------------------------------------- the chat windows

local function windows()
  local k = type(Constants) == "table" and Constants.ChatFrameConstants
  local n = type(k) == "table" and k.MaxChatWindows or NUM_CHAT_WINDOWS
  return type(n) == "number" and n or Channels.WINDOWS
end

local function lists(frame, name)
  for _, v in pairs(frame.channelList) do
    if not secret(v) and type(v) == "string" and v:lower() == name then return true end
  end
  return false
end

-- Takes the channel out of every chat window that shows it. A window that doesn't is left alone, so the game's own chat
-- tables are written to only when there is something to remove.
local function hide(name)
  for i = 1, windows() do
    local f = _G["ChatFrame" .. i]
    if type(f) == "table" and type(f.channelList) == "table" and lists(f, name) then
      if type(f.RemoveChannel) == "function" then
        ns.call("channel hide", f.RemoveChannel, f, name) -- a chat window, which other addons change
      else
        ns.call("channel hide", ChatFrame_RemoveChannel, f, name)
      end
    end
  end
end

-- True when the character is in the channel; the first time it is found there, the group's sync starts.
local function settle(h)
  if not Channels.number(h.name) then return false end
  hide(h.name)
  if h.state ~= "joined" then
    h.state = "joined"
    ns.Sync.start(h.slug)
  end
  return true
end

local function current(h, run) return Channels.held[h.slug] == h and h.run == run end

local function round(h, run, n)
  if not current(h, run) or settle(h) then return end
  if n > Channels.ROUNDS or not remember(h.name) then
    h.state = "failed" -- the channel limit, or a password someone changed: the group runs on the inbox
    return
  end
  ns.call("channel join", JoinChannelByName, h.name, h.password)
  after(Channels.CHECK, function()
    if not current(h, run) or settle(h) then return end
    ns.call("channel join", JoinTemporaryChannel, h.name, h.password)
    after(Channels.AGAIN - Channels.CHECK, function() round(h, run, n + 1) end)
  end)
end

local function join(h)
  h.run = (h.run or 0) + 1
  h.state = "joining"
  round(h, h.run, 1)
end

-- My groups' channels by slug, or nil while it can't be told: before this session's inbox has been read for groups,
-- with saved data that is read only (it holds no groups of its own), or while the character's whole name can't be read.
local function wanted()
  local st = ns.state
  if not (st and st.db and not st.readOnly) or ns.inboxGroups == nil or ns.inboxGroupsFailed then return nil end
  local key = ns.Receive.myKey()
  if not key then return nil end
  local out = {}
  for _, c in ipairs(ns.Sync.myGroups(key)) do
    local ch = c.g.channel
    if type(ch) == "table" and type(ch.name) == "string" and type(ch.password) == "string" then out[c.slug] = ch end
  end
  return out
end

-- Brings the channels into line with what the saved data says now: lets go of those no longer wanted (a group that
-- stopped counting, or a new channel), what was queued for them first, then joins the new ones.
function Channels.update()
  if not Channels.ready then return end
  local want = wanted()
  if not want then return end
  for slug, h in pairs(Channels.held) do
    local w = want[slug]
    if not w or w.name ~= h.name or w.password ~= h.password then
      Channels.held[slug] = nil
      ns.Sync.forget(slug)
      ns.Send.dropChannel(h.name)
    end
  end
  local keep = {}
  for _, w in pairs(want) do keep[w.name] = true end
  leaveOthers(keep)
  for _, slug in ipairs(ns.Store.sortedKeys(want)) do
    if not Channels.held[slug] then
      local h = { slug = slug, name = want[slug].name, password = want[slug].password }
      Channels.held[slug] = h
      ns.guard("Channels group", join, h) -- one group's failure leaves the others theirs
    end
  end
end

-- A held channel looked at: gone after being in it, it is joined again. One still joining, or that failed, is only
-- looked at.
local function look(h)
  if not settle(h) and h.state == "joined" then join(h) end
end

function Channels.sweep()
  if not Channels.ready then return end
  Channels.update()
  for _, h in pairs(Channels.held) do ns.guard("Channels group", look, h) end
end

-- For the send queue, when the game has no such channel: joins it again if it is still one of mine and hasn't failed.
function Channels.rejoin(name)
  for _, h in pairs(Channels.held) do
    if h.name == name and h.state ~= "failed" then
      if h.state == "joined" and not Channels.number(name) then join(h) end
      return true
    end
  end
  return false
end

-- Whose channel a message came in on: the slug and channel name, or nil. `localID` is the game's number for the channel
-- and `name` its name. A name that is given must be one held, and a number of another held channel then finds nothing;
-- with no name the number alone finds it.
function Channels.from(localID, name)
  local byNumber, byName
  local given = type(name) == "string" and name ~= "" and name:lower() or nil
  for _, h in pairs(Channels.held) do
    if type(localID) == "number" and localID > 0 and Channels.number(h.name) == localID then byNumber = h end
    if given == h.name then byName = h end
  end
  local h = byNumber
  if given then
    h = (not byNumber or byNumber == byName) and byName or nil
  end
  if h then return h.slug, h.name end
  return nil
end

-- Whether `channel` is still the one held for the group.
function Channels.holds(slug, channel)
  local h = Channels.held[slug]
  return h ~= nil and h.name == channel
end

-- Whether the game's sender is on the group's live roster: the only people a group's channel is read from.
function Channels.member(slug, sender)
  local db = ns.state and ns.state.db
  local g = db and ns.Store.activeGroups(db)[slug]
  return g ~= nil and ns.Store.onRoster(g, ns.Ids.rosterKey(sender))
end

---------------------------------------------------------------------------------------------- saying how it stands

local function nameOf(slug)
  local db = ns.state and ns.state.db
  return ns.Inbox.groupName(slug, db and db.groups[slug])
end

-- The sentence for a group whose channel couldn't be joined, or nil (Settings and the check).
function Channels.failure(slug)
  local h = Channels.held[slug]
  if h and h.state == "failed" then return string.format(Channels.TEXT.failed, nameOf(slug)) end
  return nil
end

-- /tintean check: a line per channel, by slug, and what the channels' messages were refused for. No name or password.
function Channels.lines()
  local T, out = Channels.TEXT, {}
  for _, slug in ipairs(ns.Store.sortedKeys(Channels.held)) do
    local state = Channels.held[slug].state
    out[#out + 1] = ns.tag .. " " .. (Channels.failure(slug)
      or string.format(state == "joined" and T.joined or T.joining, nameOf(slug)))
  end
  local n = ns.Receive.counters
  if (n.stranger or 0) + (n.wrong_group or 0) > 0 then
    out[#out + 1] = ns.tag .. " " .. string.format(T.ignored, n.stranger or 0, n.wrong_group or 0)
  end
  return out
end

local baseCheck = ns.check
function ns.check()
  if baseCheck then baseCheck() end
  for _, l in ipairs(Channels.lines()) do ns.out(l) end
end

local frame = type(CreateFrame) == "function" and CreateFrame("Frame") or nil
if frame then
  frame:RegisterEvent("PLAYER_LOGIN")
  ns.onEvent(frame, "Channels", function()
    after(Channels.FIRST, function()
      Channels.ready = true
      Channels.update()
    end)
  end)
end
if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(Channels.SWEEP, ns.guarded("Channels sweep", function() Channels.sweep() end))
end

return Channels
