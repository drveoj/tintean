-- The month, drawn once for both places it shows: Kit.monthGrid, the arrows naming the months beside it, its name,
-- the weekdays and a button for each day (docs/mockups/addon/EventsList.html); and Kit.month, that grid in a list's
-- place to choose a day from (PlanEvent.html, "Day: the date clicked"). A day that can't be chosen takes no click and
-- isn't lit. Kit.month is a Kit.layer, so a click outside it, or Escape, shuts it. The thing it opened from isn't its
-- parent, so its owner closes it when that is hidden (the window's SetList does).
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local Month = {}
Month.__index = Month
Kit.Month = Month

Month.WIDTH = 300
local PAD, HEAD_H, DOW_H, CELL_H, GAP, ARROW_W = 8, 24, 18, 26, 3, 96
local DOT, DOT_STEP, DOTS = 5, 7, 3
local DOT_INK = { sea = C.moss, flame = C.flame, ring = C.muted } -- a ring is a dot with its middle taken out

-- A day's face: none, a day's box, today's, and the chosen one.
Month.LOOKS = {
  plain = { bg = C.clear, edge = C.clear },
  day = { bg = C.surface, edge = C.line },
  today = { bg = C.ground, edge = C.lineStrong },
  chosen = { bg = C.sea, edge = C.moss },
}
-- The ink of a day of the months either side.
Month.OUT_INK = { C.muted[1], C.muted[2], C.muted[3], .5 }

---------------------------------------------------------------------------------------------- the grid

local Grid = {}
Grid.__index = Grid

-- How tall a month of `rows` weeks is.
function Grid.heightOf(rows) return PAD + HEAD_H + DOW_H + rows * (CELL_H + GAP) + PAD end

local function column(g, i) return g.pad + ((i - 1) % 7) * (g.cellW + GAP) end

local function makeCell(g)
  local b = Kit.clickable(g.parent, Month.LOOKS.plain, function(cell)
    if cell.usable then g.opts.onDay(cell) end
  end)
  b:SetSize(g.cellW, CELL_H)
  b.label = Frame.text(b, 13, C.body)
  b.label:SetPoint("CENTER", b, "CENTER", 0, 2)
  b.label:SetJustifyH("CENTER")
  b.dots = {}
  for k = 1, DOTS do
    local mark, hole = Frame.fill(b, C.moss, "ARTWORK"), Frame.fill(b, C.ground, "OVERLAY")
    mark:SetSize(DOT, DOT)
    hole:SetSize(DOT - 2, DOT - 2)
    b.dots[k] = { mark = mark, hole = hole }
  end
  b.red = Frame.fill(b, C.count, "OVERLAY")
  b.red:SetPoint("TOPRIGHT", b, "TOPRIGHT", -3, -3)
  b.red:SetSize(6, 6)
  return b
end

local function fillDots(b, kinds)
  local n = math.min(#kinds, DOTS)
  local left = -(n * DOT_STEP - (DOT_STEP - DOT)) / 2
  for k, dot in ipairs(b.dots) do
    local kind = k <= n and kinds[k] or nil
    dot.mark:SetShown(kind ~= nil)
    dot.hole:SetShown(kind == "ring")
    if kind then
      local x = left + (k - 1) * DOT_STEP
      dot.mark:SetColorTexture(Frame.color(DOT_INK[kind] or C.moss))
      dot.mark:ClearAllPoints()
      dot.mark:SetPoint("BOTTOMLEFT", b, "BOTTOM", x, 3)
      dot.hole:ClearAllPoints()
      dot.hole:SetPoint("BOTTOMLEFT", b, "BOTTOM", x + 1, 4)
    end
  end
end

-- Everything a reused cell carries is set again. It stays lit through a redraw that leaves it the same day.
local function fillCell(g, b, day, month)
  local shownAs = month .. (day.out and " out " or " ") .. day.day
  if b.shownAs ~= shownAs then b.shownAs, b.hot, b.down = shownAs, false, false end
  local style = g.opts.style(day)
  b.day, b.usable = day, style.usable == true
  if not b.usable then b.hot, b.down = false, false end
  b:EnableMouse(b.usable)
  b.look = style.look
  b.label:SetText(tostring(day.day))
  b.label:SetTextColor(Frame.color(style.ink))
  fillDots(b, style.dots or {})
  b.red:SetShown(style.red == true)
  Frame.paint(b)
end

-- Draws m = { title, prev, next, cells } (UI.Events.month) and answers the height it takes.
function Grid:Draw(m)
  self.title:SetText(m.title)
  self.prev.label:SetText(m.prev)
  self.next.label:SetText(m.next)
  for _, d in ipairs(self.dow) do d.fs:SetText(d.words) end
  self.pool:Begin()
  for i, day in ipairs(m.cells) do
    local b = self.pool:Get(i)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", self.parent, "TOPLEFT", column(self, i),
      -(PAD + HEAD_H + DOW_H + math.floor((i - 1) / 7) * (CELL_H + GAP)))
    fillCell(self, b, day, m.title)
  end
  self.pool:End()
  return Grid.heightOf(#m.cells / 7)
end

-- An arrow beside the name of the month it leads to: our fonts have no arrow glyphs.
local function turner(g, dir)
  local side = dir < 0 and "LEFT" or "RIGHT"
  local b = Kit.clickable(g.parent, Kit.LOOKS.link.look, function() g.opts.onTurn(dir) end)
  b:SetSize(ARROW_W, HEAD_H)
  b:SetPoint("TOP" .. side, g.parent, "TOP" .. side, -dir * g.pad, -PAD)
  for _, sign in ipairs({ 1, -1 }) do
    Frame.chevronLine(Frame.fill(b, C.moss, "ARTWORK"), b, side, -dir * 6, 0, dir, sign)
  end
  b.label = Frame.text(b, 13, C.moss)
  b.label:SetPoint(side, b, side, -dir * 14, 0)
  Frame.paint(b)
  return b
end

-- The grid drawn across `parent`'s top. opts: width, pad (at the sides, 8), weekdays (seven short words),
-- onTurn(dir) (an arrow: -1 or 1), onDay(button) (a click on a usable day; button.day is its cell) and
-- style(cell), which answers { usable, look (one of Month.LOOKS), ink, dots (of "sea", "flame", "ring"), red }.
-- Draw(m).
function Kit.monthGrid(parent, opts)
  local g = setmetatable({ parent = parent, opts = opts, pad = opts.pad or PAD }, Grid)
  g.cellW = (opts.width - 2 * g.pad - 6 * GAP) / 7
  g.prev, g.next = turner(g, -1), turner(g, 1)
  g.title = Frame.text(parent, 16, C.title, "display")
  g.title:SetPoint("TOP", parent, "TOP", 0, -(PAD + 4))
  g.title:SetJustifyH("CENTER")
  g.dow = {}
  for i, words in ipairs(opts.weekdays) do
    local fs = Frame.text(parent, 10, C.muted)
    fs:SetPoint("TOP", parent, "TOPLEFT", column(g, i) + g.cellW / 2, -(PAD + HEAD_H + 4))
    fs:SetJustifyH("CENTER")
    g.dow[i] = { fs = fs, words = words }
  end
  g.pool = Kit.pool(function() return makeCell(g) end)
  return g
end

---------------------------------------------------------------------------------------------- the one that opens

-- A day to choose from: one that can't be is muted, one with events has a dot.
local function pickStyle(opts, day)
  local usable = not day.out and opts.usable(day)
  local chosen = not day.out and opts.chosen(day)
  local ink = chosen and C.title or (not usable and C.muted) or (day.today and C.gold) or C.body
  return {
    usable = usable,
    look = chosen and Month.LOOKS.chosen or (usable and Month.LOOKS.day or Month.LOOKS.plain),
    ink = day.out and Month.OUT_INK or ink,
    dots = (not day.out and #(day.dots or {}) > 0) and { "sea" } or {},
  }
end

local function build(self, window)
  self.layer = Kit.layer(window, function() self:Close() end, function() self:Close() end)
  self.grid = Kit.monthGrid(self.layer.frame, {
    width = Month.WIDTH, weekdays = self.opts.weekdays,
    onTurn = function(dir) self:draw(self.shift + dir) end,
    onDay = function(cell)
      self:Close()
      self.opts.onPick(cell.day)
    end,
    style = function(day) return pickStyle(self.opts, day) end,
  })
end

-- Draws the month `shift` months from this one (at most a year either way, as on the Events tab).
function Month:draw(shift)
  shift = math.min(math.max(shift, -12), 12)
  local m = self.opts.month(shift)
  if not m then return end
  self.shift = shift
  Kit.hang(self.layer, self.anchor, Month.WIDTH, Grid.heightOf(#m.cells / 7), self.above)
  self.grid:Draw(m)
end

function Month:IsOpen() return self.open == true end

-- Opens under `anchor`, which is inside a Kit.window, on the month `shift` months from this one.
function Month:Open(anchor, shift)
  Kit.blurField() -- a field left with the keyboard would take what is meant for the game, and Escape
  if not self.layer then build(self, Kit.windowOf(anchor)) end
  self.anchor, self.open = anchor, true
  self.above = Kit.above(self.layer.window, anchor, Grid.heightOf(6)) -- the tallest, so it doesn't change sides
  self.layer:Show() -- shown before it is filled: text given to what can't be seen may stay blank
  self:draw(shift)
end

function Month:Close()
  if not self.open then return end
  self.open = false
  self.layer:Hide()
  if self.opts.onClose then self.opts.onClose() end
end

-- opts: weekdays (seven short words), month(shift) answering { title, prev, next, cells = { { day, out, today, dots } } }
-- (UI.Events.month), usable(cell), chosen(cell), onPick(cell), onClose() (however it shut). Its frames are made when it
-- first opens.
function Kit.month(opts)
  return setmetatable({ opts = opts, shift = 0 }, Month)
end

return Month
