-- Kit.dropdown (docs/mockups/addon/PlanEvent.html and WriteBulletin.html): a box that shows the choice, with a caret,
-- and opens a Kit.menu of the choices. Also Kit.pickFace, what such a box shows, which Kit.combobox uses too.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local H, LEFT, CARET = 30, 10, 15
Kit.PICK_H = H

local SHUT = { bg = C.ground, edge = C.lineStrong }
local OPEN = { bg = C.ground, edge = C.gold }

local Face = {}
Face.__index = Face

-- The choice and its quieter detail, or the placeholder when there is no choice (`label` nil). Too long, it is cut.
function Face:Set(label, detail, placeholder)
  local text = label or placeholder or ""
  if label and detail and detail ~= "" then text = text .. " " .. UI.tinted(C.muted, detail) end
  self.value:SetTextColor(Frame.color(label and C.ink or C.muted))
  self.value:SetText(text)
end

-- The caret points up while the list is open.
function Face:SetOpen(open)
  for i, sign in ipairs({ 1, -1 }) do
    local line = self.caret[i]
    line:ClearAllPoints()
    Frame.chevronLine(line, self.frame, "RIGHT", -CARET, open and 2 or -2, open and 1 or -1, sign, true)
  end
end

-- The words and the caret of a box that opens a list, drawn on `frame`; `right` is the room kept at its right side.
function Kit.pickFace(frame, right)
  local face = setmetatable({ frame = frame, caret = {} }, Face)
  face.value = Frame.text(frame, 14, C.ink)
  face.value:SetPoint("LEFT", frame, "LEFT", LEFT, 0)
  face.value:SetPoint("RIGHT", frame, "RIGHT", -right, 0)
  face.value:SetWordWrap(false)
  face.caret = { Frame.fill(frame, C.moss, "ARTWORK"), Frame.fill(frame, C.moss, "ARTWORK") }
  face:SetOpen(false)
  return face
end

-- What a box shows and whether what it opens is open.
local function draw(box, label, detail, placeholder, open)
  box.pick:Set(label, detail, placeholder)
  box.pick:SetOpen(open)
  box.look = open and OPEN or SHUT
  Frame.paint(box)
end

local function boxRefresh(self) draw(self, self.text, nil, nil, self.open) end

local function boxSetLabel(self, text)
  self.text = text
  self:Refresh()
end

local function boxSetOpen(self, open)
  self.open = open == true
  self:Refresh()
end

-- A box with a caret that opens something of the owner's (Kit.month). opts: width (200; the owner may anchor both
-- sides), onClick(box). box:SetLabel(words) writes what it shows, box:SetOpen(open) turns the caret and the edge.
function Kit.pickBox(parent, opts)
  local b = Kit.clickable(parent, SHUT, opts.onClick)
  b:SetSize(opts.width or 200, H)
  b.pick = Kit.pickFace(b, CARET + 15)
  b.SetLabel, b.SetOpen, b.Refresh = boxSetLabel, boxSetOpen, boxRefresh
  Kit.refreshOnShow(b)
  return b
end

local methods = {}

function methods:Refresh()
  local item = Kit.find(self.items, "value", self.value)
  draw(self, item and item.label, item and item.detail, self.opts.placeholder, self.menu:IsOpen())
end

function methods:Value() return self.value end

function methods:SetValue(value)
  self.value = value
  self:Refresh()
end

-- The choices, as Kit.menu's items. The value stays; while none of them has it, the placeholder shows.
function methods:SetItems(items)
  self.items = items or {}
  if self.menu:IsOpen() then self.menu:SetItems(self.items, 0) end
  self:Refresh()
end

function methods:Close() self.menu:Close() end

local function toggle(self)
  if self.menu:IsOpen() then return self:Close() end
  Kit.blurField() -- a field left with the keyboard would take what is meant for the game, and Escape
  self.menu:Open(self, self.items, { chosen = self.value, width = self.opts.menuWidth })
  self:Refresh()
end

-- opts: items, value, placeholder, width (200; the owner may anchor both sides), menuWidth (the list's, when wider than
-- the box), empty (the words of a list with nothing in it), onChange(dropdown, value), run for every pick, the choice
-- it already had included. SetValue does not call it.
function Kit.dropdown(parent, opts)
  opts = opts or {}
  local d = Kit.pickBox(parent, { width = opts.width, onClick = toggle })
  d.opts, d.items, d.value = opts, opts.items or {}, opts.value
  for name, fn in pairs(methods) do d[name] = fn end
  d.SetLabel, d.SetOpen = nil, nil -- its words are the choice's
  d.menu = Kit.menu({
    empty = opts.empty,
    onPick = function(item)
      d:SetValue(item.value)
      if opts.onChange then opts.onChange(d, item.value) end
    end,
    onClose = function() d:Refresh() end,
  })
  d.onHidden = function() d:Close() end
  Kit.refreshOnShow(d)
  d:Refresh()
  return d
end
