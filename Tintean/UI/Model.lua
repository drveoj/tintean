-- What the frame and the minimap button say, and the registry of tabs. Pure: no widgets, callers pass the
-- guild table, `now` and the date function. The words are the README's strings table (docs/mockups/addon).
local _, ns = ...
ns = ns or {}

local UI = {}
ns.UI = UI

local Store = ns.Store
local DAY = 86400

-- Dusk (the website's tokens: guild.css, tokens.css), as r, g, b, a from 0 to 1.
local function hex(h, a) return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, a or 1 } end
UI.COLORS = {
  ground = hex("0b2f3c"), surface = hex("10384a"), gold = hex("e2b566"), muted = hex("93b3b9"),
  body = hex("cfe3e6"), title = hex("fbf4e8"), ink = hex("f3eee2"),
  line = hex("f5ecd9", .11), lineStrong = hex("f5ecd9", .2), outer = hex("000000", .65),
  count = hex("9a2f1f"), countInk = hex("fbf4e8"), moss = hex("8fd3c7"),
  sea = hex("197f7c"), flame = hex("d98b3a"), sheet = hex("f5ecd9"), sheetInk = hex("1c2a30"),
  hordeInk = hex("ffb3a3"), allianceInk = hex("a9c8ff"), -- the faction chip over the header
  headBtn = hex("0b2f3c", .55), headEdge = hex("f5ecd9", .18), -- buttons over the painted header
  -- a link or a row has no face of its own: a wash comes up behind it
  clear = hex("000000", 0), wash = hex("f5ecd9", .08), washDown = hex("000000", .25),
  -- on parchment: its quieter words, a button's line, and the wash there
  sheetMuted = hex("1c2a30", .75), sheetEdge = hex("1c2a30", .25), sheetWash = hex("1c2a30", .08),
  sheetWashDown = hex("1c2a30", .16),
}

UI.TEXT = {
  wordmark = "TINTEÁN", horde = "Horde", alliance = "Alliance", settings = "Settings", tour = "Tour", close = "Close",
  title = "Tinteán", open = "Click to open. Right-click for settings.", drag = "Drag to move it round the map.",
  noData = "Nothing from Tinteán yet.",
  noDataLine = "Events and bulletins arrive at login when the desktop app runs on this computer, or from a guildmate's or group member's addon while you're both online.",
  boss = "In a boss fight. Sending to other players waits until it ends.", -- for Joe to read
  noneAnywhere = "Nothing from tintean.net on this computer. No guildmate has sent anything this session.",
  noneFromGroups = "Nothing from tintean.net on this computer. No group member has sent anything this session.", -- for Joe to read
}

---------------------------------------------------------------------------------------------- tabs

-- Tabs are registered by key: UI.registerTab("events", { label, heading, order, count = fn(events, bulletins) -> n, build = fn(panel, ctx) }).
-- A later task gives `build` (called once, when the frame is made) and `refresh` (called each time the tab shows)
-- by registering the same key again. Officer and the others come the same way.
UI.tabs = {}

function UI.registerTab(key, def)
  def.key = key
  UI.tabs[key] = def
  if UI.onTabs then UI.onTabs() end -- the window, if made, takes the new tab
end

-- No guild (M20.35, UI.guildless). Events stays, because its panel is the
-- one plain "not in a guild" panel; Roster has nothing to show, so its tab goes, and Bulletins stays only while a group
-- on screen has a bulletin up, or I can write one for a group. Settings is a sheet over the window, not a tab, so it stays. Copy and paste is a sheet
-- too, reached from Settings and /tintean paste; a group's copy needs no guild, and a guild's string says in its own
-- words that it does (Paste.TEXT.noGuild).
local function anyBulletin() return #UI.Bulletins.all(ns.Sync.live(), time()) > 0 end
local function officerOfAGroup()
  for _, c in ipairs(ns.Sync.live()) do
    if c.kind == "group" and UI.Officers.officerOfGroup(c) then return true end
  end
  return false
end
-- Per tab that needs a guild: whether it shows without one all the same.
local SHOWS_WITHOUT_GUILD = { bulletins = function() return anyBulletin() or officerOfAGroup() end,
  roster = function() return false end }

