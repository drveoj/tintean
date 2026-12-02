-- What a screen's body is made of (docs/mockups/addon/EventsList.html): Kit.picture, a picture of ours in a line
-- (Kit.scene, one of the empty states' scenes); Kit.classIcon; Kit.heading, a heading with its gold rule, and
-- Kit.headingButton at the end of its line; Kit.figures, the strip of figures; Kit.notice; Kit.failLines with
-- Kit.guardDraw, a draw that says so when it fails; and Kit.Screen, a body that scrolls. The panel under them is
-- Kit.surface.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local HEADING_H, FIGURES_H = 32, 52
local FAIL_LINE_H = 24
local SCENE_W, SCENE_H = 128, 64

local function setArt(self, name) self.picture:SetTexCoord(self.coords(name)) end

-- A picture `w` by `h` from `sheet` (one of UI.Art's) in a one-pixel line; coords(name) answers where `name` is on it.
-- SetArt(name) shows it.
function Kit.picture(parent, w, h, sheet, coords)
  local p = CreateFrame("Frame", nil, parent)
  p:SetSize(w + 2, h + 2)
  Frame.fill(p, C.lineStrong, "BACKGROUND"):SetAllPoints()
  p.picture = p:CreateTexture(nil, "ARTWORK")
  p.picture:SetTexture(UI.Art.path(sheet))
  p.picture:SetPoint("TOPLEFT", p, "TOPLEFT", 1, -1)
  p.picture:SetSize(w, h)
  p.coords, p.SetArt = coords, setArt
  return p
end

-- A scene of an empty state, framed. SetArt("campfire", "map", "book" or "tavern").
function Kit.scene(parent) return Kit.picture(parent, SCENE_W, SCENE_H, UI.Art.SCENES, UI.Art.scene) end

local function ringOf(f, name, layer)
  local t = f:CreateTexture(nil, layer)
  t:SetTexture(UI.Art.path(UI.Art.UI))
  local l, r, top, bottom = UI.Art.sprite(name)
  t:SetTexCoord(l, r, top, bottom)
  t:SetAllPoints()
  return t
end

-- Shows the game's own icon for `class`; false, and the widget hidden, when the class or the game's table isn't known.
local function setClass(self, class)
  local icon = UI.Events.classIcon(class, _G.CLASS_ICON_TCOORDS)
  self:SetShown(icon ~= nil)
  if not icon then return false end
  local col = UI.Events.classColor(class) or C.muted
  self.icon:SetTexture(icon.file)
  self.icon:SetTexCoord(icon.coords[1], icon.coords[2], icon.coords[3], icon.coords[4])
  if self.ring then self.ring:SetVertexColor(Frame.color(col))
  else self.edge:SetColorTexture(Frame.color(col)) end
  return true
end

-- A class icon `size` across beside a name, round in a ring of the class colour. A client without masks (decided here,
-- never an error) draws it square with an edge of that colour. SetClass(class).
function Kit.classIcon(parent, size)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(size, size)
  f.icon = f:CreateTexture(nil, "ARTWORK")
  f.icon:SetAllPoints()
  local masked = false
  local ok, mask = ns.call("class mask", f.CreateMaskTexture, f)
  if ok and type(mask) == "table" then
    local l, r, top, bottom = UI.Art.sprite("disc")
    mask:SetTexture(UI.Art.path(UI.Art.UI))
    mask:SetTexCoord(l, r, top, bottom)
    mask:SetAllPoints(f.icon)
    masked = (ns.call("class mask", f.icon.AddMaskTexture, f.icon, mask))
  end
  if masked then
    f.ring = ringOf(f, "ring", "OVERLAY")
  else
    f.edge = Frame.fill(f, C.muted, "BACKGROUND")
    f.edge:SetPoint("TOPLEFT", -2, 2)
    f.edge:SetPoint("BOTTOMRIGHT", 2, -2)
  end
  f.SetClass = setClass
  return f
end

-- A heading `width` wide. SetLabel(words); what the owner puts at its right is anchored to it.
function Kit.heading(parent, width)
  local h = CreateFrame("Frame", nil, parent)
  h:SetSize(width, HEADING_H)
  h.title = Frame.text(h, 20, C.title, "display")
  h.title:SetPoint("TOPLEFT", h, "TOPLEFT", 0, 0)
  local rule = Frame.fill(h, C.gold, "ARTWORK")
  rule:SetPoint("TOPLEFT", h, "TOPLEFT", 0, -(HEADING_H - 2))
  rule:SetSize(28, 2)
  h.SetLabel = function(self, words) self.title:SetText(words) end
  return h
end

-- The screen's own button at the right of heading `h`'s line (an officer's Plan an event, Write a bulletin).
function Kit.headingButton(h, words, onClick)
  local b = Kit.button(h, { text = words, kind = "primary", height = 28, onClick = onClick })
  b:SetPoint("TOPRIGHT", h, "TOPRIGHT", 0, 0)
  return b
end

local function makeFigure(strip)
  local cell = CreateFrame("Frame", nil, strip)
  cell.rule = Frame.fill(cell, C.line, "ARTWORK")
  cell.rule:SetPoint("TOPLEFT", cell, "TOPLEFT", 0, -1)
  cell.rule:SetSize(1, FIGURES_H - 2)
  cell.n = Frame.text(cell, 22, C.title, "display")
  cell.n:SetPoint("TOPLEFT", cell, "TOPLEFT", 12, -6)
  cell.dot = Frame.fill(cell, C.count, "ARTWORK")
  cell.dot:SetPoint("TOPLEFT", cell, "TOPLEFT", 12, -35)
  cell.dot:SetSize(6, 6)
  cell.icon = cell:CreateTexture(nil, "ARTWORK")
  cell.icon:SetPoint("TOPLEFT", cell, "TOPLEFT", 12, -32)
  cell.icon:SetSize(12, 12)
  cell.words = Frame.text(cell, 12, C.muted)
  return cell
end

-- Draws { { n, l, gold, dot, icon } } (UI.Events' strip and who's in) and answers the height taken: none for no figures.
local function setFigures(self, cells)
  local each = self.width / math.max(#cells, 1)
  self:SetShown(#cells > 0)
  self.pool:Begin()
  for i, c in ipairs(cells) do
    local cell = self.pool:Get(i)
    cell:ClearAllPoints()
    cell:SetPoint("TOPLEFT", self, "TOPLEFT", (i - 1) * each, 0)
    cell:SetSize(each, FIGURES_H)
    cell.rule:SetShown(i > 1)
    cell.n:SetTextColor(Frame.color(c.gold and C.gold or C.title))
    cell.n:SetText(c.n)
    cell.dot:SetShown(c.dot == true)
    cell.icon:SetShown(c.icon ~= nil and Frame.sprite(cell.icon, c.icon, C.muted))
    cell.words:ClearAllPoints()
    cell.words:SetPoint("TOPLEFT", cell, "TOPLEFT", c.icon and 28 or (c.dot and 22 or 12), -31)
    cell.words:SetText(c.l)
  end
  self.pool:End()
  return #cells > 0 and FIGURES_H or 0
end

-- The strip of figures: one panel `width` wide, a cell for each, split by a line. Set(cells).
function Kit.figures(parent, width)
  local strip = Kit.surface(parent, C.lineStrong)
  strip:SetSize(width, FIGURES_H)
  strip.width = width
  strip.pool = Kit.pool(function() return makeFigure(strip) end)
  strip.Set = setFigures
  return strip
end

-- Shows a title and a line and answers their height.
local function fillNotice(self, title, line)
  self.title:SetLabel(title)
  local h = self.title:GetHeight()
  self.line:SetShown(line ~= nil)
  if line then
    self.line:SetLabel(line)
    h = h + self.line:GetHeight()
  end
  return h
end

-- A panel `width` wide that tells the person something until they close it: onClose(notice). Show it, then
-- Fill(title, line); its owner makes it as tall as that and what it adds.
function Kit.notice(parent, width, onClose)
  local n = Kit.surface(parent, C.lineStrong)
  n.title = Kit.text(n, { color = C.title, width = width - 56 })
  n.title:SetPoint("TOPLEFT", n, "TOPLEFT", 14, -10)
  n.line = Kit.text(n, { size = 13, width = width - 56 })
  n.line:SetPoint("TOPLEFT", n.title, "BOTTOMLEFT", 0, -2)
  n.close = Kit.cross(n, "link", C.muted, function() onClose(n) end)
  n.close:SetPoint("TOPRIGHT", n, "TOPRIGHT", -6, -6)
  n.Fill = fillNotice
  return n
end

-- The two lines that stand for a draw that failed, `width` wide at (x, top) in `parent`; hidden.
function Kit.failLines(parent, width, x, top)
  local lines = {}
  for i, words in ipairs(ns.Errors.FAILED) do
    local line = Kit.text(parent, { text = words, color = i == 1 and C.title or C.body, width = width })
    line:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -(top + (i - 1) * FAIL_LINE_H))
    line:Hide()
    lines[i] = line
  end
  return lines
end

-- A screen's draw boundary (decisions.md, M41.2): `draw` fills `body`. One that fails leaves `body` hidden and the
-- lines (Kit.failLines) in its place; the next whole one brings it back. True when it was whole.
function Kit.guardDraw(where, body, lines, draw)
  body:Show()
  local ok = ns.guard(where, draw)
  body:SetShown(ok)
  for _, line in ipairs(lines) do line:SetShown(not ok) end
  return ok
end

-- Whether two drawings' signatures are the same in all `n` places (any of which may be nil).
function Kit.same(a, b, n)
  if not (a and b) then return false end
  for i = 1, n do
    if a[i] ~= b[i] then return false end
  end
  return true
end

---------------------------------------------------------------------------------------------- placing

-- Anchors `widget` at (x, y) from `parent`'s top left.
function Kit.place(widget, parent, x, y)
  widget:ClearAllPoints()
  widget:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
end

-- Shows `buttons` side by side in `parent` from (x, y), 8 apart, and answers where the next would start.
function Kit.row(parent, buttons, x, y)
  for _, b in ipairs(buttons) do
    Kit.place(b, parent, x, y)
    b:Show()
    b:Refresh()
    x = x + (b:GetWidth() or 0) + 8
  end
  return x
end

---------------------------------------------------------------------------------------------- a tab's list

-- A tab's list: a view that scrolls on the tab's panel, and a body laid out from the top at each draw. A class of one
-- has Kit.Screen for its metatable and says `where` (its draw's name in the error log) and layout(env), which lays the
-- body out and answers its height; fill() builds what only the view needs, and dropped() lets that go after a draw
-- that failed. The place it is scrolled to stays through a draw.
local Screen = {}
Screen.__index = Screen
Kit.Screen = Screen

Screen.TOP, Screen.GAP = 8, 12
Screen.HEADING_STEP = 42 -- from a heading's top to what is under it
Screen.SCENE_TEXT_X = 144 -- words beside a scene

local X, W = Frame.PAD, Frame.CONTENT

-- Makes `self` a screen on `panel`, hidden. onView(), if given, runs when the view moves or changes size. `scroll`:
-- a sheet's own view, which is already in place and shows with it; without one the screen makes its own.
function Kit.screen(self, panel, onView, scroll)
  local width = Frame.W - 2 - Kit.Window.BAR_INSET - Kit.Scroll.GUTTER
  if not scroll then
    scroll = Kit.scroll(panel, { onView = onView })
    scroll.frame:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -4)
    scroll.frame:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -Kit.Window.BAR_INSET, 0)
    scroll.child:SetSize(width, 1) -- until it is laid out
    scroll.frame:Hide()
  end
  self.scroll = scroll
  self.body = CreateFrame("Frame", nil, self.scroll.child)
  self.body:SetPoint("TOPLEFT", self.scroll.child, "TOPLEFT", 0, 0)
  self.body:SetSize(width, 1)
  self.placed = {}
  return self
end

-- Anchors `widget` at (x, y) from the body's top left, and notes that this draw has placed it.
function Screen:Put(widget, x, y)
  self.placed[widget] = true
  Kit.place(widget, self.body, x, y)
end

-- Kit.row on the body, at the left margin, each button noted as placed.
function Screen:Row(buttons, y)
  for _, b in ipairs(buttons) do self.placed[b] = true end
  return Kit.row(self.body, buttons, X, y)
end

-- Shows `widget` at (x, y) with `words` (shown first: text given to what can't be seen may stay blank) and answers its
-- height.
function Screen:Say(widget, words, x, y)
  self:Put(widget, x, y)
  widget:Show()
  widget:SetLabel(words)
  return widget:GetHeight()
end

-- A Kit.scene showing `name`, at the left margin.
function Screen:Scene(picture, name, y)
  picture:Show()
  picture:SetArt(name)
  self:Put(picture, X - 1, y - 1)
end

-- A line of words beside a scene whose top is at `y`; answers where what follows them both starts.
function Screen:Beside(widget, words, y)
  local h = self:Say(widget, words, X + Screen.SCENE_TEXT_X, y + 4)
  return y + math.max(h + 4, SCENE_H) + Screen.GAP
end

-- Hides those of `parts` (what only some draws have) that this draw didn't place. Nothing that stays is hidden first:
-- in the game that would put out what is under the pointer at every refresh.
function Screen:HideUnplaced(parts)
  for _, part in ipairs(parts) do
    if not self.placed[part] then part:Hide() end
  end
end

-- For a list that builds only the rows in view: the first and last of `count` rows, each `rowH` tall, the first of
-- them `top` down the body; last < first when none shows.
function Screen:RowsInView(top, rowH, count)
  local view = self.scroll:ViewHeight()
  if view <= 0 then view = Frame.H end -- not laid out yet: no view is taller than the window
  local past = self.scroll:Offset() - top -- below zero while the rows start under the view's top
  return Kit.Scroll.rows(past, view + math.min(past, 0), rowH, count)
end

local function nothing() end
Screen.fill, Screen.dropped = nothing, nothing

-- Draws the screen from what is held now. True when the draw was whole.
function Screen:Draw(env)
  -- the two lines have words, so they too wait for the first draw (shut, the window draws nothing)
  self.failed = self.failed or Kit.failLines(self.scroll.child, W, X, Screen.TOP)
  local ok = Kit.guardDraw(self.where, self.body, self.failed, function()
    self.placed = {}
    local height = self:layout(env)
    self.body:SetHeight(height)
    -- first: it may move the view back, and what fill() builds is what is in view
    self.scroll:SetContentHeight(height + Screen.TOP)
    self:fill()
  end)
  if not ok then
    self:dropped()
    self.scroll:ScrollTo(0)
    self.scroll:SetContentHeight(Screen.TOP + 60)
  end
  return ok
end

function Screen:Top() self.scroll:ScrollTo(0) end

function Screen:SetShown(on) self.scroll.frame:SetShown(on) end
