-- The list on the Events tab (docs/mockups/addon/EventsList.html), on the kit, drawn from UI.Events (the model): the
-- notices, the figures, Coming up with Plan an event at the end of its heading line for an officer, the line under it,
-- the earlier events when asked for, and the month. It scrolls in a Kit.scroll of its own and builds only the event
-- rows in view. Its widgets are made at the first draw, which comes only while it can be seen.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, E = UI.Frame, UI.Kit, UI.Events
local C = UI.COLORS

local List = setmetatable({ where = "draw Events" }, Kit.Screen)
List.__index = List
UI.EventsList = List

-- The ink of a sign-up's status; any other is muted. The event page's too (EventPage.lua).
List.STATUS_INK = { ["in"] = "moss", maybe = "gold" }

local X, W, ROW = Frame.PAD, Frame.CONTENT, 46 -- the left margin, the content's width, a row's height
local TOP, GAP = Kit.Screen.TOP, Kit.Screen.GAP
local HEADING_STEP, SCENE_TEXT_X = Kit.Screen.HEADING_STEP, Kit.Screen.SCENE_TEXT_X
local MAX_NOTICES = 3 -- refused edits shown at once; the rest wait until one is dismissed
local TEXT_X = 14 + E.SIZE.row + 12 -- a row's words, past its painting
local WORDS_RIGHT = 180 -- a row's title and sub stop short of the status and the date

---------------------------------------------------------------------------------------------- the rows

local function rowWords(row, size, ink, font, point, x, y)
  local fs = Frame.text(row, size, ink, font)
  fs:SetPoint(point, row, point, x, -y)
  if point == "TOPRIGHT" then fs:SetJustifyH("RIGHT") end
  fs:SetWordWrap(false)
  return fs
end

local function makeRow(self, parent)
  local row = Kit.clickable(parent, Kit.LOOKS.link.look, function(b) self.opts.open(b.item.id, b.item.slug) end)
  row:SetSize(W - 2, ROW)
  row.rule = Frame.topRule(row)
  row.art = Kit.painting(row, E.SIZE.row)
  row.art:SetPoint("TOPLEFT", row, "TOPLEFT", 12, -4)
  row.title = rowWords(row, 14, C.title, nil, "TOPLEFT", TEXT_X - 1, 7)
  row.title:SetPoint("TOPRIGHT", row, "TOPRIGHT", -WORDS_RIGHT, -7)
  row.sub = rowWords(row, 12, C.muted, nil, "TOPLEFT", TEXT_X - 1, 26)
  row.sub:SetPoint("TOPRIGHT", row, "TOPRIGHT", -WORDS_RIGHT, -26)
  row.day = rowWords(row, 16, C.title, "display", "TOPRIGHT", -13, 5)
  row.time = rowWords(row, 12, C.muted, nil, "TOPRIGHT", -13, 25)
  row.status = rowWords(row, 12, C.muted, nil, "TOPRIGHT", -89, 15)
  row.red = Frame.fill(row, C.count, "ARTWORK")
  row.red:SetPoint("RIGHT", row.status, "LEFT", -6, 0)
  row.red:SetSize(6, 6)
  row.more = rowWords(row, 13, C.muted, nil, "TOPLEFT", 13, 15)
  return row
end

-- Everything a reused row carries is set again. It stays lit through a redraw that leaves it the same event.
local function fillRow(row, item, i)
  local shownAs = item.more and "more" or ns.Sync.ref(item.id, item.slug)
  if row.shownAs ~= shownAs then row.shownAs, row.hot, row.down = shownAs, false, false end
  row.item = item
  local event = not item.more -- "N more" is a line, not an event
  row:EnableMouse(event)
  row:SetAlpha((item.cancelled or item.over) and .6 or 1)
  row.rule:SetShown(i > 1)
  for _, part in ipairs({ row.art, row.title, row.sub, row.day, row.time, row.status }) do part:SetShown(event) end
  row.more:SetShown(not event)
  row.more:SetText(item.more and item.title or "")
  row.red:SetShown(item.red == true)
  if event then
    row.art:SetArt(item.art)
    row.title:SetText(item.title)
    row.sub:SetText(item.sub or "")
    row.day:SetText(item.day)
    row.time:SetText(item.time)
    row.status:SetText(item.status or "")
    row.status:SetTextColor(Frame.color(C[List.STATUS_INK[item.status] or "muted"]))
  end
  Frame.paint(row)
