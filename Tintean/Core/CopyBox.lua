-- A small window holding text already selected, since chat text can't be copied
-- and the game can't write to the clipboard (docs/mockups/addon/Slash.html). ns.CopyBox.show(title, text).
-- It is drawn on the UI kit, which loads after this file and is looked for only when the window is asked for. It is
-- also what a failure is reported with, so if the kit's window can't be made or filled (a UI file that didn't load,
-- or a fault in one), a bare box made here from the game's own widgets takes its place.
-- Either is made on first use, never at load. Their scripts are boundaries (ns.setScript).
local _, ns = ...
ns = ns or {}

local CopyBox = {}
ns.CopyBox = CopyBox

CopyBox.NAME = "TinteanCopyBox"
CopyBox.PLAIN_NAME = "TinteanPlainCopyBox"
CopyBox.HINT = "Press Ctrl+C to copy (Cmd+C on a Mac), then paste it into your bug report."

CopyBox.W = 420
local BAR_H, PAD_X, PAD_TOP, PAD_BOTTOM, GAP, BUTTON_H = 38, 16, 14, 16, 18, 26
local WIDE = CopyBox.W - 2 * PAD_X
local SIZE, FIELD_MIN = 12, 60

---------------------------------------------------------------------------------------------- the kit's window

-- The window's frame and what is in it. Its height is set each time it is filled.
local function buildWindow()
  local UI = ns.UI
  local Frame, Kit, C = UI.Frame, UI.Kit, UI.COLORS
  local f
  f = Kit.window({
    name = CopyBox.NAME, width = CopyBox.W, height = Frame.H, header = BAR_H, band = 0, footer = 0,
    over = true, -- Escape closes it before the Tinteán window
    loadPlace = function() end, savePlace = function() end,
    hide = function() f:Hide() end,
  })
  f:SetFrameStrata("DIALOG")

  local bar = Frame.fill(f, C.surface, "BORDER")
  bar:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
  bar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
  bar:SetHeight(BAR_H - 1)
  local rule = Frame.fill(f, C.line, "ARTWORK")
  rule:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -BAR_H)
  rule:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -BAR_H)
  rule:SetHeight(1)
  local mark = Frame.text(f, 14, C.body, "display")
  mark:SetPoint("LEFT", f, "TOPLEFT", 14, -BAR_H / 2)
  mark:SetText(UI.TEXT.wordmark)
  f.title = Frame.text(f, 13, C.muted)
  f.title:SetPoint("LEFT", mark, "RIGHT", 10, 0)
  local x = Frame.closeButton(f, function() f:Hide() end)
  x:SetPoint("RIGHT", f, "TOPRIGHT", -5, -BAR_H / 2)

  f.hint = Kit.text(f, { size = 13, width = WIDE })
  f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_X, -(BAR_H + PAD_TOP))
  f.field = Kit.copyField(f, { multi = true, width = WIDE, height = FIELD_MIN, size = SIZE,
    onEscape = function() f:Hide() end }) -- and the field lets go of the keyboard
  f.field:SetPoint("TOPLEFT", f.hint, "BOTTOMLEFT", 0, -GAP)
  f.edit = f.field.edit
  f.close = Kit.button(f, { text = UI.TEXT.close, height = BUTTON_H, size = SIZE, onClick = function() f:Hide() end })
  f.close:SetPoint("TOPLEFT", f.field, "BOTTOMLEFT", 0, -GAP)
  -- never seen: it tells how tall the words are at the width the box wraps them to
  f.ruler = Frame.text(f, SIZE, C.ink)
  f.ruler:SetPoint("TOPLEFT", f.field, "TOPLEFT", 0, 0)
  f.ruler:SetWordWrap(true)
  f.ruler:SetAlpha(0)
  return f
end

