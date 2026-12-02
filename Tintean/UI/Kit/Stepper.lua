-- Kit.stepper: ‹ value › in one box (docs/mockups/addon/PlanEvent.html). The value is anchored from one arrow to the
-- other and centred between them, so it can't sit off centre however wide the box is; too long, it is cut.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local H, ARROW = 30, 28

-- dir -1 is the left arrow, 1 the right. Inside the box's one-pixel line, with a line of its own towards the value.
local function arrow(s, dir)
  local side, inner = dir < 0 and "LEFT" or "RIGHT", dir < 0 and "RIGHT" or "LEFT"
  local a = Kit.clickable(s, Kit.LOOKS.link.look, function() if s.onStep then s.onStep(s, dir) end end)
  a:SetSize(ARROW, H - 2)
  a:SetPoint(side, s, side, -dir, 0)
  local rule = Frame.fill(a, C.line, "ARTWORK")
  rule:SetPoint("TOP" .. inner, a, "TOP" .. inner, 0, 0)
  rule:SetPoint("BOTTOM" .. inner, a, "BOTTOM" .. inner, 0, 0)
  rule:SetWidth(1)
  for _, sign in ipairs({ 1, -1 }) do
    -- the chevron's lines sit 2.1 behind its point: so far past the middle, they are centred on it
    Frame.chevronLine(Frame.fill(a, C.moss, "ARTWORK"), a, "CENTER", dir * 2.1, 0, dir, sign)
  end
  Frame.paint(a)
  return a
end

local function setLabel(self, text)
  self.text = text or ""
  self:Refresh()
end

local function refresh(self) self.value:SetText(self.text) end

-- opts: text, width (180; the owner may anchor both sides instead), onStep(stepper, dir). The owner works out the next
-- value and gives it to SetLabel. onValue(stepper) makes the value a button too (stepper.middle).
function Kit.stepper(parent, opts)
  opts = opts or {}
  local s = CreateFrame("Frame", nil, parent)
  s:SetSize(opts.width or 180, H)
  s.onStep = opts.onStep
  Frame.faces(s)
  s.edge:SetColorTexture(Frame.color(C.lineStrong))
  s.face:SetColorTexture(Frame.color(C.ground))
  s.back, s.forward = arrow(s, -1), arrow(s, 1)
  s.value = Frame.text(s, 14, C.title)
  s.value:SetPoint("LEFT", s.back, "RIGHT", 4, 0)
  s.value:SetPoint("RIGHT", s.forward, "LEFT", -4, 0)
  s.value:SetJustifyH("CENTER")
  s.value:SetWordWrap(false)
  if opts.onValue then
    s.middle = Kit.clickable(s, Kit.LOOKS.link.look, function() opts.onValue(s) end)
    s.middle:SetPoint("TOPLEFT", s.back, "TOPRIGHT", 0, 0)
    s.middle:SetPoint("BOTTOMRIGHT", s.forward, "BOTTOMLEFT", 0, 0)
    Frame.paint(s.middle)
  end
  s.SetLabel, s.Refresh = setLabel, refresh
  Kit.refreshOnShow(s)
  s:SetLabel(opts.text)
  return s
end
