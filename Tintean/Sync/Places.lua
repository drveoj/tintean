-- The dungeons and raids an event can be at (Data/Places.lua, generated), how an event's `place` is matched to one,
-- and what a change sends for it (decisions.md, "The dungeon and raid list for the game"). Pure: no widgets.
-- A record's `place` comes from the server or a guildmate: nothing in it is trusted.
--
-- An entry is { id (the slug), kind, name, levelMin, levelMax, faction, groupSize, parentId, art }. A place that is
-- not on the list is an entry too: { id, kind, name (the record's own), asHeld = <the record's place> }. `asHeld`
-- marks an entry that sends that place back instead of a listed slug.
local _, ns = ...
ns = ns or {}

local Places = {}
ns.Places = Places

local Json, Validate = ns.Json, ns.Validate
local isUuid, isSlug, isObj = Validate.is.uuid, Validate.is.slug, Validate.is.obj

local entries, bySlug, byName = {}, {}, {} -- in the list's order; by slug; by kind then name
for _, row in ipairs(ns.PLACES) do
  local e = { id = row.slug, kind = row.kind, name = row.name, levelMin = row.levelMin, levelMax = row.levelMax,
    faction = row.faction, groupSize = row.groupSize, parentId = row.parent, art = row.art }
  entries[#entries + 1] = e
  bySlug[e.id] = e
  byName[e.kind] = byName[e.kind] or {}
  byName[e.kind][e.name] = e
end

-- The listed entry for `place`: by slug, else by exact name among `kind` (an activity; nil: either kind, for a
-- picture). Nil when it is not on the list.
function Places.match(place, kind)
  if not isObj(place) then return nil end
  if type(place.slug) == "string" and bySlug[place.slug] then return bySlug[place.slug] end
  local name = place.name
  if type(name) ~= "string" then return nil end
  if kind == nil then return Places.match(place, "dungeon") or Places.match(place, "raid") end
  return byName[kind] and byName[kind][name] or nil
end

-- Calls fn(place, body) for each event in `map` (a store's records or pending) whose place has a good ref.
local function eachPlace(map, fn)
  for _, r in pairs(map or {}) do
    local body = r.kind == "event" and isObj(r.body) and r.body or nil
    local p = body and isObj(body.place) and body.place or nil
    if p and isUuid(p.ref) then fn(p, body) end
  end
end

-- A place with neither slug nor name (a change relayed with its ref alone) is shown as the server record in `g` with
-- the same ref says: one with a slug, else one with a name. Nil when there is none.
local function serverPlace(ref, g)
  local slugged, named
  eachPlace(type(g) == "table" and g.records or nil, function(p)
    if p.ref ~= ref then return end
    if type(p.slug) == "string" then slugged = p elseif type(p.name) == "string" then named = p end
  end)
  return slugged or named
end

-- The entry for the place an event of `kind` has now; nil when it has none. A name counts only for a place with no
-- slug: one with a slug the list lacks stays as held. `g` (the event's store) only helps to show a bare ref.
function Places.keep(place, kind, g)
  if not isObj(place) then return nil end
  local shown = place
  if place.slug == nil and place.name == nil then shown = serverPlace(place.ref, g) or place end
  local e = Places.match(shown, kind)
  if e and e.kind == kind and (shown.slug == nil or shown.slug == e.id) then
    if shown == place then return e end
    local copy = ns.shallow(e)
    copy.asHeld = place -- shown as listed, sent as held
    return copy
  end
  local id = nil -- stays nil when neither the slug nor the ref is a string
  if type(shown.slug) == "string" then id = shown.slug elseif type(place.ref) == "string" then id = place.ref end
  return { id = id, kind = kind, name = type(shown.name) == "string" and shown.name or "", asHeld = place }
end

-- The entries of `kind` a character of `faction` ("horde", "alliance" or nil, as the website's factionOk) may choose,
-- with `kept` (the place of the event being edited, which is of this kind; `g` as for keep) always among them.
function Places.options(kind, faction, kept, g)
  local keep = kept and Places.keep(kept, kind, g) or nil
  local out, found = {}, false
  for _, e in ipairs(entries) do
    local isKept = keep ~= nil and e.id == keep.id
    if e.kind == kind and (isKept or ns.Pick.factionOk(e.faction, faction)) then
      out[#out + 1] = isKept and keep or e
      found = found or isKept
    end
  end
  if keep and not found then out[#out + 1] = keep end
  return out
end

-- The ref the events in `map` give for the listed entry `e`: one whose place has its slug, else one held from before
-- the server sent slugs (no slug) whose name matches. The lowest of several, so the answer doesn't wander.
local function refIn(e, map)
  local bySlugRef, byNameRef
  eachPlace(map, function(p, body)
    if p.slug == e.id then
      if not bySlugRef or p.ref < bySlugRef then bySlugRef = p.ref end
    elseif p.slug == nil and (Places.match(p, body.activity) or {}).id == e.id then -- `e` may be a copy (ns.Pick)
      if not byNameRef or p.ref < byNameRef then byNameRef = p.ref end
    end
  end)
  return bySlugRef or byNameRef
end

-- The server's records come first: a pending edit may be a guildmate's, and counts only when they give nothing.
local function heldRef(e, g)
  if type(g) ~= "table" then return nil end
  return refIn(e, g.records) or refIn(e, g.pending)
end

-- What a change sends for `entry`. A listed one: its slug, and the ref when `g` holds one (addon 0.1.4 needs a ref).
-- One kept as held: its own ref unchanged, else its slug. Nil when it has neither: leave the place alone.
function Places.wire(entry, g)
  local p = entry.asHeld
  if not p then return Json.object({ slug = entry.id, ref = heldRef(entry, g) }) end
  if isUuid(p.ref) then return Json.object({ ref = p.ref }) end
  if isSlug(p.slug) then return Json.object({ slug = p.slug }) end
  return nil
end