-- As tall as its words, up to what the screen has room for; past that the words scroll in their box.
local function fit(f, text)
  local UI = ns.UI
  local Kit = UI.Kit
  f.ruler:SetWidth(f.edit:GetWidth())
  f.ruler:SetText(text)
  local lines = select(2, text:gsub("\n", "")) + 1
  -- never less than its own lines, should the game not have measured it; a line to spare, so no bar for a pixel
  local wanted = Kit.Field.heightFor(math.max(Kit.height(f.ruler), lines * SIZE) + SIZE)
  local chrome = BAR_H + PAD_TOP + f.hint:GetHeight() + GAP + GAP + BUTTON_H + PAD_BOTTOM
  local screen = UIParent:GetHeight()
  local most = screen and screen > 0 and screen * Kit.Window.SCREEN or UI.Frame.H
  local h = math.max(math.min(wanted, math.floor(most - chrome)), FIELD_MIN)
  f.field:SetHeight(h)
  f.opts.height = chrome + h
  f:SetHeight(chrome + h)
  f:Fit() -- smaller still only on a screen too short for the least it can be
end

local function showWindow(title, text)
  CopyBox.window = CopyBox.window or buildWindow()
  local f = CopyBox.window
  f:Show() -- shown first: text is set only where it can be seen
  f.title:SetText(title)
  f.hint:SetLabel(CopyBox.HINT)
  fit(f, text)
  f.field:SetCopy(text)
  f.field:Focus() -- which selects it all
  CopyBox.frame = f
end

---------------------------------------------------------------------------------------------- the bare box

local function select_(edit, text)
  edit:SetText(text)
  edit:HighlightText()
end

local function buildPlain()
  local f = CreateFrame("Frame", CopyBox.PLAIN_NAME, UIParent)
  f:Hide()
  f:SetSize(CopyBox.W, 340)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  local ground = f:CreateTexture(nil, "BACKGROUND")
  ground:SetAllPoints()
  ground:SetColorTexture(0, 0, 0, .95)

  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.title:SetPoint("TOPLEFT", 14, -12)
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -2, -2)
  ns.setScript(close, "OnClick", "close plain box", function() f:Hide() end)
  local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  hint:SetPoint("BOTTOMLEFT", 14, 12)
  hint:SetPoint("BOTTOMRIGHT", -14, 12)
  hint:SetText(CopyBox.HINT)

  -- it only clips: all of the text is selected, seen or not
  local clip = CreateFrame("ScrollFrame", nil, f)
  clip:SetPoint("TOPLEFT", 14, -40)
  clip:SetPoint("BOTTOMRIGHT", -14, 44)
  local edit = CreateFrame("EditBox", nil, clip)
  edit:SetMultiLine(true)
  edit:SetAutoFocus(false)
  edit:SetMaxLetters(0)
  edit:SetFontObject(ChatFontNormal)
  edit:SetWidth(CopyBox.W - 28)
  clip:SetScrollChild(edit)
  -- Read-only in effect: an edit puts the text back and selects it again.
  ns.setScript(edit, "OnTextChanged", "plain box change", function(self, byUser)
    if byUser and f.text then select_(self, f.text) end
  end)
  ns.setScript(edit, "OnEscapePressed", "plain box Escape", function(self)
    self:ClearFocus()
    f:Hide()
  end)
  ns.setScript(f, "OnHide", "hide plain box", function() edit:ClearFocus() end)
  f.edit = edit
  if type(UISpecialFrames) == "table" then
    UISpecialFrames[#UISpecialFrames + 1] = CopyBox.PLAIN_NAME
  end
  return f
end

local function showPlain(title, text)
  CopyBox.plain = CopyBox.plain or buildPlain()
  local f = CopyBox.plain
  f:Show()
  f.title:SetText(title)
  f.text = text
  select_(f.edit, text)
  f.edit:SetFocus()
  CopyBox.frame = f
end

-- True when one of the two is up.
function CopyBox.show(title, text)
  title, text = tostring(title or ""), tostring(text or "")
  if ns.guard("copy window", showWindow, title, text) then return true end
  if CopyBox.window then CopyBox.window:Hide() end -- not left half filled behind the bare box
  return ns.guard("plain copy box", showPlain, title, text)
end
