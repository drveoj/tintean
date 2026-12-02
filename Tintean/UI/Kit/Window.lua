-- Kit.window (docs/reviews/2026-12-01-addon-ui-review.md, "The rebuild" and findings 3, 8 and 10; the mockups in
-- docs/mockups/addon/): our own window, drawn at its design size (or the owner's `size` of it) and made smaller only
-- when the screen is short, which keeps its place, with a band for one sheet at a time and, for a sheet that asks, a bar at its foot for its actions.
-- Chrome never scrolls: only a sheet's body does, in a Kit.scroll. The owner paints the rest (header, tabs, status
-- line).
--
-- Escape closes the innermost thing: a list, then a sheet, then the window. A field with the keyboard gets Escape
-- itself, from the game, and the window never hears of it. No keyboard is ever enabled here, so no key is taken from
-- the player. The game's Escape hides every shown frame named in UISpecialFrames (CloseSpecialWindows), so the one
-- named there is not the window but an empty frame that stands for it: when the game hides that, we close one thing
-- and show it again. Escape is not the only thing that does so: the game's menus and panels, its loading screens,
-- death and Alt+Z close special windows too. So a sheet's close can come at any time, and must not lose what was
-- typed.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local Window = {}
Kit.Window = Window

Window.SCREEN = .94    -- the share of the screen's height the window may take
Window.ACTIONS_H = 52  -- a sheet's bar of actions: a 32 px button, 10 above and below
local SHEET_LEVEL = 30 -- above the tab under it
Window.BAR_INSET = 2   -- a sheet's or a list's scroll bar, in from the window's edge

-- Pure. The scale for a window `height` tall on a screen `screen` tall: `size` (1 without one), or less when it
-- wouldn't fit.
function Window.fit(screen, height, size)
  size = size or 1
  if type(screen) ~= "number" or screen <= 0 then return size end
  return math.min(size, screen * Window.SCREEN / height)
end

local methods = {}

-- The saved place is an offset in the screen's units, so it holds whatever the scale; SetPoint takes the window's own.
function methods:Place()
  local pos, s = self.opts.loadPlace(), self.fitted or 1
  self:ClearAllPoints()
  if pos then self:SetPoint(pos.point, UIParent, pos.point, pos.x / s, pos.y / s)
  else self:SetPoint("CENTER", UIParent, "CENTER", 0, 0) end
end

-- After a drag: the window's centre against the screen's, saved as an offset from the middle.
local function savePlace(f)
  local x, y = f:GetCenter()
  local ux, uy = UIParent:GetCenter()
  local s = f.fitted or 1
  if type(x) == "number" and type(ux) == "number" then f.opts.savePlace("CENTER", x * s - ux, y * s - uy) end
end

-- Makes the window the size the screen has room for. Nothing moves while the size stays.
function methods:Fit()
  local s = Window.fit(UIParent:GetHeight(), self.opts.height, self.opts.size and self.opts.size())
  if s == self.fitted then return end
  self.fitted = s
  self:SetScale(s)
  self:Place()
end

-- The list that is open over the window (a menu or a dropdown), as the function that closes it; nil for none. One at a
-- time: the one before is closed. A list that closes itself calls SetList(nil) once it has.
function methods:SetList(close)
  local old = self.list
  self.list = close
  if old and old ~= close then old() end
end

-- Window.over is the window that is up over the others (opts.over). The game hides every stand-in at one press, in
-- the order they were named, so the others stay out of it until a moment after that one has gone, whichever comes
-- first.
local function lift(f)
  if Window.over ~= f or f:IsShown() then return end
  C_Timer.After(0, ns.guarded("Escape over", function()
    if Window.over == f and not f:IsShown() then Window.over = nil end
  end))
end

-- One press of Escape. A sheet that is still open after being asked to close does not hold the window open.
function methods:Escape()
  local sheet = self.sheet
  if self.list then
    self:SetList(nil)
  elseif sheet and not sheet.escaped then
    sheet.escaped = true
    sheet.close()
  else
    self.opts.hide()
    lift(self) -- one hidden while the interface is gets no OnHide
  end
end

-------------------------------------------------------------------------------------------- the band and the sheets

