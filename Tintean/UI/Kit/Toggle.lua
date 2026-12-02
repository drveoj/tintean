-- Kit.toggle: a box and its sentence (docs/mockups/addon/WriteBulletin.html, as Settings draws them). The whole row
-- takes the click and has the wash of a link when lit or pressed. A list that goes beside it is the owner's.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local ROW_H, BOX, GAP, ROOM = 34, 16, 12, 8 -- ROOM: above and below a sentence that wraps, together and after it
local LEFT = BOX + GAP -- where the sentence starts

local function setOn(self, on)
  self.on = on == true
  local box = self.box
  box.edge:SetColorTexture(Frame.color(self.on and C.sea or C.lineStrong))
  box.face:SetColorTexture(Frame.color(self.on and C.sea or C.ground))
  if self.on then box.tick:Show() else box.tick:Hide() end
end

local function setLabel(self, text)
  self.text = text or ""
  self:Refresh()
end

local function refresh(self)
  local wrap = self.opts.width
  if wrap then self.label:SetWidth(math.max(Kit.ownWidth(self, wrap) - LEFT - ROOM, 1)) end
  self.label:SetText(self.text)
  if not wrap then Kit.ownWidth(self, LEFT + Kit.width(self.label) + ROOM) end
  self:SetHeight(math.max(ROW_H, Kit.height(self.label) + 2 * ROOM))
  Frame.paint(self)
end

local function flip(self)
  self:SetOn(not self.on)
  if self.opts.onChange then self.opts.onChange(self, self.on) end
end

-- opts: text, on, width (the sentence wraps within it; else the row is as wide as the sentence), onChange(toggle, on),
-- which a click calls after the box has changed; SetOn does not call it.
function Kit.toggle(parent, opts)
  opts = opts or {}
  local b = Kit.clickable(parent, Kit.LOOKS.link.look, flip)
  b.opts = opts
  local box = CreateFrame("Frame", nil, b)
  box:SetSize(BOX, BOX)
  box:SetPoint("LEFT", b, "LEFT", 0, 0)
  Frame.faces(box)
  box.tick = box:CreateTexture(nil, "OVERLAY") -- our own gold tick from ui.tga, a little over the box
  Frame.sprite(box.tick, "check", C.gold)
  box.tick:SetSize(20, 20)
  box.tick:SetPoint("CENTER", box, "CENTER", 0, 0)
  b.box = box
  b.label = Frame.text(b, 14, C.title)
  b.label:SetWordWrap(opts.width ~= nil)
  b.anchor = { "LEFT", LEFT, 0 }
  b.SetOn, b.SetLabel, b.Refresh = setOn, setLabel, refresh
  Kit.refreshOnShow(b)
  b:SetOn(opts.on)
  b:SetLabel(opts.text)
  return b
end
