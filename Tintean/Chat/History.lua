-- The game's held guild chat (decisions.md, 29 Nov, M24 section 3; Q137): read a while after login and after leaving
-- an instance, so that lines said while nobody's addon was running are noted too. The same switches as live lines, and
-- nothing during a chat lockdown or a boss fight. What the game gives here is unproven, so every call goes through
-- ns.call and every value is looked at before use: a missing call or an unexpected answer means nothing is done.
-- Only the guild's own stream is read, never officer chat.
local _, ns = ...
ns = ns or {}
ns.Chat = ns.Chat or {}

local Store, Capture, Streams = ns.Chat.Store, ns.Chat.Capture, ns.Streams

local History = {}
ns.Chat.History = History

History.WAIT = 30    -- seconds after login or leaving an instance
History.ANSWER = 5   -- seconds for the server to send what was asked for
History.MAX = 100    -- the newest lines looked at
local GUILD_STREAM = 1 -- Enum.ClubStreamType.Guild

History.totals = nil -- { read, noted } once the game has answered this session
local inside, waiting = false, false

-- One game call's first answer, or nil: for a missing function, an error or a secret.
local function ask(name, ...)
  local ok, v = ns.call("Chat history " .. name, C_Club and C_Club[name], ...)
  if ok and not ns.secret(v) then return v end
end

local function list(v) return type(v) == "table" and v or {} end

-- The switches are on, and the game allows chat to be read now.
local function allowed()
  if Capture.fighting() or ns.Gate.encounter() then return nil end
  if ns.closed(C_ChatInfo and C_ChatInfo.InChatMessagingLockdown) then return nil end
  return Capture.target()
end

local function guildStream()
  local club = ask("GetGuildClubId")
  if not club then return nil end
  for _, s in ipairs(list(ask("GetStreams", club))) do
    if not ns.secret(s) and type(s) == "table" and not ns.secret(s.streamType) and s.streamType == GUILD_STREAM then
      return club, s.streamId
    end
  end
end

-- A held message as { at, text, sender }, or nil. The text and sender may be secret: Capture.read asks.
local function message(m)
  if ns.secret(m) or type(m) ~= "table" or ns.secret(m.destroyed) or m.destroyed then return nil end
  local id, author = m.messageId, m.author
  if ns.secret(id) or type(id) ~= "table" or ns.secret(author) or type(author) ~= "table" then return nil end
  local epoch = id.epoch -- microseconds
  if ns.secret(epoch) or type(epoch) ~= "number" or not (epoch > 0 and epoch < 2 ^ 52) then return nil end
  return { at = math.floor(epoch / 1000000), text = m.content, sender = author.name }
end

-- The held messages, oldest first, the newest MAX of them.
local function held(club, stream)
  local all = {}
  for _, range in ipairs(list(ask("GetMessageRanges", club, stream))) do
    if not ns.secret(range) and type(range) == "table" then
      for _, m in ipairs(list(ask("GetMessagesInRange", club, stream, range.oldestMessageId, range.newestMessageId))) do
        all[#all + 1] = message(m)
      end
    end
  end
  table.sort(all, function(a, b) return a.at < b.at end)
  while #all > History.MAX do table.remove(all, 1) end
  return all
end

function History.read()
  local db, gkey = allowed()
  if not db then return end
  local ckey = Capture.me()
  if not ckey then return end
  local club, stream = guildStream()
  if not club then return end
  local now = ns.Moments.Clock.now()
  if not now then return end
  local messages = held(club, stream)
  History.totals = History.totals or { read = 0, noted = 0 }
  History.totals.read = History.totals.read + #messages
  local lines = {}
  for _, m in ipairs(messages) do
    local line = m.at >= now - Store.KEEP and Capture.read(m.text, m.sender, "history")
    if line then
      line.at = m.at
      lines[#lines + 1] = line
    end
  end
  for _, line in ipairs(Store.unnoted(db, Streams.entry(db, "chat", gkey, ckey), lines)) do
    if Store.note(db, gkey, ckey, line, "server", ns.state.counters) then
      History.totals.noted = History.totals.noted + 1
    end
  end
end

-- Asks the server for the guild's recent lines (it holds none for a client until asked), then reads them.
local function request()
  waiting = false
  if not allowed() then return end
  local club, stream = guildStream()
  if not club then return end
  ask("FocusStream", club, stream) -- never unfocused: the game's own guild window may be using it
  ask("RequestMoreMessagesBefore", club, stream, nil, History.MAX)
  C_Timer.After(History.ANSWER, ns.guarded("Chat history read", History.read))
end

-- PLAYER_ENTERING_WORLD: a login or /reload, or the world after an instance.
function History.entered(initial, reload)
  local was = inside
  local ok, now = ns.call("Chat history instance", IsInInstance)
  inside = ok and now == true
  if type(C_Club) ~= "table" or waiting or not (initial or reload or (was and not inside)) then return end
  waiting = true
  C_Timer.After(History.WAIT, ns.guarded("Chat history", request))
end

return History
