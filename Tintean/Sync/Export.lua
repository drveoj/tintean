-- The export for the desktop app (formats/game.md section 13): Tintean.out.
-- One TN1: string per guild, and per active group, holding every pending edit, mine and relayed. Pure: callers pass `now`.
local _, ns = ...
ns = ns or {}

local Export = {}
ns.Export = Export

local Json, Order = ns.Json, ns.Order
local null = Json.null

-- The app reads more than a paste does: 262,144 characters and 4 MiB unpacked.
Export.LIMITS = { chars = 262144, bytes = 4194304 }

local KIND_ORDER = { event = 1, bulletin = 2, signup = 3, seen = 4, ranks = 5 }
-- What the server fills in, left out of the body.
local FILLED = { event = { counts = true, asks = true }, signup = { name = true }, bulletin = { created = true, by = true }, seen = { person = true } }

-- README's change shape from a stored pending edit: internal fields (own, via, got, rebase, pending) are not copied.
local function shape(p)
  local body = p.body
  if type(body) == "table" and body ~= null and FILLED[p.kind] then
    local b = {}
    for k, v in pairs(body) do
      if not FILLED[p.kind][k] then b[k] = v end
    end
    body = b
  end
  local c = {
    cid = p.cid, id = p.id, kind = p.kind, base = p.base, prev = p.prev == nil and null or p.prev,
    author = p.author, at = p.at, deleted = p.deleted == true, body = body,
  }
  if p.ack ~= nil then c.ack = p.ack end
  if p.epoch ~= nil then c.epoch = p.epoch end
  return c
end