end

-- A panel of rows: { frame, pool, items, top }.
local function makeBlock(self)
  local block = { frame = Kit.surface(self.body, C.lineStrong), items = {}, top = 0 }
  block.pool = Kit.pool(function() return makeRow(self, block.frame) end)
  return block
end

-- Only the rows in view are built.
function List:fill()
  for _, block in ipairs(self.blocks) do
    local first, last = self:RowsInView(block.top + 1, ROW, #block.items)
    block.pool:Begin()
    for i = first, last do
      local row = block.pool:Get(i)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", block.frame, "TOPLEFT", 1, -(1 + (i - 1) * ROW))
      fillRow(row, block.items[i], i)
    end
    block.pool:End()
  end
end

---------------------------------------------------------------------------------------------- the widgets

local function makeNotice(self)
  local n = Kit.notice(self.body, W, function(notice)
    notice.item.close()
    self.opts.redraw()
  end)
  n.open = Kit.link(n, UI.Notices.TEXT.open, function() self.opts.open(n.item.event, n.item.slug) end)
  n.open:SetPoint("BOTTOMLEFT", n, "BOTTOMLEFT", 8, 6)
  return n
end

-- A row of a notice: the title, a line, × to close, and for a refused sign-up "Open the event".
local function drawNotices(self, notices, y)
  local pool = self.widgets.notices
  pool:Begin()
  for i, item in ipairs(notices) do
    local n = pool:Get(i)
    n.item = item
    self:Put(n, X, y)
    local h = n:Fill(item.title, item.line)
    n.open:SetShown(item.event ~= nil)
    local height = h + 24 + (item.event and 28 or 0)
    n:SetSize(W, height)
    y = y + height + GAP
  end
  pool:End()
  return y
end

-- What the addon has to say above the list: what the inbox and the guild's details say, then the newest refused edits.
-- Each with close(), which dismisses it.
local function noticesOf(self, env, state)
  local S, out = self.opts.state, {}
  local refused = ns.collect(UI.Notices.all, env) or {}
  for _, n in ipairs(state.notices) do
    local key = "state:" .. n.key
    if not S.closed[key] then
      out[#out + 1] = { title = n.title, line = n.line, close = function() S.closed[key] = true end }
    end
  end
  for i, n in ipairs(refused) do
    if i > MAX_NOTICES then break end
    out[#out + 1] = { title = n.title, line = n.line, event = n.event, slug = n.slug, close = function()
      UI.Notices.dismiss(n.g, n.cid)
      ns.Sync.touch()
    end }
  end
  return out
end

-- The click on a day of the month: the one event of a day with one; that day's list, from the top, for more; and for an
-- officer's empty day, Plan an event.
local function pickDay(self, day)
  if #(day.ids or {}) == 1 then return self.opts.open(day.ids[1], day.slugs[1]) end
  if #(day.ids or {}) > 1 then
    self.opts.state.day = day.day
    self:Top()
    return self.opts.redraw()
  end
  self.opts.hooks.planDay(day.stamp)
end

-- A day on the tab's month: a button when it has events, or when an officer can plan one on it.
local function dayStyle(self, day)
  local looks = Kit.Month.LOOKS
  local chosen = not day.out and self.opts.state.day == day.day
  local plan = self.canPlan and day.stamp ~= nil and day.stamp > self.now - 12 * 3600
  local ink = chosen and C.title or (day.today and C.gold) or (day.past and C.muted) or C.body
  return {
    usable = not day.out and (#(day.ids or {}) > 0 or plan),
    look = chosen and looks.chosen or (day.out and looks.plain) or (day.today and looks.today) or looks.day,
    ink = day.out and Kit.Month.OUT_INK or ink,
    dots = day.dots,
    red = day.red,
  }
end

-- A month arrow. A chosen day is let go, which can change how long the list above is: the view moves as far as the
-- month's top did, so that the month, and the arrow under the pointer, stay where they were.
local function turn(self, dir)
  local S = self.opts.state
  local top, offset = self.monthTop, self.scroll:Offset()
  S.shift, S.day = math.min(math.max(S.shift + dir, -12), 12), nil
  self.opts.redraw()
  if top and self.monthTop then
    self.scroll:ScrollTo(offset + self.monthTop - top)
    self:fill()
  end
end

local function hasCalendar() return type(_G.ToggleCalendar) == "function" and type(C_Calendar) == "table" end

local function makeHeading(self, w)
  w.heading = Kit.heading(self.body, W)
  w.plan = Kit.headingButton(w.heading, UI.Officers.TEXT.heading, function() self.opts.hooks.plan() end)
  w.all = Kit.link(self.body, E.TEXT.allEvents, function()
    self.opts.state.day = nil
    self.opts.redraw()
  end)
  w.earlierHeading = Kit.heading(self.body, W)
end

-- The three things said when there is no event ahead.
local function makeEmpty(self, w)
  w.scene = Kit.scene(self.body)
  w.emptyTitle = Kit.text(self.body, { size = 16, color = C.title, width = W - 28 })
  w.emptyLine = Kit.text(self.body, { size = 13, width = W - 28 })
  w.emptyText = Kit.text(self.body, { width = W - SCENE_TEXT_X })
end

local function makeUnder(self, w)
  local S = self.opts.state
  w.under = Kit.text(self.body, { text = E.TEXT.under, size = 12, color = C.muted })
  w.calendar = Kit.link(self.body, E.TEXT.calendar, function() _G.ToggleCalendar() end)
  w.between = Kit.text(self.body, { text = "·", size = 12, color = C.muted })
  w.earlier = Kit.link(self.body, E.TEXT.earlier, function()
    S.earlier = not S.earlier
    self.opts.redraw()
  end)
end

local function makeMonth(self, w)
  w.month = Kit.surface(self.body, C.lineStrong)
  w.grid = Kit.monthGrid(w.month, {
    width = W, pad = 12, weekdays = E.DOW,
    onTurn = function(dir) turn(self, dir) end,
    onDay = function(cell) pickDay(self, cell.day) end,
    style = function(day) return dayStyle(self, day) end,
  })
end

local function makeWidgets(self)
  local w = { notices = Kit.pool(function() return makeNotice(self) end), figures = Kit.figures(self.body, W),
    coming = makeBlock(self), past = makeBlock(self) }
  makeHeading(self, w)
  makeEmpty(self, w)
  makeUnder(self, w)
  makeMonth(self, w)
  return w
end

---------------------------------------------------------------------------------------------- drawing

-- The month of `S.shift`, and the chosen day's cell while it still has events; otherwise the choice is dropped.
local function monthOf(env, S, all)
  local m = E.month(env, S.shift, all)
  for _, cell in ipairs(m and m.cells or {}) do
    if S.day and not cell.out and cell.day == S.day and #(cell.ids or {}) > 0 then return m, cell end
  end
  S.day = nil
  return m, nil
end

local function drawHeading(self, title, day, y)
  local w = self.widgets
  self:Say(w.heading, title, X, y)
  w.plan:SetShown(self.canPlan)
  w.all:SetShown(day)
  w.all:ClearAllPoints()
  if self.canPlan then w.all:SetPoint("RIGHT", w.plan, "LEFT", -8, 0)
  else w.all:SetPoint("TOPRIGHT", w.heading, "TOPRIGHT", 0, 0) end
  return y + HEADING_STEP
end

-- No event ahead: the guild's one plain panel (waiting for its details, not in one, data for another), else the map
-- and how events arrive while nothing has, else the campfire.
local function drawEmpty(self, env, state, y)
  local w = self.widgets
  if state.panel then
    w.emptyTitle:SetWidth(W - 28)
    w.emptyLine:SetWidth(W - 28)
    local h = self:Say(w.emptyTitle, state.panel.title, X + 14, y)
    if state.panel.line then h = h + 6 + self:Say(w.emptyLine, state.panel.line, X + 14, y + h + 6) end
    return y + h + 16
  end
  local circles = UI.circles(env)
  local nothing = not UI.anyRecords(circles)
  for _, c in ipairs(circles) do
    if type(c.g.inbox) == "table" and c.g.inbox.at then nothing = false end
  end
  self:Scene(w.scene, nothing and "map" or "campfire", y)
  if not nothing then return self:Beside(w.emptyText, E.TEXT.empty, y) end
  w.emptyTitle:SetWidth(W - SCENE_TEXT_X) -- beside the map there is less room than in the panel
  w.emptyLine:SetWidth(W - SCENE_TEXT_X)
  local h = self:Say(w.emptyTitle, UI.TEXT.noData, X + SCENE_TEXT_X, y)
  h = h + 6 + self:Say(w.emptyLine, UI.TEXT.noDataLine, X + SCENE_TEXT_X, y + h + 6)
  return y + math.max(h, w.scene:GetHeight() - 2) + GAP
end

local function drawBlock(self, block, rows, y)
  if #rows == 0 then return y end
  block.items, block.top = rows, y
  local height = #rows * ROW + 2
  self:Put(block.frame, X, y)
  block.frame:Show()
  block.frame:SetSize(W, height)
  self.blocks[#self.blocks + 1] = block
  return y + height + GAP
end

local function drawUnder(self, y)
  local w = self.widgets
  self:Put(w.under, X, y + 5)
  local last, calendar = w.under, hasCalendar()
  local function after(widget, gap)
    widget:ClearAllPoints()
    widget:SetPoint("LEFT", last, "RIGHT", gap, 0)
    last = widget
  end
  w.calendar:SetShown(calendar)
  w.between:SetShown(calendar)
  if calendar then
    after(w.calendar, 6)
    after(w.between, 0)
  end
  after(w.earlier, calendar and 0 or 6)
  return y + 22 + GAP
end

local function drawMonth(self, m, y)
  local w = self.widgets
  if not m then return y end
  self.monthTop = y
  self:Put(w.month, X, y)
  w.month:Show()
  local height = w.grid:Draw(m)
  w.month:SetSize(W, height)
  return y + height + GAP
end

-- Lays everything out from the top and answers the height.
function List:layout(env)
  self.widgets = self.widgets or makeWidgets(self)
  local w, S, hooks = self.widgets, self.opts.state, self.opts.hooks
  self.blocks, self.now, self.monthTop = {}, env.now, nil
  self.canPlan = hooks.canPlan ~= nil and hooks.canPlan(env) == true
  if hooks.listShown then hooks.listShown() end

  -- they read what is stored: a bad notice costs the notices, not the list
  local state = ns.collect(UI.Notices.state, env) or { notices = {} }
  local y = drawNotices(self, noticesOf(self, env, state), TOP)
  local all = E.all(env) -- once for the month and the list
  local list = E.list(env, all)
  local figures = E.strip(env, list)
  self:Put(w.figures, X, y)
  local tall = w.figures:Set(figures)
  if tall > 0 then y = y + tall + GAP end
  local m, cell = monthOf(env, S, all)
  local dayTitle = cell and E.dayText(env, cell.at)
  if not dayTitle then S.day = nil end
  y = drawHeading(self, dayTitle or UI.tabs.events.heading, dayTitle ~= nil, y)
  local coming = dayTitle and E.dayRows(env, cell, all) or list.coming
  if #coming == 0 then y = drawEmpty(self, env, state, y) else y = drawBlock(self, w.coming, coming, y) end
  y = drawUnder(self, y)
  if S.earlier and #list.earlier > 0 then
    self:Say(w.earlierHeading, E.TEXT.earlier, X, y)
    y = drawBlock(self, w.past, list.earlier, y + HEADING_STEP)
  end
  y = drawMonth(self, m, y)
  self:HideUnplaced({ w.coming.frame, w.past.frame, w.scene, w.emptyTitle, w.emptyLine, w.emptyText,
    w.earlierHeading, w.month })
  return y
end

function List:dropped() self.blocks = {} end

-- The list on `panel`, hidden. opts: state (the tab's: closed, shift, day, earlier), open(id, slug) (an event's page),
-- redraw() (draw the tab again) and hooks, the officers' (canPlan(env), plan(), planDay(stamp), listShown()).
function List.new(panel, opts)
  local self = setmetatable({ opts = opts, blocks = {} }, List)
  return Kit.screen(self, panel, function() self:fill() end)
end

return List
