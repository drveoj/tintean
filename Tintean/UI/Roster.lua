-- What the Roster tab says. Pure: no widgets; callers pass env = { guild, now, date, members } (the tab reads the game's
-- roster into `members`, see R.member). The words are the README's strings table (docs/mockups/addon, Roster), the look
-- README's strip and docs/mockups/addon/rebuild/Roster.html. Names and zones come from the game and are escaped and
-- bounded here, as in Events.lua.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Store = ns.Store
local R = {}
UI.Roster = R

local E = UI.Events
local bound, number, esc = E.bound, UI.number, UI.esc

local NAME_MAX = 40

local function bodyOf(r) return type(r) == "table" and type(r.body) == "table" and r.body or {} end
local function live(r) return r ~= nil and not r.deleted end
local function fold(s) return (s:gsub("%-", " ")):lower() end

R.TEXT = {
  heading = "Roster", inGuild = "in the guild", onNow = "on now", inTintean = "in Tinteán", notYet = "not yet",
  filters = { { "all", "Everyone" }, { "on", "On now" }, { "in", "In Tinteán" }, { "not", "Not yet" } },
  search = "Search names", sortLabel = "Sort", sorts = { { "rank", "Rank" }, { "name", "Name" }, { "last", "Last on" } },
  noMatch = "No name matches that.", waiting = "The game hasn't sent the guild roster yet.",
  note = "The game's guild window has invites and promotions.", open = "Open the guild window",
}

local function figure(n) return n == 0 and "None" or number(n) end

-- One row of the game's roster, as GetGuildRosterInfo and GetGuildRosterLastOnline give it (years, months, days and hours
-- since the character was last on, nil when it is on). Nothing without a name; `ago` is in seconds, about.
function R.member(name, rankName, rank, level, class, zone, online, classFile, years, months, days, hours)
  if type(name) ~= "string" or name == "" or type(rank) ~= "number" then return nil end
  local ago
  if online ~= true and type(years) == "number" then
    ago = (((years * 12) + (months or 0)) * 30 + (days or 0)) * 86400 + (hours or 0) * 3600
  end
  return { name = name, rankName = rankName, rank = rank, level = level, class = classFile or class, className = class,
    zone = zone, online = online == true, ago = ago }
end

local FIELDS = { "name", "rankName", "rank", "level", "class", "className", "zone", "online", "ago" }

