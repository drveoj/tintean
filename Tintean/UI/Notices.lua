-- The Refused and States sheets (docs/mockups/addon): what a refused sign-up, a word, an old or unreadable inbox, another
-- guild or no guild say. Pure: no widgets, callers pass the guild table, `now` and the date function. The words are the
-- README's strings tables; the few it lacks are marked "for Joe to read".
local _, ns = ...
ns = ns or {}

local UI, Store = ns.UI, ns.Store
local E = UI.Events
local N = {}
UI.Notices = N

N.TEXT = {
  dropped = "The game has dropped it.",
  epochTitle = "Tinteán's records for %s were started again on the website.",
  epochLine = "What the game held was replaced. Changes you made here and haven't sent yet are kept, and the website will take or turn down each one.",
  cancelled = "the event was cancelled", -- for Joe to read: the sheet names who ("Brannoc cancelled the event"); the notice doesn't carry it
  yours = "Your sign-up", -- for Joe to read: the sheet's "Drveoj Gugivulg's sign-up" where no name is held
  officers = "Only officers can change events.",
  undone = "Your edit to %s is undone.", -- after `officers`; in the guild `promoted` follows it
  editNotSaved = "Your edit to %s couldn't be saved.", -- for Joe to read
  bulletinNotSaved = "Your edit to the bulletin %s couldn't be saved.",
  bulletinOfficers = "Only officers can write bulletins.",
  aBulletin = "a bulletin", -- in place of the title when nothing held names it
  promoted = "If you've just been promoted in the game, try again after the next sync.",
  wordChat = "A word about your sign-up for ",
  oldLine = "Nothing newer has come from the desktop app or a guildmate since. Start the desktop app and log in again to bring it up to date.",
  newer = "The desktop app wrote data for a newer Tinteán.",
  newerLine = "Update the addon from the desktop app or CurseForge, then log in again. Until then you see what guildmates send.",
  unreadable = "The desktop app's file couldn't be read.",
  unreadableLine = "Tinteán is using what guildmates send. /tintean check says more.",
  -- the three lines above, for a character in no guild; for Joe to read
  groupOldLine = "Nothing newer has come from the desktop app or a group member since. Start the desktop app and log in again to bring it up to date.",
  groupNewerLine = "Update the addon from the desktop app or CurseForge, then log in again. Until then you see what group members send.",
  groupUnreadableLine = "Tinteán is using what group members send. /tintean check says more.",
  waiting = "Waiting for the game's guild details.",
  open = "Open the event", -- the sheet's "Open the event →": the arrow is not drawn (the fonts have none)
  noGuild = "Tinteán's events and bulletins come from your guild or group. Log in on a character in one.",
  notInGuild = " isn't in a guild.", -- after the character's name
  thisCharacter = "This character", -- for Joe to read: where the game gives no name
}

local STATUS = { yes = "In", maybe = "Maybe", no = "Can't" }
local ROLE = { tank = "tank", healer = "healer", dps = "damage" }
local function bodyOf(r) return type(r) == "table" and type(r.body) == "table" and r.body or {} end
local function live(r) return r ~= nil and not r.deleted end

local function titleOf(g, eventId)
  local ev = eventId and Store.current(g, "event", eventId)
  local t = live(ev) and bodyOf(ev).title
  return type(t) == "string" and t ~= "" and UI.esc(E.bound(t, 80)) or "an event"
end

local function nameOf(g, rosterId)
  local b = rosterId and bodyOf(Store.current(g, "roster", rosterId)) or {}
  if type(b.first) ~= "string" then return nil end
  return UI.esc(E.bound(b.first .. (type(b.second) == "string" and (" " .. b.second) or ""), 60))
end

