-- The Roster tab, on the kit, drawn from UI.Roster (the model): the figures, the search field with Sort, the four
-- filters and the people, by rank or in one list. It builds only the rows in view. The people come from the game's own
-- guild roster (read at most every ten seconds, and asked for while the tab is open); Tinteán's roster records say who
-- is in Tinteán and which ranks are officers. A read that says what the last one did draws nothing. Sheet:
-- docs/mockups/addon/rebuild/Roster.html. Nothing here is sent: the game's guild window does invites and promotions.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, R = UI.Frame, UI.Kit, UI.Roster
local C = UI.COLORS

local T = {}
UI.RosterTab = T

local X, W = Frame.PAD, Frame.CONTENT
local TOP, GAP, HEADING_STEP = Kit.Screen.TOP, Kit.Screen.GAP, Kit.Screen.HEADING_STEP
local ROW, HEAD, ICON = 44, 24, 32 -- a person's row, a rank's heading and the class icon
local CHIP_W, CHIP_H = 76, 20      -- in Tinteán or not yet
local TOOL_H, SEARCH_MAX = 30, 40
local WORDS_RIGHT = 14 + CHIP_W + 12 + 110 -- a row's name and line stop short of "last on" and the chip

local List = setmetatable({ where = "draw Roster" }, Kit.Screen)
List.__index = List
local list, panel, sig
local filter, query = "all", ""
local members, membersOf, readAt, askedAt = nil, nil, -1e9, -1e9

local render

---------------------------------------------------------------------------------------------- the game's roster

local function anySecret(...)
  for i = 1, select("#", ...) do
    if ns.secret((select(i, ...))) then return true end
  end
  return false
end

-- One call per row. Nothing for a row the game won't give, or gives in secret.
local function readRow(i)
  -- through ns.collect: too many returns for pcall. A row that fails answers nothing, and R.member drops it.
  local name, rankName, rank, level, class, zone, _, _, online, _, file = ns.collect(GetGuildRosterInfo, i)
  if anySecret(name, rankName, rank, level, class, zone, online, file) then return nil end
  local y, m, d, h
  if online ~= true then
    local ok, a, b, c, e = ns.call("roster last online", GetGuildRosterLastOnline, i)
    if ok and not anySecret(a, b, c, e) then y, m, d, h = a, b, c, e end
  end
  return R.member(name, rankName, rank, level, class, zone, online, file, y, m, d, h)
end

