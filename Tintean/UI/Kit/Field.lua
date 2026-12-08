-- Kit.field (docs/reviews/2026-12-01-addon-ui-review.md, findings 4, 10 and 12; docs/mockups/addon/PlanEvent.html and
-- WriteBulletin.html): a box that takes the click, with the edit box inset in it. One line, digits only, or several lines
-- in a box of fixed height that scrolls inside itself. The focused one has the gold edge.
-- The game sizes a multi-line EditBox to its own lines, so it is a Kit.scroll's child: it is given a width, never a
-- height that is relied on. Text set while a field can't be seen is drawn blank, so it is set again when it is shown.
-- Escape while a field has the keyboard goes to the field alone, so it can't also close the window.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

local Field = {}
Kit.Field = Field

local LINE_H, MULTI_H, PAD_X, PAD_Y = 30, 72, 10, 6

-- Pure. Where a view `view` tall, scrolled to `offset`, has to be for the cursor (its top from the top of the text, `h`
-- tall) to be in it. A cursor taller than the view shows its top. Unchanged while nothing is laid out.
function Field.reveal(offset, view, top, h)
  if view <= 0 then return offset end
  if top < offset then return top end
  if top + h > offset + view then return math.min(top + h - view, top) end
  return offset
end

-- Pure. The field after `current` in `list` (before it when `back`), going round, passing over those `usable` refuses.
-- nil when there is no other to go to.
function Field.nextInOrder(list, current, back, usable)
  local at
  for i, f in ipairs(list) do
    if f == current then at = i end
  end
  if not at then return nil end
  for step = 1, #list - 1 do
    local f = list[(at - 1 + (back and -step or step)) % #list + 1]
    if usable(f) then return f end
  end
  return nil
end

-- Pure. How tall a multi-line field is for its text to be `textH` tall with nothing to scroll.
function Field.heightFor(textH) return textH + 2 * PAD_Y end

local function visible(f) return f:IsVisible() end

-- Tab and Shift-Tab walk these fields in this order; hidden ones are passed over. A form calls it again when it changes
-- which fields it has. A widget with a field inside it (Kit.combobox) names that as its `tabStop`.
function Kit.tabOrder(widgets)
  local fields = {}
  for i, w in ipairs(widgets) do fields[i] = w.tabStop or w end
  for _, f in ipairs(fields) do f.order = fields end
end

local focused -- the kit field that has the keyboard

-- Takes the keyboard from whichever kit field has it.
function Kit.blurField()
  if focused then focused:Blur() end
end

-- Shown first, then given its words each time, so that they are never ones set while it couldn't be seen.
local function drawHint(f)
  if f:Value() ~= "" then return f.hint:Hide() end
  f.hint:Show()
  f.hint:SetText(f.opts.placeholder or "")
end

local function drawEdge(f) f.edge:SetColorTexture(Frame.color(f.focused and C.gold or C.lineStrong)) end

local function showCursor(f)
  local s = f.scroll
  if f.cursorTop then
    s:ScrollTo(Field.reveal(s:Offset(), s:ViewHeight(), f.cursorTop, f.cursorH))
  else
    s:Clamp()
  end
end

local methods = {}

function methods:Value() return self.edit:GetText() or "" end

-- The number in a numeric field; nil while it is empty (the game's GetNumber says 0).
function methods:Number() return tonumber(self:Value()) end

-- How many letters are in it, as the limits count them: characters, not bytes.
function methods:Letters() return ns.Text.letters(self:Value()) end

-- Fills the field, the start of the text in view. For filling a form: a redraw calls Refresh, which leaves the
-- person's place alone.
function methods:SetValue(value)
  self.cursorTop = nil
  self.edit:SetText(value or "")
  self.edit:SetCursorPosition(0)
  drawHint(self)
  if self.scroll then self.scroll:ScrollTo(0) end
end

-- Not while it can't be seen: OnHide has already run, so nothing would take the keyboard back.
function methods:Focus()
  if self:IsVisible() then self.edit:SetFocus() end
end

function methods:Blur() self.edit:ClearFocus() end

-- Draws the text and the placeholder again, the cursor and the view where they were. The one being typed in has its
-- text drawn already, and is not given it again.
function methods:Refresh()
  if not self.focused then
    local at = self.edit:GetCursorPosition()
    self.edit:SetText(self:Value())
    self.edit:SetCursorPosition(at)
  end
  drawHint(self)
end

-- The scripts of the edit box. onChange runs for every change the game reports, SetValue's included (byUser false).
local function wire(f)
  local edit, opts = f.edit, f.opts
  local function on(script, where, fn) ns.setScript(edit, script, where, fn) end
  -- AltGr is Ctrl+Alt to Windows, so AltGr+A (á) is also the game's Ctrl+A: it selects everything and the á replaces
  -- it. What was there is held at the key press and put back.
  local held
  local function altGr() return IsControlKeyDown() and IsAltKeyDown() end
  on("OnKeyDown", "field key", function(_, key)
    held = key == "A" and altGr() and { text = f:Value(), at = edit:GetCursorPosition() } or nil
  end)
  on("OnTextChanged", "field change", function(_, byUser)
    local was = held
    held = nil
    if was and byUser == true and was.text ~= "" and altGr() and ns.Text.letters(f:Value()) == 1 then
      local typed = f:Value()
      edit:SetText(was.text:sub(1, was.at) .. typed .. was.text:sub(was.at + 1))
      edit:SetCursorPosition(was.at + #typed)
    end
    drawHint(f)
    if opts.onChange then opts.onChange(f, byUser == true) end
  end)
  on("OnEditFocusGained", "field focus", function()
    f.focused, focused = true, f
    drawEdge(f)
    if opts.onFocus then opts.onFocus(f) end
  end)
  on("OnEditFocusLost", "field blur", function()
    f.focused = false
    if focused == f then focused = nil end
    drawEdge(f)
    edit:HighlightText(0, 0)
    if opts.onBlur then opts.onBlur(f) end
  end)
  if opts.onClick then on("OnMouseDown", "field text click", function() opts.onClick(f) end) end
  on("OnEscapePressed", "field Escape", function()
    local keep
    -- guarded on its own, so that one that fails can't leave the keyboard held
    if opts.onEscape then ns.guard("field Escape owner", function() keep = opts.onEscape(f) == true end) end
    if not keep then f:Blur() end
  end)
  on("OnTabPressed", "field Tab", function()
    local to = f.order and Field.nextInOrder(f.order, f, IsShiftKeyDown(), visible)
    if to then to:Focus() end
  end)
  -- Without a script, Enter in a multi-line box is a new line: it gets none, unless its owner takes Enter.
  if not opts.multi or opts.enterSubmits then
    on("OnEnterPressed", "field Enter", function()
      if opts.takesEnter and opts.takesEnter(f) then return end
      f:Blur()
      if opts.onEnter then opts.onEnter(f) end
    end)
  end
end

local function makeEdit(parent, opts)
  local edit = CreateFrame("EditBox", nil, parent)
  edit:SetAutoFocus(false)
  edit:ClearFocus() -- a new box starts with auto focus on, and may already have taken the keyboard
  edit:SetMultiLine(opts.multi == true)
  edit:SetNumeric(opts.numeric == true)
  edit:SetMaxLetters(opts.maxLetters or 0) -- letters, not bytes; 0 is no limit
  Frame.setFont(edit, opts.size or 14)
  edit:SetTextColor(Frame.color(C.ink))
  edit:SetJustifyH(opts.numeric and "CENTER" or "LEFT")
  return edit
end

-- opts: text, placeholder, multi, numeric, maxLetters, width (240; 52 when numeric), height (30; 72 when multi),
-- size (14), onChange(field, byUser), onEnter(field) (the field has already let go; for a multi only with
-- enterSubmits, which makes Enter run it in place of a new line),
-- onEscape(field), which answers true to keep the keyboard (it closed something of its own); else the field lets go.
-- takesEnter(field), likewise true when Enter was for something of the owner's: the field keeps the keyboard and
-- onEnter isn't run. onFocus(field), onBlur(field), onClick(field) (a press on the box or its text). padRight (the
-- room at a single line's right, for what the owner puts there; else as at the left).
-- The owner may size or anchor the field; a multi-line one's text follows its width. onChange also runs while the field
-- is being made, so it works from the field it is handed.
function Kit.field(parent, opts)
  opts = opts or {}
  local f = CreateFrame("Frame", nil, parent)
  f.opts = opts
  for name, fn in pairs(methods) do f[name] = fn end
  local width = opts.width or (opts.numeric and 52 or 240)
  f:SetSize(width, opts.height or (opts.multi and MULTI_H or LINE_H))
  Frame.faces(f)
  drawEdge(f)
  local pad = opts.numeric and 4 or PAD_X
  local padRight = opts.padRight or pad
  if opts.multi then
    f.scroll = Kit.scroll(f, { child = function(view)
      f.edit = makeEdit(view, opts)
      -- its width before any text; the view's own, once laid out, replaces it
      f.edit:SetSize(math.max(width - 2 * PAD_X - Kit.Scroll.GUTTER, 1), opts.size or 14)
      return f.edit
    end })
    f.scroll.frame:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_X, -PAD_Y)
    f.scroll.frame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, PAD_Y)
    ns.setScript(f.edit, "OnCursorChanged", "field cursor", function(_, _, y, _, h)
      f.cursorTop, f.cursorH = -y, h -- the game gives y from the top of the box, downwards negative
      showCursor(f)
    end)
    -- the box may grow after the cursor has moved, and until then the view can't go that far
    ns.setScript(f.edit, "OnSizeChanged", "field grow", function() showCursor(f) end)
  else
    f.edit = makeEdit(f, opts)
    f.edit:SetPoint("TOPLEFT", f, "TOPLEFT", pad, -1)
    f.edit:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -padRight, 1)
  end

  f.hint = Frame.text(f, opts.size or 14, C.muted)
  f.hint:SetWordWrap(false)
  if opts.multi then
    f.hint:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_X, -PAD_Y)
    f.hint:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD_X, -PAD_Y)
  else
    f.hint:SetPoint("LEFT", f, "LEFT", pad, 0)
    f.hint:SetPoint("RIGHT", f, "RIGHT", -padRight, 0)
  end
  f.hint:SetJustifyH(opts.numeric and "CENTER" or "LEFT")

  -- a click anywhere in the box, not only on the line of text
  f:EnableMouse(true)
  ns.setScript(f, "OnMouseDown", "field click", function()
    f:Focus()
    if opts.onClick then opts.onClick(f) end
  end)
  -- a field that can't be seen must not keep the keyboard
  ns.setScript(f, "OnHide", "hide field", function() f:Blur() end)
  wire(f)
  Kit.refreshOnShow(f)
  f:SetValue(opts.text)
  return f
end

local function selectAll(f) f.edit:HighlightText() end

local function setCopy(f, value)
  f.copy = value
  f:SetValue(value)
  if f.focused then selectAll(f) end
end

-- A field whose words are there to be copied: a click or the keyboard selects all of them, and whatever is typed over
-- them or cut is put back. opts are Kit.field's (onChange, onFocus and onClick are taken). SetCopy(words) gives them.
function Kit.copyField(parent, opts)
  opts.onFocus, opts.onClick = selectAll, selectAll
  opts.onChange = function(field, byUser)
    if byUser and field.copy then field:SetCopy(field.copy) end
  end
  local f = Kit.field(parent, opts)
  f.SetCopy = setCopy
  return f
end