-- The band stands where the tab strip is: "‹ Back", the title with the gold rule under it, and a count at the right.
-- No `back` in the sheet's head: no Back.
local function drawBand(f)
  local b, o = f.band, f.opts
  local head = f.sheet and f.sheet.head
  local on, left = head ~= nil, head and head.back and 96 or 16
  b.back:SetShown(on and head.back == true)
  -- shown first: text given to one that can't be seen may stay blank
  b.title:SetShown(on)
  b.count:SetShown(on)
  b.rule:SetShown(on)
  b.label:SetText(head and head.backLabel or "")
  b.title:SetText(head and head.title or "")
  b.count:SetText(head and head.count or "")
  b.title:ClearAllPoints()
  b.title:SetPoint("LEFT", f, "TOPLEFT", left, -(o.header + 1 + o.band / 2))
  local w = Kit.width(b.title)
  b.rule:ClearAllPoints()
  b.rule:SetPoint("BOTTOMLEFT", f, "TOPLEFT", left, -(o.header + o.band))
  b.rule:SetWidth(w > 0 and w or 40)
end

local function buildBand(f)
  local o = f.opts
  local top = -(o.header + 1)
  local back = Frame.button(f, 76, o.band, function() if f.sheet and f.sheet.head.back then f.sheet.close() end end)
  back:SetPoint("TOPLEFT", f, "TOPLEFT", 8, top)
  local label = Frame.text(back, 13, C.moss)
  label:SetPoint("LEFT", 14, 0)
  back.label = label
  Frame.chevron(back, C.moss, "LEFT", 6, 0, -1)
  local title = Frame.text(f, 16, C.title, "display")
  local count = Frame.text(f, 12, C.muted)
  count:SetPoint("RIGHT", f, "TOPRIGHT", -16, top - o.band / 2)
  local rule = Frame.fill(f, C.gold, "OVERLAY")
  rule:SetHeight(2)
  f.band = { back = back, label = label, title = title, count = count, rule = rule }
  drawBand(f)
end

local function changed(f)
  if f.opts.onSheet then f.opts.onSheet() end
  drawBand(f)
end

-- Opens the sheet with `head` = { title, count, backLabel, back (true: it has a Back) }, or draws its band again. The
-- sheet that was open is closed first: there is one at a time. One that stays (an event's page) is only covered, and
-- is there again once what covered it closes.
local function openSheet(sheet, head)
  local f = sheet.window
  local old = f.sheet
  -- what a new sheet covers isn't hidden, so a field there would keep the keyboard
  if old ~= sheet then Kit.blurField() end
  if old and old ~= sheet and not old.stays then
    old.close()
    old:Close() -- gone even if its owner kept it
  end
  old = f.sheet -- the one under it may be back
  if old and old ~= sheet and old.stays then
    f.under = old
    old.frame:Hide()
  end
  if f.under == sheet then f.under = nil end
  f.sheet, sheet.head, sheet.escaped = sheet, head, false
  sheet.frame:Show()
  changed(f)
end

-- Takes the sheet away; the band goes with it if it is this one's. The owner's `close` calls this.
local function closeSheet(sheet)
  local f = sheet.window
  sheet.escaped = false
  sheet.frame:Hide()
  if f.under == sheet then f.under = nil end
  if f.sheet ~= sheet then return end
  f.sheet, f.under = f.under, nil
  if f.sheet then
    f.sheet.escaped = false
    f.sheet.frame:Show()
  end
  changed(f)
end

-- Closes the sheet that is open and any under it, as Back on each would. One its owner keeps open stays.
function methods:CloseSheets()
  while self.sheet do
    local sheet = self.sheet
    sheet.close()
    if self.sheet == sheet then return end
  end
end

-- A sheet's body, made once and hidden: it covers the tab under it, between the band and the status line. opts: close
-- (what Back and Escape run; it must call sheet:Close()), foot (true: a bar for the sheet's actions that doesn't
-- scroll), stays (true: another sheet covers it and doesn't close it). The owner draws into `scroll.child`, says how
-- tall that came out with scroll:SetContentHeight, and puts its actions in `foot`.
function methods:Sheet(opts)
  local o = self.opts
  local sheet = { window = self, close = opts.close, stays = opts.stays, Open = openSheet, Close = closeSheet }
  local root = CreateFrame("Frame", nil, self)
  root:SetPoint("TOPLEFT", self, "TOPLEFT", 1, -(o.header + o.band + 6))
  root:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -1, o.footer + 2)
  root:SetFrameLevel(SHEET_LEVEL)
  root:EnableMouse(true) -- nothing under it takes a click
  Frame.fill(root, C.ground, "BACKGROUND"):SetAllPoints()
  sheet.frame = root

  local scroll = Kit.scroll(root)
  scroll.frame:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
  scroll.frame:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -Window.BAR_INSET, opts.foot and Window.ACTIONS_H or 0)
  scroll.child:SetSize(o.width - 2 - Window.BAR_INSET - Kit.Scroll.GUTTER, 400) -- until it is laid out
  sheet.scroll = scroll

  if opts.foot then
    local foot = CreateFrame("Frame", nil, root)
    foot:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", 0, 0)
    foot:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)
    foot:SetHeight(Window.ACTIONS_H)
    Frame.fill(foot, C.surface, "BACKGROUND"):SetAllPoints()
    Frame.topRule(foot, "BORDER")
    sheet.foot = foot
  end
  root:Hide()
  return sheet