-- The game's roster, read at most every ten seconds. The same table as before while it says the same.
local function read(guild)
  local t = GetTime()
  if members and membersOf == guild and t - readAt < 10 then return members end
  readAt = t
  local out = {}
  local total = GetNumGuildMembers()
  if not ns.secret(total) and type(total) == "number" then
    for i = 1, math.min(total, 1000) do
      out[#out + 1] = readRow(i)
    end
  end
  if not (members and membersOf == guild and R.sameMembers(members, out)) then members = out end
  membersOf = guild
  return members
end

-- The game gives the roster only when asked, and rations it; once in twenty seconds is plenty.
local function ask(env)
  local t = GetTime()
  if env.boss or t - askedAt < 20 then return end
  askedAt = t
  if type(C_GuildInfo) == "table" then ns.call("roster ask", C_GuildInfo.GuildRoster) end
end

---------------------------------------------------------------------------------------------- the search

local function setQuery(text)
  if text == query then return end
  query = text
  render()
end

local function makeSearch(parent)
  local field
  field = Kit.field(parent, { placeholder = R.TEXT.search, maxLetters = SEARCH_MAX, height = TOOL_H, padRight = 30,
    onChange = function(f)
      if f.clear then f.clear:SetShown(f:Value() ~= "") end
      setQuery(f:Value())
    end,
    -- Escape clears what is typed; with nothing typed it lets go of the field
    onEscape = function(f)
      if f:Value() == "" then return false end
      f:SetValue("")
      return true
    end })
  field.clear = Kit.cross(field, "link", C.muted, function() field:SetValue("") end)
  field.clear:SetPoint("RIGHT", field, "RIGHT", -2, 0)
  field.clear:Hide()
  return field
end

-- Leaving the tab, or shutting the window: the search is cleared and lets go of the keyboard.
local function leave()
  if not list or not list.widgets then return end
  local search = list.widgets.search
  query = "" -- first: nothing is drawn for a tab that is going away
  search:SetValue("")
  search:Blur()
  sig = nil
end

---------------------------------------------------------------------------------------------- the rows

local function line(row, size, ink, point, x, y)
  local fs = Frame.text(row, size, ink)
  fs:SetPoint(point, row, point, x, -y)
  fs:SetWordWrap(false)
  return fs
end

local function makeRow(parent)
  local row = CreateFrame("Frame", nil, parent)
  row:SetSize(W - 2, ROW)
  row.rule = Frame.topRule(row)
  row.icon = Kit.classIcon(row, ICON)
  row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 14, -(ROW - ICON) / 2)
  row.name = line(row, 14, C.title, "TOPLEFT", 14, 6)
  row.sub = line(row, 12, C.muted, "TOPLEFT", 14, 24)
  row.measure = line(row, 14, C.title, "TOPLEFT", 14, 6) -- in the name's font, to find where its letters are
  row.measure:SetAlpha(0)
  row.underlines = Kit.pool(function() return Frame.fill(row, C.gold, "OVERLAY") end)
  row.chip = Kit.surface(row, C.lineStrong)
  row.chip:SetSize(CHIP_W, CHIP_H)
  row.chip:SetPoint("TOPRIGHT", row, "TOPRIGHT", -13, -12)
  row.chip.words = Frame.text(row.chip, 11, C.muted)
  row.chip.words:SetPoint("CENTER")
  row.status = line(row, 12, C.muted, "TOPRIGHT", -(13 + CHIP_W + 12), 15)
  row.status:SetJustifyH("RIGHT")
  return row
end

local function widthOf(row, words)
  row.measure:SetText(words)
  return Kit.width(row.measure)
end

-- A line under each run of letters the search matched, `x` along the row.
local function underline(row, marks, x)
  row.underlines:Begin()
  for i, mark in ipairs(marks) do
    local from, to = widthOf(row, mark.before), widthOf(row, mark.through)
    local under = row.underlines:Get(i)
    under:ClearAllPoints()
    under:SetPoint("TOPLEFT", row, "TOPLEFT", x + from, -22)
    under:SetSize(math.max(to - from, 1), 1)
  end
  row.underlines:End()
end

-- Everything a reused row carries is set again.
local function fillRow(row, item, first)
  row.rule:SetShown(not first)
  local x = row.icon:SetClass(item.class) and 14 + ICON + 12 or 14
  for _, part in ipairs({ { row.name, 6 }, { row.sub, 24 } }) do
    part[1]:ClearAllPoints()
    part[1]:SetPoint("TOPLEFT", row, "TOPLEFT", x, -part[2])
    part[1]:SetPoint("TOPRIGHT", row, "TOPRIGHT", -WORDS_RIGHT, -part[2])
  end
  row.name:SetTextColor(Frame.color(item.color or C.title))
  row.name:SetText(item.marked)
  row.sub:SetText(item.sub)
  row.measure:ClearAllPoints()
  row.measure:SetPoint("TOPLEFT", row, "TOPLEFT", x, -6)
  underline(row, item.marks, x)
  row.status:SetText(item.status or "")
  row.status:SetTextColor(Frame.color(item.online and C.gold or C.muted))
  row.chip.edge:SetColorTexture(Frame.color(item.tintean and C.sea or C.lineStrong))
  row.chip.words:SetTextColor(Frame.color(item.tintean and C.title or C.muted))
  row.chip.words:SetText(item.tintean and R.TEXT.inTintean or R.TEXT.notYet)
