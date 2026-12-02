-- The rules of a searchable list of places: what a typed search leaves, in what order, wings under their dungeon,
-- and how an option reads. The website's app/src/lib/content/pick.ts, ported; formats/pick.json holds the cases both
-- are to give the same answers to. Pure: no widgets.
--
-- A ref is { id, name, levelMin, levelMax, faction, parentId }, as Sync/Places.lua gives them (other fields are
-- carried along). A group is { label (a heading, or nil), refs }. Positions count from 1; 0 is none.
-- Lower-casing is the game's string.lower, so only A to Z ignore case; every listed name is plain ASCII.
local _, ns = ...
ns = ns or {}

local Pick = {}
ns.Pick = Pick

Pick.TEXT = { horde = "Horde only", alliance = "Alliance only", anyWing = "%s (any wing)" }

-- Whether a group of this faction can do content restricted to `refFaction` (nil: either).
function Pick.factionOk(refFaction, groupFaction)
  return not refFaction or not groupFaction or refFaction == groupFaction
end

function Pick.factionTag(faction)
  if faction == "horde" or faction == "alliance" then return Pick.TEXT[faction] end
  return ""
end

local function levelRange(min, max)
  if min == nil and max == nil then return "" end
  if min == max or max == nil then return tostring(min) end
  if min == nil then return tostring(max) end
  return min .. "–" .. max
end

local function joined(a, b)
  if a == "" then return b end
  if b == "" then return a end
  return a .. " · " .. b
end

-- An option's name and, apart, its quieter detail: "(15–25) · Horde only" (either part may be empty).
function Pick.optionParts(r)
  local lv = levelRange(r.levelMin, r.levelMax)
  return { name = r.name, detail = joined(lv ~= "" and "(" .. lv .. ")" or "", Pick.factionTag(r.faction)) }
end

-- "Name (15–25) · Horde only", for an option's text.
function Pick.optionLabel(r)
  local lv = levelRange(r.levelMin, r.levelMax)
  return joined(r.name .. (lv ~= "" and " (" .. lv .. ")" or ""), Pick.factionTag(r.faction))
end

-- `refs` matching `query` (every word, any case; a wing also matches by its parent's name), as groups in level order.
-- A parent with wings in `refs` becomes a heading, and its own entry (a copy, same id) reads "any wing". Plain options
-- next to each other share a group with no heading. The id `keep` (the current choice) always survives the search.
function Pick.groupRefs(refs, query, keep)
  local words = {}
  for word in (query or ""):lower():gmatch("%S+") do words[#words + 1] = word end
  local byId = {}
  for _, r in ipairs(refs) do
    if r.id ~= nil then byId[r.id] = r end -- a held place with neither slug nor ref has no id
  end
  local function parentOf(r) return r.parentId and byId[r.parentId] or nil end
  local function hit(r)
    if keep and r.id == keep then return true end
    local p = parentOf(r)
    local hay = (r.name .. " " .. (p and p.name or "")):lower()
    for _, word in ipairs(words) do
      if not hay:find(word, 1, true) then return false end
    end
    return true
  end

  local isParent, parents = {}, {} -- parents in the order their first wing comes
  for _, r in ipairs(refs) do
    local p = parentOf(r)
    if p and not isParent[p.id] then
      isParent[p.id] = true
      parents[#parents + 1] = p
    end
  end

  -- Plain options and wing groups interleave by level (a group sorts by its parent's levelMin).
  local out, wings = {}, {}
  local function add(ref, item) out[#out + 1] = { at = ref.levelMin or 0, i = #out, item = item } end
  for _, r in ipairs(refs) do
    if hit(r) then
      local p = parentOf(r)
      if p then
        wings[p.id] = wings[p.id] or {}
        table.insert(wings[p.id], r)
      elseif not isParent[r.id] then
        add(r, { ref = r })
      end
    end
  end
  for _, p in ipairs(parents) do
    if wings[p.id] or hit(p) then
      local any = ns.shallow(p)
      any.name, any.parentId = Pick.TEXT.anyWing:format(p.name), nil
      local list = { any }
      for _, w in ipairs(wings[p.id] or {}) do list[#list + 1] = w end
      add(p, { label = p.name, refs = list })
    end
  end
  table.sort(out, function(x, y)
    if x.at ~= y.at then return x.at < y.at end
    return x.i < y.i
  end)

  local groups = {}
  for _, o in ipairs(out) do
    local last = groups[#groups]
    if o.item.refs then
      groups[#groups + 1] = o.item
    elseif last and not last.label then
      last.refs[#last.refs + 1] = o.item.ref
    else
      groups[#groups + 1] = { refs = { o.item.ref } }
    end
  end
  return groups
end

-- The groups with each option's position in the flat list the keyboard walks (headings take no position).
function Pick.numberGroups(groups)
  local out, i = {}, 0
  for g, group in ipairs(groups) do
    local items = {}
    for n, ref in ipairs(group.refs) do
      i = i + 1
      items[n] = { ref = ref, index = i }
    end
    out[g] = { label = group.label, items = items }
  end
  return out
end

-- The options in the order the keyboard walks them.
function Pick.flattenOptions(groups)
  local out = {}
  for _, group in ipairs(groups) do
    for _, ref in ipairs(group.refs) do out[#out + 1] = ref end
  end
  return out
end

-- Every option the list would show for `query`, in display order (a wing group's "any wing" entry first).
function Pick.matches(refs, query)
  return Pick.flattenOptions(Pick.groupRefs(refs, query))
end

-- The next highlight after an arrow key (`dir` 1 down, -1 up) among `count` options. From none (0), down lands on the
-- first and up on the last; both wrap. An empty list stays at 0.
function Pick.stepIndex(current, count, dir)
  if count <= 0 then return 0 end
  if current < 1 or current > count then return dir == 1 and 1 or count end
  return (current - 1 + dir) % count + 1
end

-- The text the closed field shows for the id `value`: the option's label, or "" when nothing (known) is chosen.
function Pick.shownText(refs, value)
  if not value then return "" end
  for _, r in ipairs(Pick.matches(refs, "")) do
    if r.id == value then return Pick.optionLabel(r) end
  end
  return ""
end
