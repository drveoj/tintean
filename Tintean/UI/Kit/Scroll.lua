-- Kit.scroll (docs/reviews/2026-12-01-addon-ui-review.md, "The rebuild"): a view that scrolls, with a bar measured from
-- the view and its content. The bar stays up while the content is taller than the view and is gone when it isn't.
-- The owner puts its widgets in `child`, then calls SetContentHeight after every rebuild. A list that builds only the
-- rows in view does it in this order: SetContentHeight (which may move the view back), then Offset, then rows, then
-- fills the pool.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit

local Scroll = {}
Scroll.__index = Scroll
Kit.Scroll = Scroll

-- GUTTER is the width kept at the right for the bar, always, so nothing moves when the bar comes and goes.
Scroll.STEP, Scroll.BAR_W, Scroll.GUTTER, Scroll.THUMB_MIN = 40, 4, 10, 24

-- Pure. The thumb's top (from the top of the track) and height, or nil when there is nothing to scroll (less than a
-- pixel over counts as nothing) or nothing is laid out yet.
function Scroll.thumb(view, content, offset, track)
  local range = Frame.scrollRange(view, content)
  if view <= 0 or track <= 0 or range < 1 then return nil end
  local h = math.min(math.max(track * view / content, Scroll.THUMB_MIN), track)
  return (track - h) * Frame.scrollClamp(offset, view, content) / range, h
end

-- Pure. The first and last of `count` rows, each `rowH` tall, that show in the view; last < first when none does.
function Scroll.rows(offset, view, rowH, count)
  local first = math.floor(math.max(offset, 0) / rowH) + 1
  local last = math.min(math.ceil((math.max(offset, 0) + view) / rowH), count)
  return first, last
end

function Scroll:Offset() return self.view:GetVerticalScroll() or 0 end
function Scroll:ViewHeight() return self.view:GetHeight() or 0 end

function Scroll:drawBar()
  local view = self:ViewHeight()
  local top, h = Scroll.thumb(view, self.child:GetHeight() or 0, self:Offset(), view) -- the track is as tall as the view
  if not top then return self.bar:Hide() end
  self.bar:Show()
  self.thumb:ClearAllPoints()
  self.thumb:SetPoint("TOPRIGHT", self.bar, "TOPRIGHT", 0, -top)
  self.thumb:SetSize(Scroll.BAR_W, h)
end

function Scroll:ScrollTo(offset)
  Frame.scrollTo(self.view, self.child, offset)
  self:drawBar()
end

-- Brings the place back within the content (it may have become shorter) and draws the bar.
function Scroll:Clamp() self:ScrollTo(self:Offset()) end
Scroll.Refresh = Scroll.Clamp

-- How tall what is in `child` now is. Never 0: the game takes that as no height given.
function Scroll:SetContentHeight(h)
  self.child:SetHeight(math.max(h, 1))
  self:Clamp()
end

-- opts: step (pixels a wheel notch); onView(scroll), run when the wheel or a new size changes what is in view, for a
-- list that builds only those rows. It isn't run by ScrollTo, Clamp or SetContentHeight: their caller is drawing, so
-- it calls SetContentHeight first, then reads Offset, calls rows and fills the pool.
-- child(view) makes the thing that scrolls, for one that sizes its own height (a multi-line edit box): its owner gives
-- it a width, never calls SetContentHeight, and calls Clamp when the height changes.
-- The caller sizes or anchors `frame`.
function Kit.scroll(parent, opts)
  opts = opts or {}
  local s = setmetatable({}, Scroll)
  s.frame = CreateFrame("Frame", nil, parent)
  s.view = CreateFrame("ScrollFrame", nil, s.frame)
  s.view:SetPoint("TOPLEFT", s.frame, "TOPLEFT", 0, 0)
  s.view:SetPoint("BOTTOMRIGHT", s.frame, "BOTTOMRIGHT", -Scroll.GUTTER, 0)
  if opts.child then
    s.child = opts.child(s.view)
  else
    s.child = CreateFrame("Frame", nil, s.view)
    s.child:SetSize(1, 1)
  end
  s.view:SetScrollChild(s.child)

  s.bar = CreateFrame("Frame", nil, s.frame)
  s.bar:SetPoint("TOPRIGHT", s.frame, "TOPRIGHT", 0, 0)
  s.bar:SetPoint("BOTTOMRIGHT", s.frame, "BOTTOMRIGHT", 0, 0)
  s.bar:SetWidth(Scroll.BAR_W)
  Frame.fill(s.bar, UI.COLORS.line):SetAllPoints()
  s.thumb = Frame.fill(s.bar, UI.COLORS.muted, "ARTWORK")
  s.bar:Hide()

  local function moved() if opts.onView then opts.onView(s) end end
  Frame.wheel(s.view, s.child, opts.step or Scroll.STEP, function()
    s:drawBar()
    moved()
  end)
  -- Anchored frames get their size from the layout, so the child's width and the bar follow it here.
  ns.setScript(s.view, "OnSizeChanged", "resize scroll", function(_, width)
    s.child:SetWidth(width)
    s:Clamp()
    moved()
  end)
  return s
end

return Scroll