-- Every pending edit of a guild, in kind order, then by `at`, then cid as bytes. With `group`, a group's: a sign-up or
-- seen mark that a peer passed on is left out.
function Export.changes(guild, group)
  local list = {}
  for _, p in pairs(guild.pending) do
    if not (group and ns.Store.HERE_ONLY[p.kind] and not p.own) then list[#list + 1] = p end
  end
  -- The person's own group sign-ups wait in `mine.pending` and go up the same way (decisions.md M33.12, 11.3).
  for _, p in pairs(guild.mine and guild.mine.pending or {}) do list[#list + 1] = p end
  table.sort(list, function(a, b)
    local ka, kb = KIND_ORDER[a.kind] or 9, KIND_ORDER[b.kind] or 9
    if ka ~= kb then return ka < kb end
    if (a.at or 0) ~= (b.at or 0) then return (a.at or 0) < (b.at or 0) end
    return Order.compareBytes(a.cid, b.cid) < 0
  end)
  local out = Json.array()
  for i, p in ipairs(list) do out[i] = shape(p) end
  return out
end

-- The key a guild's moments and chat are held under: the game guild's (formats/game.md section 12), or nil.
function Export.circleKey(guild)
  local key = guild.key or (guild.name and ns.Inbox.key(guild.name))
  return key and tostring(key) or nil
end

local function soundMoment(m) return type(m.kind) == "string" end

-- The moments held for a guild by this account, or for a group when `group` is its slug: { { ckey, e }, ... } by
-- character, only those holding something, and none when the switch is off (formats/moments/README.md section 6).
function Export.heldMoments(db, guild, group)
  local M = ns.Moments and ns.Moments.Store
  if not (M and type(db) == "table" and type(db.moments) == "table" and type(guild) == "table") then return {} end
  if type(db.settings) == "table" and db.settings.moments == false then return {} end
  local gkey
  if group then
    if guild.guild ~= nil then return {} end -- none are sent while the group is in a guild: its nights come from the guild's
    gkey = M.groupKey(group)
  else
    gkey = Export.circleKey(guild)
  end
  return ns.Streams.held(gkey and db.moments[gkey], soundMoment)
end

-- Streams of lines put in one order for the cut: each time the stream whose next line (lowest seq not yet taken) is
-- oldest. Answers the stream (an index of `held`) for each place, so any first n are each stream's lowest seqs.
local function inOrder(held)
  local order, next_ = {}, {}
  while true do
    local pick, at
    for hi, h in ipairs(held) do
      local m = h.e.list[(next_[hi] or 0) + 1]
      if m and (not at or m.at < at) then pick, at = hi, m.at end
    end
    if not pick then return order end
    next_[pick] = (next_[pick] or 0) + 1
    order[#order + 1] = pick
  end
end

-- An upper bound on what a chat line takes as JSON: 80 for its fields' names and numbers, its strings, and the
-- backslashes encoding them adds (cleaned lines hold no control characters). CHAT_HEAD bounds the payload's own fields,
-- and each batch's.
Export.CHAT_HEAD = 256
function Export.chatLineSize(m)
  local s = m.by .. m.name .. m.text .. m.src
  return 80 + #s + select(2, s:gsub('["\\]', ""))
end

-- How many lines, in `order`, are sure to take no more than `budget` bytes of JSON.
local function linesWithin(held, order, budget)
  local used, taken = Export.CHAT_HEAD, {}
  for n, hi in ipairs(order) do
    if not taken[hi] then used = used + Export.CHAT_HEAD end
    taken[hi] = (taken[hi] or 0) + 1
    used = used + Export.chatLineSize(held[hi].e.list[taken[hi]])
    if used > budget then return n - 1 end
  end
  return #order
end

-- Two stores can hold one game guild's key. Its chat then goes under one slug only: the one Sync.slug names (the latest
-- inbox's, where that names one), or the latest inbox's when the game names no guild; under none when neither does.
local function chatSlug(db, slug, gkey)
  local shared = false
  for other, g in pairs(db.guilds or {}) do
    if other ~= slug and Export.circleKey(g) == gkey then shared = true end
  end
  if not shared then return true end
  local mine = ns.Sync.slug()
  local g = mine and db.guilds[mine]
  if not (g and Export.circleKey(g) == gkey) then mine = type(ns.inbox) == "table" and ns.inbox.slug or nil end
  return slug == mine
end

-- A guild's chat string (formats/chat/README.md section 2): every line this account holds for it. Over `limits` fewer
-- go, lowest seqs first, and the rest wait for the server's acks. At most three packs, since each is slow at logout: all
-- that the JSON limit surely takes, then half way to what surely fits even uncompressed, then that. Nil with nothing to
-- send, which includes either switch being off; nil and a code when it can't be packed.
function Export.chat(slug, guild, db, limits)
  limits = limits or Export.LIMITS
  local Chat = ns.Chat.Store
  if not Chat.enabled(db) or guild.chatOn == false or type(db.chat) ~= "table" then return nil end
  local gkey = Export.circleKey(guild)
  local held = ns.Streams.held(gkey and db.chat[gkey], Chat.sound)
  if #held == 0 or not chatSlug(db, slug, gkey) then return nil end
  local order = inOrder(held)
  local function pack(n)
    local counts = {}
    for i = 1, n do counts[order[i]] = (counts[order[i]] or 0) + 1 end
    local list = Json.array()
    for hi, h in ipairs(held) do
      if counts[hi] then
        local lines = {}
        for i = 1, counts[hi] do lines[i] = h.e.list[i] end
        list[#list + 1] = Chat.batch(h.e, h.ckey, lines)
      end
    end
    return ns.Pack.pack({ v = 1, t = "chat", guild = slug, chat = list }, limits)
  end
  local json = math.min(limits.bytes, Json.MAX_BYTES)
  local most = linesWithin(held, order, json)
  -- Uncompressed, base64 makes four characters of three bytes; 256 covers the block headers and the checksum.
  local least = linesWithin(held, order, math.min(json, math.floor(limits.chars / 4) * 3 - 256))
  local tried
  for _, n in ipairs({ most, math.floor((most + least) / 2), least }) do
    if n > 0 and n ~= tried then
      tried = n
      local s, code = pack(n)
      if s or code ~= "too_large" then return s, code end
    end
  end
  return nil, "too_large"
end

-- Local nights newest first, those not yet copied before those already copied (README section 6).
local function nightsOf(held)
  local M, c = ns.Moments.Store, {}
  for hi, h in ipairs(held) do -- (the spans are kept on the held entry for `batches`)
    h.spans = M.nights(h.e.list)
    local marks = type(h.e.copied) == "table" and h.e.copied or {}
    for si, span in ipairs(h.spans) do
      c[#c + 1] = { hi = hi, si = si, span = span, newest = h.e.list[span.to].at,
        first = h.e.list[span.from].seq, copied = marks[h.e.list[span.from].seq] ~= nil }
    end
  end
  table.sort(c, function(a, b)
    if a.copied ~= b.copied then return not a.copied end
    if a.newest ~= b.newest then return a.newest > b.newest end
    if a.hi ~= b.hi then return a.hi < b.hi end
    return a.first < b.first
  end)
  return c
end

-- The batches for the nights of `cands` marked in `pick` ({ [index] = true }): whole nights in seq order, `more` the
-- nights of that character left out. Batches with nothing in them are not sent.
local function batches(held, cands, pick)
  local M, chosen = ns.Moments.Store, {}
  for i, c in ipairs(cands) do
    if pick[i] then
      chosen[c.hi] = chosen[c.hi] or {}
      chosen[c.hi][c.si] = true
    end
  end
  local out, count = Json.array(), 0
  for hi, h in ipairs(held) do
    local sel = chosen[hi]
    if sel then
      local list, nights = {}, 0
      for si, span in ipairs(h.spans) do
        if sel[si] then
          nights = nights + 1
          for j = span.from, span.to do list[#list + 1] = h.e.list[j] end
        end
      end
      count = count + #list
      out[#out + 1] = M.batch(h.e, h.ckey, { list = list, more = #h.spans - nights })
    end
  end
  return out, count
end

-- The guild's changes payload (README, with by, inbox and dismissed added). With `opts.group`, a group's: `key` goes in
-- `group` in place of `guild`, and there is no roster report.
-- `opts.noRoster` leaves the roster report out and says so in `leftOut` (what goes first when a string is over its limit).
-- `opts.moments` is the list of batches carried; `opts.noMoments` says they were left out, whole or in part (`leftOut` then
-- starts with "moments", before "roster").
function Export.payload(key, guild, opts)
  local dismissed = {}
  for cid in pairs(guild.dismissed or {}) do dismissed[#dismissed + 1] = cid end
  table.sort(dismissed, function(a, b) return Order.compareBytes(a, b) < 0 end)
  local group = opts and opts.group
  local p = { v = 1, t = "changes", changes = Export.changes(guild, group), dismissed = Json.array(dismissed) }
  p[group and "group" or "guild"] = key
  local by = guild.by
  if type(by) == "table" and by.roster and by.name then p.by = { roster = by.roster, name = by.name } end
  local inbox = guild.inbox
  if type(inbox) == "table" then p.inbox = { at = inbox.at or 0, rev = inbox.rev or 0, epoch = guild.epoch or 0 } end
  local left = {}
  if opts and opts.noMoments then left[#left + 1] = "moments" end
  if not group and type(guild.report) == "table" then
    if opts and opts.noRoster then left[#left + 1] = "roster" else p.roster = guild.report end
  end
  if #left > 0 then p.leftOut = Json.array(left) end
  if opts and opts.moments and #opts.moments > 0 then p.moments = opts.moments end
  return p
end

-- The packed string for a guild. Over `limits`: nights of moments are left out first (the newest, uncopied ones are kept as
-- many as fit; whole nights only), then all the moments, then the roster report; `leftOut` says what went.
-- Results: the string (or nil and a code), true when the roster was left out, and `info` for the moments:
-- { held = nights held, sent = nights in the string, moments = moments in it, marks = { { e, first }, ... } }.
-- `opts.db` is the saved data the moments are read from; with none, none are carried. `opts.group`: `key` is a group's
-- slug and `guild` its store.
-- The nights chosen last time for a guild, kept while what they depend on has not changed (the tab opens often; a search
-- repacks the string once per night). The cached choice is only tried first: if the string is now too big the search runs again.
local chosenBefore = setmetatable({}, { __mode = "k" })

local function signature(guild, held, limits)
  local parts = { limits and limits.chars or 0, type(guild.report) == "table" and guild.report.at or 0,
    guild.inbox and guild.inbox.rev or 0 }
  local pending = 0
  for _ in pairs(guild.pending or {}) do pending = pending + 1 end
  for _ in pairs(guild.mine and guild.mine.pending or {}) do pending = pending + 1 end
  parts[#parts + 1] = pending
  for _, h in ipairs(held) do
    local marks = 0
    for _ in pairs(type(h.e.copied) == "table" and h.e.copied or {}) do marks = marks + 1 end
    parts[#parts + 1] = h.ckey .. ":" .. h.e.stream .. ":" .. h.e.list[#h.e.list].seq .. ":" .. #h.e.list .. ":" .. marks
  end
  return table.concat(parts, "|")
end

function Export.pack(key, guild, limits, opts)
  local group = opts and opts.group
  local held = Export.heldMoments(opts and opts.db, guild, group and key)
  local cands = #held > 0 and nightsOf(held) or {}
  local info = { held = #cands, sent = 0, moments = 0, marks = {} }
  local pack = ns.Pack.pack
  local function count(pick)
    local n = 0
    for i = 1, #cands do if pick[i] then n = n + 1 end end
    return n
  end
  local function done(pick, s, noRoster)
    info.sent = count(pick)
    for i, c in ipairs(cands) do
      if pick[i] then info.marks[#info.marks + 1] = { e = held[c.hi].e, first = c.first } end
    end
    local _, n = batches(held, cands, pick)
    info.moments = n
    if #cands > 0 then
      local ids = {}
      for i, c in ipairs(cands) do if pick[i] then ids[held[c.hi].ckey .. ":" .. c.first] = true end end
      chosenBefore[guild] = { sig = signature(guild, held, limits), ids = ids, noRoster = noRoster }
    end
    return s, nil, noRoster, info
  end
  local function payload(pick, noRoster)
    return Export.payload(key, guild, { moments = count(pick) > 0 and batches(held, cands, pick) or nil,
      noMoments = count(pick) < #cands, noRoster = noRoster, group = group })
  end
  local all = {}
  for i = 1, #cands do all[i] = true end
  local s, code = pack(payload(all, false), limits)
  if s then return done(all, s, false) end
  if code ~= "too_large" then return s, code, false, info end
  local before = #cands > 0 and chosenBefore[guild]
  if before and before.sig == signature(guild, held, limits) then
    local pick = {}
    for i, c in ipairs(cands) do pick[i] = before.ids[held[c.hi].ckey .. ":" .. c.first] end
    local t = pack(payload(pick, before.noRoster), limits)
    if t then return done(pick, t, before.noRoster) end
  end
  -- Greedy beside the roster report: a night too big on its own is skipped (and counted in `more`), and later ones are
  -- still tried, so one oversized night never blocks the rest.
  local pick, bs = {}, nil
  for i = 1, #cands do
    pick[i] = true
    local t = pack(payload(pick, false), limits)
    if t then bs = t else pick[i] = nil end
  end
  if bs then return done(pick, bs, false) end
  if #cands > 0 then
    s, code = pack(payload({}, false), limits)
    if s then return done({}, s, false) end
  end
  if code == "too_large" and not group and type(guild.report) == "table" then
    s, code = pack(payload({}, true), limits)
    if s then return done({}, s, true) end
  end
  return s, code, false, info
end

-- One circle's string for the export, or nil and a code.
local function packHeld(db, key, store, group)
  local s, code
  -- Guarded for each circle, so that one that can't be packed costs no other its changes.
  local function pack(moments)
    return ns.guard("export pack", function()
      s, code = Export.pack(key, store, Export.LIMITS, { db = moments, group = group })
    end)
  end
  -- Then without the moments: a damaged store of them never costs the circle's changes.
  if pack(db) or pack(nil) then return s, code end
  return nil, "error"
end

-- Tintean.out for every guild held and every active group (`out.groups`, absent when there is none), and each guild's
-- chat apart (`out.chat`, absent when there is none). Returns out, and { [name] = code } for a string that could not be
-- packed, a group's name as its moments key (it is left out; the app then keeps what it last read for it).
function Export.build(db, now, addon)
  local out = { v = 1, at = now, addon = addon, guilds = {} }
  local failed
  local function fail(name, code)
    failed = failed or {}
    failed[name] = code
  end
  local function add(list, key, store, group)
    local s, code = packHeld(db, key, store, group)
    if s then
      list[key] = s
    else
      fail(group and ns.Moments.Store.groupKey(key) or key, code)
    end
  end
  for key, guild in pairs(db.guilds or {}) do add(out.guilds, key, guild, false) end
  local groups = {}
  for slug, g in pairs(ns.Store.activeGroups(db)) do add(groups, slug, g, true) end
  if next(groups) then out.groups = groups end
  -- Chat after every string of changes: it is the least that matters, should logout run short.
  local chat = {}
  for key, guild in pairs(db.guilds or {}) do
    -- Guarded for each guild: a fault in its chat costs nothing else.
    ns.guard("export chat", function()
      local s, code = Export.chat(key, guild, db, Export.LIMITS)
      chat[key] = s
      if code then fail("chat:" .. key, code) end
    end)
  end
  if next(chat) then out.chat = chat end
  return out, failed
end
