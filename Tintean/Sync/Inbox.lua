-- The inbox reader (formats/game.md sections 7 and 12). The desktop app writes Tintean_Inbox; the game runs it as
-- Lua and this reads the table it set. Nothing from it is ever run: no loadstring, no load, no setfenv.
--   Inbox.read(inbox, addonLoaded, guildName, now, opts) -> result { state, slug, entry, payload, at, rev, crc, ... }
--   Inbox.run(db, counters, inbox, addonLoaded, guildName, now, opts) -> result (the guild in `db` is replaced whole, or not at all)
-- States: absent, damaged, newer, never (the stub), too_large, other_guild, old, fresh. old and fresh are applied.
--   Inbox.runGroups(db, counters, inbox, addonLoaded, now, opts) -> { list = { result per entry with data }, damaged }, or nil
-- when the file has no list of groups (db.groups, by the same reader and applier as the guild's).
-- Store.prune runs here, once the whole payload is in, and nowhere in the middle of a read.
local _, ns = ...
ns = ns or {}

local Inbox = {}
ns.Inbox = Inbox

local Json, Store, Validate, Order, Pack, Crc32 = ns.Json, ns.Store, ns.Validate, ns.Order, ns.Pack, ns.Crc32
local null = Json.null
local floor = math.floor

Inbox.FORMAT = 1
Inbox.MAX_ENTRIES = 4         -- guilds in the file, and groups with data; further ones are not looked at
Inbox.MAX_LISTED = 64         -- the longest list that is read: the groups' also names those with no data
Inbox.MAX_RECORDS = 10000     -- records read from one payload (a payload is at most 1 MiB of JSON)
Inbox.MAX_WORDS = 50
Inbox.MAX_ACKS = 50
Inbox.MAX_AHEAD = 200
Inbox.OLD_DAYS = 3
Inbox.SLACK = 120             -- the forgery rule's allowance for one clock read at two moments
Inbox.MAX_RECORD_CHARS = 16384
local MAX_SAFE = 9007199254740991

local function bump(counters, name, n)
  if counters then counters[name] = (counters[name] or 0) + (n or 1) end
end

local function isInt(x) return type(x) == "number" and x == floor(x) and x >= 0 and x <= MAX_SAFE end
Inbox.isInt = isInt
local function isObj(v) return type(v) == "table" and v ~= null and Json.isObject(v) end
local function isList(v) return type(v) == "table" and v ~= null and Json.isArray(v) end

-- The key a game guild is found by: the CRC-32 of its name with ASCII letters lower-cased and spaces trimmed.
function Inbox.key(name)
  name = (name or ""):gsub("[A-Z]", string.lower):match("^ *(.-) *$")
  return Crc32.of(name)
end

-- A plain sequence 1..n of at most `max` values, else nil.
local function sequence(t, max)
  if type(t) ~= "table" then return nil end
  local n = 0
  for k in pairs(t) do
    n = n + 1
    if n > max or type(k) ~= "number" or k ~= floor(k) or k < 1 then return nil end
  end
  for i = 1, n do
    if t[i] == nil then return nil end
  end
  return n
end

local function slugOk(s) return type(s) == "string" and #s >= 1 and #s <= 64 and s:find("^[a-z0-9%-]+$") ~= nil end
Inbox.slugOk = slugOk

-- A group's entry; a guild's also carries its `key`.
local function entryOk(e) return type(e) == "table" and slugOk(e.slug) and type(e.data) == "string" end
local function guildEntryOk(e) return entryOk(e) and isInt(e.key) and e.key <= 4294967295 end
-- A group's entry with no data: still the person's group, with nothing to apply but the guild it is in (`guild`, absent
-- when it is in none).
local function namedOnly(e)
  return type(e) == "table" and e.data == nil and slugOk(e.slug) and (e.guild == nil or slugOk(e.guild))
end

local function done(state, extra)
  extra = extra or {}
  extra.state = state
  return extra
end

-- Which of fresh and old: the file's own age against three days, unless a guildmate has sent something newer.
-- Caveat: `peerNewer` is read when the file is read (at login, before any guildmate has spoken), so old stays old
-- for the session unless a later task re-evaluates it; a skipped (already applied) read is judged the same way.
local function ageState(at, now, peerNewer)
  if not peerNewer and now - at > Inbox.OLD_DAYS * 86400 then return "old" end
  return "fresh"
end

-- What is wrong with the file as a whole: a state, or nil and the length of its list of guilds.
local function fileState(inbox, addonLoaded, now)
  if inbox == nil then return addonLoaded and "damaged" or "absent" end
  if type(inbox) ~= "table" then return "damaged" end
  if not isInt(inbox.v) then return "damaged" end
  if inbox.v > Inbox.FORMAT then return "newer" end
  if not isInt(inbox.at) then return "damaged" end
  if inbox.at == 0 then return "never" end
  if inbox.at > now + Inbox.SLACK then return "damaged" end
  local n = sequence(inbox.guilds, Inbox.MAX_LISTED)
  if not n then return "damaged" end
  return nil, n
end

-- Whether any record claims a rev above the payload's own: no server's snapshot does.
local function aboveRev(payload)
  for i = 1, math.min(#payload.records, Inbox.MAX_RECORDS) do
    local r = payload.records[i]
    if type(r) == "table" and type(r.rev) == "number" and r.rev > payload.rev then return true end
  end
  return false
end
Inbox.aboveRev = aboveRev -- a pasted copy is held to the same

-- One entry's data, decoded and checked against the file around it. `base` is the result so far (slug, at);
-- `ours(payload)` says whether the payload is the one the entry names.
local function readEntry(entry, base, now, opts, known, ours)
  local state = ageState(base.at, now, opts.peerNewer)
  base.len = #entry.data
  -- The cap is on the characters after the prefix: say too_large before any work on them.
  if #entry.data > Pack.MAX_CHARS + #Pack.PREFIX then return done("too_large", base) end
  base.crc = Crc32.hex(entry.data)
  if known and known(entry.slug, base.at, base.crc, base.len) then
    base.skipped, base.state = true, state
    return base
  end
  local payload, code = Pack.unpackInbox(entry.data)
  if not payload then
    return done(code == "newer" and "newer" or (code == "too_large" and "too_large" or "damaged"), base)
  end
  if payload.t ~= "inbox" or not ours(payload) then return done("damaged", base) end
  if not isInt(payload.rev) or not isInt(payload.floor) or not isInt(payload.at) then return done("damaged", base) end
  if payload.floor > payload.rev or payload.at > base.at + Inbox.SLACK then return done("damaged", base) end
  if payload.person ~= nil and not (type(payload.person) == "string" and #payload.person <= 32
      and payload.person:find("^[A-Za-z0-9_%-]+$")) then
    return done("damaged", base)
  end
  if payload.leftOut ~= nil and not isList(payload.leftOut) then return done("damaged", base) end
  if payload.epoch ~= nil and not (isInt(payload.epoch) and payload.epoch >= 0) then return done("damaged", base) end
  if aboveRev(payload) then return done("damaged", base) end
  base.state, base.payload, base.rev = state, payload, payload.rev
  return base
end

-- `known(slug, at, crc, len)` may answer true when this very file was applied already (idempotence): the payload is
-- not decoded again. Names and numbers in the payload must agree with the file around it, or the whole entry is damaged.
function Inbox.read(inbox, addonLoaded, guildName, now, opts, known)
  local bad, n = fileState(inbox, addonLoaded, now)
  if bad then return done(bad) end

  local want = Inbox.key(guildName)
  local entry
  for i = 1, math.min(n, Inbox.MAX_ENTRIES) do
    local e = inbox.guilds[i]
    if type(e) == "table" and e.key == want then
      if not guildEntryOk(e) then return done("damaged") end
      entry = e
      break
    end
  end
  if not entry then return done("other_guild", { at = inbox.at }) end

  local base = { slug = entry.slug, at = inbox.at, key = entry.key }
  return readEntry(entry, base, now, opts or {}, known, function(p)
    -- The payload's own guild name must hash to the key it was found under.
    return p.guild == entry.slug and type(p.name) == "string" and Inbox.key(p.name) == want
  end)
end

-- The channel's name and password (decisions.md 29 Nov, section 8): the name starts "tn", and both are lower-case letters
-- and digits, so neither can be anything else when the addon comes to join.
local function channelWord(s) return type(s) == "string" and #s <= 31 and s:find("^[a-z0-9]+$") ~= nil end

local function channelOk(c)
  return isObj(c) and channelWord(c.name) and c.name:sub(1, 2) == "tn" and channelWord(c.password)
end

-- A group payload's own fields (formats/game.md section 12, Groups): it names itself in `group`; `guild` is the guild it
-- is in, or null.
local function groupOurs(p, slug)
  return p.group == slug and (p.guild == null or slugOk(p.guild))
    and type(p.name) == "string" and #p.name >= 1 and #p.name <= 200
    and type(p.mode) == "string" and #p.mode <= 16 and p.mode:find("^[a-z]+$") ~= nil
    and channelOk(p.channel)
end
Inbox.groupOurs = groupOurs -- a pasted group's snapshot says the same of itself

local function readGroup(entry, at, now, opts, known)
  local base = { slug = entry.slug, at = at, group = true }
  return readEntry(entry, base, now, opts, known, function(p) return groupOurs(p, entry.slug) end)
end

local HEX = "[0-9a-f]"
local SEEN_BY_PERSON = "^(" .. HEX:rep(8) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(12)
  .. "):p:(" .. ("[A-Za-z0-9_%-]"):rep(12) .. ")$" -- the server's handle is base64url
local SIGNUP_BY_CHARACTER = "^(" .. HEX:rep(8) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(12)
  .. "):c:(" .. HEX:rep(8) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(4) .. "%-" .. HEX:rep(12) .. ")$"

local V = Validate.is
local function intIn(x, lo, hi) return V.int(x) and x >= lo and x <= hi end
local function nullable(x, check) return x == nil or x == null or check(x) end
local function shortText(x, max, min) return type(x) == "string" and #x <= max * 4 and Validate.text(x, max, min or 0) ~= nil end
local function nameOk(x) return type(x) == "string" and #x <= 320 and Validate.len(x) <= 80 and not Validate.hasControl(x) end

-- Server-side bodies are wider than a game change's (group events, counts, a roster's fields, ranks' officer ticks, the
-- person form of seen); each is checked for type and bound here, never for the pacing or rank rules (the server's job).
local BODY = {}

function BODY.event(b)
  if not shortText(b.title, 80, 1) then return false end
  if type(b.activity) ~= "string" or not Validate.ACTIVITIES[b.activity] then return false end
  if not V.sec(b.starts) or not intIn(b.minutes, 1, 10080) then return false end
  if not nullable(b.size, function(x) return intIn(x, 1, 40) end) then return false end
  if not nullable(b.want, function(w)
        if not V.obj(w) then return false end
        for _, r in ipairs({ "tank", "healer", "dps" }) do
          if not nullable(w[r], function(x) return intIn(x, 0, 40) end) then return false end
        end
        return true
      end) then
    return false
  end
  if not nullable(b.notes, function(x) return shortText(x, 2000) end) then return false end
  if b.cancelled ~= nil and type(b.cancelled) ~= "boolean" then return false end
  if not nullable(b.place, function(p) return V.obj(p) and V.uuid(p.ref) and nullable(p.name, nameOk) end) then return false end
  if not nullable(b.group, function(g)
        return V.obj(g) and type(g.slug) == "string" and #g.slug <= 64 and nullable(g.name, nameOk)
      end) then
    return false
  end
  if not nullable(b.counts, function(c)
        if not V.obj(c) then return false end
        local n = 0
        for k, x in pairs(c) do
          n = n + 1
          if n > 10 or type(k) ~= "string" or #k > 16 or not intIn(x, 0, 1000000) then return false end
        end
        return true
      end) then
    return false
  end
  return true
end

local function statusFields(b)
  if b.status ~= "yes" and b.status ~= "no" and b.status ~= "maybe" then return false end
  if not nullable(b.role, function(x) return x == "tank" or x == "healer" or x == "dps" end) then return false end
  return nullable(b.note, function(x) return shortText(x, 200) end)
end

function BODY.signup(b, id)
  local event, roster = Validate.splitSignupId(id)
  if not event then event = id:match(SIGNUP_BY_CHARACTER) end
  if b.event ~= event then return false end
  if roster then
    if b.roster ~= roster then return false end
  elseif b.roster ~= nil and b.roster ~= null then
    return false
  end
  if not nullable(b.name, nameOk) then return false end
  return statusFields(b)
end

function BODY.bulletin(b)
  if not shortText(b.title, 80, 1) or not shortText(b.text, 600) then return false end
  if not nullable(b.event, V.uuid) then return false end
  if b.pinned ~= nil and type(b.pinned) ~= "boolean" then return false end
  return nullable(b.expires, V.sec)
end

function BODY.roster(b)
  if not shortText(b.first, 80, 1) or not shortText(b.second, 80) then return false end
  if not intIn(b.rank, 0, 9) or type(b.officer) ~= "boolean" then return false end
  if not nullable(b.rankName, function(x) return shortText(x, 40) end) then return false end
  if not nullable(b.level, function(x) return intIn(x, 0, 100) end) then return false end
  if not nullable(b.class, function(x) return shortText(x, 40) end) then return false end
  return nullable(b.person, function(x) return type(x) == "string" and #x <= 32 and x:find("^[A-Za-z0-9_%-]+$") ~= nil end)
end

function BODY.seen(b, id)
  local bulletin, handle = id:match(SEEN_BY_PERSON)
  if bulletin then
    return b.bulletin == bulletin and b.person == handle and (b.roster == nil or b.roster == null)
  end
  local bl, roster = Validate.splitSignupId(id)
  return b.bulletin == bl and b.roster == roster and (b.person == nil or b.person == null)
end

function BODY.ranks(b)
  if not V.array(b.names) or #b.names < 1 or #b.names > 10 then return false end
  for i = 1, #b.names do
    if not nullable(b.names[i], function(x) return shortText(x, 40, 1) end) then return false end
  end
  if b.officer ~= nil then
    if not V.array(b.officer) or #b.officer > 10 then return false end
    for i = 1, #b.officer do
      if type(b.officer[i]) ~= "boolean" then return false end
    end
  end
  return true
end

-- A server version as the inbox gives it. Returns the clean record, or nil and "skip" (unknown kind) or "bad".
local function checkRecord(raw)
  if not isObj(raw) or type(raw.kind) ~= "string" then return nil, "bad" end
  if not Validate.KINDS[raw.kind] then return nil, "skip" end
  local kind, id = raw.kind, raw.id
  local idOk = Validate.idOk(kind, id)
  if not idOk and type(id) == "string" then
    if kind == "seen" then idOk = id:find(SEEN_BY_PERSON) ~= nil
    elseif kind == "signup" then idOk = id:find(SIGNUP_BY_CHARACTER) ~= nil end
  end
  if not idOk or not V.cid(raw.cid) then return nil, "bad" end
  if not intIn(raw.rev, 1, MAX_SAFE) or not V.sec(raw.at) or type(raw.deleted) ~= "boolean" then return nil, "bad" end
  local author = raw.author
  if author == nil then author = null end
  if author ~= null and not (V.obj(author) and V.rosterKey(author.roster) and nameOk(author.name)) then return nil, "bad" end
  local body = raw.body
  if raw.deleted then
    if body ~= nil and body ~= null then return nil, "bad" end
    body = null
  elseif not isObj(body) or not BODY[kind](body, id) then
    return nil, "bad"
  end
  local rec = { id = id, kind = kind, rev = raw.rev, cid = raw.cid, author = author, at = raw.at, deleted = raw.deleted, body = body }
  local r = raw.refused
  if isObj(r) and V.cid(r.cid) and type(r.reason) == "string" and #r.reason <= 40 then
    rec.refused = { cid = r.cid, reason = r.reason }
  end
  local json = Json.encode(rec)
  if not json or #json > Inbox.MAX_RECORD_CHARS then return nil, "bad" end
  return rec
end

Inbox.checkRecord = checkRecord -- Sync checks a peer's server-shaped records with the same rules

local function cleanWarnings(list)
  if not isList(list) then return nil end
  local out = Json.array({})
  for i = 1, #list do
    if #out >= 10 then break end
    local w = list[i]
    if isObj(w) and type(w.code) == "string" and #w.code <= 40 and w.code:find("^[a-z_]+$") and V.warningRef(w.ref)
        and type(w.text) == "string" and #w.text <= 4000 and Validate.len(w.text) <= 1000 then
      out[#out + 1] = { code = w.code, ref = w.ref, text = w.text }
    end
  end
  return out
end

local function cleanWords(list, counters)
  local out = {}
  if not isList(list) then return out end
  for i = 1, #list do
    if #out >= Inbox.MAX_WORDS then
      bump(counters, "over_cap_words")
      break
    end
    local w = list[i]
    local warnings = isObj(w) and cleanWarnings(w.warnings)
    local ok = warnings and V.cid(w.cid) and type(w.id) == "string" and Validate.idOk("signup", w.id)
      and isObj(w.body) and statusFields(w.body) and isInt(w.rev) and isInt(w.refusedAt)
    if ok then
      local event, roster = Validate.splitSignupId(w.id)
      ok = w.event == event and w.roster == roster
    end
    if ok then
      out[#out + 1] = { cid = w.cid, id = w.id, event = w.event, roster = w.roster, rev = w.rev,
        refusedAt = w.refusedAt, body = { status = w.body.status, role = w.body.role, note = w.body.note }, warnings = warnings }
    else
      bump(counters, "bad_word")
    end
  end
  return out
end

local function cleanAhead(list, counters)
  local out = {}
  if not isList(list) then return out end
  for i = 1, #list do
    if #out >= Inbox.MAX_AHEAD then
      bump(counters, "over_cap_ahead")
      break
    end
    local a = list[i]
    local warnings = isObj(a) and cleanWarnings(a.warnings)
    if warnings and V.uuid(a.event) and V.rosterKey(a.roster) then
      out[#out + 1] = { event = a.event, roster = a.roster, warnings = warnings }
    else
      bump(counters, "bad_ahead")
    end
  end
  return out
end

-- The person's own sign-ups on their groups' events (decisions.md M33.12, 11.3; game.md section 12): `mine` replaces what is
-- held whole, and absent means none. It is kept only when the logged-in character's roster record is found (and, for an
-- inbox, carries the inbox's `person`, the rule for words), and only for that character's own roster key. A paste carries no
-- person, but only the signed-in person's rows, so the roster key is the check. Pending edits in it stay and are rebased.
-- Never in a digest, `pd`, `chg` or a transfer: nothing else reads it.
Inbox.MAX_MINE = 300

-- Whether the roster key is the logged-in character's (`me`, a roster record) or another character of the same person.
local function ofPerson(guild, me, key)
  if key == me.id then return true end
  local person = me.body and me.body.person
  local rr = type(person) == "string" and Store.current(guild, "roster", key) or nil
  return rr ~= nil and type(rr.body) == "table" and rr.body.person == person
end

-- A sign-up of mine that the server now holds as a no, authored by another of my own characters, over a version I held
-- at a lower rev: the one-character rule moved it. Tell the person, on the same notice as a change from the website.
local function noticeMoved(guild, me, old, m, now)
  for slot, r in pairs(m.records) do
    local was = old.records and old.records[slot]
    local au = type(r.author) == "table" and r.author.roster or nil
    local roster = select(2, Validate.splitSignupId(r.id))
    -- a pending edit on the slot is told by settleMine; a held no is not news again
    if was and not m.pending[slot] and was.body.status ~= "no" and was.rev < r.rev and not r.deleted and r.body.status == "no" and au and au ~= roster and ofPerson(guild, me, au) then
      guild.notices[r.cid] = { kind = "changed", cid = r.cid, id = r.id, web = true, at = now }
    end
  end
end

function Inbox.applyMine(guild, payload, counters, paste, now)
  local old = guild.mine or Store.newMine()
  local m = { rev = 0, records = {}, pending = {}, may = {} }
  for slot, p in pairs(old.pending or {}) do m.pending[slot] = p end
  guild.mine = m
  local raw, meRec = payload.mine, nil
  if isObj(raw) and ns.Edit then
    local me = ns.Edit.me(guild)
    local b = me and me.body
    -- An unknown character name at read time (no roster record yet) leaves `me` nil: `mine` is empty until the next inbox or paste.
    -- A paste has no person to compare; if the guild already holds one, a paste that names another is not ours.
    local pasteOk = paste and (payload.person == nil or payload.person == null or guild.person == nil or payload.person == guild.person)
    meRec = me
    local trusted = type(b) == "table" and (pasteOk or (not paste and type(b.person) == "string" and b.person == payload.person))
    if trusted and isInt(raw.rev) and raw.rev >= 0 then
      m.rev = raw.rev
      for _, w in ipairs(isList(raw.may) and raw.may or {}) do
        if isObj(w) and V.uuid(w.event) and V.rosterKey(w.roster) then
          if w.roster == me.id and #m.may < Inbox.MAX_MINE then m.may[#m.may + 1] = { event = w.event, roster = w.roster } end
        else
          bump(counters, "bad_mine")
        end
      end
      local list = isList(raw.records) and raw.records or {}
      for i = 1, math.min(#list, Inbox.MAX_MINE) do
        local r = list[i]
        -- A sign-up the server holds with no head comes as rev 0 and cid "srv-0": checked as rev 1 and a cid of the usual length.
        local head0 = isObj(r) and r.rev == 0 and r.cid == "srv-0"
        -- checkRecord wants rev >= 1 and a cid of 8+ characters: lend it both, then put the server's own back on the raw row and the clean copy.
        if head0 then r.rev, r.cid = 1, "srv-0-000" end
        local rec = checkRecord(r)
        if head0 then r.rev, r.cid = 0, "srv-0" end
        if rec and rec.kind == "signup" then
          local _, roster = Validate.splitSignupId(rec.id)
          -- the logged-in character's own, and (for the one-character notice) the person's other characters'
          if ofPerson(guild, me, roster) then
            if head0 then rec.rev, rec.cid = 0, "srv-0" end
            m.records[Store.slot("signup", rec.id)] = rec
          end
        elseif not rec then
          bump(counters, "bad_mine")
        end
      end
    end
  end
  Store.rebaseMine(guild)
  now = now or 0
  guild.notices = guild.notices or {}
  if meRec then noticeMoved(guild, meRec, old, m, now) end
  -- My own edits the server took are settled; one that lost is told. A refusal names its cid; else it was the website's.
  for _, l in ipairs(Store.settleMine(guild, now)) do
    local ref = l.r.refused
    local tell = type(ref) == "table" and ref.cid == l.p.cid and { reason = ref.reason, character = l.p.author and l.p.author.name } or nil
    Inbox.noticeFor(guild, l.p, tell, now, m.records, tell == nil)
  end
end

local function shallow(t)
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  return c
end

-- The guild's table with its maps copied one level: a failure while applying leaves the original as it was.
local function workingCopy(g)
  local w = shallow(g)
  for _, f in ipairs({ "records", "pending", "settled", "cursor", "floor", "top", "notices", "dismissed", "seenHere" }) do
    w[f] = shallow(g[f] or {})
  end
  return w
end

-- A pending edit that lost: its cid is settled by Store; tell the person why (a word, a refusal, or "changed first").
-- `recs` is where the server's versions are held (a group sign-up's are in `mine`).
local function noticeFor(guild, p, tell, now, recs, web)
  if not p.own then return end
  recs = recs or guild.records
  local took = recs[Store.slot(p.kind, p.id)]
  if took and took.cid == p.cid then return end -- the server took it: nothing lost
  local word
  for _, w in ipairs(guild.words or {}) do
    if w.cid == p.cid then word = w end
  end
  local n
  if word then
    n = { kind = "word", cid = p.cid, event = word.event }
  elseif tell and tell.reason == "needs_ack" then -- a guildmate's app carried it: nothing to read (game.md section 9)
    local event = Validate.splitSignupId(p.id)
    local held = recs[Store.slot(p.kind, p.id)]
    n = { kind = "needs_ack_relayed", cid = p.cid, id = p.id, event = event, rev = held and held.rev,
      reason = tell.reason, character = tell.character }
  elseif tell then
    n = { kind = "refused", cid = p.cid, id = p.id, reason = tell.reason, character = tell.character }
  else
    n = { kind = "changed", cid = p.cid, id = p.id, web = web or nil }
  end
  -- What was edited, and an event's or bulletin's title: mine as I wrote it, else (a take-down) the version held. A
  -- refused new one may leave no record to read it from.
  local function titleIn(r)
    local b = r and r.body
    return type(b) == "table" and type(b.title) == "string" and b.title or nil
  end
  n.what = p.kind
  if p.kind == "event" or p.kind == "bulletin" then
    n.title = titleIn(p) or titleIn(recs[Store.slot(p.kind, p.id)])
  end
  n.at = now
  guild.notices[p.cid] = n
end

Inbox.noticeFor = noticeFor -- Sync tells a person their edit lost to a guildmate's record, as an inbox does

-- What the website's data says to a pending edit it beats. In a group only the website changes the person's own sign-up
-- (no peer's version settles one made here), so one that loses with no refusal was changed on tintean.net, as for a
-- group's sign-up in `mine`.
function Inbox.losing(store, group, now)
  return function(p, tell) noticeFor(store, p, tell, now, nil, group and p.kind == "signup" and tell == nil) end
end

-- Rule 4, for an inbox and a paste: pending edits are kept, then set against what is held by the key (a kept peer version
-- can beat one; in a group, a peer's never settles a sign-up or seen mark made here). `lost` is told of each that goes.
function Inbox.settleOutranked(store, group, now, lost)
  for slot, p in pairs(store.pending) do
    local r = store.records[slot]
    local peers = r and group and r.src == "peer" and Store.madeHere(p)
    if r and not peers and Order.compare(Order.pendingKey(p), Order.serverKey(r)) <= 0 then
      store.pending[slot] = nil
      store.settled[p.cid] = now
      lost(p)
    end
  end
end

-- Removes the held version at `slot` as one the server never made. Of a kind the snapshot leaves out (`left`), nothing
-- says what I should hold instead, so that kind's cursor goes back to the start; for the others the snapshot sets it.
function Inbox.dropForged(store, slot, left)
  local kind = store.records[slot].kind
  store.records[slot] = nil
  if left[kind] and store.cursor[kind] then store.cursor[kind] = 0 end
end

-- What a group's payload says of the group itself.
function Inbox.groupFields(store, payload)
  store.name = payload.name
  store.guild = payload.guild ~= null and payload.guild or nil
  store.mode = payload.mode
  store.channel = { name = payload.channel.name, password = payload.channel.password }
  store.notices = store.notices or {}
end

-- When the app's file or a paste last said what a held group is: a file older than this changes nothing of that.
local function touched(g) return math.max(g.inbox and g.inbox.at or 0, g.pasted or 0) end
Inbox.touched = touched

local function recompute(guild)
  for _, k in ipairs(Store.KINDS) do guild.top[k] = 0 end
  for _, r in pairs(guild.records) do
    if r.kind ~= "seen" and (guild.top[r.kind] or 0) < r.rev then guild.top[r.kind] = r.rev end
  end
end

-- Game.md section 7, "The inbox against peers". `res` gets counts.
local function applyPayload(guild, payload, meta, now, counters)
  local fetch, top = payload.at, payload.rev
  local left = {}
  for _, k in ipairs(isList(payload.leftOut) and payload.leftOut or {}) do
    if type(k) == "string" then left[k] = true end
  end
  -- A new epoch (game.md section 7): what the server held is another history. Every server version goes; the pending edits
  -- are set aside while the snapshot is applied, then kept, each keyed by the rev now held for its slot.
  local stashed
  if payload.epoch ~= nil and payload.epoch ~= (guild.epoch or 0) then
    Store.newEpoch(guild, payload.epoch, now, counters, payload.name)
    stashed = {}
    for slot, p in pairs(guild.pending) do
      stashed[slot] = p
      guild.pending[slot] = nil
    end
  end
  guild.words = cleanWords(payload.words, counters)
  guild.ahead = cleanAhead(payload.ahead, counters)
  local lost = Inbox.losing(guild, meta.group, now)

  local accepted, inInbox = {}, {}
  local list = payload.records
  for i = 1, #list do
    if i > Inbox.MAX_RECORDS then
      bump(counters, "inbox_over_cap", #list - Inbox.MAX_RECORDS)
      break
    end
    local rec, why = checkRecord(list[i])
    if rec then
      -- The same id twice in one payload: the highest rev is the one kept (the first, on a tie).
      local slot = Store.slot(rec.kind, rec.id)
      local at = inInbox[slot]
      if not at then
        accepted[#accepted + 1] = rec
        inInbox[slot] = #accepted
      else
        bump(counters, "duplicate_record")
        if rec.rev > accepted[at].rev then accepted[at] = rec end
      end
    elseif why == "skip" then
      bump(counters, "unknown_kind")
    else
      bump(counters, "bad_record")
    end
  end

  -- Rules 2 and 3: what the inbox does not have, at or below its rev, goes; a peer's or a pasted version above it that
  -- was received before the snapshot began cannot be the server's. A pasted one goes even of a kind left out.
  for slot, held in pairs(guild.records) do
    if held.rev > top then
      if (held.src == "paste" or (held.src == "peer" and not left[held.kind]))
          and (held.got or 0) < fetch - Inbox.SLACK then
        Inbox.dropForged(guild, slot, left)
        bump(counters, "forged")
      end
    elseif not left[held.kind] and not inInbox[slot] then
      guild.records[slot] = nil
      bump(counters, "dropped_window")
    end
  end

  -- Rule 1: the inbox replaces what is held, unless that is a peer's higher version received after the snapshot began.
  for _, rec in ipairs(accepted) do
    local slot = Store.slot(rec.kind, rec.id)
    local held = guild.records[slot]
    if held and held.src == "peer" and held.rev > top then
      bump(counters, "kept_peer")
    else
      if held then
        if held.cid ~= rec.cid or held.rev ~= rec.rev then bump(counters, "replaced") end
        guild.records[slot] = nil
      end
      local res = Store.applyServer(guild, rec, now, counters, "inbox")
      for _, p in ipairs(res.dropped) do lost(p, res.tell) end
    end
  end

  if stashed then
    for slot, p in pairs(stashed) do guild.pending[slot] = p end
    Store.rebase(guild)
    Store.settleTaken(guild, now)
  end

  Inbox.settleOutranked(guild, meta.group, now, lost)

  -- Rule 5.
  for _, k in ipairs(Store.KINDS) do
    if not left[k] then guild.cursor[k] = top end
    guild.floor[k] = payload.floor
  end
  guild.key, guild.lastOn, guild.person = meta.key, now, payload.person
  if meta.group then -- no `mine`: a group's own sign-ups are in its records
    -- A file older than a pasted copy changes nothing of the group's name, guild or channel.
    if meta.at >= (guild.pasted or 0) then Inbox.groupFields(guild, payload) end
  else
    Inbox.applyMine(guild, payload, counters, false, now)
  end
  guild.src = "inbox" -- the file now supplies this guild's data; a paste before it no longer describes it
  if not meta.group and type(payload.name) == "string" and #payload.name <= 200 then guild.name = payload.name end
  guild.inbox = { at = meta.at, rev = top, crc = meta.crc, len = meta.len }
  -- The payload is whole: now, and only now, the window rule and the caps.
  Store.prune(guild, now, counters)
  recompute(guild)
end

-- The payload's `moments` ([ { stream, acked } ], at most 50: formats/moments/README.md section 6) drop what the server
-- has kept. A damaged field is ignored; it never fails the read. Also used for the website's snapshot (a paste).
function Inbox.ackMoments(db, acks, counters)
  local M = ns.Moments and ns.Moments.Store
  if not M then return 0 end
  return M.ack(db, Inbox.firstAcks(acks), counters)
end

-- The acks that are read: the first 50 of a list, or nil for anything else.
function Inbox.firstAcks(acks)
  if type(acks) ~= "table" or acks == null then return nil end
  local list = {}
  for i = 1, math.min(#acks, Inbox.MAX_ACKS) do list[i] = acks[i] end
  return list
end

-- Held and not cleared since: Clear zeroes the cursors, and then any file may refill the store.
local function applied(g)
  return g ~= nil and type(g.inbox) == "table" and type(g.inbox.rev) == "number"
    and (g.cursor and g.cursor.event or 0) >= g.inbox.rev
end

-- Inbox.read's `known` over `map` (db.guilds or db.groups).
local function knownIn(map)
  return function(slug, at, crc, len)
    local g = map[slug]
    return applied(g) and g.inbox.at == at and g.inbox.crc == crc and g.inbox.len == len
  end
end

-- map[res.slug] is replaced by a fully applied copy, or left alone when the file was applied before, is older than
-- the one applied, or is not fresh. A new store is made under `name`.
local function applyRead(db, map, counters, res, name, now)
  local held = res.slug and map[res.slug]
  -- A guild held under another key was renamed: the website's file gives this slug to the guild the game names now
  -- (Inbox.read checked the payload's own name against it), so the held store takes the new key and name.
  if held and res.payload and held.key ~= nil and res.key ~= nil and held.key ~= res.key then
    held.key, held.name = res.key, res.payload.name
  end
  if not res.payload then
    if res.skipped then res.rev = held.inbox.rev end
    return res
  end
  -- A stale file of another epoch than the one a peer gave me is not applied (decisions.md M28.1 point 8): it would put the
  -- old epoch back at every login. A fresh file of any epoch still replaces it: the server is the authority.
  if res.state == "old" and held and held.src == "peer" and res.payload.epoch ~= nil
      and res.payload.epoch ~= (held.epoch or 0) then
    res.payload, res.rev = nil, nil
    bump(counters, "inbox_stale_epoch")
    return res
  end
  -- A payload of another epoch is another history: its rev and age are not compared with the one applied (invariant 7).
  local sameEpoch = res.payload.epoch == nil or res.payload.epoch == (held and held.epoch or 0)
  if sameEpoch and applied(held) and (res.at < held.inbox.at or res.payload.rev < held.inbox.rev) then
    res.state, res.payload, res.rev = "older", nil, nil
    bump(counters, "inbox_older")
    return res
  end
  local guild = workingCopy(held or Store.new(name or res.payload.name, now))
  applyPayload(guild, res.payload, res, now, counters)
  map[res.slug] = guild
  Inbox.ackMoments(db, res.payload.moments, counters)
  if map == db.guilds then -- chat is a guild's only; a fault in it is not one in the inbox
    ns.guard("inbox chat", ns.Chat.Store.fromPayload, db, res.slug, guild, res.payload.chat, res.at, counters)
  end
  res.payload = nil -- decoded once, not kept
  res.applied = true
  return res
end

function Inbox.run(db, counters, inbox, addonLoaded, guildName, now, opts)
  local res = Inbox.read(inbox, addonLoaded, guildName, now, opts, knownIn(db.guilds))
  applyRead(db, db.guilds, counters, res, guildName, now)
  if res.applied then Store.pruneGuilds(db.guilds, counters, res.slug) end
  return res
end

-- Which held groups are active (formats/game.md section 11, Groups). `listed` is the set of slugs the file names. One
-- that is named is active again. One that is not goes inactive only when `complete`: this read took the whole of a fresh
-- list, so the names are all the app has. A file older than the one that last touched a group, or than a copy pasted
-- since, changes nothing for it. `inactive` holds the `at` of the file that said so. A group going inactive loses its
-- held moments.
local function settleActive(db, listed, complete, at)
  for slug, g in pairs(db.groups) do
    if listed[slug] then
      if g.inactive and at >= g.inactive then g.inactive = nil end
    elseif complete and not g.inactive and at >= touched(g) then
      g.inactive = at
      local M = ns.Moments and ns.Moments.Store
      if M then M.dropGroup(db, slug) end
    end
  end
end

-- Every group in the file, whatever guild the character is in or none. Each entry is read and applied on its own: one
-- that is damaged, or fails part way, leaves its held store as it was and the others are still read. An entry with no
-- data only names its group.
function Inbox.runGroups(db, counters, inbox, addonLoaded, now, opts)
  if fileState(inbox, addonLoaded, now) or inbox.groups == nil then return nil end
  local out = { list = {} }
  local n = sequence(inbox.groups, Inbox.MAX_LISTED)
  if not n then
    out.damaged = true
    bump(counters, "inbox_groups_damaged")
    return out
  end
  db.groups = db.groups or {}
  local inFile, listed = {}, {}
  -- Only a fresh file whose every entry with data is applied now may make a group inactive: not an old file, a
  -- damaged, newer or older entry, one past the cap, or one skipped as read before.
  -- the file's own age decides, whatever a guildmate has sent
  local complete = ageState(inbox.at, now, nil) == "fresh"
  local carried = 0
  for i = 1, n do
    local e = inbox.groups[i]
    if namedOnly(e) then
      listed[e.slug] = true
      -- What was last read may name another guild, and no moments are recorded for a group in one. A file older than
      -- the one that last touched the group changes nothing.
      local g = db.groups[e.slug]
      if g and inbox.at >= touched(g) then g.guild = e.guild end
    elseif not entryOk(e) then
      complete = false
      bump(counters, "inbox_bad_group")
    else
      carried = carried + 1
      if carried > Inbox.MAX_ENTRIES then
        complete = false
      elseif not inFile[e.slug] then
        inFile[e.slug] = true
        local ok, res = pcall(function()
          local res = readGroup(e, inbox.at, now, opts or {}, knownIn(db.groups))
          return applyRead(db, db.groups, counters, res, nil, now)
        end)
        if not ok then
          ns.noteError("inbox group", res)
          bump(counters, "inbox_error")
          res = { state = "damaged", slug = e.slug, group = true, error = tostring(res):sub(1, 200) }
        end
        out.list[#out.list + 1] = res
        listed[e.slug] = true
        complete = complete and res.applied == true and res.state == "fresh"
      end
    end
  end
  settleActive(db, listed, complete, inbox.at) -- before the cap, which takes inactive groups first
  -- A group whose data the file carries is never the one to make room: it would only be read again at the next login.
  Store.pruneGuilds(db.groups, counters, inFile, "cap_groups")
  return out
end

-- What the file is like for the groups, for a character the guild's read says nothing to: { state, at, file } or nil
-- when nothing is wrong. `file` is true when the file as a whole is at fault (any of fileState's), else the state is
-- newer or damaged (the list or an entry) or old. `read` is runGroups' result for the same file.
function Inbox.groupsState(inbox, addonLoaded, now, read)
  local bad = fileState(inbox, addonLoaded, now)
  if bad then return { state = bad, file = true } end
  local worst
  if read then
    if read.damaged then worst = "damaged" end
    for _, r in ipairs(read.list) do
      if r.state == "newer" then worst = "newer"
      elseif r.state == "damaged" then worst = worst or "damaged" end
    end
  end
  if worst then return { state = worst } end
  if ageState(inbox.at, now, nil) == "old" then return { state = "old", at = inbox.at } end
  return nil
end

------------------------------------------------------------------------------------------------------------------
-- In game: read once the guild is known, and say what happened in /tintean check.

-- The words after "Tinteán: inbox"; a few states are whole lines.
Inbox.WORDS = {
  fresh = "fresh", old = "old", damaged = "damaged", newer = "newer", absent = "not installed",
  too_large = "too large", unread = "not read yet", older = "older than the one already read",
}
Inbox.LINES = {
  never = "Tinteán: inbox empty, no data from the app yet.",
  no_guild = "Tinteán: inbox not read, you are not in a guild.",
  other_guild = "Tinteán: the inbox has nothing for this guild.",
}

-- /tintean check's words for the groups.
Inbox.GROUP_TEXT = {
  notInInbox = "not in the inbox",
  inbox = "inbox %s",
  held = ", rev %d",
  roster = ", %d on the roster.",
  yours = " %s is in it.",
  notYours = " %s isn't in it.",
  listDamaged = "Tinteán: the inbox's list of groups is damaged.",
  noGuild = "Tinteán: you are not in a guild.", -- in place of LINES.no_guild when there are groups to report
}

-- A group's name for a line of text: its held store's, or its slug while nothing is held.
function Inbox.groupName(slug, g)
  return ns.Text.clean(g and g.name or slug, ns.Text.CAPS.name)
end

-- One line per group held, and one per entry of this read that left nothing held; by slug. `read` is runGroups' result
-- (or nil), `me` the logged-in character's name as the game gives it (or nil: whose the group is goes unsaid).
function Inbox.groupLines(db, read, me)
  local T = Inbox.GROUP_TEXT
  local held = type(db) == "table" and db.groups or {}
  local results, all = {}, {}
  for slug in pairs(held) do all[slug] = true end
  for _, r in ipairs(read and read.list or {}) do
    results[r.slug], all[r.slug] = r, true
  end
  local lines = {}
  if read and read.damaged then lines[1] = T.listDamaged end
  local key = type(me) == "string" and ns.Ids.rosterKey(me) or nil
  for _, slug in ipairs(Store.sortedKeys(all)) do
    local g, r = held[slug], results[slug]
    local name = Inbox.groupName(slug, g)
    local state = r and string.format(T.inbox, Inbox.WORDS[r.state] or tostring(r.state)) or T.notInInbox
    local line = ns.tag .. " group " .. name .. ": " .. state
    if not g then
      line = line .. "."
    else
      if g.inbox and type(g.inbox.rev) == "number" then line = line .. string.format(T.held, g.inbox.rev) end
      local n, mine = Store.roster(g, key)
      line = line .. string.format(T.roster, n)
      if key and not g.inactive then -- an inactive group is nobody's, so whose it is goes unsaid
        line = line .. string.format(mine and T.yours or T.notYours, ns.Text.clean(me, ns.Text.CAPS.name))
      end
    end
    lines[#lines + 1] = line
  end
  return lines
end

local function inboxLoaded()
  if C_AddOns and C_AddOns.IsAddOnLoaded then return C_AddOns.IsAddOnLoaded("Tintean_Inbox") == true end
  return type(Tintean_Inbox) == "table"
end

local function readNow(guildName)
  local st = ns.state
  if not st or not st.db then return end
  local t0 = debugprofilestop()
  local ok, res = ns.guardValue("inbox guild", Inbox.run, st.db, st.counters, Tintean_Inbox, inboxLoaded(), guildName,
    time(), { peerNewer = ns.peerNewer })
  local t1 = debugprofilestop()
  if not ok then
    res = { state = "damaged" }
    bump(st.counters, "inbox_error")
  end
  res.ms = floor(t1 - t0 + 0.5)
  res.guild = guildName
  ns.inbox = res
  -- A roster or event that has come may settle edits kept unchecked.
  if ns.Sync then
    ns.Sync.recheck()
    ns.Sync.touch()
  end
end

-- The groups need no guild: read once, as soon as the saved data is ready. ns.inboxGroups is false when the file
-- has no list of them.
local function readGroupsNow()
  local st = ns.state
  local loaded, now = inboxLoaded(), time()
  local ok, res = ns.guardValue("inbox groups", Inbox.runGroups, st.db, st.counters, Tintean_Inbox, loaded, now,
    { peerNewer = ns.peerNewer })
  if ok then
    ns.inboxGroupsState = Inbox.groupsState(Tintean_Inbox, loaded, now, res)
  else
    ns.inboxGroupsState = { state = "damaged" }
    bump(st.counters, "inbox_error")
    res = nil
    -- What is held may be out of date, so no group counts this session. The read isn't tried again.
    ns.inboxGroupsFailed = true
  end
  ns.inboxGroups = res or false
  Inbox.groupsChanged()
end

-- After the inbox is read for groups, or a copy is pasted.
function Inbox.groupsChanged()
  if ns.Sync then
    -- A roster or event that has come may settle edits kept unchecked.
    ns.Sync.recheckGroups()
    ns.Sync.touch()
  end
  -- A group that no longer counts, or one with a new channel, is let go of at once.
  if ns.Channels then ns.Channels.update() end
  -- A group counts for moments only from here on: a party already formed is read again.
  if ns.Moments and ns.Moments.Party then ns.Moments.Party.later() end
end

local TRIES = 15

-- Waits for the guild name and for the saved data to be ready; either may come a little after login.
local function attempt(n)
  local st = ns.state
  -- Guarded apart: the groups' turn never costs the guild its read.
  if st and st.db and ns.inboxGroups == nil then ns.guard("inbox groups read", readGroupsNow) end
  local guildName = GetGuildInfo("player")
  if st and st.db and type(guildName) == "string" and guildName ~= "" then
    readNow(guildName)
  elseif n < TRIES and C_Timer then
    C_Timer.After(2, ns.guarded("Inbox retry", function() attempt(n + 1) end))
  elseif st and st.db then
    ns.inbox = { state = "no_guild" }
  end
end
Inbox.attempt = attempt

-- The result that says how the inbox is for this character: the guild's read, or with no guild the groups'.
function Inbox.forCharacter()
  local r = ns.inbox or { state = "unread" }
  if r.state == "no_guild" then return ns.inboxGroupsState or r end
  return r
end

local function guildCheck(hasGroups)
  local r = ns.inbox or { state = "unread" }
  if r.state == "no_guild" then
    ns.out(hasGroups and Inbox.GROUP_TEXT.noGuild or Inbox.LINES.no_guild)
    r = Inbox.forCharacter()
    if not r.file then return end -- the groups' own lines say the rest
  end
  if Inbox.LINES[r.state] then
    ns.out(Inbox.LINES[r.state])
    return
  end
  local line = ns.tag .. " inbox " .. (Inbox.WORDS[r.state] or tostring(r.state))
  if r.rev then line = line .. ", rev " .. r.rev end
  if r.ms and r.rev then line = line .. ", read in " .. r.ms .. " ms" end
  ns.out(line .. ".")
  if r.at and r.at > 0 then
    local stamp = date("%Y-%m-%d %H:%M", r.at)
    if stamp then ns.out(ns.tag .. " inbox file written " .. stamp .. ".") end
  end
end

-- /tintean check. Later tasks add their own lines after these.
local baseCheck = ns.check
function ns.check()
  if baseCheck then baseCheck() end
  local groups = Inbox.groupLines(ns.state and ns.state.db, ns.inboxGroups or nil,
    ns.Receive and ns.Receive.myName() or nil)
  guildCheck(#groups > 0)
  for _, l in ipairs(groups) do ns.out(l) end
end

if type(CreateFrame) == "function" then
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("PLAYER_LOGIN")
  ns.onEvent(frame, "Inbox", function() attempt(1) end)
end
