-- Write a bulletin and its Edit (docs/mockups/addon/WriteBulletin.html), drawn on the kit from UI.Officers (the model).
-- The sheet itself, how it is saved and what it shares with Plan an event are in UI/OfficerSheet.lua. The officers'
-- other tools on a bulletin are in UI/BulletinOfficersTab.lua. Posting goes through Edit like any edit.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, O, T, BT = UI.Frame, UI.Kit, UI.Officers, UI.OfficersTab, UI.BulletinsTab
local C = UI.COLORS
local B = O.BTEXT

local Form = {}
UI.BulletinForm = Form

local W = Frame.CONTENT
local TEXT_H, COUNT_GAP, COUNT_H = 150, 4, 16
local PAD_X, PAD_Y, ROW_H = 14, 4, 34 -- the panel of toggles
local SIDE_W, LIST_W = 210, 320 -- a toggle's list beside it, and the events' list once open

local S -- the sheet (UI.officerSheet)
local view -- its widgets, once made
local choices = {} -- the events a bulletin in the form's circle can be about

---------------------------------------------------------------------------------------------- the forms

-- Puts `form` in circle `c`.
local function place(form, c)
  T.address(form, c)
  form.groupName = c.kind == "group" and UI.Events.groupOf(c) or nil
end

-- Edit's form, from bulletin `held` in circle `c`.
local function editForm(env, c, held)
  local form = O.bulletinFromRecord(env, held)
  place(form, c)
  return form
end

---------------------------------------------------------------------------------------------- drawing

local function showCount()
  local text = S.form.text
  view.count:SetLabel(O.countLine(text))
  view.count.fs:SetTextColor(Frame.color(O.overLong(text) and C.flame or C.muted))
end

-- Everything that follows a choice. The text boxes are left as they are.
local function show()
  local f, env = S.form, Frame.env()
  local form = view.form
  S:ShowFor(env)
  showCount()
  view.pin:SetOn(f.pinned)
  view.down:SetOn(f.down)
  view.about:SetOn(f.event ~= nil)
  view.date:SetLabel(O.dayLabel(env.date, f.stamp))
  view.event:SetValue(f.event)
  view.after:SetLabel(f.groupName and B.afterGroup or B.after)
  form.primary:SetLabel(B.post)
  form:SetError(S.error)
  form:Layout()
end

local function fill()
  local f, env = S.form, Frame.env()
  view.title:SetValue(f.title)
  view.text:SetValue(f.text)
  local c = T.circleOf(f.to, S.circles) -- none once the guild on screen is another: the list stays as it was
  if c then choices = O.eventChoices(c, env.now, env.date, f.event) end
  view.event:SetItems(choices)
  show()
end

---------------------------------------------------------------------------------------------- the widgets

local function makeText(form, body)
  local row = form:Add(Kit.block(body, W, B.text))
  view.text = row:Hold(S:Typed(row, { width = W, height = TEXT_H, multi = true, maxLetters = 600 }, function(f, v)
    f.text = v
    showCount()
  end), TEXT_H + COUNT_GAP + COUNT_H)
  view.count = Kit.text(row, { size = 12, color = C.muted, width = W, align = "RIGHT" })
  view.count:SetPoint("TOPLEFT", view.text, "BOTTOMLEFT", 0, -COUNT_GAP)
end

-- The three toggles, each a box and its sentence, the second and third with their list beside them. A list may be
-- used before its box is ticked: using it ticks the box.
local function makeToggles(form, body)
  local panel = form:Add(Kit.surface(body, C.line))
  panel:SetSize(W, 3 * ROW_H + 2 * PAD_Y)

  local function atRow(widget, side, i, x)
    widget:SetPoint(side, panel, "TOP" .. side, x, -(PAD_Y + (i - 0.5) * ROW_H))
    return widget
  end
  local function toggle(i, text, onChange)
    return atRow(Kit.toggle(panel, { text = text, onChange = function(_, on)
      onChange(on)
      S:Redraw()
    end }), "LEFT", i, PAD_X)
  end

  view.pin = toggle(1, B.pin, function(on) S.form.pinned = on end)

  view.down = toggle(2, B.takeDown, function(on) S.form.down = on end)
  local openDay
  view.month, openDay = S:DayMonth(function()
    S.form.down = true
    S:Redraw()
  end, function() view.date:SetOpen(false) end)
  view.date = atRow(Kit.pickBox(panel, { width = SIDE_W, onClick = function(box)
    openDay(box)
    box:SetOpen(true)
  end }), "RIGHT", 2, -PAD_X)
  view.date.onHidden = function() view.month:Close() end

  view.about = toggle(3, B.about, function() O.toggleAbout(S.form, choices) end)
  view.event = atRow(Kit.dropdown(panel, { width = SIDE_W, menuWidth = LIST_W, placeholder = O.TEXT.none,
    empty = O.TEXT.none, onChange = function(_, id)
      S.form.event = id
      S:Redraw()
    end }), "RIGHT", 3, -PAD_X)
end

local function make(form, widgets)
  view = widgets
  local body = form.body
  S:ForRow()
  S:TitleRow()
  makeText(form, body)
  makeToggles(form, body)
  view.after = form:Add(Kit.text(body, { size = 12, color = C.muted, width = W }))
  Kit.tabOrder({ view.title, view.text })
end

S = UI.officerSheet({
  where = "draw Bulletin form", cancelText = B.cancel, backLabel = UI.tabs.bulletins.label,
  title = function() return B.heading end,
  make = make, fill = fill, show = show, place = place,
  -- a bulletin is about its own circle's event only
  leave = function(f) f.event = nil end,
  kind = "bulletin", create = "createBulletin", edit = "editBulletin",
  notOfficer = UI.Notices.TEXT.bulletinOfficers,
  held = function(env, f, c)
    local held = ns.Store.current(c.g, "bulletin", f.editing)
    if held and not held.deleted then return editForm(env, c, held) end
    return nil
  end,
  check = O.bulletinCheck,
  fields = O.bulletinFields,
  closed = function() BT.draw() end,
  saved = function() BT.draw() end,
})

---------------------------------------------------------------------------------------------- opening

-- Write a bulletin (a blank form), or Edit on the page of bulletin `id` in circle `slug` (the form filled from what is
-- held there). One left half made comes back as it was.
function Form.open(id, slug)
  if not id then return S:OpenNew(O.newBulletin) end
  if not Frame.frame then return end
  local env = Frame.env()
  local c = T.officerCircle(env, slug)
  local held = c and ns.Store.current(c.g, "bulletin", id)
  if not held then return end
  S:Open(T.draftKey(c, id), function() return editForm(env, c, held) end)
end

return Form
