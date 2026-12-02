-- Kit.chip: one of a few choices, a small button that is chosen or not. Chosen is the sea face with the gold underline.
-- The owner decides what a click chooses, then calls SetChosen on each chip of the row (in a pool, on every Get).
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local CHOSEN = { bg = C.sea, edge = C.sea, chosen = true }

local function setChosen(self, on)
  self.chosen = on == true
  self.look = self.chosen and CHOSEN or Kit.LOOKS.ghost.look
  self.label:SetTextColor(Frame.color(self.chosen and C.title or C.ink))
  Frame.paint(self)
end

-- opts: Kit.button's (26 tall, 12 pt, 11 a side unless given; `kind` is not read), and chosen
function Kit.chip(parent, opts)
  local o = { size = 12, height = 26, pad = 11 }
  for k, v in pairs(opts or {}) do o[k] = v end
  o.kind = "ghost"
  local b = Kit.button(parent, o)
  Frame.underline(b)
  b.SetChosen = setChosen
  b:SetChosen(o.chosen)
  return b
end
