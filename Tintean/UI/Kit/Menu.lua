-- Kit.menu (docs/reviews/2026-12-01-addon-ui-review.md, findings 2 and 10; the list in
-- docs/mockups/addon/PlanEvent.html): one list over the window, made of our own frames. It hangs under the thing it
-- was opened from, or stands over it where there is more room, and shows eight rows at most; the wheel scrolls the
-- rest. It builds only the rows in view. A catcher over the whole window takes a click outside it, and the window's
-- SetList closes it on Escape and keeps one list open at a time. Kit.dropdown and Kit.combobox are built on it.
-- The thing it was opened from isn't the list's parent, so its owner closes the list when that is hidden.
--
-- An item is { heading = "words" }, which can't be picked, or { value, label, detail (quiet, at the right),
-- art (a painting's key, for a 20 px picture), indent, mark = { before, match } (the words to underline in the label) }.
-- Its words are already safe to show. Options are counted from 1 with the headings left out; 0 is none.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local Menu = {}
Menu.__index = Menu
Kit.Menu = Menu

Menu.ROW_H, Menu.ROWS, Menu.PAD, Menu.GAP = 28, 8, 4, 4
Menu.LEVEL = 100 -- above a sheet and what is in it
local EDGE = 4   -- kept between the list and the window's edge
local LEFT, INDENT, ICON, TICK_ROOM = 12, 12, 20, 26

-- Pure. The row each option is on: rows[i] for the i-th option, and the option on each row: index[row].
function Menu.options(items)
  local rows, index = {}, {}
  for row, item in ipairs(items) do
    if not item.heading then
      rows[#rows + 1] = row
      index[row] = #rows
    end
  end
  return rows, index
end

-- Pure. Whether a list of `count` rows stands above, and how many it shows, with `below` and `above` pixels of room.
-- `side` (true: above) keeps the side a list already has, so that it doesn't jump while it is filtered.
function Menu.fit(count, below, above, side)
  local want = math.max(math.min(count, Menu.ROWS), 1) -- an empty list has a row for its words
  local function holds(room) return math.floor((room - 2 * Menu.PAD) / Menu.ROW_H) end
  local up = side
  if up == nil then up = holds(below) < want and above > below end
  return up, math.max(math.min(want, holds(up and above or below)), 1)
end

-- The first of `list` whose `key` is `value`, and its place in the list; nil for none, and for no value (a heading
-- has none).
function Kit.find(list, key, value)
  if value == nil then return nil end
  for i, entry in ipairs(list) do
    if entry[key] == value then return entry, i end
  end
  return nil
end

-- The Kit.window `frame` is inside.
function Kit.windowOf(frame)
  while frame and not frame.kitWindow do frame = frame:GetParent() end
  return frame
end

-- The room under and over `anchor` inside the window. All of it below while nothing is laid out.
local function room(window, anchor)
  local top, bottom = anchor:GetTop(), anchor:GetBottom()
  local wtop, wbottom = window:GetTop(), window:GetBottom()
  if not (top and bottom and wtop and wbottom) then return math.huge, 0 end
  return bottom - wbottom - Menu.GAP - EDGE, wtop - top - Menu.GAP - EDGE
end

-- Whether a box `height` tall has to stand over `anchor`: it doesn't fit under it and there is more room above.
function Kit.above(window, anchor, height)
  local below, above = room(window, anchor)
  return below < height and above > below
end

local function showLayer(layer)
  layer.window:SetList(layer.closer)
  layer.catcher:Show()
  layer.frame:Show()
end

local function hideLayer(layer)
  layer.catcher:Hide()
  layer.frame:Hide()
  if layer.window.list == layer.closer then layer.window:SetList(nil) end
end

-- A frame with the surface's face inside a one-pixel line of `edge`.
function Kit.surface(parent, edge)
  local frame = CreateFrame("Frame", nil, parent)
  Frame.faces(frame)
  frame.edge:SetColorTexture(Frame.color(edge))
  frame.face:SetColorTexture(Frame.color(C.surface))
  return frame
end

-- What opens over a Kit.window (a menu, a month): a box above everything, and under it a catcher over the whole window
-- that takes a click outside the box. While it shows, it is the window's one open list, so `closer` runs on Escape and
-- when another opens. onOutside() runs for a click on the catcher. layer.frame is the box, empty and hidden.
function Kit.layer(window, onOutside, closer)
  local layer = { window = window, closer = closer, Show = showLayer, Hide = hideLayer }
  local catcher = CreateFrame("Frame", nil, window)
  catcher:SetAllPoints()
  catcher:SetFrameLevel(Menu.LEVEL)
  catcher:EnableMouse(true)
  catcher:EnableMouseWheel(true) -- nothing under it scrolls away from the box
  ns.setScript(catcher, "OnMouseWheel", "wheel outside list", function() end)
  ns.setScript(catcher, "OnMouseDown", "click outside list", onOutside)
  catcher:Hide()
  layer.catcher = catcher

  local frame = Kit.surface(window, C.lineStrong)
  frame:SetFrameLevel(Menu.LEVEL + 2)
  frame:EnableMouse(true)
  Frame.outerLine(frame)
  frame:Hide()
  layer.frame = frame
  return layer
end

-- Sizes a layer's box and hangs it under `anchor`, or over it when `up`.
function Kit.hang(layer, anchor, width, height, up)
  local frame = layer.frame
  -- a box wider than its anchor that would leave the window lines up with the anchor's right side
  local left, right = anchor:GetLeft(), layer.window:GetRight()
  local side = left and right and left + width > right - EDGE and "RIGHT" or "LEFT"
  frame:ClearAllPoints()
  frame:SetPoint((up and "BOTTOM" or "TOP") .. side, anchor, (up and "TOP" or "BOTTOM") .. side, 0,
    up and Menu.GAP or -Menu.GAP)
  frame:SetSize(width, height)
end

local function makeRow(menu)
  local row
  row = Kit.clickable(menu.scroll.child, Kit.LOOKS.link.look, function() if row.index then menu:Pick(row.item) end end)
  row:SetHeight(Menu.ROW_H)
  -- the pointer and the keys light the same row. A row that the keys bring under a resting pointer is told it was
  -- entered, and that one must not take the light from them.
  ns.setScript(row, "OnEnter", "enter list row", function()
    local x, y = GetCursorPosition()
    if row.index and not (x == menu.restX and y == menu.restY) then menu:Light(row.index) end
  end)
  ns.setScript(row, "OnLeave", "leave list row", function()
    row.down = false
    Frame.paint(row)
  end)
  row.bar = Frame.fill(row, C.gold, "ARTWORK")
  row.bar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.bar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
  row.bar:SetWidth(2)
  row.rim = Frame.fill(row, C.lineStrong, "ARTWORK")
  row.rim:SetSize(ICON + 2, ICON + 2)
  row.icon = row:CreateTexture(nil, "OVERLAY")
  row.icon:SetTexture(UI.Art.path(UI.Art.PLACES))
  row.icon:SetSize(ICON, ICON)
  row.icon:SetPoint("CENTER", row.rim, "CENTER", 0, 0)
  row.head = Frame.text(row, 10, C.gold)
  row.name = Frame.text(row, 14, C.body)
  row.name:SetWordWrap(false)
  row.detail = Frame.text(row, 12, C.muted)
  row.tick = row:CreateTexture(nil, "OVERLAY")
  Frame.sprite(row.tick, "check", C.gold)
  row.tick:SetSize(16, 16)
  row.tick:SetPoint("RIGHT", row, "RIGHT", -6, 0)
  row.mark = Frame.fill(row, C.gold, "OVERLAY")
  row.mark:SetHeight(1)
  row.ruler = Frame.text(row, 14, C.clear) -- only ever measured
  row.ruler:SetPoint("LEFT", row, "LEFT", 0, 0)
  return row
end

-- The underline under the typed letters of a label that starts `x` in from the row's left.
local function drawMark(row, mark, x)
  local before, width = 0, 0
  if mark then
    row.ruler:SetText(mark.before)
    before = Kit.width(row.ruler)
    row.ruler:SetText(mark.match)
    width = Kit.width(row.ruler)
  end
  row.mark:SetShown(width > 0)
  if width == 0 then return end
  row.mark:ClearAllPoints()
  row.mark:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", x + before, 5)
  row.mark:SetWidth(width)
end

-- Everything a reused row carries is set again.
local function fillRow(menu, row, item, index)
  row.item, row.index = item, index
  row:EnableMouse(index ~= nil)
  row.hot = index ~= nil and index == menu.lit
  row.down = false
  Frame.paint(row)
  row.bar:SetShown(row.hot)
  local option = item ~= nil and not item.heading
  local art = option and item.art
  local left = LEFT + (option and item.indent and INDENT or 0)

  row.head:SetShown(not option)
  row.head:ClearAllPoints()
  row.head:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", LEFT, 5)
  -- no item: the one row of an empty list
  Frame.setFont(row.head, item and 10 or 13)
  row.head:SetTextColor(Frame.color(item and C.gold or C.muted))
  row.head:SetText(not option and (item and item.heading:upper() or menu.opts.empty or "") or "")

  row.rim:SetShown(art ~= nil and art ~= false)
  row.icon:SetShown(art ~= nil and art ~= false)
  if art then
    row.rim:ClearAllPoints()
    row.rim:SetPoint("LEFT", row, "LEFT", left - 3, 0)
    row.icon:SetTexCoord(UI.Art.place(art))
    left = left + ICON + 6
  end

  row.name:SetShown(option)
  row.detail:SetShown(option)
  row.tick:SetShown(option and menu.chosen ~= nil and item.value == menu.chosen)
  row.detail:ClearAllPoints()
  row.detail:SetPoint("RIGHT", row, "RIGHT", -TICK_ROOM, 0)
  row.detail:SetText(option and item.detail or "")
  row.name:SetTextColor(Frame.color(row.hot and C.title or C.body))
  row.name:ClearAllPoints()
  row.name:SetPoint("LEFT", row, "LEFT", left, 0)
  -- a long label is cut short of the detail
  row.name:SetPoint("RIGHT", row.detail, "LEFT", -8, 0)
  row.name:SetText(option and item.label or "")
  drawMark(row, option and item.mark or nil, left)
end

function Menu:draw()
  local first, last = Kit.Scroll.rows(self.scroll:Offset(), self.viewH, Menu.ROW_H, math.max(#self.items, 1))
  self.pool:Begin()
  for n = first, last do
    local row = self.pool:Get(n)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", self.scroll.child, "TOPLEFT", 0, -(n - 1) * Menu.ROW_H)
    row:SetPoint("TOPRIGHT", self.scroll.child, "TOPRIGHT", 0, -(n - 1) * Menu.ROW_H)
    fillRow(self, row, self.items[n], self.index[n])
  end
  self.pool:End()
end

local function build(self, window)
  self.window = window
  self.closer = function() self:Close() end
  self.layer = Kit.layer(window, function()
    if self.opts.onOutside then self.opts.onOutside(self) else self:Close() end
  end, self.closer)
  self.catcher, self.frame = self.layer.catcher, self.layer.frame
  local frame = self.frame

  self.scroll = Kit.scroll(frame, { step = Menu.ROW_H, onView = function() self:draw() end })
  self.scroll.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -Menu.PAD)
  self.scroll.frame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -3, Menu.PAD)
  self.pool = Kit.pool(function() return makeRow(self) end)
end

local function place(self)
  local anchor = self.anchor
  local width = math.max(self.width or 0, anchor:GetWidth() or 0)
  local below, above = room(self.window, anchor)
  local up, shown = Menu.fit(#self.items, below, above, self.above)
  self.above, self.viewH = up, shown * Menu.ROW_H
  Kit.hang(self.layer, anchor, width, self.viewH + 2 * Menu.PAD, up)
  -- until the anchors are laid out
  self.scroll.view:SetHeight(self.viewH)
  self.scroll.child:SetWidth(math.max(width - 4 - Kit.Scroll.GUTTER, 1))
end

-- Brings the lit row into view, for the keys and for a new set of rows, and notes where the pointer rests meanwhile.
local function reveal(self)
  self.restX, self.restY = GetCursorPosition()
  local row = self.rows[self.lit]
  if row then
    self.scroll:ScrollTo(Kit.Field.reveal(self.scroll:Offset(), self.viewH, (row - 1) * Menu.ROW_H, Menu.ROW_H))
  end
end

function Menu:IsOpen() return self.open == true end
function Menu:IsMouseOver() return self.open == true and self.frame:IsMouseOver() end

-- The options of an open list (or a new set, as a search leaves them), from the top, with option `lit` lit and in view.
function Menu:SetItems(items, lit)
  self.items, self.lit = items, lit or 0
  self.rows, self.index = Menu.options(items)
  if not self.open then return end
  place(self)
  self.scroll:SetContentHeight(math.max(#items, 1) * Menu.ROW_H)
  self.scroll:ScrollTo(0)
  reveal(self)
  self:draw()
end

-- Opens the list under `anchor`, which is inside a Kit.window. opts: chosen (the value that is ticked), lit (the
-- option lit at first; without it the chosen one, or none), width (when wider than the anchor).
function Menu:Open(anchor, items, opts)
  opts = opts or {}
  if not self.frame then build(self, Kit.windowOf(anchor)) end
  self.anchor, self.chosen, self.width, self.above = anchor, opts.chosen, opts.width, nil
  local lit = opts.lit
  if not lit then
    local _, row = Kit.find(items, "value", opts.chosen)
    local _, index = Menu.options(items)
    lit = row and index[row]
  end
  self.open = true
  self.layer:Show() -- shown before it is filled: text given to what can't be seen may stay blank
  self:SetItems(items, lit)
end

function Menu:Close()
  if not self.open then return end
  self.open = false
  self.layer:Hide()
  if self.opts.onClose then self.opts.onClose(self) end
end

-- Lights an option without moving the view: the pointer's way.
function Menu:Light(index)
  self.lit = index
  self:draw()
end

local function lightAndShow(self, index)
  self.lit = index
  reveal(self)
  self:draw()
end

-- Up (-1) and Down (1), going round.
function Menu:Move(dir) lightAndShow(self, ns.Pick.stepIndex(self.lit, #self.rows, dir)) end

-- Home, or End when `last`.
function Menu:Jump(last)
  if #self.rows > 0 then lightAndShow(self, last and #self.rows or 1) end
end

-- The list shuts before the owner hears of the choice, so that the owner may open something else.
function Menu:Pick(item)
  self:Close()
  if self.opts.onPick then self.opts.onPick(item, self) end
end

-- Enter: picks the lit option, if there is one.
function Menu:Take()
  local row = self.rows[self.lit]
  if row then self:Pick(self.items[row]) end
end

-- opts: empty (the words of a list with nothing in it), onPick(item, menu), onClose(menu) (however it shut),
-- onOutside(menu) (a click outside the list; without it the list shuts). Its frames are made when it first opens.
function Kit.menu(opts)
  return setmetatable({ opts = opts or {}, items = {}, rows = {}, index = {}, lit = 0 }, Menu)
end

return Menu
