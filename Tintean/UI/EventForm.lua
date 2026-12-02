-- Plan an event and Edit event (docs/mockups/addon/PlanEvent.html), drawn on the kit from UI.Officers (the model).
-- The sheet itself, how it is saved and what it shares with Write a bulletin are in UI/OfficerSheet.lua. Its widgets
-- are made when it is first opened. They tell the form what the person types or picks as they do it, so nothing is
-- read back later. Who may plan, and the officers' other tools, are in UI/OfficersTab.lua. Creating goes through
-- Edit.createEvent like any edit.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, O, E = UI.Frame, UI.Kit, UI.Officers, UI.Events
local T, ET = UI.OfficersTab, UI.EventsTab
local C = UI.COLORS

local W = Frame.CONTENT
local COLUMN_GAP = 12
local COLUMN = math.floor((W - 2 * COLUMN_GAP) / 3) -- Day, Starts and How long
local ART, WANT_W, WANT_GAP, TIME_ERROR_H = 36, 96, 16, 18
local ROLE_ICONS = { "tank", "healer", "damage" }

local S -- the sheet (UI.officerSheet)
local view -- its widgets, once made

local function faction()
  local f = type(UnitFactionGroup) == "function" and UnitFactionGroup("player")
  return type(f) == "string" and f:lower() or nil
end

local function kindOf(f)
  if f.activity == "dungeon" or f.activity == "raid" then return f.activity end
  return nil
end

---------------------------------------------------------------------------------------------- the forms

-- Puts `form` in circle `c`, with the fields a group's event takes.
local function place(form, c)
  T.address(form, c)
  form.group = c.kind == "group" or nil
end

-- Edit event's form, from event `ev` held in circle `c`.
local function editForm(env, c, ev)
  local form = O.fromEvent(env, ev, c.g)
  place(form, c)
  return form
end

---------------------------------------------------------------------------------------------- drawing

local function showTimeError(bad)
  view.timeError:SetShown(bad)
  view.when:Tall(30 + (bad and TIME_ERROR_H or 0))
end

local function showPlace()
  local p = O.chosen(S.form)
  view.art:SetArt(p and p.art)
end

-- Everything that follows a choice: which rows show, which chips are lit and the painting. The text boxes are left
-- as they are.
local function show()
  local f, env = S.form, Frame.env()
  local form = view.form
  S:ShowFor(env)
  view.what:Tall(view.whatChips:SetChoices(O.ACTIVITIES, f.activity))
  local kind = kindOf(f)
  view.where:SetShown(kind ~= nil)
  if kind then
    view.where.label:SetLabel(O.TEXT[kind])
    showPlace()
  end
  view.day:SetLabel(O.dayLabel(env.date, f.stamp))
  -- a group's event has no size or roles, and its plan is kept on the website
  for _, row in ipairs({ view.size, view.wanted, view.plan }) do row:SetShown(not f.group) end
  if not f.group then view.size:Tall(view.sizeChips:SetChoices(O.SIZES, f.size)) end
  view.after:SetLabel(f.group and O.TEXT.afterGroup or O.TEXT.after)
  form.primary:SetLabel(f.editing and O.TEXT.save or O.TEXT.create)
  form:SetError(S.error)
  form:Layout()
end

-- The places offered change with the activity and the circle. Setting them shuts their list, so only then.
local function setPlaces()
  local kind = kindOf(S.form)
  if not kind then return end
  local p = O.chosen(S.form)
  view.place:SetThing(kind)
  view.place:SetRefs(O.places(S.form, faction()), p and p.id)
end

local function fill()
  local f = S.form
  view.title:SetValue(f.title)
  view.time:SetValue(f.time)
  for i, field in ipairs(view.want) do field:SetValue(f.want[i]) end
  view.notes:SetValue(f.notes)
  view.length:SetItems(O.lengthItems(f.minutes))
  view.length:SetValue(f.minutes)
  showTimeError(view.timeError:IsShown() and O.parseTime(f.time) == nil) -- the line stays while the time is bad
  setPlaces()
  show()
end

---------------------------------------------------------------------------------------------- the widgets

local function makeTop(form, body)
  S:ForRow()
  S:TitleRow()

  view.what = form:Add(Kit.block(body, W, O.TEXT.what))
  view.whatChips = view.what:Hold(Kit.chips(view.what, { width = W, onPick = function(key)
    if key == S.form.activity then return end
    O.chooseActivity(S.form, key)
    view.form:Draw(function() setPlaces(); show() end)
  end }), 26)
end

local function makePlace(form, body)
  view.where = form:Add(Kit.block(body, W, O.TEXT.dungeon))
  view.art = view.where:Hold(Kit.painting(view.where, ART), ART + 2)
  view.place = Kit.combobox(view.where, { width = W - ART - 12, onChange = function(_, ref)
    O.choosePlace(S.form, ref)
    view.title:SetValue(S.form.title)
    S:Redraw()
  end })
  view.place:SetPoint("LEFT", view.art, "RIGHT", 10, 0)
end