-- The notices in the order they came, newest first.
local function sorted(g, kinds)
  local out = {}
  for cid, n in pairs(type(g) == "table" and type(g.notices) == "table" and g.notices or {}) do
    if type(n) == "table" and kinds[n.kind] then out[#out + 1] = { cid = cid, n = n } end
  end
  table.sort(out, function(a, b)
    if (a.n.at or 0) ~= (b.n.at or 0) then return (a.n.at or 0) > (b.n.at or 0) end
    return a.cid < b.cid
  end)
  return out
end

local REFUSALS = { refused = true, changed = true, epoch = true }

-- One of them (`it`, from `sorted`) as N.refusals gives it; nil when there is nothing to say.
local function refusalOf(g, date, own, it)
  local n = it.n
  if n.kind == "epoch" then
    local gname = type(n.guild) == "string" and n.guild ~= "" and UI.esc(E.bound(n.guild, 80)) or "your guild"
    return { cid = it.cid, at = n.at, title = string.format(N.TEXT.epochTitle, gname), line = N.TEXT.epochLine }
  end
  local eventId, rosterId = ns.Validate.splitSignupId(type(n.id) == "string" and n.id or "")
  eventId = eventId or n.id
  -- A notice saved before it said what was edited: an id with a character in it is a sign-up's.
  local what = n.what or (rosterId and "signup" or "event")
  local title = titleOf(g, eventId)
  local who = nameOf(g, rosterId)
  local mine = who and (who .. "'s sign-up") or N.TEXT.yours
  local item
  local ev0 = Store.current(g, "event", eventId)
  local gname = type(bodyOf(ev0).group) == "table" and E.bound(bodyOf(ev0).group.name, 60) or nil
  if n.kind == "changed" then
    local held = what == "signup" and Store.currentIn(g, n.web and not own, "signup", n.id) or nil
    local b = bodyOf(held)
    if live(held) and STATUS[b.status] then
      local now = STATUS[b.status] .. (ROLE[b.role] and (", " .. ROLE[b.role]) or "") .. "."
      local author = n.web and b.status == "no" and type(held.author) == "table" and held.author.roster or nil
      local mover, moved = E.first(nameOf(g, author)), E.first(who)
      if author and author ~= rosterId and mover and moved and UI.isMine(g, author) then
        item = { title = string.format(E.TEXT.movedLine, moved, mover) } -- without both names it stays the generic line
      elseif n.web then
        item = { title = "Your sign-up for " .. title .. " was changed on tintean.net. Here is what it says now.", line = now }
      else
        item = { title = "Someone changed " .. (who and (who .. "'s") or "your") .. " sign-up for " .. title .. " first. It now says:",
          line = now }
      end
    end
  elseif (what == "event" or what == "bulletin") and (own or n.reason ~= "unknown_author") then -- an officer's edit
    local bulletin = what == "bulletin"
    local edited = type(n.title) == "string" and n.title ~= "" and E.bound(n.title, 80) or nil
    local unnamed = bulletin and not edited -- nothing held names the bulletin
    edited = edited or (unnamed and N.TEXT.aBulletin) or title
    if n.reason == "invalid" then
      item = { title = string.format((bulletin and not unnamed) and N.TEXT.bulletinNotSaved or N.TEXT.editNotSaved, edited),
        line = N.TEXT.dropped }
    elseif n.reason == "forbidden" then
      local line = string.format(N.TEXT.undone, edited)
      if not (bulletin or own) then line = line .. " " .. N.TEXT.promoted end -- the game's ranks are the guild's
      item = { title = bulletin and N.TEXT.bulletinOfficers or N.TEXT.officers, line = line }
    else
      item = { title = E.TEXT.refused, line = not unnamed and (edited .. ".") or nil }
    end
  elseif what ~= "signup" and what ~= "event" and what ~= "bulletin" then -- a seen mark, the rank names
    item = { title = E.TEXT.refused }
  elseif n.reason == "forbidden" and gname then
    item = { title = "Not signed up for " .. title .. ". Only " .. gname .. "'s people can sign up for it." }
  elseif n.reason == "invalid" then
    item = { title = mine .. " for " .. title .. " couldn't be saved: " .. N.TEXT.cancelled .. ".", line = N.TEXT.dropped }
  elseif n.reason == "unknown_author" and not own then -- the lines are about the guild's roster
    item = { title = E.TEXT.unlisted[1], line = E.TEXT.unlisted[2] }
  elseif n.reason == "forbidden" then
    item = { title = N.TEXT.officers, line = string.format(N.TEXT.undone, title) .. " " .. N.TEXT.promoted }
  else
    local ev = Store.current(g, "event", eventId)
    local day = UI.dated(date, "%A", bodyOf(ev).starts)
    item = { title = E.TEXT.refused, line = (who or N.TEXT.yours) .. ", for " .. title
      .. ((live(ev) and day) and (" on " .. day) or "") .. "." }
  end
  if item then
    item.cid, item.at = it.cid, n.at
    -- *Open the event* is a sign-up's. A notice saved before it said what was edited has it too, where the event it
    -- would open is held.
    if n.what == "signup" or (n.what == nil and (what == "signup" or live(Store.current(g, "event", eventId)))) then
      item.event = eventId
    end
  end
  return item
end

-- The notices of one store, one per sign-up or edit the server did not take: { cid, event, title, line, at }.
-- `own`: the store is a group's circle.
function N.refusals(g, date, own)
  local out = {}
  for _, it in ipairs(sorted(g, REFUSALS)) do
    local _, item = ns.guardValue("read notice", refusalOf, g, date, own, it) -- one that can't be read costs only itself
    if item then out[#out + 1] = item end
  end
  return out
end

-- The notices on Events, from every circle on screen, newest first: N.refusals' items with `g`, the store holding each,
-- and `slug`, the circle *Open the event* opens: the notice's, or the one whose copy of the event is on screen.
function N.all(env)
  local out = {}
  for _, c in ipairs(UI.circles(env)) do
    for _, item in ipairs(N.refusals(c.g, env.date, c.kind == "group")) do
      item.g, item.slug = c.g, c.slug
      if item.event then item.slug = ns.Sync.showing(c, item.event) end
      out[#out + 1] = item
    end
  end
  table.sort(out, function(a, b)
    if (a.at or 0) ~= (b.at or 0) then return (a.at or 0) > (b.at or 0) end
    return a.cid < b.cid
  end)
  return out
end

-- Dismissing a notice drops it from the store's table.
function N.dismiss(g, cid)
  if type(g) == "table" and type(g.notices) == "table" then g.notices[cid] = nil end
end

-- The chat lines for notices not yet told (a sign-up not taken, a word), each once: marked `told` as they are returned.
-- Only about sign-ups; an officer's refused edit has the notice on Events and no line.
function N.chat(g, _now, allowed)
  local out = {}
  if allowed == false then return out end
  for _, it in ipairs(sorted(g, { refused = true, word = true, needs_ack_relayed = true })) do
    local n = it.n
    if not n.told and (n.kind ~= "refused" or n.what == nil or n.what == "signup") then
      local eventId = n.kind == "refused" and ns.Validate.splitSignupId(type(n.id) == "string" and n.id or "") or n.event
      if type(eventId) == "string" then
        n.told = true
        local title = titleOf(g, eventId)
        out[#out + 1] = n.kind == "refused" and ("Your sign-up for " .. title .. " wasn't taken.") or (N.TEXT.wordChat .. title .. ".")
      end
    end
  end
  return out
end

-- "Tue 10 Nov, 21:14"
local function stamp(date, t) return UI.noNought(UI.dated(date, "%a %d %b, %H:%M", t)) end

-- The notice, if any, that a read of the inbox ({ state, at }) calls for: added to `list`. `lines` are the second
-- lines' words, by state.
local function inboxNotice(list, read, lines, date)
  local title
  local at = read.state == "old" and stamp(date, read.at)
  if at then
    title = "This is from " .. at .. "."
  elseif read.state == "newer" then
    title = N.TEXT.newer
  elseif read.state == "damaged" then
    title = N.TEXT.unreadable
  end
  if title then list[#list + 1] = { key = read.state, title = title, line = lines[read.state] } end
end

-- What the inbox and the game's guild details say, as { panel = { title, line } | nil, notices = { { key, title, line } } }.
-- env: guild, guildName, noGuild, player, inbox (ns.inbox, what the last read of Tintean_Inbox found for the guild),
-- groupsInbox (ns.inboxGroupsState, what it found for the groups), now, date.
function N.state(env)
  local g, inbox, name = env.guild, type(env.inbox) == "table" and env.inbox or {}, env.guildName
  local out = { notices = {} }
  if type(name) ~= "string" or name == "" then
    local grouped = false
    for _, c in ipairs(env.circles or {}) do grouped = grouped or c.kind == "group" end
    -- Until the inbox read has finished, the game's "no guild" alone is not enough: it can be wrong for a moment at login.
    local noGuild = inbox.state == "no_guild" or (env.noGuild == true and env.inbox ~= nil)
    local read = env.groupsInbox
    -- With no group on screen there is nothing for old data to be about; a file that can't be read still matters.
    if (grouped or noGuild) and read and (grouped or read.state ~= "old") then
      inboxNotice(out.notices, read, { old = N.TEXT.groupOldLine, newer = N.TEXT.groupNewerLine,
        damaged = N.TEXT.groupUnreadableLine }, env.date)
    end
    -- With a group's circle on screen there are events to show, so "you are not in a guild" has nothing to say.
    if grouped then return out end
    if noGuild then
      local who = type(env.player) == "string" and env.player ~= "" and UI.esc(env.player) or N.TEXT.thisCharacter
      out.panel = { title = who .. N.TEXT.notInGuild, line = N.TEXT.noGuild }
    else
      out.panel = { title = N.TEXT.waiting }
    end
    return out
  end
  local empty = type(g) ~= "table" or (next(g.records or {}) == nil and not (type(g.inbox) == "table" and g.inbox.at))
  local gname = UI.esc(name)
  if inbox.state == "other_guild" and empty then
    out.panel = { title = "Nothing for " .. gname .. ".", -- for Joe to read: the sheet names the desktop app's guild, which the inbox does not
      line = "The desktop app on this computer has data for another guild, and no one in " .. gname .. " has sent any. If "
        .. gname .. " isn't on Tinteán yet, an officer can add it on tintean.net." }
  end
  inboxNotice(out.notices, inbox, { old = N.TEXT.oldLine, newer = N.TEXT.newerLine, damaged = N.TEXT.unreadableLine },
    env.date)
  return out
end

return N
