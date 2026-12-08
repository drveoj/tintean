-- The guild chat store (formats/chat/README.md; formats/game.md section 11): the lines this account has noted and not
-- yet had acknowledged, in `db.chat[<guild key>][<roster key>] = { stream, seq, list, dropped, clock }`, one stream per
-- noting character, and the cleaning a line gets. Pure: callers pass the tables and the clock. Nothing here reads the
-- game.
local _, ns = ...
ns = ns or {}
ns.Chat = ns.Chat or {}

local Streams, Text = ns.Streams, ns.Text

local Store = {}
ns.Chat.Store = Store

Store.KEEP = 14 * 86400    -- older lines are dropped
Store.ACCOUNT_CAP = 3000   -- for each WoW account, oldest first
Store.TEXT_MAX = 255
Store.NAME_MAX = 64

-- Lines said during a boss fight, kept in memory until it ends: { gkey, ckey, line, clock }.
Store.waiting = {}

---------------------------------------------------------------------------------------------- cleaning

-- The game's codes (README section 3, step 1), as patterns tried where a "|" stands, and what each becomes. A link loses
-- what is round its shown text, so its opening and its closing "|h" are codes of their own.
local CODES = {
  { "^||", "|" }, { "^|c%x%x%x%x%x%x%x%x", "" }, { "^|cn[^:|]*:", "" }, { "^|r", "" }, { "^|H[^|]*|h", "" },
  { "^|h", "" }, { "^|T[^|]*|t", "" }, { "^|A[^|]*|a", "" },
}

