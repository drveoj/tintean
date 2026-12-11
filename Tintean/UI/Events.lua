-- What the Events tab and an event's page say. Pure: no widgets; callers pass env = { guild, circles?, now, date,
-- guildOffset? } (UI.Frame.env() has the first four; with no `circles`, the guild's store is the only one). The words
-- are the README's strings table (docs/mockups/addon), and where the table has no row for a state this file says so
-- beside it. Text from guildmates is escaped and bounded here.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Store = ns.Store
local E = {}
UI.Events = E

local DAY = 86400
local esc, number = UI.esc, UI.number

local function bodyOf(r) return type(r) == "table" and type(r.body) == "table" and r.body or {} end
local function live(r) return r ~= nil and not r.deleted end
local isGroup = ns.Sync.isGroup
local function cap1(s) return (s:gsub("^%l", string.upper)) end
local function words(n) return number(n):lower() end

-- fn(item) for each of `list`, guarded one at a time: a record that can't be read is recorded and costs only itself.
local function readEach(list, fn)
  for _, item in ipairs(list) do ns.guard("read event", fn, item) end
end

-- A guildmate's text, bounded to `n` bytes (never cutting a character in two) and escaped.
-- E.cut leaves it as written (for the note box, which is edited and sent back); E.bound is what a font string gets.
function E.cut(s, n)
  if type(s) ~= "string" then return nil end
  if #s > n then
    local cut = n
    while cut > 0 and s:byte(cut + 1) and s:byte(cut + 1) >= 0x80 and s:byte(cut + 1) < 0xC0 do cut = cut - 1 end
    s = s:sub(1, cut)
  end
  return s
end
function E.bound(s, n)
  local t = E.cut(s, n)
  return t and esc(t)
end
local bound = E.bound

local function nameOf(r)
  local b = bodyOf(r)
  if type(b.first) ~= "string" then return nil end
  return bound(b.first .. (type(b.second) == "string" and (" " .. b.second) or ""), 60)
end
local function first(name) return type(name) == "string" and name:match("^(%S+)") or nil end
E.first = first

---------------------------------------------------------------------------------------------- the calendar

local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }
E.DOW = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }

-- Days since 1970-01-01 of a calendar day (proleptic Gregorian), and the weekday from it (Monday is 0).
local function civil(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
  return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
end

local function ended(b, now)
  return type(b.starts) == "number" and b.starts + (type(b.minutes) == "number" and b.minutes or 0) * 60 < now
end

-- Every live event record held (pending edits included), as a list.
local function events(g)
  local out = {}
  local function add(slot) local id = slot:match("^event|(.+)$"); if id then out[id] = true end end
  for slot in pairs(g.records or {}) do add(slot) end
  for slot in pairs(g.pending or {}) do add(slot) end
  local list = {}
  for id in pairs(out) do
    local r = Store.current(g, "event", id)
    if live(r) and type(bodyOf(r).starts) == "number" then list[#list + 1] = r end
  end
  table.sort(list, function(a, b)
    if a.body.starts ~= b.body.starts then return a.body.starts < b.body.starts end
    return a.id < b.id
  end)
  return list
end

-- The sign-ups held, by event: eventId -> list of { id, body }.
local function signups(g)
  local ids, by = {}, {}
  for _, map in ipairs({ g.records or {}, g.pending or {} }) do
    for slot in pairs(map) do
      local id = slot:match("^signup|(.+)$")
      if id then ids[id] = true end
    end
  end
  for id in pairs(ids) do
    local r = Store.current(g, "signup", id)
    local b = bodyOf(r)
    if live(r) and type(b.event) == "string" then
      by[b.event] = by[b.event] or {}
      table.insert(by[b.event], { id = id, body = b })
    end
  end
  return by
end

-- The events and the sign-ups held in one store.
function E.held(g)
  if type(g) ~= "table" then return {}, {} end
  return events(g), signups(g)
end

-- Every event of every circle on screen in one list, by start, each once (Sync.hidden): { ev, c (its circle), by (its
-- sign-ups), ids (my roster ids in that circle) }. Worked out once so a screen can hand it to E.month, E.list and E.dayRows.
function E.all(env)
  local out = {}
  for _, c in ipairs(UI.circles(env)) do
    local evs, by = E.held(c.g)
    local ids = UI.myIds(c.g)
    for _, ev in ipairs(evs) do
      if not ns.Sync.hidden(c, ev.id) then out[#out + 1] = { ev = ev, c = c, by = by[ev.id], ids = ids } end
    end
  end
  table.sort(out, function(a, b)
    if a.ev.body.starts ~= b.ev.body.starts then return a.ev.body.starts < b.ev.body.starts end
    return a.ev.id < b.ev.id
  end)
  return out
end

-- The name of the group whose event this is, bounded and escaped; nil for the guild's own.
local function groupOf(c, b)
  if c.kind == "group" then return bound(c.g.name or c.slug, 60) end
  if isGroup(b) then return bound(b.group.name, 60) or "" end
  return nil
end
E.groupOf = groupOf -- a bulletin's row names its group the same way (UI.Bulletins)

-- An event in the next seven days that none of my characters has answered (the same rule as UI.count). A group's shown
-- in the guild never counts, so callers ask only about a circle's own.
local function unanswered(ev, ids, now, list)
  local b = bodyOf(ev)
  if b.cancelled or b.starts < now or b.starts >= now + 7 * DAY or #ids == 0 then return false end
  for _, s in ipairs(list or {}) do
    for _, id in ipairs(ids) do
      if s.id == ev.id .. ":" .. id then return false end
    end
  end
  return true
end

-- The month `shift` months from today's: { title, prev, next, cells = { { day, out, today, dots, red, past, ids, at } } }.
-- ids are the day's events (a cell with none is not a button) and slugs[i] the circle of ids[i] (nil: the guild's);
-- `at` is when the first starts, for the day's heading.
-- dots are "sea" (the guild's), "flame" (a group's own) and "ring" (cancelled).
-- `all` (E.all) is worked out here when not given. nil when the clock can't be read as a date.
function E.month(env, shift, all)
  local now, date = env.now, env.date
  local t = date("*t", now)
  if type(t) ~= "table" then return nil end
  local idx = t.year * 12 + (t.month - 1) + (shift or 0)
  local y, m = math.floor(idx / 12), idx % 12 + 1
  local firstDay = civil(y, m, 1)
  local lead = (firstDay + 3) % 7
  local len = civil(m == 12 and y + 1 or y, m % 12 + 1, 1) - firstDay
  local prevLen = firstDay - civil(m == 1 and y - 1 or y, (m + 10) % 12 + 1, 1)
  local marks = {}
  readEach(all or E.all(env), function(it) -- one bad record leaves its own day alone, not the month
    local ev = it.ev
    local b = ev.body
    local et = date("*t", b.starts)
    if type(et) == "table" and et.year == y and et.month == m then
      local k = marks[et.day] or { dots = {}, over = true, ids = {}, slugs = {} }
      marks[et.day] = k
      k.ids[#k.ids + 1] = ev.id
      k.slugs[#k.ids] = it.c.slug
      k.at = k.at or b.starts
      local group = groupOf(it.c, b)
      local dot = b.cancelled and "ring" or (group and "flame" or "sea")
      local has = false
      for _, d in ipairs(k.dots) do if d == dot then has = true end end
      if not has then k.dots[#k.dots + 1] = dot end
      if not ns.Sync.shared(it.c, b) and unanswered(ev, it.ids, now, it.by) then k.red = true end
      if not ended(b, now) then k.over = false end
    end
  end)
  local cells = {}
  for i = 1, lead do cells[#cells + 1] = { day = prevLen - lead + i, out = true } end
  for d = 1, len do
    local k = marks[d] or {}
    cells[#cells + 1] = { day = d, today = (t.year == y and t.month == m and t.day == d) or nil,
      dots = k.dots or {}, red = k.red, past = k.over or nil, ids = k.ids or {}, slugs = k.slugs or {}, at = k.at,
      -- this time of day on that day, by the player's clock (Plan an event's), whatever the clocks do between
      stamp = time({ year = y, month = m, day = d, hour = t.hour, min = t.min, sec = t.sec }) }
  end
  local n = 0
  while #cells % 7 ~= 0 do n = n + 1; cells[#cells + 1] = { day = n, out = true } end
  return { title = MONTHS[m], prev = MONTHS[(m + 10) % 12 + 1], next = MONTHS[m % 12 + 1], cells = cells }
end

---------------------------------------------------------------------------------------------- the list

local STATUS = { yes = "in", maybe = "maybe", no = "can't" }
local ACT = { levelling = "Levelling", dungeon = "Dungeon", raid = "Raid", quest_chain = "Quest chain", pvp = "PvP",
  profession = "Profession", social = "Social", other = "Other" }
-- The activity in a row's sub-line: none for a dungeon (the usual) or "other"; PvP keeps its capitals.
local ROW_ACT = { levelling = "levelling", raid = "raid", quest_chain = "quest chain", pvp = "PvP", profession = "profession",
  social = "social" }
local ROLE_WORD ={ tank = "tank", healer = "healer", dps = "damage" }
local SHORT = { tank = { "a tank", "tanks" }, healer = { "a healer", "healers" }, dps = { "a damage dealer", "damage dealers" } }
local ORDER = { "tank", "healer", "dps" }

local function tally(list)
  local c = { yes = 0, maybe = 0, no = 0, role = { tank = 0, healer = 0, dps = 0 } }
  for _, s in ipairs(list or {}) do
    local st = s.body.status
    if c[st] then c[st] = c[st] + 1 end
    if st == "yes" then
      local r = s.body.role
      if c.role[r] == nil then r = "dps" end
      c.role[r] = c.role[r] + 1
    end
  end
  return c
end

-- The roles still short against what the organiser wants: { { role, n } } in tank, healer, damage order.
local function shortOf(b, c)
  local out = {}
  local want = type(b.want) == "table" and b.want or {}
  for _, r in ipairs(ORDER) do
    if type(want[r]) == "number" and want[r] > c.role[r] then out[#out + 1] = { role = r, n = want[r] - c.role[r] } end
  end
  return out
end

-- "a healer short" / "two tanks short". The table has only "a healer short"; the others follow its pattern.
local function shortText(s)
  return s.n == 1 and (SHORT[s.role][1] .. " short") or (words(s.n) .. " " .. SHORT[s.role][2] .. " short")
end

-- "four of five", "six in" or "nobody yet".
local function countText(b, c)
  if c.yes == 0 then return "nobody yet" end
  if type(b.size) == "number" then return words(c.yes) .. " of " .. words(b.size) end
  return words(c.yes) .. " in"
end

local function mine(g, ids, meId, eventId)
  local st, role
  for _, id in ipairs(ids) do
    local r = Store.current(g, "signup", eventId .. ":" .. id)
    if live(r) and (st == nil or id == meId) then st, role = bodyOf(r).status, bodyOf(r).role end
  end
  return st, role
end

local function dayParts(date, t)
  local d, h = date("%a %d", t), date("%H:%M", t)
  if type(d) ~= "string" or type(h) ~= "string" then return nil end
  return UI.noNought(d), h
end

-- A group's counts from its record: whole numbers, 0 for anything that isn't a number or is below 0, shown no higher than 999.
local function count(v)
  if type(v) ~= "number" or v ~= v or v < 0 then return 0 end
  return math.min(math.floor(v), 999)
end
local function countsOf(b)
  local c = type(b.counts) == "table" and b.counts or {}
  return count(c.yes), count(c.maybe)
end

-- A group's row sub after its name: "three in, one maybe"; one part when only one has anyone; "nobody's answered yet" when neither.
local function groupCounts(yes, maybe)
  local parts = {}
  if yes > 0 then parts[#parts + 1] = words(yes) .. " in" end
  if maybe > 0 then parts[#parts + 1] = words(maybe) .. " maybe" end
  return #parts > 0 and table.concat(parts, ", ") or "nobody's answered yet"
end

local function row(env, it)
  local ev, ids = it.ev, it.ids
  local b = ev.body
  local c = tally(it.by)
  local group = groupOf(it.c, b)
  local r = { id = ev.id, slug = it.c.slug, title = bound(b.title, 80) or "an event", group = group and true or nil,
    cancelled = b.cancelled or nil,
    over = ended(b, env.now) or nil, starts = b.starts, art = UI.Art.slugOfPlace(b.place),
    short = bound(b.title, 22) }
  r.day, r.time = dayParts(env.date, b.starts)
  if not r.day then return nil end
  local shared = ns.Sync.shared(it.c, b)
  if b.cancelled then
    local who = first(type(ev.author) == "table" and ev.author.name)
    r.sub = who and (bound(who, 40) .. " cancelled it") or nil -- no row in the table without a name: the sub line is left out
    if group then r.sub = group .. "'s" .. (r.sub and (" · " .. r.sub) or " event") end
    r.status = "cancelled"
    return r
  end
  if group then
    -- The guild's feed has only the counts; a group's own has the sign-ups, and they are counted here.
    local yes, maybe = c.yes, c.maybe
    if shared then yes, maybe = countsOf(b) end
    r.sub = group .. "'s · " .. groupCounts(yes, maybe)
  else
    local parts = { "The guild" }
    if ROW_ACT[b.activity] then parts[#parts + 1] = ROW_ACT[b.activity] end
    parts[#parts + 1] = countText(b, c)
    local short = shortOf(b, c)[1]
    if short and c.yes > 0 then parts[#parts + 1] = shortText(short) end
    r.sub = table.concat(parts, " · ")
  end
  if not shared then
    local st = mine(it.c.g, ids, ids[1], ev.id)
    if st then r.status = STATUS[st]
    elseif unanswered(ev, ids, env.now, it.by) then r.status, r.red = "not yet", true end
  end
  return r
end

-- { coming = rows, earlier = rows (the last fourteen days, newest first), toAnswer = n }.
-- Coming up is cut at E.MAX_COMING rows, the last being "N more" (a row with `more` set and no id).
-- `all` (E.all) is worked out here when not given. One record that can't be read is left out.
E.MAX_COMING = 50
function E.list(env, all)
  local now = env.now
  local out = { coming = {}, earlier = {}, toAnswer = 0 }
  local left = 0
  readEach(all or E.all(env), function(it)
    local b = it.ev.body
    local coming = not ended(b, now)
    if not coming and b.starts < now - 14 * DAY then return end
    local r = row(env, it)
    if not r then return end
    if coming then
      if #out.coming < E.MAX_COMING then out.coming[#out.coming + 1] = r else left = left + 1 end
      if r.red then out.toAnswer = out.toAnswer + 1 end
    else
      table.insert(out.earlier, 1, r)
    end
  end)
  if left > 0 then out.coming[#out.coming + 1] = { more = true, title = cap1(words(left)) .. " more" } end
  return out
end

-- The rows for one day's events (a month cell's ids and slugs), whatever their age; one that can't be read is left out.
function E.dayRows(env, cell, all)
  local out = {}
  if type(cell) ~= "table" then return out end
  local want = {}
  for i, id in ipairs(cell.ids or {}) do want[ns.Sync.ref(id, cell.slugs[i])] = true end
  readEach(all or E.all(env), function(it)
    if not want[ns.Sync.ref(it.ev.id, it.c.slug)] then return end
    local r = row(env, it)
    if r then out[#out + 1] = r end
  end)
  return out
end

-- A figure in words up to ten, digits above, with a capital: "Two", "None", "17".
local function figure(n) return n == 0 and "None" or cap1(words(n)) end

-- The strip of figures at the top of Events (README words table, addon-look): { { n, l, gold?, dot? } }. Empty when no
-- event is ahead (the panel's own line says it). `list` is E.list's answer; env.online is the game's count of guildmates on.
function E.strip(env, list)
  local out = {}
  if type(list) ~= "table" or #list.coming == 0 then return out end
  local week, nxt = 0, nil
  for _, r in ipairs(list.coming) do
    if not r.more and not r.cancelled then
      nxt = nxt or r
      if r.starts < env.now + 7 * DAY then week = week + 1 end
    end
  end
  out[1] = { n = figure(list.toAnswer), l = "to answer this week", dot = list.toAnswer > 0 or nil }
  out[2] = { n = figure(week), l = week == 1 and "event this week" or "events this week" }
  if nxt then
    local at = UI.dated(env.date, "%a %H:%M", nxt.starts)
    if at then out[#out + 1] = { n = at, l = "next: " .. nxt.short, gold = true } end
  end
  if env.guildName ~= "" and type(env.online) == "number" and env.online >= 0 then -- no guild, no guildmates
    out[#out + 1] = { n = figure(env.online), l = env.online == 1 and "guildmate on now" or "guildmates on now" }
  end
  return out
end

-- Pixels: the painting on a row, on a page, and the class icon for you, in rows, and in a group's stack.
E.SIZE = { row = 36, page = 48, me = 44, who = 32, stack = 26 }

E.TEXT = {
  empty = "No events planned. Saturday's looking empty.",
  under = "These are Tinteán's events, not the game calendar's.",
  allEvents = "All events", -- beside the day's date while a day of the month strip is chosen; added in M20.23, for Joe to read
  calendar = "Open the game calendar", earlier = "Earlier events", back = "Events", -- the table's "← Events": the arrow is drawn by the tab (the fonts have no arrow glyph)
  -- The Refused sheet's two lines, for a character that isn't on the roster (`unknown_author`). The sheets have no
  -- "not on the roster" state on the page itself, so the page borrows these under Your sign-up.
  unlisted = { "That character isn't on the guild's roster.",
    "Tinteán gets the roster from Blizzard, which can be an hour behind someone new. Sign up again later." },
  post = "Post in guild chat", -- the table's button
  yourSignup = "Your sign-up", whosIn = "Who's in", plan = "The plan", nobody = "Nobody yet.",
  word = "A word about your sign-up", ask = "Sign up anyway?", signUp = "Sign up", notNow = "Not now",
  refused = "Tinteán didn't accept that change.", -- the formats README's words for a reason it doesn't know; used for any local refusal
  over = "This event is over, so no more sign-ups.",
  -- One character per person per event (decisions.md 21 Nov section 6; approved by Joe 21 Nov). %s: first names.
  altInTitle = "%s is signed up already.",
  altInLine = "You can bring one character. Signing up %s cancels %s's sign-up.",
  movedLine = "%s's sign-up was cancelled when %s signed up.",
  sent = "Your sign-up is with guildmates online. The website gets it at the next logout by anyone with the desktop app.",
  sentGroup = "Saved on this computer. The desktop app, or the For the website paste, takes it to tintean.net.", -- a group's sign-up goes to no guildmate
  -- In a group's own circle: sent on its channel, or kept (not in the channel). A group's sign-up goes up only from the
  -- computer it was made on, by the desktop app or the For the website paste.
  sentOwn = "Your sign-up is with members online. The website gets it when you log out with the desktop app.", -- for Joe to read
  sentLocal = "Saved on this computer. The desktop app takes it to tintean.net.", -- for Joe to read
  -- After a new event or bulletin: sent to guildmates or members, or only kept (E.madeText).
  madeSent = "Guildmates online have it. The website gets it at the next logout by anyone with the desktop app.",
  madeOwn = "Members online have it. The website gets it at the next logout by anyone with the desktop app.", -- for Joe to read
  madeKept = "Saved on this computer. The website gets it when you log out with the desktop app.",
  noteLong = "A note can be at most 120 letters.",
  pills = { { "yes", "I'm in" }, { "maybe", "Maybe" }, { "no", "Can't" } },
  asked = "Asked", -- W6 (docs/copy-voice.md, What an event asks)
  save = "Save", -- T250: beside a note that differs from the one sent
  roles = { tank = "Tank", healer = "Healer", dps = "Damage" },
}

-- The line under the pills when an edit comes back "refused: <reason>", one per reason a person can act on (T-refusals,
-- approved by Joe 9 to 11 Dec). Any other reason keeps E.TEXT.refused. Not the `unlisted` pair: that is the page with no pills.
E.TEXT.why = {
  group_event = "Sign up for this one on tintean.net.",
  not_held = "This event isn't here any more.",
  not_on_roster = "This character isn't on the roster yet.",
  cancelled = "This event was cancelled, so it takes no sign-ups.",
  ended = E.TEXT.over,
  note = E.TEXT.noteLong,
}

-- The words for the status `res` an edit returned that was not taken.
function E.refusedText(res)
  local reason = type(res) == "string" and res:match("^refused: (.+)$")
  return reason and E.TEXT.why[reason] or E.TEXT.refused
end

-- `group`: made in a group's own circle.
function E.madeText(status, group)
  if status == "sent" then return group and E.TEXT.madeOwn or E.TEXT.madeSent end
  return group and E.TEXT.sentLocal or E.TEXT.madeKept
end

---------------------------------------------------------------------------------------------- an event's page

-- Roles by class (formats/README.md, Roles): classes compare in lower case.
local CAN = { warrior = { "tank", "dps" }, paladin = { "tank", "healer", "dps" }, druid = { "tank", "healer", "dps" },
  priest = { "healer", "dps" }, shaman = { "healer", "dps" }, hunter = { "dps" }, rogue = { "dps" }, mage = { "dps" }, warlock = { "dps" } }
function E.rolesOf(class)
  return CAN[type(class) == "string" and class:lower() or ""] or { "tank", "healer", "dps" }
end

-- The game's class colours (r, g, b).
local CLASS = { druid = "ff7d0a", hunter = "abd473", mage = "69ccf0", paladin = "f58cba", priest = "ffffff", rogue = "fff569",
  shaman = "0070de", warlock = "9482c9", warrior = "c79c6e" }
function E.classColor(class)
  local h = CLASS[type(class) == "string" and class:lower() or ""]
  if not h then return nil end
  return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, 1 }
end

-- The game's class icons: one sheet, the cell for each class in CLASS_ICON_TCOORDS (the client's own table, passed in so
-- this stays pure). Returns { file, coords = { l, r, t, b } } or nil when the class or the table isn't known.
E.CLASS_SHEET = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"
function E.classIcon(class, tcoords)
  if type(class) ~= "string" or type(tcoords) ~= "table" then return nil end
  local c = tcoords[class:upper():gsub("%s", "")]
  if type(c) ~= "table" then return nil end
  for i = 1, 4 do if type(c[i]) ~= "number" then return nil end end
  return { file = E.CLASS_SHEET, coords = { c[1], c[2], c[3], c[4] } }
end

local function classLine(r)
  local b = bodyOf(r)
  local parts = {}
  if type(b.class) == "string" then parts[1] = bound(b.class, 20) end
  if type(b.level) == "number" then parts[#parts + 1] = tostring(b.level) end
  return #parts > 0 and table.concat(parts, " · ") or nil
end

local function fullDate(date, t, utc) return UI.noNought(UI.dated(date, (utc and "!" or "") .. "%A %d %B", t)) end

-- "Saturday 14 November": the heading while one day of the month strip is chosen. nil when the clock can't be read.
function E.dayText(env, at) return fullDate(env.date, at) end

-- "Saturday 14 November, 20:00 for the guild · 19:00 for you" where the clocks differ, else the one time.
-- env.guildOffset is the guild's seconds east of UTC; nothing in the inbox or the records holds it yet, so it is
-- nil today and the time is the player's own.
function E.whenText(env, starts)
  local date = env.date
  local mineText = fullDate(date, starts) .. ", " .. date("%H:%M", starts)
  if type(env.guildOffset) ~= "number" then return mineText end
  local theirs = fullDate(date, starts + env.guildOffset, true) .. ", " .. date("!%H:%M", starts + env.guildOffset)
  if theirs == mineText then return mineText end
  return theirs .. " for the guild · " .. date("%H:%M", starts) .. " for you"
end

-- `group`: the name of a group's own event in its circle, said after the activity.
local function metaLine(b, ev, group)
  local parts = { ACT[b.activity] or "Event", group }
  if type(b.size) == "number" then parts[#parts + 1] = words(b.size) .. (b.size == 1 and " player" or " players") end
  if type(b.minutes) == "number" and b.minutes > 0 then
    parts[#parts + 1] = b.minutes % 60 == 0 and (words(b.minutes / 60) .. (b.minutes == 60 and " hour" or " hours")) or (b.minutes .. " minutes")
  end
  local by = type(ev.author) == "table" and bound(ev.author.name, 60)
  if by then parts[#parts + 1] = "planned by " .. by end
  return table.concat(parts, " · ")
end

-- "Three are in and one's a maybe." and its shorter forms; nil when nobody has answered. The records carry only the answers.
local function countsLine(b)
  local yes, maybe = countsOf(b)
  local ins = yes > 0 and (cap1(words(yes)) .. (yes == 1 and " is in" or " are in")) or nil
  local maybes = maybe > 0 and (maybe == 1 and "one's a maybe" or (words(maybe) .. " are maybes")) or nil
  if ins and maybes then return ins .. " and " .. maybes .. "." end
  if ins then return ins .. "." end
  if maybes then return cap1(maybes) .. "." end
  return nil
end

local function groupLine(b)
  local c = countsLine(b)
  return "Members sign up on tintean.net." .. (c and (" " .. c) or "")
end

-- What the event asks (the record's `asks`, formats/README.md), as lines to show: at most E.MAX_ASKS texts, each one
-- line, bounded and safe; nil for none. Guildmates carry these records, so each part is checked. Only the server fills
-- `asks`: an edit made in the game has none, so they are read from the version held under it.
E.MAX_ASKS = 20
function E.asks(g, eventId)
  local list = bodyOf((g.records or {})["event|" .. eventId]).asks
  if type(list) ~= "table" then return nil end
  local out = {}
  for i = 1, math.min(#list, E.MAX_ASKS) do
    local ask = list[i]
    local line = type(ask) == "table" and ns.Text.clean(ask.text, ns.Text.CAPS.ask):gsub("\n", " ") or ""
    if line:find("%S") then out[#out + 1] = line end
  end
  return #out > 0 and out or nil
end

-- The "Your sign-up" part of a page for the character logged in (`meId`): p.me and p.note, and what the answer held is
-- (name, first name, status, role). `mySignup` is the version held (a group's is in `mine`); `hint` is the note box's.
function E.myPart(g, p, meId, pick, mySignup, hint, max)
  local meRec = Store.current(g, "roster", tostring(meId))
  local myName = nameOf(meRec) or "?"
  local myFirst = first(myName) or myName
  local roles = E.rolesOf(bodyOf(meRec).class)
  local st = live(mySignup) and bodyOf(mySignup).status or nil
  local role = live(mySignup) and bodyOf(mySignup).role or nil
  local chosen = pick or role
  local fits = false
  for _, r in ipairs(roles) do if r == chosen then fits = true end end
  if not fits then chosen = roles[1] end
  p.me = { name = myName, first = myFirst, line = classLine(meRec), color = E.classColor(bodyOf(meRec).class), class = type(bodyOf(meRec).class) == "string" and bodyOf(meRec).class or nil, roles = roles, role = chosen,
    status = st, held = role, pending = (mySignup and mySignup.pending) or nil } -- held: the role that was sent
  -- value is for a font string (pipes doubled); text is as written, for the edit box only, so a pipe doesn't double on each round trip
  local held = live(mySignup) and bodyOf(mySignup).note or nil
  p.note = { value = bound(held, ns.Text.CAPS.note), text = E.cut(held, ns.Text.CAPS.note), hint = hint, max = max }
  -- A held note over the limit (not written here) is left out of the box, so answering again is never refused for it.
  if max and type(held) == "string" and ns.Text.letters(held) > max then p.note.text, p.note.hidden = nil, true end
  return myName, myFirst, st, role
end

-- The notice for a page where another of the person's characters is signed up already (`alt`: roster key and first name).
local function altInNotice(eventId, altKey, altFirst, myFirst)
  return { key = eventId .. ":" .. altKey, title = string.format(E.TEXT.altInTitle, altFirst),
    line = string.format(E.TEXT.altInLine, myFirst, altFirst) }
end

-- The notice for a group event page: another of my characters is a yes in `mine` and the one I'm on is not.
local function groupAltNotice(g, eventId, ids, myFirst)
  for i = 2, #ids do
    local s = Store.currentMine(g, "signup", eventId .. ":" .. ids[i])
    local name = nameOf(Store.current(g, "roster", ids[i]))
    if name and live(s) and bodyOf(s).status == "yes" then return altInNotice(eventId, ids[i], first(name) or name, myFirst) end
  end
end

-- The page for one event of the circle `slug` (nil: the guild's). `pick` is the role chosen on the page, if any.
-- Returns nil when that circle isn't on screen or doesn't hold the event.
local function pageOf(env, eventId, pick, slug)
  local now, date = env.now, env.date
  local circle = ns.Sync.find(slug, UI.circles(env))
  if not circle or ns.Sync.hidden(circle, eventId) then return nil end
  local g = circle.g
  local ev = Store.current(g, "event", eventId)
  if not live(ev) or type(bodyOf(ev).starts) ~= "number" then return nil end
  local b = ev.body
  local ids = UI.myIds(g)
  local meId = ids[1]
  local list = signups(g)[eventId] or {}
  local c = tally(list)
  local shared = ns.Sync.shared(circle, b)
  local gname = groupOf(circle, b)
  local p = { id = eventId, slug = circle.slug, key = ns.Sync.ref(eventId, circle.slug), starts = b.starts,
    title = bound(b.title, 80) or "an event", when = E.whenText(env, b.starts),
    meta = shared and ((ACT[b.activity] or "Event") .. " · " .. gname) or metaLine(b, ev, gname),
    art = UI.Art.slugOfPlace(b.place), ownGroup = circle.kind == "group" or nil, asks = E.asks(g, eventId) }
  if shared then
    p.state = "group"
    -- A member (the server listed this character for this event in `mine.may`) signs up here; anyone else reads the counts.
    if meId and not b.cancelled and not ended(b, now) and Store.mayOf(g, eventId, meId)
        and not ns.Sync.closed(circle, eventId) then
      local mySignup = Store.currentMine(g, "signup", eventId .. ":" .. tostring(meId))
      local myName, myFirst, st = E.myPart(g, p, meId, pick, mySignup, "A note, if you like", ns.Edit.GROUP_NOTE)
      p.groupEvent = true
      p.banner = { gname .. "'s own event." .. (st == "yes" and (" You're in as " .. myName .. ".") or "") }
      p.banner[2] = countsLine(b)
      p.lines = st == nil and { myFirst .. " isn't signed up yet." } or {}
      if st ~= "yes" then p.notice = groupAltNotice(g, eventId, ids, myFirst) end
    else
      p.banner = { gname .. "'s own event.", groupLine(b) }
    end
    return p
  end
  local who = first(type(ev.author) == "table" and ev.author.name)
  p.organiser = who and bound(who, 40) or nil
  if b.cancelled then
    p.state, p.faded = "cancelled", true
    local mineCancel = type(ev.author) == "table" and ev.author.roster == meId
    local day = UI.noNought(date("%a %d %b", type(ev.at) == "number" and ev.at or now))
    p.banner = { mineCancel and "You cancelled this event." or (who and (bound(who, 40) .. " cancelled this event on " .. day .. ".") or "This event was cancelled.") }
  elseif ended(b, now) then
    p.state = "over"
    p.banner = { E.TEXT.over }
  else
    p.state = "open"
  end

  -- who's in
  local w = { groups = {}, figs = {} }
  p.who = w
  if not b.cancelled then w.meta = countText(b, c)
  elseif c.yes > 0 then w.meta = words(c.yes) .. ", when it was on" end
  local want = type(b.want) == "table" and b.want or {}
  for _, r in ipairs(ORDER) do
    if type(want[r]) == "number" then
      w.figs[#w.figs + 1] = { n = c.role[r] .. " of " .. want[r], l = ROLE_WORD[r] == "damage" and "damage" or (ROLE_WORD[r] .. "s"), icon = r == "dps" and "damage" or r }
    end
  end
  local by = { tank = {}, healer = {}, dps = {}, maybe = {}, no = {} }
  for _, s in ipairs(list) do
    local rr = Store.current(g, "roster", tostring(s.body.roster))
    local nm = nameOf(rr) or bound(s.body.name, 60) or "?"
    local cls = bodyOf(rr).class
    local note = bound(s.body.note, ns.Text.CAPS.note)
    local entry = { name = nm, color = E.classColor(cls), class = type(cls) == "string" and cls or nil }
    local st, role = s.body.status, s.body.role
    if st == "yes" then
      entry.status, entry.sub = "in", classLine(rr)
      table.insert(by[ROLE_WORD[role] and role or "dps"], entry)
    elseif st == "maybe" then
      entry.status = "maybe"
      entry.sub = (ROLE_WORD[role] or "") .. ((ROLE_WORD[role] and note) and " · " or "") .. (note or "")
      if entry.sub == "" then entry.sub = nil end
      table.insert(by.maybe, entry)
    elseif st == "no" then
      entry.status = "can't"
      table.insert(by.no, entry)
    end
  end
  for _, k in ipairs({ "tank", "healer", "dps", "maybe", "no" }) do
    table.sort(by[k], function(x, y) return x.name < y.name end)
    local label = k == "no" and "Can't" or (k == "maybe" and "Maybe" or E.TEXT.roles[k])
    local roleGroup = ROLE_WORD[k] ~= nil
    if #by[k] > 0 or (roleGroup and (tonumber(want[k]) or 0) > 0) then w.groups[#w.groups + 1] = { label = label, rows = by[k] } end
  end
  if p.state == "open" then
    local out = {}
    local short = shortOf(b, c)
    if #short > 0 then out[1] = cap1(shortText(short[1])) .. "." end
    local answered = {}
    for _, s in ipairs(list) do
      local rr = Store.current(g, "roster", tostring(s.body.roster))
      answered[UI.personOf(rr) or tostring(s.body.roster)] = true
    end
    local missing, counted = 0, {}
    for slot, r in pairs(g.records) do
      if slot:match("^roster|") and not r.deleted then
        local key = UI.personOf(r) or r.id
        if not answered[key] and not counted[key] then counted[key], missing = true, missing + 1 end
      end
    end
    if missing > 0 then w.figs[#w.figs + 1] = { n = figure(missing), l = "not answered" } end -- the strip says it, so the sentence is dropped
    w.summary = #out > 0 and table.concat(out, " ") or nil
  end
  if type(b.notes) == "string" and b.notes ~= "" then p.plan = bound(b.notes, 2000) end
  if p.state ~= "open" then return p end
  if not meId then -- the character I'm on isn't on the roster yet: the page reads, with no pills, and says why
    p.unlisted = E.TEXT.unlisted
    return p
  end

  -- my sign-up
  local myName, myFirst, st, role = E.myPart(g, p, meId, pick, Store.current(g, "signup", eventId .. ":" .. tostring(meId)),
    "A note" .. (p.organiser and (" for " .. p.organiser) or "") .. ", if you like", -- "A note, if you like" has no row in the table
    p.ownGroup and ns.Edit.GROUP_NOTE or nil)
  local lines, otherAlts, altIn = {}, {}, nil
  for i = 2, #ids do
    local altRec = Store.current(g, "roster", ids[i])
    local altName = nameOf(altRec)
    local s = Store.current(g, "signup", eventId .. ":" .. ids[i])
    if altName and live(s) and bodyOf(s).status == "yes" then
      lines[#lines + 1] = altName .. " is in" .. (ROLE_WORD[bodyOf(s).role] and (", " .. ROLE_WORD[bodyOf(s).role]) or "") .. "."
      altIn = altIn or { name = altName, first = first(altName) or altName, key = ids[i] }
    elseif altName and not live(s) then
      otherAlts[#otherAlts + 1] = altName .. " hasn't answered. Log in as " .. (first(altName) or altName) .. " if you want to sign up with that character."
    end -- an alt's maybe or can't has no line in the table
  end
  if st ~= "yes" and not altIn then -- these lines show only while none of the person's characters is in
    for _, l in ipairs(otherAlts) do lines[#lines + 1] = l end
  end
  if st == "yes" then
    table.insert(lines, 1, "You're in as " .. myName .. (ROLE_WORD[role] and (", " .. ROLE_WORD[role]) or "") .. ".")
  elseif st == nil and #lines == 0 then
    lines[1] = myFirst .. " isn't signed up yet."
  end
  p.lines = lines
  if altIn and st ~= "yes" then
    p.notice = altInNotice(eventId, altIn.key, altIn.first, myFirst)
  end
  return p
end

-- The page for one event, or nil when it isn't held or can't be read (a date the clock can't turn into words).
function E.page(env, eventId, pick, slug)
  local _, p = ns.guardValue("read event page", pageOf, env, eventId, pick, slug)
  return p
end

-- A word (Words.forEvent's answer) as lines. nil for nothing to say.
function E.word(w, title)
  if type(w) ~= "table" then return nil end
  if w.relayed then
    return { relayed = true, lines = { "Your sign-up for " .. title .. " comes with a warning. Sign up again from your own computer, or on the website, to read it.",
      "Without the desktop app, sign up on the website." } }
  end
  local texts = {}
  for i, t in ipairs(w.texts or {}) do if i <= 4 then texts[i] = bound(t, 600) or "" end end
  if #texts == 0 then return nil end
  return { heading = E.TEXT.word, texts = texts, ahead = w.ahead, dismissable = w.cid ~= nil }
end

return E