local function makeWhen(form, body)
  -- a block with no label of its own: its three columns have theirs, in the room it would take
  view.when = form:Add(Kit.block(body, W, ""))
  local function column(i, label)
    local b = Kit.block(view.when, COLUMN, label)
    b:SetPoint("TOPLEFT", view.when, "TOPLEFT", (i - 1) * (COLUMN + COLUMN_GAP), 0)
    return b
  end
  local openDay
  view.month, openDay = S:DayMonth(function() S:Redraw() end)
  local day = column(1, O.TEXT.day)
  view.day = day:Hold(Kit.stepper(day, {
    width = COLUMN,
    onStep = function(_, dir)
      O.shiftDay(S.form, Frame.env(), dir)
      S:Redraw()
    end,
    onValue = openDay,
  }), 30)

  local starts = column(2, O.TEXT.starts)
  -- the time is checked as the box is left
  local function check(bad)
    if not S.form then return end
    showTimeError(bad)
    view.form:Layout()
  end
  view.time = starts:Hold(S:Typed(starts, { width = COLUMN, maxLetters = 5,
    onBlur = function(field) check(O.parseTime(field:Value()) == nil) end,
    onFocus = function() check(false) end,
  }, function(f, v) f.time = v end), 30)
  view.timeError = Kit.text(starts, { text = O.TEXT.badTime, size = 12, color = C.flame, width = COLUMN })
  view.timeError:SetPoint("TOPLEFT", view.time, "BOTTOMLEFT", 0, -4)

  local how = column(3, O.TEXT.how)
  view.length = how:Hold(Kit.dropdown(how, { width = COLUMN, onChange = function(_, minutes) S.form.minutes = minutes end }), 30)
end

local function makeSizes(form, body)
  view.size = form:Add(Kit.block(body, W, O.TEXT.size))
  view.sizeChips = view.size:Hold(Kit.chips(view.size, { width = W, onPick = function(size)
    O.chooseSize(S.form, size)
    S:Redraw()
  end }), 26)

  view.wanted = form:Add(Kit.block(body, W, ""))
  view.want = {}
  for i, role in ipairs(ROLE_ICONS) do
    local b = Kit.block(view.wanted, WANT_W, O.TEXT.roles[i])
    b:SetPoint("TOPLEFT", view.wanted, "TOPLEFT", (i - 1) * (WANT_W + WANT_GAP), 0)
    local icon = b:CreateTexture(nil, "ARTWORK")
    Frame.sprite(icon, role, C.muted)
    icon:SetSize(12, 12)
    icon:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b.label:ClearAllPoints()
    b.label:SetPoint("TOPLEFT", b, "TOPLEFT", 18, 0)
    view.want[i] = b:Hold(S:Typed(b, { numeric = true, maxLetters = 2 }, function(f, v)
      -- a new table: the draft's untouched copy shares the old one
      local want = { f.want[1], f.want[2], f.want[3] }
      want[i] = v
      f.want = want
    end), 30)
  end
  view.wanted:Tall(30)

  view.plan = form:Add(Kit.block(body, W, O.TEXT.plan))
  view.notes = view.plan:Hold(S:Typed(view.plan, { width = W, multi = true, maxLetters = 2000 },
    function(f, v) f.notes = v end), 72)

  view.after = form:Add(Kit.text(body, { size = 12, color = C.muted, width = W }))
end

local function make(form, widgets)
  view = widgets
  local body = form.body
  makeTop(form, body)
  makePlace(form, body)
  makeWhen(form, body)
  makeSizes(form, body)
  Kit.tabOrder({ view.title, view.place, view.time, view.want[1], view.want[2], view.want[3], view.notes })
end

S = UI.officerSheet({
  where = "draw Event form", cancelText = O.TEXT.cancel, backLabel = E.TEXT.back,
  title = function(f) return f.editing and O.TEXT.edit or O.TEXT.heading end,
  make = make, fill = fill, show = show, place = place,
  kind = "event", create = "createEvent", edit = "editEvent",
  held = function(env, f)
    local c, ev = T.canChange(env, f.editing, f.circle)
    return c and editForm(env, c, ev) or nil
  end,
  check = O.check,
  fields = function(f, env, c) return O.fields(f, env, c.g) end,
  closed = function() ET.render() end,
  saved = function() ET.draw() end,
})

---------------------------------------------------------------------------------------------- opening

-- Edit event: the sheet, filled from what is held.
function T.edit(id, slug)
  if not Frame.frame then return end
  local env = Frame.env()
  local c, ev = T.canChange(env, id, slug)
  if not c then return end
  T.forget(ns.Sync.ref(id, slug))
  S:Open(T.draftKey(c, id), function() return editForm(env, c, ev) end)
end

-- Opens Plan an event for the day holding `stamp` (nil: tomorrow, or the day of the plan left half made). A day just
-- clicked is the plan's day. Nothing happens unless I am an officer somewhere.
function T.open(stamp)
  S:OpenNew(function(env) return O.new(env, stamp) end, function(form)
    if stamp then form.stamp = stamp end
  end)
end

return T