-- In one pass from the left, so the second "|" of a "||" never starts a code. A "|" that starts none stays.
local function decode(s)
  local out, from = {}, 1
  local at = s:find("|", 1, true)
  while at do
    out[#out + 1] = s:sub(from, at - 1)
    local becomes, last = "|", at
    for _, code in ipairs(CODES) do
      local _, to = s:find(code[1], at)
      if to then
        becomes, last = code[2], to
        break
      end
    end
    out[#out + 1] = becomes
    from = last + 1
    at = s:find("|", from, true)
  end
  out[#out + 1] = s:sub(from)
  return table.concat(out)
end

-- The game's own text or sender as it is kept: all four steps of README section 3, at most `max` characters. "" when
-- nothing is left. Ill-formed bytes go too: one would stop the whole string being read.
function Store.clean(s, max)
  s = Text.utf8(decode(s)):gsub("[\t\n\r]", " "):gsub("[%z\1-\31\127]", ""):gsub(" +", " "):gsub("^ ", ""):gsub(" $", "")
  return (Text.utf8(s, max or Store.TEXT_MAX):gsub(" $", ""))
end

---------------------------------------------------------------------------------------------- the store

local function sound(m)
  return type(m.by) == "string" and type(m.name) == "string" and type(m.text) == "string" and type(m.src) == "string"
end
Store.sound = sound

-- Whether the addon's own setting lets guild chat be sent (on unless saved off).
function Store.enabled(db) return not (type(db.settings) == "table" and db.settings.chat == false) end

---------------------------------------------------------------------------------------------- what was noted

-- Each stream remembers the time and a checksum of the last NOTED lines it noted, sent and switched-off ones included,
-- so that the game's held history never notes one of them again.
Store.NOTED = 300
Store.AGREE = 120 -- seconds apart two times of one line may be (CHAT_AGREE, chat/README.md section 4)

local function mark(by, text) return ns.Crc32.of(by .. "\n" .. text) end

local function remember(e, line)
  if type(e.noted) ~= "table" then e.noted = {} end
  local m = { at = line.at, crc = mark(line.by, line.text) }
  e.noted[#e.noted + 1] = m
  while #e.noted > Store.NOTED do table.remove(e.noted, 1) end
end

-- Which of a history read's `lines` are still to be noted for the stream `e` (nil: none yet), in their order. Each
-- remembered line answers for one of them, the closest pairs first. None from before `e.from`, or from before the
-- setting was last turned back on.
function Store.unnoted(db, e, lines)
  local from = math.max(e and e.from or 0, type(db.settings) == "table" and tonumber(db.settings.chatSince) or 0)
  local pairs_, known, used = {}, {}, {}
  for i, line in ipairs(lines) do
    local crc = mark(line.by, line.text)
    for _, m in ipairs(e and type(e.noted) == "table" and e.noted or {}) do
      local gap = math.abs(m.at - line.at)
      if m.crc == crc and gap <= Store.AGREE then pairs_[#pairs_ + 1] = { i = i, m = m, gap = gap } end
    end
  end
  table.sort(pairs_, function(a, b)
    if a.gap ~= b.gap then return a.gap < b.gap end
    return a.i < b.i
  end)
  for _, p in ipairs(pairs_) do
    if not known[p.i] and not used[p.m] then known[p.i], used[p.m] = true, true end
  end
  local out = {}
  for i, line in ipairs(lines) do
    if not known[i] and line.at >= from then out[#out + 1] = line end
  end
  return out
end

-- Notes one line, `line` = { at, by, name, text, src }, already cleaned. Returns its seq, or nil.
function Store.note(db, gkey, ckey, line, clock, counters)
  local e = Streams.entry(db, "chat", gkey, ckey, {})
  local seq = Streams.push(e, { at = line.at, by = line.by, name = line.name, text = line.text, src = line.src }, clock)
  if not seq then return nil end
  remember(e, line)
  Store.enforce(db, counters)
  return seq
end

-- Over the account's cap the oldest lines go, and are counted.
function Store.enforce(db, counters)
  local total, entries = 0, {}
  Streams.each(db.chat, function(e)
    total = total + #e.list
    entries[#entries + 1] = e
  end)
  for _ = Store.ACCOUNT_CAP + 1, total do
    local from, i = Streams.oldest(entries)
    Streams.drop(from, i, 1, counters, "chat_dropped")
  end
end

-- The inbox's acks drop what the server has kept. Returns how many lines went.
function Store.ack(db, acks, counters)
  local n = Streams.ack(db.chat, acks)
  Streams.bump(counters, "chat_acked", n)
  return n
end

function Store.hold(gkey, ckey, line, clock)
  Store.waiting[#Store.waiting + 1] = { gkey = gkey, ckey = ckey, line = line, clock = clock }
end

-- The fight is over: what waited is noted, each line on its own.
function Store.flush(db, counters)
  local waiting = Store.waiting
  Store.waiting = {}
  for _, w in ipairs(waiting) do ns.guard("Chat line", Store.note, db, w.gkey, w.ckey, w.line, w.clock, counters) end
end

-- Every line held or waiting for the guild `gkey` goes, or for every guild without it. A stream keeps its id and its
-- seq: the server allows a character only a few streams.
function Store.purge(db, gkey)
  local all = type(db.chat) == "table" and db.chat or {}
  Streams.each(gkey and { all[gkey] } or all, function(e)
    e.list, e.dropped = {}, 0
  end)
  local waiting = {}
  for _, w in ipairs(Store.waiting) do
    if gkey and w.gkey ~= gkey then waiting[#waiting + 1] = w end
  end
  Store.waiting = waiting
end

-- The addon's own setting turned off. What the last logout wrote for the app goes too, should this logout's export fail.
function Store.switchedOff(db)
  Store.purge(db)
  if type(db.out) == "table" then db.out.chat = nil end
end

-- The addon's own setting turned back on: no history from before now is taken, by any character of the account.
function Store.switchedOn(db)
  local now = ns.Moments.Clock.now()
  if now then db.settings.chatSince = now end
end

-- Whether the guild keeps guild chat, as the website said (`guild.chatOn`). Off deletes what is held for it.
function Store.setOn(db, slug, guild, on)
  guild.chatOn = on
  if on then return end
  local gkey = ns.Export.circleKey(guild)
  if gkey then Store.purge(db, gkey) end
  if type(db.out) == "table" and type(db.out.chat) == "table" then db.out.chat[slug] = nil end
end

-- A guild's inbox payload `chat` ({ on, acked }, README section 7); without one nothing is said either way. A file
-- written before a copy pasted since says nothing about the switch.
function Store.fromPayload(db, slug, guild, chat, at, counters)
  if type(chat) ~= "table" or chat == ns.Json.null then return end
  if type(chat.on) == "boolean" and at >= (guild.pasted or 0) then Store.setOn(db, slug, guild, chat.on) end
  Store.ack(db, ns.Inbox.firstAcks(chat.acked), counters)
end

-- At login: the setting, shape repair, age and the cap.
function Store.prune(db, now, counters)
  if type(db.chat) ~= "table" then db.chat = {} end
  if not Store.enabled(db) then Store.purge(db) end
  -- A stream from before lines were remembered can't tell which it has sent, so it takes no history from before now.
  Streams.prune(db.chat, now - Store.KEEP, counters, { damaged = "chat_damaged", sound = sound, each = function(e)
    if type(e.from) ~= "number" then e.from = nil end
    if type(e.noted) ~= "table" then
      e.noted = {}
      if e.seq > 0 then e.from = now end
    end
  end })
  Store.enforce(db, counters)
end

-- The batch for one character's stream, carrying `list` (its lowest seqs).
function Store.batch(e, ckey, list)
  local out = ns.Json.array()
  for i, m in ipairs(list) do
    out[i] = { seq = m.seq, at = m.at, by = m.by, name = m.name, text = m.text, src = m.src }
  end
  return Streams.batch(e, ckey, out)
end

return Store