-- Whether the character is known to be in no guild: the game gives no guild name, and either says it is in none or the
-- inbox read gave up waiting for one. A member whose guild's details haven't come yet is not.
function UI.guildless()
  local name = GetGuildInfo("player")
  if type(name) == "string" and name ~= "" then return false end
  return IsInGuild() == false or (ns.inbox or {}).state == "no_guild"
end

-- Guarded a tab at a time: one that can't be worked out stays off, and the window still opens.
local function showsWithoutGuild(key, fn)
  local ok, yes = ns.guardValue("tab " .. key, fn)
  return ok and yes == true
end

function UI.tabList()
  local list = {}
  local none = UI.guildless()
  for _, t in pairs(UI.tabs) do
    local without = SHOWS_WITHOUT_GUILD[t.key]
    if not (none and without and not showsWithoutGuild(t.key, without)) and (not t.visible or t.visible()) then
      list[#list + 1] = t
    end
  end
  table.sort(list, function(a, b)
    if (a.order or 50) ~= (b.order or 50) then return (a.order or 50) < (b.order or 50) end
    return a.key < b.key
  end)
  return list
end

UI.registerTab("events", { label = "Events", heading = "Coming up", order = 10, count = function(events) return events end })
UI.registerTab("bulletins", { label = "Bulletins", heading = "Up now", order = 20, count = function(_, bulletins) return bulletins end })
UI.registerTab("roster", { label = "Roster", heading = "Roster", order = 30 })

---------------------------------------------------------------------------------------------- the count

local function live(r) return r ~= nil and not r.deleted end
local function bodyOf(r) return type(r) == "table" and type(r.body) == "table" and r.body or {} end

-- The person a roster record belongs to; nil when the site has none (it sends a null, which here is a table).
function UI.personOf(r)
  local person = bodyOf(r).person
  return type(person) == "string" and person or nil
end

-- My roster ids: the character logged in and any other on my roster with the same person.
function UI.myIds(g)
  local ids = {}
  if not (ns.Edit and ns.Edit.me) then return ids end
  local me = ns.Edit.me(g)
  if not me then return ids end
  ids[#ids + 1] = me.id
  local person = UI.personOf(me)
  if person then
    for _, r in pairs(g.records) do
      if r.kind == "roster" and not r.deleted and r.id ~= me.id and bodyOf(r).person == person then ids[#ids + 1] = r.id end
    end
  end
  return ids, person
end

-- Whether `key` is one of my roster ids (see UI.myIds).
function UI.isMine(g, key)
  for _, id in ipairs(UI.myIds(g)) do if id == key then return true end end
  return false
end

-- The circles on screen (Sync.live's): env.circles, else the guild's alone.
function UI.circles(env)
  if env.circles then return env.circles end
  return type(env.guild) == "table" and { { kind = "guild", g = env.guild } } or {}
end

-- The big name over the window and the tooltip's second line, bounded and escaped: the game guild's; with no guild,
-- the group's when exactly one group is on screen, else the character's (env.character). nil when none is known.
function UI.headerName(env)
  local name = env.guildName
  if type(name) ~= "string" or name == "" then
    local groups = {}
    for _, c in ipairs(env.circles or {}) do
      if c.kind == "group" then groups[#groups + 1] = c end
    end
    name = #groups == 1 and (groups[1].g.name or groups[1].slug) or env.character
  end
  if type(name) ~= "string" or name == "" then return nil end
  return UI.Events.bound(name, ns.Text.CAPS.name)
end

-- Whether any of the circles holds a record.
function UI.anyRecords(circles)
  for _, c in ipairs(circles) do
    if next(c.g.records or {}) ~= nil then return true end
  end
  return false
end

-- An event of the circle's own that I could sign up for: live and not cancelled. A group's shown in the guild is not
-- the guild's own (Sync.shared) and never counts, nor does the copy that isn't on screen (Sync.hidden).
function UI.isOpen(c, r)
  local b = bodyOf(r)
  return r.kind == "event" and live(r) and not b.cancelled and not ns.Sync.shared(c, b) and not ns.Sync.hidden(c, r.id)
end

local function answered(g, eventId, ids)
  for _, id in ipairs(ids) do
    if live(Store.current(g, "signup", eventId .. ":" .. id)) then return true end
  end
  return false
end
UI.answered = answered -- (store, event id, my roster ids): whether any of my characters has

-- In a group a waiting mark in a character's name counts only when made on this computer: anyone on the channel could
-- have written a peer's.
local function seen(c, bulletinId, ids, person)
  local g = c.g
  for _, id in ipairs(ids) do
    local r = Store.current(g, "seen", bulletinId .. ":" .. id)
    if live(r) and (c.kind ~= "group" or not r.pending or Store.madeHere(r)) then return true end
  end
  return person ~= nil and live(Store.current(g, "seen", bulletinId .. ":p:" .. person))
end

UI.hasSeen = seen -- (circle, bulletin id, my roster ids, my person handle): the same test the red count uses

-- In one circle (`c`; the guild's store `g` when absent): events in the next seven days with no answer from any of my
-- characters, bulletins I have not seen, the next event and my roster ids.
function UI.count(g, now, c)
  local events, bulletins, nextEv = 0, 0, nil
  if type(g) ~= "table" or type(g.records) ~= "table" then return 0, 0 end
  c = c or { kind = "guild", g = g }
  local ids, person = UI.myIds(g)
  for _, r in pairs(g.records) do
    local b = bodyOf(r)
    if UI.isOpen(c, r) and type(b.starts) == "number" and b.starts >= now then
      if b.starts < now + 7 * DAY and #ids > 0 and not answered(g, r.id, ids) then events = events + 1 end
      if not nextEv or b.starts < nextEv.body.starts then nextEv = r end
    end
  end
  -- The bulletins the tab lists (the current version of each, held or still pending), so the red count and the tab agree.
  if #ids > 0 then
    for _, r in ipairs(UI.Bulletins.held(g, now)) do
      if not seen(c, r.id, ids, person) then bulletins = bulletins + 1 end
    end
  end
  return events, bulletins, nextEv, ids
end

-- UI.count over every circle in `circles`: the two sums, the soonest next event, its circle and my roster ids there.
function UI.countAll(circles, now)
  local events, bulletins, nextEv, nextC, nextIds = 0, 0, nil, nil, {}
  for _, c in ipairs(circles) do
    local e, b, ev, ids = UI.count(c.g, now, c)
    events, bulletins = events + e, bulletins + b
    if ev and (not nextEv or ev.body.starts < nextEv.body.starts) then nextEv, nextC, nextIds = ev, c, ids end
  end
  return events, bulletins, nextEv, nextC, nextIds
end

-- What the live stores say now (the guild held for this game guild, and my groups). Guarded: a count that fails is
-- nothing waiting, and the header and the tabs are still drawn.
function UI.waiting()
  local events, bulletins = 0, 0
  ns.guard("count waiting", function() events, bulletins = UI.countAll(ns.Sync.live(), time()) end)
  return events, bulletins
end

-- date(fmt, t) as words: nil for a time that isn't a number, or one the clock can't say.
function UI.dated(date, fmt, t)
  if type(t) ~= "number" then return nil end
  local s = date(fmt, t)
  return type(s) == "string" and s or nil
end

-- "Tue 1 Dec": the day's leading nought dropped, from a date that starts with the day's name. nil stays nil.
function UI.noNought(s)
  return s and (s:gsub("^(%a+) 0", "%1 "))
end

function UI.countText(n)
  if type(n) ~= "number" or n < 1 then return nil end
  return n > 9 and "9+" or tostring(n)
end

---------------------------------------------------------------------------------------------- words

local WORDS = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten" }
local function number(n) return WORDS[n] or tostring(n) end
UI.number = number

-- Text a guildmate wrote, safe to hand to a font string or the tooltip: a pipe starts a colour or link code there.
function UI.esc(s)
  if type(s) ~= "string" then return nil end
  return (s:gsub("|", "||"))
end
local esc = UI.esc

local function byte(v) return math.floor(v * 255 + .5) end
-- `s` (already safe to show) in the colour `c`, inside a line of another colour.
function UI.tinted(c, s) return ("|cff%02x%02x%02x%s|r"):format(byte(c[1]), byte(c[2]), byte(c[3]), s) end

local function titleOf(t) return (t ~= "" and esc(t)) or "an event" end

local function clock(date, t) return date("%H:%M", t) end
local function dayName(date, t) return date("%A", t) end
local function short(date, t) return UI.noNought(date("%a %d %b, %H:%M", t)) end

-- "at 18:02 today" or "on Tue 10 Nov, 21:14".
local function when(date, t, now)
  if date("%Y-%m-%d", t) == date("%Y-%m-%d", now) then return "at " .. clock(date, t) .. " today" end
  return "on " .. short(date, t)
end

-- When tintean.net's data was fetched: the guild's inbox; with no guild held, the newest of the groups on screen.
local function fetched(env)
  local g = env.guild
  if type(g) == "table" then
    local at = type(g.inbox) == "table" and g.inbox.at or nil
    return at and at > 0 and at or nil
  end
  local at
  for _, c in ipairs(env.circles or {}) do
    local t = c.kind == "group" and type(c.g.inbox) == "table" and c.g.inbox.at
    if type(t) == "number" and t > 0 and (not at or t > at) then at = t end
  end
  return at
end

-- The status line at the foot of the frame. env: guild, circles, noGuild (UI.guildless), peer ({ name, at } of the last
-- guildmate heard; with no guild, group member), boss (true in an encounter), now, date.
function UI.statusLine(env)
  if env.boss then return UI.TEXT.boss end
  local note = env.note -- a line for a short while after an action ({ text, untilAt }), set by the screens
  if type(note) == "table" and type(note.text) == "string" and type(note.untilAt) == "number" and note.untilAt > env.now then
    return note.text
  end
  local at = fetched(env)
  local peer = env.peer
  if type(peer) ~= "table" or type(peer.name) ~= "string" or type(peer.at) ~= "number" then peer = nil end
  local member = env.noGuild and "group member" or "guildmate"
  if at then
    local s = "From tintean.net " .. when(env.date, at, env.now) .. "."
    if peer then s = s .. " Last from a " .. member .. ": " .. esc(peer.name) .. ", " .. clock(env.date, peer.at) .. "." end
    return s
  end
  if peer then
    return "From " .. member .. "s only this session. Last: " .. esc(peer.name) .. ", " .. clock(env.date, peer.at) .. "."
  end
  return env.noGuild and UI.TEXT.noneFromGroups or UI.TEXT.noneAnywhere
end

-- The minimap tooltip as lines: { text, kind } where kind is "title", "dim", "plain", "hint" or "gap".
function UI.tooltip(env)
  local now, date = env.now, env.date
  local lines = { { UI.TEXT.title, "title" } }
  local name = UI.headerName(env)
  if name then lines[#lines + 1] = { name, "dim" } end
  lines[#lines + 1] = { "", "gap" }
  local at = fetched(env)
  local circles = UI.circles(env)
  local events, bulletins, nextEv, nextC, ids = UI.countAll(circles, now)
  local has = at or env.peer or UI.anyRecords(circles)
  if events + bulletins > 0 then
    if events > 0 then
      lines[#lines + 1] = { number(events) .. (events == 1 and " event" or " events") .. " this week you haven't answered.", "plain" }
    end
    if bulletins > 0 then
      lines[#lines + 1] = { number(bulletins) .. (bulletins == 1 and " bulletin" or " bulletins") .. " you haven't seen.", "plain" }
    end
    if at then
      lines[#lines + 1] = { "", "gap" }
      lines[#lines + 1] = { "From tintean.net " .. when(date, at, now) .. ".", "dim" }
    end
    lines[#lines + 1] = { "", "gap" }
    lines[#lines + 1] = { UI.TEXT.open, "hint" }
    lines[#lines + 1] = { UI.TEXT.drag, "hint" }
    return lines
  end
  if not has then
    lines[#lines + 1] = { UI.TEXT.noData, "plain" }
  else
    local s = "Nothing waiting."
    if nextEv then
      s = s .. " Next: " .. titleOf(nextEv.body.title) .. ", " .. dayName(date, nextEv.body.starts) .. " " .. clock(date, nextEv.body.starts) .. "."
      local st = nil
      for _, id in ipairs(ids) do
        local sg = Store.current(nextC.g, "signup", nextEv.id .. ":" .. id)
        if live(sg) then st = bodyOf(sg).status end
      end
      if st == "yes" then s = s .. " You're in." end
    end
    lines[#lines + 1] = { s, "plain" }
  end
  lines[#lines + 1] = { "", "gap" }
  lines[#lines + 1] = { UI.TEXT.open, "hint" }
  return lines
end

---------------------------------------------------------------------------------------------- saved places

local POINTS = { CENTER = true, TOP = true, BOTTOM = true, LEFT = true, RIGHT = true, TOPLEFT = true, TOPRIGHT = true,
  BOTTOMLEFT = true, BOTTOMRIGHT = true }

local function settings()
  local st = ns.state
  return st and st.db and st.db.settings or nil
end

-- The frame's saved place: { point, x, y }, or nil when none (or what is saved is not a place).
function UI.loadPosition()
  local s = settings()
  local w = s and s.window
  if type(w) ~= "table" or not POINTS[w.point] or type(w.x) ~= "number" or type(w.y) ~= "number" then return nil end
  if w.x ~= w.x or w.y ~= w.y or math.abs(w.x) > 10000 or math.abs(w.y) > 10000 then return nil end
  return w
end

function UI.savePosition(point, x, y)
  local s = settings()
  if not s or not POINTS[point] or type(x) ~= "number" or type(y) ~= "number" then return false end
  s.window = { point = point, x = math.floor(x + 0.5), y = math.floor(y + 0.5) }
  return true
end

-- The window's sizes, in percent of its design size (Settings, Q246).
UI.SIZES = { 80, 90, 100, 110, 120 }

local function isSize(v)
  for _, size in ipairs(UI.SIZES) do
    if v == size then return true end
  end
  return false
end

-- The saved size: 100 when none is saved, or what is saved isn't one of them.
function UI.loadSize()
  local s = settings()
  return s and isSize(s.size) and s.size or 100
end

function UI.saveSize(percent)
  local s = settings()
  if not (s and isSize(percent)) then return false end
  s.size = percent
  return true
end

-- The Roster tab's order, kept until changed: "rank" (also for anything else saved), "name" or "last".
local ORDERS = { rank = true, name = true, last = true }

function UI.loadRosterSort()
  local s = settings()
  return s and ORDERS[s.rosterSort] and s.rosterSort or "rank"
end

function UI.saveRosterSort(order)
  local s = settings()
  if not s or not ORDERS[order] then return false end
  s.rosterSort = order
  return true
end

-- Where the minimap button sits: an angle in degrees round the rim; the offset from the minimap's centre.
local function finite(a) return type(a) == "number" and a == a and a ~= math.huge and a ~= -math.huge end

function UI.loadAngle()
  local s = settings()
  local m = s and s.minimap
  local a = type(m) == "table" and m.angle
  if not finite(a) then return 225 end
  return a % 360
end

function UI.saveAngle(angle)
  local s = settings()
  if not s or not finite(angle) then return false end
  if type(s.minimap) ~= "table" then s.minimap = { hide = false } end
  s.minimap.angle = math.floor(angle % 360 + 0.5)
  return true
end

-- The angle of a point (dx, dy from the centre; y up), in degrees from east, anticlockwise.
function UI.angleOf(dx, dy) return math.deg(math.atan2(dy, dx)) % 360 end
function UI.rim(angle, radius)
  local r = math.rad(angle)
  return math.cos(r) * radius, math.sin(r) * radius
end

function UI.minimapHidden()
  local s = settings()
  return s and type(s.minimap) == "table" and s.minimap.hide == true or false
end

---------------------------------------------------------------------------------------------- fonts

-- Our two fonts (README decision 3), made from the website's woff2 files (OFL, licences beside them), are drawn
-- only where the client's language is Latin script. Frame.text falls back to the game's font if SetFont fails.
local FONTS = "Interface\\AddOns\\Tintean\\Media\\Fonts\\"
UI.FILES = { body = FONTS .. "SourceSans3-Regular.ttf", display = FONTS .. "CormorantGaramond-SemiBold.ttf" }
UI.LATIN = { enUS = true, enGB = true, deDE = true, frFR = true, esES = true, esMX = true, ptBR = true, itIT = true }

function UI.ownFont(which, locale)
  if not UI.LATIN[locale or ""] then return nil end
  return UI.FILES[which]
end
