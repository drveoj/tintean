-- What the Bulletins tab says. Pure: no widgets; callers pass env = { guild, now, date } (UI.Frame.env() has them).
-- The words are the README's strings table (docs/mockups/addon, Bulletins) and the look README's strip. Text from
-- guildmates is escaped and bounded here, as in Events.lua.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Store = ns.Store
local B = {}
UI.Bulletins = B

local E = UI.Events
local bound, number = E.bound, UI.number

local function bodyOf(r) return type(r) == "table" and type(r.body) == "table" and r.body or {} end
local function live(r) return r ~= nil and not r.deleted end

B.TEXT = {
  empty = "No bulletins up.", seen = "Seen", seenAfter = "You've seen this",
  upNow = "up now", notSeen = "not seen", -- the strip's words (addon-look README)
}

-- "Tue 10 Nov": the day without a leading nought.
local function day(date, t) return UI.noNought(UI.dated(date, "%a %d %b", t)) end

local function figure(n) return n == 0 and "None" or number(n) end

-- When it was first posted: the current version's `created`, else the held server version's, else the
-- smallest `at` held for the id (server version and pending edit).
function B.created(g, r)
  local c = bodyOf(r).created
  if type(c) == "number" then return c end
  local slot = Store.slot("bulletin", r.id)
  local held, pend = g.records and g.records[slot], g.pending and g.pending[slot]
  c = bodyOf(held).created
  if type(c) == "number" then return c end
  local least
  for _, v in ipairs({ held or false, pend or false }) do
    if v and type(v.at) == "number" and (not least or v.at < least) then least = v.at end
  end
  return least or (type(r.at) == "number" and r.at or 0)
end

-- The first writer's name (`by`): the current version's, else the held server version's; nil when neither has one.
local function firstWriter(g, r)
  local by = bodyOf(r).by
  if type(by) ~= "string" then
    local held = g.records and g.records[Store.slot("bulletin", r.id)]
    by = bodyOf(held).by
  end
  return E.first(by)
end

-- Every live bulletin of every circle in `circles` (pending edits included), unexpired, in one list, pinned first and
-- then newest: { r, c (its circle), at (when first posted) }.
function B.all(circles, now)
  local list = {}
  for _, c in ipairs(circles) do
    local g, ids = c.g, {}
    for _, map in ipairs({ g.records or {}, g.pending or {} }) do
      for slot in pairs(map) do
        local id = slot:match("^bulletin|(.+)$")
        if id then ids[id] = true end
      end
    end
    for id in pairs(ids) do
      local r = Store.current(g, "bulletin", id)
      local b = bodyOf(r)
      if live(r) and type(b.title) == "string" and not (type(b.expires) == "number" and b.expires <= now) then
        list[#list + 1] = { r = r, c = c, at = B.created(g, r) }
      end
    end
  end
  table.sort(list, function(a, z)
    local pa, pz = bodyOf(a.r).pinned == true, bodyOf(z.r).pinned == true
    if pa ~= pz then return pa end
    if a.at ~= z.at then return a.at > z.at end
    if a.r.id ~= z.r.id then return a.r.id < z.r.id end
    return (a.c.slug or "") < (z.c.slug or "")
  end)
  return list
end

-- One store's own, in the same order.
function B.held(g, now)
  local out = {}
  for i, it in ipairs(B.all({ { g = g } }, now)) do out[i] = it.r end
  return out
end

-- A page's foot: "Pinned · Brannoc, Tue 10 Nov · up until Sun 22 Nov", each part only when there is something to say.
-- A group's starts with its name (`group`): "Emberwatch · Brannoc · Tue 10 Nov".
local function footLine(group, pinned, who, when, upTo)
  local parts = { group }
  if pinned then parts[#parts + 1] = "Pinned" end
  if who and when then parts[#parts + 1] = who .. (group and " · " or ", ") .. when
  elseif who or when then parts[#parts + 1] = who or when end
  if upTo then parts[#parts + 1] = "up until " .. upTo end
  return table.concat(parts, " · ")
end

-- A held bulletin's foot (first writer and first-posted date).
local function foot(g, r, b, date, group)
  -- The first writer and the first-posted date; a record without `by` (held from before) names its latest author.
  local who = firstWriter(g, r)
  local when
  if who then when = day(date, B.created(g, r))
  else
    who = E.first(type(r.author) == "table" and r.author.name or nil)
    when = day(date, r.at)
  end
  local upTo = type(b.expires) == "number" and day(date, b.expires) or nil
  return footLine(group, b.pinned == true, who and bound(who, 40), when, upTo)
end

-- One bulletin's page; `ids` and `person` are mine in its circle.
local function pageOf(date, r, c, ids, person)
  local g, b = c.g, bodyOf(r)
  local p = { id = r.id, slug = c.slug, key = ns.Sync.ref(r.id, c.slug), title = bound(b.title, 80) or "", text = bound(b.text, 600) or "",
    foot = foot(g, r, b, date, c.kind == "group" and E.groupOf(c, b) or nil), pinned = b.pinned == true }
  if #ids > 0 then p.state = UI.hasSeen(c, r.id, ids, person) and "seen" or "unseen" end
  if type(b.event) == "string" then
    local ev = Store.current(g, "event", b.event)
    local eb = bodyOf(ev)
    if live(ev) and type(eb.title) == "string" then
      p.event = { id = b.event, slug = ns.Sync.showing(c, b.event), title = bound(eb.title, 80),
        art = UI.Art.slugOfPlace(eb.place) }
    end
  end
  return p
end

-- The tab, over every circle on screen: { pages, strip }. A page is { id, slug (its circle; nil: the guild's), key
-- (the two as one, Sync.ref), title,
-- text, foot, state, event = { id, slug (the copy on screen), title, art } }, where state is "unseen" (the button),
-- "seen" ("You've seen this") or nil (a character not on the circle's roster can't mark anything seen).
-- A bulletin that can't be read costs only itself: it is recorded and left out.
function B.tab(env)
  local now, date = env.now, env.date
  local out = { pages = {}, strip = {} }
  local mine, unseen, may = {}, 0, false
  for _, it in ipairs(B.all(UI.circles(env), now)) do
    local c = it.c
    if not mine[c] then mine[c] = { UI.myIds(c.g) } end
    local p = ns.collect(pageOf, date, it.r, c, mine[c][1], mine[c][2])
    if p then
      out.pages[#out.pages + 1] = p
      if p.state then may = true end
      if p.state == "unseen" then unseen = unseen + 1 end
    end
  end
  if #out.pages > 0 then
    out.strip[1] = { n = figure(#out.pages), l = B.TEXT.upNow }
    if may then out.strip[2] = { n = figure(unseen), l = B.TEXT.notSeen, dot = unseen > 0 or nil } end
  end
  return out
end
