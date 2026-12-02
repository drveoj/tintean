-- What the writing sheets share (docs/mockups/addon/PlanEvent.html and WriteBulletin.html; Copy and paste uses it
-- too): Kit.form, a sheet with a column of rows that scrolls and a foot bar that doesn't (the sheet's main button,
-- Cancel where there is one, and the line that says why it wasn't sent); Kit.block, a row with its label above; Kit.chips, a wrapping row of chips; and Kit.painting, a
-- framed picture of a place.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local Form = {}
Kit.Form = Form

Form.TOP, Form.GAP, Form.LABEL_H = 14, 12, 18
local CHIP_H, CHIP_GAP = 26, 6
local ERROR_W, LONE_ERROR_W = 380, 560 -- the foot bar's room beside the two buttons, or beside one

---------------------------------------------------------------------------------------------- the rows

local function hold(block, widget, height, y)
  widget:SetPoint("TOPLEFT", block, "TOPLEFT", 0, -(Form.LABEL_H + (y or 0)))
  block:Tall(height)
  return widget
end

local function tall(block, height)
  block.rowH = Form.LABEL_H + height
  block:SetHeight(block.rowH)
end

-- A frame `width` wide with `label` above what it holds. block:Hold(widget, height) puts the widget under the label
-- (its width is the owner's) and makes the block that tall; block:Tall(height) when what it holds changes height.
-- block.label is a Kit.text.
function Kit.block(parent, width, label)
  local b = CreateFrame("Frame", nil, parent)
  b.Hold, b.Tall = hold, tall
  b:SetWidth(width)
  b.label = Kit.text(b, { text = label, size = 12, color = C.muted })
  b.label:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
  b:Tall(0)
  return b
end

-- Lays the chips out, wrapping within the row's width, and answers the height they take.
local function setChoices(self, choices, chosen)
  local x, y, used = 0, 0, 0
  self.pool:Begin()
  for i, choice in ipairs(choices) do
    local chip = self.pool:Get(i)
    chip.key = choice[1]
    chip:SetLabel(choice[2])
    chip:SetChosen(choice[1] == chosen)
    local w = chip:GetWidth() or 0
    if x > 0 and x + w > self.width then x, y = 0, y + CHIP_H + CHIP_GAP end
    chip:ClearAllPoints()
    chip:SetPoint("TOPLEFT", self, "TOPLEFT", x, -y)
    used = math.max(used, x + w)
    x = x + w + CHIP_GAP
  end
  self.used = used -- the widest line, for an owner that places the row by its right
  self.pool:End()
  self:SetHeight(y + CHIP_H)
  return y + CHIP_H
end

-- One of a few choices. opts: width, onPick(key). row:SetChoices({ { key, label } }, chosenKey) draws them; the labels
-- are already safe to show.
function Kit.chips(parent, opts)
  local row = CreateFrame("Frame", nil, parent)
  row.width = opts.width
  row:SetSize(opts.width, CHIP_H)
  row.pool = Kit.pool(function()
    return Kit.chip(row, { onClick = function(chip) opts.onPick(chip.key) end })
  end)
  row.SetChoices = setChoices
  return row
end

-- A Kit.field that tells `onType(value)` what the person types or pastes, and nothing the form writes into it, so a
-- form's model is never overwritten by what a box held before. opts are Kit.field's (onChange is taken).
function Kit.typedField(parent, opts, onType)
  opts.onChange = function(field, byUser)
    if byUser then onType(field:Value()) end
  end
  return Kit.field(parent, opts)
end

-- A place's painting `size` across in a one-pixel line; the campfire for no place. SetArt(key).
function Kit.painting(parent, size)
  local p = Kit.picture(parent, size, size, UI.Art.PLACES, UI.Art.place)
  p:SetArt(nil)
  return p
end

---------------------------------------------------------------------------------------------- the sheet

local methods = {}

-- A row at the foot of the column. A row is shown or hidden with its own SetShown, then Layout places those shown. Its
-- height is row.rowH, else the frame's.
function methods:Add(row)
  row:Show()
  self.rows[#self.rows + 1] = row
  return row
end

function methods:Layout()
  local y = 0
  for _, row in ipairs(self.rows) do
    if row:IsShown() then
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", self.body, "TOPLEFT", 0, -y)
      y = y + (row.rowH or row:GetHeight() or 0) + Form.GAP
    end
  end
  self.body:SetHeight(math.max(y, 1))
  self.sheet.scroll:SetContentHeight(Form.TOP + y)
end

-- The line beside the buttons; nil for none. `color` is for one that isn't a refusal.
function methods:SetError(why, color)
  self.error.fs:SetTextColor(Frame.color(color or C.flame))
  self.error:SetShown(why ~= nil)
  self.error:SetLabel(why or "")
end

-- The sheet's draw boundary (decisions.md, M41.2): `draw` fills and lays out. One that fails leaves the two lines that
-- say so, with no rows and no main button; the next whole one brings them back.
function methods:Draw(draw)
  local ok = Kit.guardDraw(self.where, self.body, self.failed, draw)
  self.primary:SetShown(ok)
  if not ok then
    self:SetError(nil)
    self.sheet.scroll:ScrollTo(0)
    self.sheet.scroll:SetContentHeight(Form.TOP + 60)
  end
  return ok
end

-- Shows the sheet, scrolled to the top, with `head` as Kit.window's sheet takes it.
function methods:Open(head)
  self.sheet:Open(head)
  self.sheet.scroll:ScrollTo(0)
end

local function buildFoot(form, opts)
  local foot = form.sheet.foot
  form.primary = Kit.button(foot, { kind = "primary", onClick = opts.submit })
  form.primary:SetPoint("LEFT", foot, "LEFT", Frame.PAD, 0)
  local last = form.primary
  if opts.cancelText then
    form.cancel = Kit.button(foot, { text = opts.cancelText, onClick = opts.discard })
    form.cancel:SetPoint("LEFT", form.primary, "RIGHT", 8, 0)
    last = form.cancel
  end
  form.error = Kit.text(foot, { size = 13, color = C.flame, width = form.cancel and ERROR_W or LONE_ERROR_W })
  form.error:SetPoint("LEFT", last, "RIGHT", 16, 0)
  form:SetError(nil)
end

-- A writing sheet over the window. opts: where (the draw's name in the error log), width (the column's), cancelText
-- (none: no second button), close (Back and Escape: it must call form.sheet:Close()), submit and discard (the two
-- buttons). The owner makes its rows on form.body, adds them in order, names the main button with form.primary:SetLabel, and calls Draw.
function Kit.form(window, opts)
  local form = { rows = {}, where = opts.where, width = opts.width }
  for name, fn in pairs(methods) do form[name] = fn end
  form.sheet = window:Sheet({ close = opts.close, foot = true })
  local child = form.sheet.scroll.child
  form.body = CreateFrame("Frame", nil, child)
  form.body:SetPoint("TOPLEFT", child, "TOPLEFT", Frame.PAD, -Form.TOP)
  form.body:SetSize(opts.width, 1)
  form.failed = Kit.failLines(child, opts.width, Frame.PAD, Form.TOP)
  buildFoot(form, opts)
  return form
end

return Form
