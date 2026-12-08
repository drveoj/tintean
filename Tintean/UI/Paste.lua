-- Copy and paste, the fallback for a guild or group with no desktop app: what goes out (held edits as a TN1: string, one for
-- each) and what comes in (the website's records string, replacing the held copy). Pure: no widgets. Words are the README's strings
-- table (docs/mockups/addon, Paste); the few it lacks are marked "for Joe to read". A pasted string is untrusted: the
-- codec bounds and validates it, each record is checked as the inbox's are, and nothing in it is ever run.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local P = {}
UI.Paste = P

-- How far ahead of this computer's clock a copy may say it was made, for a clock that is behind the website's.
P.MAX_AHEAD = 86400

P.TEXT = {
  title = "Copy and paste", from = "From the website", forSite = "For the website",
  fromHelp = "On the guild's or the group's page, press Copy for the game, then paste here with Ctrl+V.", -- for Joe to read
  import = "Import",
  guildPage = "the guild's page", groupPage = "%s's page", -- where a string goes, named in `many` and `one`
  many = "%s changes made in game that the website doesn't have yet. Press Ctrl+C, then paste them on %s under Paste from the game.",
  one = "One change made in game that the website doesn't have yet. Press Ctrl+C, then paste it on %s under Paste from the game.", -- for Joe to read
  groupMomentsOnly = "What your character did in a party or raid, recorded for %s. Press Ctrl+C, then paste it on %s's page under Paste from the game.", -- for Joe to read
  rosterOnly = "The guild roster as the game shows it. Press Ctrl+C, then paste it on the guild's page under Paste from the game.", -- for Joe to read
  rosterTooBig = "The guild roster is too big to paste. The desktop app sends it.", -- for Joe to read
  momentsOnly = "What your character did in a party or raid. Press Ctrl+C, then paste it on the guild's page under Paste from the game.", -- for Joe to read
  rosterAndMoments = "The guild roster as the game shows it, and what your character did in a party or raid. Press Ctrl+C, then paste them on the guild's page under Paste from the game.", -- for Joe to read
  momentsNone ="The moments from your recent nights didn't fit. The desktop app sends them.", -- for Joe to read
  momentsOneLeft = "The moments from one night didn't fit. Copy again after pasting to send them.", -- for Joe to read
  momentsLeft = "The moments from %s nights didn't fit. Copy again after pasting to send them.", -- for Joe to read
  app = "The desktop app does this for you at each login and logout.",
  nothing = "Nothing to send. The website has everything made in game.",
  imported = "Imported the website's copy from %s today.",
  importedGroup = "Imported the website's copy of %s from %s today.", -- for Joe to read
  notInGroup = "%s isn't in %s, so nothing from the group shows on this character.", -- for Joe to read
  groupsUnread = "Tinteán couldn't read the desktop app's file, so groups don't show. Type /reload to try again.", -- for Joe to read
  copyOld = "That copy of %s is older than what the game has. Copy it again from the group's page.", -- for Joe to read
  copyBeforeLeft = "%s stopped being one of your groups after that copy was made. If you're still in it, copy it again from the group's page.", -- for Joe to read
  -- In place of `momentsNone` and `tooMany` on a group's panel when there are several panels.
  groupMomentsNone = "The moments from your recent nights with %s didn't fit. The desktop app sends them.", -- for Joe to read
  groupTooMany = "%s has too many changes to paste. The desktop app sends them.", -- for Joe to read
  wrongGuild = "That string is for %s. %s is in %s.",
  truncated = "That string is cut off. Copy it again from the website, all of it.",
  notTintean = "That string isn't from Tinteán.",
  newer = "That string is from a newer Tinteán. Update the addon, then try again.",
  tooLarge = "That string is too big to read.", -- for Joe to read
  unreadable = "That string unpacked, but Tinteán can't read it.", -- for Joe to read
  fromGame = "That string is from the game. Press Copy for the game on the guild's or the group's page, then paste that.", -- for Joe to read
  empty = "Paste the string from the website first.", -- for Joe to read
  tooMany = "There are too many changes to paste. The desktop app sends them.", -- for Joe to read
  noGuild = "That string is for a guild. Log in with a character in that guild, then try again.", -- for Joe to read
  boss = "Not during a boss fight. Try again when it's over.", -- for Joe to read
  cannotSave = "Tinteán can't save changes right now.", -- for Joe to read
}

-- Pack's code for each refusal, in the README's words.
local BY_CODE = {
  truncated = "truncated", wrong_prefix = "notTintean", newer = "newer", too_large = "tooLarge", invalid = "unreadable",
}

local function bump(counters, name)
  if counters then counters[name] = (counters[name] or 0) + 1 end
end

-- A name from a string we don't trust, for a line of text: no control characters, bounded.
local function shown(s)
  if type(s) ~= "string" or s == "" then return "another guild" end
  s = s:gsub("%c", ""):sub(1, 60)
  return UI.esc and UI.esc(s) or s
end

---------------------------------------------------------------------------------------------- out

-- The string of one circle's held edits for the website: { count, text, line, none, named }. text is nil when there is
-- nothing to send (`none`) or the string is over the paste limit (line says which); line is the sentence above it. With
-- `group`, `guild` is a group's store and `slug` its slug, and `named` is a line that doesn't say which group, saying it.
-- `db` (the saved data) and `now` let the string carry the moments noted in game; the nights it carries are marked copied.
function P.outgoing(slug, guild, db, now, limits, group)
  local n = type(guild) == "table" and #ns.Export.changes(guild, group) or 0
  local report = not group and type(guild) == "table" and type(guild.report) == "table"
  local held = #ns.Export.heldMoments(db, guild, group and slug) > 0
  local nothing = { count = 0, none = true, line = P.TEXT.nothing }
  if n == 0 and not report and not held then return nothing end
  local s, _, dropped, info = ns.Export.pack(slug, guild, limits, { db = db, group = group })
  local name = group and ns.Inbox.groupName(slug, guild)
  -- A line that is all there is: no string to copy.
  local function alone(count, text, ofGroup)
    return { count = count, line = P.TEXT[text], named = group and string.format(P.TEXT[ofGroup], name) or nil }
  end
  if type(s) ~= "string" then
    if n == 0 then return nothing end
    return alone(n, "tooMany", "groupTooMany")
  end
  local sent = info and info.sent or 0
  if n == 0 and sent == 0 then -- nothing but the roster and moments could go, and neither did
    if dropped then
      return { count = 0, line = held and (P.TEXT.rosterTooBig .. " " .. P.TEXT.momentsNone) or P.TEXT.rosterTooBig }
    end
    if not report then return alone(0, "momentsNone", "groupMomentsNone") end
  end
  local page = group and string.format(P.TEXT.groupPage, name) or P.TEXT.guildPage
  local line
  if n == 1 then
    line = string.format(P.TEXT.one, page)
  elseif n > 1 then
    line = string.format(P.TEXT.many, UI.number(n), page)
  elseif report and not dropped and sent > 0 then
    line = P.TEXT.rosterAndMoments
  elseif report and not dropped then
    line = P.TEXT.rosterOnly
  elseif group then
    line = string.format(P.TEXT.groupMomentsOnly, name, name)
  else
    line = P.TEXT.momentsOnly .. (dropped and (" " .. P.TEXT.rosterTooBig) or "")
  end
  if info and info.held > info.sent then -- some nights did not fit
    local left = info.held - info.sent
    if info.sent == 0 then
      line = line .. " " .. P.TEXT.momentsNone
    else
      line = line .. " " .. (left == 1 and P.TEXT.momentsOneLeft or string.format(P.TEXT.momentsLeft, UI.number(left)))
    end
  end
  if info and now then
    for _, m in ipairs(info.marks) do
      if type(m.e.copied) ~= "table" then m.e.copied = {} end
      m.e.copied[m.first] = now
    end
  end
  return { count = n, text = s, line = line, moments = info and info.moments or 0 }
end

-- Every string there is to send: the game guild's, then by slug each active group's, each with a `key` of its own; among
-- several, each group's line names it. With nothing to send, the one line that says so. One whose string can't be made
-- says that instead, and the others still come. `limits` is for the specs.
function P.outgoingAll(slug, guild, db, now, limits)
  local list = {}
  -- `where` is the turn's name in the error log, which never holds a name.
  local function add(key, where, ...)
    local o
    if not ns.guard(where, function(...) o = P.outgoing(...) end, ...) then
      o = { count = 0, line = table.concat(ns.Errors.FAILED, " ") }
    end
    if o.none then return end
    o.key = key
    list[#list + 1] = o
  end
  add("guild", "paste copy guild", slug, guild, db, now, limits)
  local groups = type(db) == "table" and ns.Store.activeGroups(db) or {}
  for _, s in ipairs(ns.Store.sortedKeys(groups)) do
    add("g:" .. s, "paste copy group", s, groups[s], db, now, limits, true)
  end
  if #list > 1 then
    for _, o in ipairs(list) do o.line = o.named or o.line end
  end
  if #list == 0 then list[1] = { key = "none", count = 0, none = true, line = P.TEXT.nothing } end
  return list
end

---------------------------------------------------------------------------------------------- in

local function shallow(t)
  local c = {}
  for k, v in pairs(t or {}) do c[k] = v end
  return c
end

-- Whether the copy names the guild whose key is `key`.
local function names(payload, key)
  return type(payload.name) == "string" and ns.Inbox.key(payload.name) == key
end

-- Applies the website's snapshot to a copy of the guild or group and swaps it in only when all of it went well.
local function apply(db, slug, payload, ctx, group)
  local Store, Inbox = ns.Store, ns.Inbox
  local map = group and db.groups or db.guilds
  local held = map[slug]
  local g = held and shallow(held) or Store.new(group and payload.name or ctx.guildName, ctx.now)
  -- A new guild store takes the key of the guild the game names. A held one moves to that key (the guild was renamed)
  -- only when the website's copy gives this slug that name.
  if not group then
    local key = Inbox.key(ctx.guildName)
    if not held then
      g.key = key
    elseif names(payload, key) then
      g.key, g.name = key, ctx.guildName
    end
  end
  for _, f in ipairs({ "records", "pending", "settled", "cursor", "floor", "top", "notices", "dismissed" }) do
    g[f] = shallow(g[f])
  end
  -- A new epoch (game.md section 7), as for the inbox: the held server versions go, edits not yet up are kept and rebased.
  local newEpoch = payload.epoch ~= nil and payload.epoch ~= (g.epoch or 0)
  local stashed
  if newEpoch then
    Store.newEpoch(g, payload.epoch, ctx.now, ctx.counters, payload.name)
    stashed = {}
    for slot, p in pairs(g.pending) do
      stashed[slot] = p
      g.pending[slot] = nil
    end
  end
  local left = {}
  for _, k in ipairs(type(payload.leftOut) == "table" and payload.leftOut or {}) do
    if type(k) == "string" then left[k] = true end
  end

  -- What the website holds: each record checked as the inbox's are; a repeat keeps its highest rev.
  local accepted, at = {}, {}
  for i = 1, math.min(#payload.records, Inbox.MAX_RECORDS) do
    local rec = Inbox.checkRecord(payload.records[i])
    if rec then
      local slot = Store.slot(rec.kind, rec.id)
      if not at[slot] then
        accepted[#accepted + 1], at[slot] = rec, #accepted + 1
      elseif rec.rev > accepted[at[slot]].rev then
        accepted[at[slot]] = rec
      end
    else
      bump(ctx.counters, "paste_bad_record")
    end
  end

  -- It replaces the held copy: a version the string doesn't have goes, kinds it left out stay, and a version above the
  -- string's own rev (a guildmate's newer one) is kept. Not one an earlier paste brought, of any kind, when this copy was
  -- made no earlier than that one: a made-up string could otherwise leave records that no later copy replaces.
  local newer = payload.at ~= nil and payload.at + Inbox.SLACK >= (g.pasted or 0)
  for slot, h in pairs(g.records) do
    if h.rev > payload.rev then
      if newer and h.src == "paste" then Inbox.dropForged(g, slot, left) end
    elseif not left[h.kind] and not at[slot] then
      g.records[slot] = nil
    end
  end
  local lost = Inbox.losing(g, group, ctx.now)
  for _, rec in ipairs(accepted) do
    local slot = Store.slot(rec.kind, rec.id)
    local h = g.records[slot]
    if h and h.rev > payload.rev then
      bump(ctx.counters, "paste_kept_newer")
    else
      g.records[slot] = nil
      local res = Store.applyServer(g, rec, ctx.now, ctx.counters, "paste")
      for _, p in ipairs(res.dropped) do lost(p, res.tell) end
    end
  end

  if stashed then
    for slot, p in pairs(stashed) do g.pending[slot] = p end
    Store.rebase(g)
    Store.settleTaken(g, ctx.now)
  end

  Inbox.settleOutranked(g, group, ctx.now, lost)

  for _, k in ipairs(Store.KINDS) do
    if not left[k] then g.cursor[k] = payload.rev end
    g.floor[k] = payload.rev
  end
  if group then -- no `mine`: a group's own sign-ups are in its records
    Inbox.groupFields(g, payload)
    g.inactive = nil
  else
    Inbox.applyMine(g, payload, ctx.counters, true, ctx.now)
  end
  -- When the latest copy pasted was made. Never later than now, whatever the string says: the app's next file is then
  -- newer, and has the last word.
  if payload.at then g.pasted = math.max(g.pasted or 0, math.min(payload.at, ctx.now)) end
  g.src, g.lastOn = "paste", ctx.now
  Store.prune(g, ctx.now, ctx.counters)
  Store.retop(g)
  map[slug] = g
  Store.pruneGuilds(map, ctx.counters, slug, group and "cap_groups" or nil)
end

-- Why a group's copy is too old for what is held, or nil. An old string must not move a member back to an old channel,
-- or bring back a group the app's list has since dropped. The allowance is the inbox's, for two computers' clocks.
local function tooOld(held, payload)
  if not held then return nil end
  local at = payload.at + ns.Inbox.SLACK
  if held.inactive and at < held.inactive then return P.TEXT.copyBeforeLeft end
  if at < ns.Inbox.touched(held) then return P.TEXT.copyOld end
  return nil
end

-- Why the group just pasted still shows nothing on this character, or nil.
local function unseen(g, name, ctx)
  if ns.inboxGroupsFailed then return P.TEXT.groupsUnread end
  local key = ctx.character and ns.Ids.rosterKey(ctx.character)
  if key and not ns.Store.onRoster(g, key) then return string.format(P.TEXT.notInGroup, ctx.character, name) end
  return nil
end

-- ctx: { db, slug (the guild held for this game guild, or nil), guildName, character, now, boss, counters, date }.
-- Returns ok, the line to show. Nothing changes unless ok.
function P.import(text, ctx)
  local T = P.TEXT
  if type(text) ~= "string" or not text:find("%S") then return false, T.empty end
  if ctx.boss then return false, T.boss end
  if type(ctx.db) ~= "table" or type(ctx.db.guilds) ~= "table" or ctx.readOnly then return false, T.cannotSave end
  local payload, code = ns.Pack.unpack(text)
  if not payload then return false, T[BY_CODE[code] or "unreadable"] end
  if payload.t == "changes" then return false, T.fromGame end
  local group = type(payload.group) == "string"
  local slug = group and payload.group or payload.guild
  local Inbox = ns.Inbox
  if payload.t ~= "records" or payload.full ~= true or not Inbox.isInt(payload.rev) or not Inbox.slugOk(slug)
      or (payload.epoch ~= nil and not Inbox.isInt(payload.epoch)) or Inbox.aboveRev(payload)
      -- when it was copied: a guild's string from before the website said so has none
      or (payload.at ~= nil and not (Inbox.isInt(payload.at) and payload.at <= ctx.now + P.MAX_AHEAD)) then
    return false, T.unreadable
  end
  if group then -- any group's copy, whatever guild the character is in, or none
    if not (Inbox.groupOurs(payload, slug) and payload.at) then return false, T.unreadable end
    ctx.db.groups = ctx.db.groups or {}
    local old = tooOld(ctx.db.groups[slug], payload)
    if old then return false, string.format(old, Inbox.groupName(slug, ctx.db.groups[slug])) end
  elseif type(ctx.guildName) ~= "string" or ctx.guildName == "" then
    return false, T.noGuild
  -- With nothing held for the slug, only the copy's name says it is this guild's.
  elseif (ctx.slug and ctx.slug ~= slug)
      or (not ctx.db.guilds[slug] and not names(payload, Inbox.key(ctx.guildName))) then
    return false, string.format(T.wrongGuild, shown(payload.name or slug), ctx.character or "You", shown(ctx.guildName))
  end
  local before = not group and ctx.db.guilds[slug]
  local since = before and Inbox.touched(before) or 0
  local ok, err = pcall(apply, ctx.db, slug, payload, ctx, group)
  if not ok then
    ns.noteError("paste", err)
    return false, T.unreadable
  end
  ns.Inbox.ackMoments(ctx.db, payload.moments, ctx.counters) -- what the website kept of the moments
  -- Whether the guild keeps chat (a guild's copy says; formats/README.md). Only a copy that names the guild held says
  -- so: another guild's, pasted before this one's slug is known, must not turn this one's chat on. Nor does a copy older
  -- than what is held.
  if not group and type(payload.chat) == "boolean" and payload.at and payload.at + Inbox.SLACK >= since then
    local g = ctx.db.guilds[slug]
    if g and names(payload, g.key) then
      ns.Chat.Store.setOn(ctx.db, slug, g, payload.chat)
    end
  end
  ns.Sync.notePaste(group and slug or nil)
  if not group then return true, string.format(T.imported, ctx.date("%H:%M", ctx.now)) end
  local g = ctx.db.groups[slug]
  if not g then return false, T.unreadable end
  local name = Inbox.groupName(slug, g)
  local line = string.format(T.importedGroup, name, ctx.date("%H:%M", ctx.now))
  local why = unseen(g, name, ctx)
  return true, why and (line .. " " .. why) or line
end

return P