end

-------------------------------------------------------------------------------------------- the window

-- One line round our own ground, the dark outer line, and the gold rule turned at each corner: an angle, no dot.
local function dress(f)
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
  f:SetBackdropColor(Frame.color(C.ground))
  f:SetBackdropBorderColor(Frame.color(C.lineStrong))
  Frame.outerLine(f)
  local gold = { C.gold[1], C.gold[2], C.gold[3], .85 }
  for _, c in ipairs({ { "TOPLEFT", 1, -1 }, { "TOPRIGHT", -1, -1 }, { "BOTTOMLEFT", 1, 1 }, { "BOTTOMRIGHT", -1, 1 } }) do
    for _, size in ipairs({ { 14, 1 }, { 1, 14 } }) do
      local line = Frame.fill(f, gold, "OVERLAY")
      line:SetSize(size[1], size[2])
      line:SetPoint(c[1], f, c[1], 3 * c[2], 3 * c[3])
    end
  end
end

-- The empty frame the game hides in the window's place when it closes special windows. It has no parent, so that only
-- being hidden itself reaches it, not the interface being hidden round it (Alt+Z closes special windows first, as a
-- step of its own). It is shown again a moment later, so that one press, or one such moment, closes one thing.
local function standIn(f)
  local esc = CreateFrame("Frame", f.opts.name .. "Escape")
  esc:Hide()
  ns.setScript(esc, "OnHide", "Escape", function()
    if not f:IsShown() then return end -- the window shut, and took this with it
    C_Timer.After(0, ns.guarded("Escape again", function() if f:IsShown() then esc:Show() end end))
    if Window.over and Window.over ~= f then return end -- this press is that one's
    f:Escape()
  end)
  if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, f.opts.name .. "Escape") end
  return esc
end

-- opts: name; width and height (the design size); header, band and footer (the heights of the painted header, the tab
-- strip a sheet's band stands in, and the line at the foot); size() (the scale asked for; 1 without it); loadPlace() and savePlace(point, x, y); hide() (shuts the
-- window); onShow(), onHide(), onSheet() (a sheet opened, changed or closed); over (true: while it is up, a press of
-- Escape is its alone). Made hidden.
function Kit.window(opts)
  local f = CreateFrame("Frame", opts.name, UIParent, "BackdropTemplate")
  f.opts = opts
  f.kitWindow = true -- a list opened inside looks up the frames for this
  for name, fn in pairs(methods) do f[name] = fn end
  f:SetSize(opts.width, opts.height)
  f:SetFrameStrata("HIGH")
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  ns.setScript(f, "OnDragStart", "drag window", function(self) self:StartMoving() end)
  ns.setScript(f, "OnDragStop", "drop window", function(self)
    self:StopMovingOrSizing()
    savePlace(self)
  end)
  f.escape = standIn(f)
  ns.setScript(f, "OnShow", "show window", function()
    f.escape:Show()
    if opts.over then Window.over = f end
    if opts.onShow then opts.onShow() end
  end)
  ns.setScript(f, "OnHide", "hide window", function()
    -- still "shown" when it is the whole interface that was hidden
    if not f:IsShown() then f.escape:Hide() end
    lift(f)
    f:SetList(nil)
    if opts.onHide then opts.onHide() end
  end)
  -- the screen's size or the interface's scale changed (both in the game's own API documentation)
  f:RegisterEvent("UI_SCALE_CHANGED")
  f:RegisterEvent("DISPLAY_SIZE_CHANGED")
  ns.onEvent(f, "Window", function() f:Fit() end)
  dress(f)
  f:Fit()
  f:Hide()
  buildBand(f)
  return f
end