end

local function makeRankHeading(parent)
  local h = CreateFrame("Frame", nil, parent)
  h:SetSize(W - 2, HEAD)
  h.rule = Frame.topRule(h)
  h.label = Kit.text(h, { size = 10, color = C.gold })
  h.label:SetPoint("TOPLEFT", h, "TOPLEFT", 13, -7)
  h.meta = Kit.text(h, { size = 11, color = C.muted, align = "RIGHT" })
  h.meta:SetPoint("TOPRIGHT", h, "TOPRIGHT", -13, -7)
  return h
end

-- Only the rows in view are built, each kept by its person's key.
function List:fill()
  local w = self.widgets
  if not w then return end -- the view may be sized before the first draw
  w.rows:Begin()
  for _, group in ipairs(self.groups) do
    local first, last = self:RowsInView(self.panelTop + group.top, ROW, #group.people.entries)
    for i = first, last do
      local item = R.row(group.people, i)
      local row = w.rows:Get(item.key)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", w.panel, "TOPLEFT", 1, -(group.top + (i - 1) * ROW))
      fillRow(row, item, group.top == 1 and i == 1)
    end
  end
  w.rows:End()
end

function List:dropped() self.groups = {} end

---------------------------------------------------------------------------------------------- the widgets

local function makeTools(self, w)
  w.tools = CreateFrame("Frame", nil, self.body)
  w.tools:SetSize(W, TOOL_H)
  w.sort = Kit.chips(w.tools, { width = W, onPick = function(key)
    UI.saveRosterSort(key)
    T.sort = key
    render()
  end })
  w.sortLabel = Kit.text(w.tools, { text = R.TEXT.sortLabel, size = 12, color = C.muted })
  w.search = makeSearch(w.tools)
  w.filters = Kit.chips(self.body, { width = W, onPick = function(key)
    filter = key
    render()
  end })
end

local function makeWidgets(self)
  local w = { figures = Kit.figures(self.body, W), heading = Kit.heading(self.body, W),
    panel = Kit.surface(self.body, C.lineStrong), none = Kit.text(self.body, { size = 13, color = C.muted, width = W - 28 }),
    note = Kit.text(self.body, { text = R.TEXT.note, size = 12, color = C.muted, width = W }) }
  w.rows = Kit.pool(function() return makeRow(w.panel) end)
  w.ranks = Kit.pool(function() return makeRankHeading(w.panel) end)
  w.open = Kit.button(self.body, { text = R.TEXT.open, kind = "link", ink = C.sea, height = 24, pad = 18,
    onClick = function() if type(_G.ToggleGuildFrame) == "function" then _G.ToggleGuildFrame() end end })
  Frame.chevron(w.open, C.sea, "RIGHT", -6, 0, 1)
  makeTools(self, w)
  return w
end

---------------------------------------------------------------------------------------------- drawing

-- Sort at the right of the line, the search field in what is left of it; the filters under them.
local function drawTools(self, y)
  local w = self.widgets
  self:Put(w.tools, X, y)
  w.tools:Show()
  w.sortLabel:Refresh()
  w.sort:SetChoices(R.TEXT.sorts, T.sort)
  w.sort:SetWidth(w.sort.used)
  w.sort:ClearAllPoints()
  w.sort:SetPoint("TOPRIGHT", w.tools, "TOPRIGHT", 0, -2)
  w.sortLabel:ClearAllPoints()
  w.sortLabel:SetPoint("RIGHT", w.sort, "LEFT", -6, 0)
  local taken = w.sort.used + 6 + (w.sortLabel:GetWidth() or 0) + 12
  w.search:ClearAllPoints()
  w.search:SetPoint("TOPLEFT", w.tools, "TOPLEFT", 0, 0)
  w.search:SetPoint("TOPRIGHT", w.tools, "TOPRIGHT", -taken, 0)
  w.search:Refresh()
  y = y + TOOL_H + 8
  self:Put(w.filters, X, y)
  w.filters:Show()
  return y + w.filters:SetChoices(R.TEXT.filters, filter) + 10
end

-- The panel of people, its rank headings placed and its rows left to fill(). `message` stands in it for no rows.
local function drawPeople(self, groups, message, y)
  local w = self.widgets
  w.ranks:Begin()
  self.groups, self.panelTop = {}, y
  local at = 1
  for _, group in ipairs(groups) do
    if group.label then
      local h = w.ranks:Get(group.key)
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", w.panel, "TOPLEFT", 1, -at)
      h.rule:SetShown(at > 1)
      h.label:SetLabel(group.label)
      h.meta:SetLabel(group.meta or "")
      at = at + HEAD
    end
    self.groups[#self.groups + 1] = { people = group, top = at }
    at = at + #group.entries * ROW
  end
  w.ranks:End()
  if message then at = at + 12 + self:Say(w.none, message, X + 14, y + 11) + 8 end
  if #groups == 0 and not message then return y end
  self:Put(w.panel, X, y)
  w.panel:Show()
  w.panel:SetSize(W, at + 1)
  return y + at + 1 + GAP
end

-- Lays everything out from the top and answers the height.
function List:layout(env)
  self.widgets = self.widgets or makeWidgets(self)
  local w = self.widgets
  local tab = R.tab(env, filter, T.sort, query)
  local y = TOP
  self:Put(w.figures, X, y)
  local tall = w.figures:Set(tab.strip)
  if tall > 0 then y = y + tall + GAP end
  self:Say(w.heading, R.TEXT.heading, X, y)
  y = y + HEADING_STEP
  local anyone = tab.total > 0
  if anyone then y = drawTools(self, y) end
  local message
  if not anyone then message = R.TEXT.waiting elseif tab.noMatch then message = R.TEXT.noMatch end
  y = drawPeople(self, tab.groups, message, y)
  if anyone then
    y = y + self:Say(w.note, R.TEXT.note, X, y) + 4
    self:Put(w.open, X - 18, y)
    w.open:Show()
    w.open:Refresh()
    y = y + 24 + GAP
  end
  self:HideUnplaced({ w.tools, w.filters, w.panel, w.none, w.note, w.open })
  return y
end

---------------------------------------------------------------------------------------------- the tab

-- A drawing depends on the guild's table, the store's touches, the hour ("last on" is told in days, and the game counts
-- in hours), what is chosen and typed, and the game's roster as last read.
local function signature(env)
  return { env.guild, ns.Sync.rev, math.floor((env.now or 0) / 3600), filter, T.sort, query, env.members }
end

-- Every action draws again (render()); the tab's own refresh (every few seconds) draws only if something has changed.
function render(quiet)
  if not list then return end
  if not panel:IsVisible() then sig = nil; return end -- nothing is drawn where it can't be seen (M20.15)
  local env = Frame.env()
  ask(env)
  env.members = read(env.guild)
  local s = signature(env)
  if quiet and Kit.same(s, sig, 7) then return end
  sig = s
  if not list:Draw(env) then sig = nil end -- again at the next refresh
end
T.render = function() render(true) end

local selected, hidden = Frame.onSelect, Frame.onHide
Frame.onSelect = function(key)
  if selected then selected(key) end
  if key ~= "roster" then leave() end
end
Frame.onHide = function()
  if hidden then hidden() end
  leave()
end

function T.build(panelFrame)
  Frame.hideHeading("roster") -- the heading is drawn with the content
  panel = panelFrame
  T.sort = UI.loadRosterSort()
  list = Kit.screen(setmetatable({ groups = {} }, List), panelFrame, function() list:fill() end)
  list:SetShown(true)
  T.list = list
  render()
end

UI.registerTab("roster", { label = "Roster", heading = R.TEXT.heading, order = 30, build = T.build, refresh = T.render })

return T
