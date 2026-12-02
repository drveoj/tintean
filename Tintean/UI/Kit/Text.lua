-- Kit.text (docs/reviews/2026-12-01-addon-ui-review.md, "The rebuild"): a line, or a wrapped block, that has a size of
-- its own. Widths are measured by the game, never guessed from the letters; one it can't measure yet counts as nothing.
-- Every kit widget is the frame itself, so Show, Hide and SetPoint are the game's and Kit.pool can hold it. The words
-- it is given are already safe to show (UI.esc).
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local function measured(v) return type(v) == "number" and v > 0 and math.ceil(v) or 0 end

-- The width a font string's words take, and their height, in whole pixels.
function Kit.width(fs) return measured(fs:GetStringWidth()) end
function Kit.height(fs) return measured(fs:GetStringHeight()) end

-- Gives a widget the width it worked out, unless its owner has since given it another (SetWidth, or anchors on both
-- sides): that one stays. Returns the width the widget is to be drawn at, and whether it is the owner's.
function Kit.ownWidth(widget, w)
  local has = widget:GetWidth()
  -- within half a pixel: the game may answer a little off what it was given, at some UI scales
  if widget.setWidth and has and math.abs(has - widget.setWidth) >= .5 then return has, true end
  widget.setWidth = w
  widget:SetWidth(w)
  return w, false
end

-- Text set while a widget can't be seen is drawn blank and may not measure, so each one is made again when it is shown.
-- A widget with its own OnShow is not for this.
function Kit.refreshOnShow(widget)
  ns.setScript(widget, "OnShow", "show widget", function(self) self:Refresh() end)
end

local function setText(self, text)
  self.text = text or ""
  self:Refresh()
end

local function refresh(self)
  local fs, wrap = self.fs, self.opts.width
  -- a block's lines are measured against the width its words have, so that comes first
  if wrap then fs:SetWidth((Kit.ownWidth(self, wrap))) end
  fs:SetText(self.text)
  if not wrap then Kit.ownWidth(self, Kit.width(fs)) end
  self:SetHeight(math.max(Kit.height(fs), self.size))
end

-- opts: text, size (14), color (body), font ("display"), align ("LEFT", "CENTER" or "RIGHT"), width (wraps to it;
-- without one the widget is as wide as its words). The words hang from the side `align` names, by an anchor, so they
-- stay centred in whatever width the widget is given.
function Kit.text(parent, opts)
  opts = opts or {}
  local t = CreateFrame("Frame", nil, parent)
  t.opts, t.size = opts, opts.size or 14
  t.fs = Frame.text(t, t.size, opts.color or C.body, opts.font)
  local align = opts.align or "LEFT"
  t.fs:SetJustifyH(align)
  t.fs:SetWordWrap(opts.width ~= nil)
  if opts.width then
    t.fs:SetPoint("TOPLEFT", t, "TOPLEFT", 0, 0)
    t.fs:SetPoint("TOPRIGHT", t, "TOPRIGHT", 0, 0)
  else
    t.fs:SetPoint(align, t, align, 0, 0)
  end
  t.SetLabel, t.Refresh = setText, refresh
  Kit.refreshOnShow(t)
  t:SetLabel(opts.text)
  return t
end