-- Whether two reads of the roster say the same, so that nothing need be drawn again.
function R.sameMembers(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do
    for _, k in ipairs(FIELDS) do
      if a[i][k] ~= b[i][k] then return false end
    end
  end
  return true
end

-- "last on Tue" and its kin, from how long ago they were last on; nil when the game doesn't say.
function R.lastOn(ago, now, date)
  if type(ago) ~= "number" or type(now) ~= "number" then return nil end
  local t = date("*t", now)
  local midnight = now - (t.hour * 3600 + t.min * 60 + t.sec)
  local at = now - ago
  if at >= midnight then return "last on today" end
  if at >= midnight - 86400 then return "last on yesterday" end
  local s = date(at >= midnight - 6 * 86400 and "%a" or "%d %b", at)
  return "last on " .. (s:gsub("^0", ""))
end

-- Ranks the guild counts as officers: the guild master, then the website's settings (the `ranks` record), then any
-- roster record of that rank that says so.
local function officers(g)
  local flags = bodyOf(Store.current(g, "ranks", "ranks")).officer
  local out = { [0] = true }
  if type(flags) == "table" then for i = 1, 10 do if flags[i] == true then out[i - 1] = true end end end
  for _, r in pairs(g.records or {}) do
    local b = bodyOf(r)
    if r.kind == "roster" and live(r) and b.officer == true and type(b.rank) == "number" then out[b.rank] = true end
  end
  return out
end

R.officers = officers

-- The roster as the store holds it, for when the game's own isn't readable yet: no zone, no last-on.
local function fromStore(g)
  local out = {}
  for _, r in pairs(g.records or {}) do
    local b = bodyOf(r)
    if r.kind == "roster" and live(r) and type(b.first) == "string" and type(b.rank) == "number" then
      out[#out + 1] = { name = ns.Checks.rosterName(b), rankName = b.rankName, rank = b.rank, level = b.level,
        class = b.class, className = b.class, online = false }
    end
  end
  return out
end

---------------------------------------------------------------------------------------------- the search

-- Lower case, the accented capitals of Latin-1 included (string.lower knows only ASCII). A dash counts as a space, and
-- every byte stays where it was.
local function searchable(s)
  return (fold(s):gsub("\195([\128-\158])", function(c)
    if c == "\151" then return nil end -- the multiplication sign
    return "\195" .. string.char(c:byte() + 32)
  end))
end

-- The plain letters for the second byte of each small Latin-1 letter (after the \195), for the order of names.
local BASE = {}
for letters, bytes in pairs({ a = { 160, 165 }, c = { 167, 167 }, e = { 168, 171 }, i = { 172, 175 }, d = { 176, 176 },
  n = { 177, 177 }, o = { 178, 182 }, u = { 185, 188 }, y = { 189, 189 }, th = { 190, 190 }, ss = { 159, 159 },
  ae = { 166, 166 } }) do
  for b = bytes[1], bytes[2] do BASE[string.char(b)] = letters end
end
BASE["\184"], BASE["\191"] = "o", "y" -- the slashed o and the y with two dots, apart from their letters' runs

-- A searchable name as it is put in order: an accented letter goes where its plain letter does.
local function sortKey(folded) return (folded:gsub("\195([\128-\191])", BASE)) end

function R.words(query)
  local out = {}
  for word in searchable(query or ""):gmatch("%S+") do out[#out + 1] = word end
  return out
end

-- Where each of `words` starts a word of `name`, as a list of { from, to } (bytes) in the name's order, one for each
-- word of the name that was matched (the longest). nil unless every one starts one.
function R.matches(name, words)
  if #words == 0 then return {} end
  local parts = {}
  for from, part in searchable(name):gmatch("()(%S+)") do parts[#parts + 1] = { from = from, text = part } end
  local longest = {}
  for _, word in ipairs(words) do
    local found
    for i, p in ipairs(parts) do
      if p.text:sub(1, #word) == word then found = i; break end
    end
    if not found then return nil end
    longest[found] = math.max(longest[found] or 0, #word)
  end
  local out = {}
  for i, p in ipairs(parts) do
    if longest[i] then out[#out + 1] = { from = p.from, to = p.from + longest[i] - 1 } end
  end
  return out
end

-- The name as shown, and what the search matched in it: `marked` has those letters in the title's colour, and each of
-- `marks` is { before, through }, the shown text up to the letters and to their end, for the view to underline them.
local function shownName(name, hits)
  local cut = E.cut(name, NAME_MAX)
  local marked, marks, at = {}, {}, 1
  for _, h in ipairs(hits) do
    if h.to <= #cut then
      local before, letters = esc(cut:sub(1, h.from - 1)), esc(cut:sub(h.from, h.to))
      marked[#marked + 1] = esc(cut:sub(at, h.from - 1)) .. UI.tinted(UI.COLORS.title, letters)
      marks[#marks + 1] = { before = before, through = before .. letters }
      at = h.to + 1
    end
  end
  marked[#marked + 1] = esc(cut:sub(at))
  return esc(cut), table.concat(marked), marks
end

---------------------------------------------------------------------------------------------- the tab

local function byName(a, b)
  if a.order ~= b.order then return a.order < b.order end
  return a.m.name < b.m.name
end

-- On now first, then the most recent; whoever the game gives no time for goes last.
local function byLastOn(a, b)
  local x = a.m.online and 0 or (a.m.ago and 1 or 2)
  local y = b.m.online and 0 or (b.m.ago and 1 or 2)
  if x ~= y then return x < y end
  if x == 1 and a.m.ago ~= b.m.ago then return a.m.ago < b.m.ago end
  return byName(a, b)
end

-- `rankLabel` starts the line where there are no rank headings.
local function rowOf(entry, rankLabel, now, date)
  local m = entry.m
  local sub = { rankLabel }
  sub[#sub + 1] = bound(m.className, 20)
  if type(m.level) == "number" then sub[#sub + 1] = tostring(m.level) end
  if m.online and type(m.zone) == "string" and m.zone ~= "" then sub[#sub + 1] = bound(m.zone, 40) end
  local name, marked, marks = shownName(m.name, entry.hits)
  return { key = entry.key, name = name, marked = marked, marks = marks, class = m.class, color = E.classColor(m.class),
    tintean = entry.tintean, sub = table.concat(sub, " · "),
    status = m.online and "on now" or R.lastOn(m.ago, now, date), online = m.online }
end

-- The `i`th row of a group of R.tab's: { key, name, marked, marks, class, color, sub, status, online, tintean }. Made
-- when first asked for and kept, so that only the rows that are shown cost anything.
function R.row(group, i)
  local entry = group.entries[i]
  if not entry then return nil end
  entry.row = entry.row or group.make(entry)
  return entry.row
end

-- The tab, with the chosen filter ("all", "on", "in", "not"), order ("rank", "name", "last") and search:
-- { strip, groups, total, noMatch } where a group is { key, label, meta, entries, make } (no label unless ordered by
-- rank), with a row for each entry from R.row. The figures count the whole guild.
function R.tab(env, filter, sort, query)
  local g, now, date = env.guild, env.now, env.date
  local out = { strip = {}, groups = {}, total = 0 }
  if type(g) ~= "table" then return out end
  local people = {}
  for _, r in pairs(g.records or {}) do
    local b = bodyOf(r)
    if r.kind == "roster" and live(r) and type(b.first) == "string" then
      people[fold(ns.Checks.rosterName(b))] = type(b.person) == "string"
    end
  end
  local members = type(env.members) == "table" and #env.members > 0 and env.members or fromStore(g)
  local counts, on, inT = #members, 0, 0
  local words = R.words(query)
  local kept, labels, keys = {}, {}, {}
  for _, m in ipairs(members) do
    local tin = people[fold(m.name)] == true
    if m.online then on = on + 1 end
    if tin then inT = inT + 1 end
    if type(m.rankName) == "string" and m.rankName ~= "" then labels[m.rank] = labels[m.rank] or bound(m.rankName, 40) end
    local keep = filter == "on" and m.online or filter == "in" and tin or filter == "not" and not tin
      or (filter ~= "on" and filter ~= "in" and filter ~= "not")
    local hits = keep and R.matches(m.name, words)
    if hits then
      keys[m.name] = (keys[m.name] or 0) + 1 -- two of one name still need two keys
      kept[#kept + 1] = { m = m, tintean = tin, hits = hits, order = sortKey(searchable(m.name)),
        key = keys[m.name] > 1 and (m.name .. "\n" .. keys[m.name]) or m.name }
    end
  end
  local function label(rank) return labels[rank] or ("Rank " .. rank) end
  table.sort(kept, sort == "last" and byLastOn or byName)
  if sort == "name" or sort == "last" then
    local function make(entry) return rowOf(entry, label(entry.m.rank), now, date) end
    if #kept > 0 then out.groups[1] = { key = "all", entries = kept, make = make } end
  else
    local function make(entry) return rowOf(entry, nil, now, date) end
    local byRank, ranks = {}, {}
    for _, entry in ipairs(kept) do
      local rank = entry.m.rank
      if not byRank[rank] then
        byRank[rank] = {}
        ranks[#ranks + 1] = rank
      end
      table.insert(byRank[rank], entry)
    end
    table.sort(ranks)
    local officer = officers(g)
    for _, rank in ipairs(ranks) do
      out.groups[#out.groups + 1] = { key = rank, label = label(rank), entries = byRank[rank], make = make,
        meta = officer[rank] and ("rank " .. rank .. " · officers") or nil }
    end
  end
  out.total = counts
  out.noMatch = #words > 0 and #kept == 0 and counts > 0 or nil
  if counts > 0 then
    out.strip = { { n = number(counts), l = R.TEXT.inGuild },
      { n = figure(on), l = R.TEXT.onNow, gold = on > 0 or nil }, { n = figure(inT), l = R.TEXT.inTintean },
      { n = figure(counts - inT), l = R.TEXT.notYet } }
  end
  return out
end
