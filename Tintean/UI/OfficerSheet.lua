-- What the officers' two writing sheets share (EventForm.lua and BulletinForm.lua): a Kit.form over the window whose
-- form is kept as it stands until Cancel or a save that goes (Q244), the way it is saved (once: a save that fails runs
-- through ns.guard and can't make its record twice), and the rows both have (For, Title, and choosing a day from the
-- month).
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, O, E, T = UI.Frame, UI.Kit, UI.Officers, UI.Events, UI.OfficersTab

---------------------------------------------------------------------------------------------- saving

-- The records of `kind` waiting to go from store `g`, as { slot = cid }.
local function waiting(g, kind)
  local out = {}
  for slot, r in pairs(g.pending or {}) do
    if slot:sub(1, #kind + 1) == kind .. "|" then out[slot] = r.cid end
  end
  return out
end

-- Runs call(), which makes an edit of a `kind` in store `g`: its status, or nil when it failed with nothing stored.
-- One that failed after storing its edit is "kept", so that another press can't make it twice.
local function send(g, kind, call)
  local before, status = waiting(g, kind), nil
  local ok = ns.guard("save " .. kind, function() status = call() end)
  if ok then return status end
  for slot, cid in pairs(waiting(g, kind)) do
    if before[slot] ~= cid then return "kept" end
  end
  return nil
end

---------------------------------------------------------------------------------------------- the sheet

local methods = {}

-- After a choice: the sheet follows it.
function methods:Redraw() self.view.form:Draw(self.spec.show) end

-- Writes the whole form into the widgets: on opening it, and when it may have changed under them.
function methods:Refill() self.view.form:Draw(self.spec.fill) end

-- Takes the sheet away, the form kept as it stands: Back, Escape and whatever puts something else in its place.
function methods:Close()
  Kit.blurField()
  Frame.frame:SetList(nil) -- a list or the month left open
  self.form, self.error = nil, nil
  self.view.form.sheet:Close()
  self.spec.closed()
end

-- Cancel, and a save that went: the form is thrown away.
function methods:Discard()
  if self.key then self.drafts[self.key] = nil end
  self:Close()
end

-- A line beside the buttons, with the form written out again from what it now holds.
function methods:Refuse(why)
  self.error = why
  self:Refill()
end

function methods:Submit()
  local spec, env, f = self.spec, Frame.env(), self.form
  if not f then return end
  local c = T.circleOf(f.to, T.officerCircles(env))
  if not c then return self:Refuse(spec.notOfficer or O.TEXT.notOfficer) end
  if f.editing then -- what others changed since, in the parts I left alone, goes with it
    local held = spec.held(env, f, c)
    if held then O.rebase(self.drafts[self.key], held) end
  end
  local problem = spec.check(f, env)
  if problem then return self:Refuse(problem) end
  local fields = spec.fields(f, env, c)
  local status = send(c.g, spec.kind, function()
    if f.editing then return (ns.Edit[spec.edit](f.editing, fields, f.circle)) end
    return (ns.Edit[spec.create](fields, f.circle))
  end)
  local why = O.refusal(status, spec.notOfficer) -- no status: the plain "didn't accept" line
  if why then -- a refused edit is not stored: what was held stays
    self:Refuse(why)
  else
    if not f.editing then
      UI.statusNote = { text = E.madeText(status, c.kind == "group"), untilAt = time() + 30 }
    end
    self:Discard()
  end
  Frame.refresh(true)
  spec.saved()
end

-- The widgets, made when first asked for: spec.make(sheet) makes the rows on view.form.body.
function methods:Make()
  if self.view then return end
  local spec = self.spec
  local form = Kit.form(Frame.frame, { where = spec.where, width = Frame.CONTENT, cancelText = spec.cancelText,
    close = function() self:Close() end, submit = function() self:Submit() end,
    discard = function() self:Discard() end })
  self.view = { form = form }
  spec.make(form, self.view)
end

-- The sheet over the window, scrolled to the top, with spec.title(form) in its band. The form is the one left under
-- `key` if something was typed there, else new()'s (self.circles, where I may write, is set by then). prepare(form),
-- if given, runs before it is shown.
function methods:Open(key, new, prepare)
  self:Make()
  self.circles = T.officerCircles(Frame.env())
  T.dropStray(self.drafts, self.circles)
  local form = O.draft(self.drafts, key, new)
  if prepare then prepare(form) end
  -- first: the sheet it takes the place of is closed, which may be this one
  self.view.form:Open({ title = self.spec.title(form), backLabel = self.spec.backLabel, back = true })
  self.key, self.form, self.error = key, form, nil
  self:Refill()
end

-- Opens a new one, which blank(env) makes, in the first circle I may write in, or the one left half made. Nothing
-- happens unless I am an officer somewhere.
function methods:OpenNew(blank, prepare)
  if not Frame.frame then return end
  local env = Frame.env()
  if #T.officerCircles(env) == 0 then return end
  self:Open(T.draftKey(nil, nil), function()
    local form = blank(env)
    self.spec.place(form, self.circles[1])
    return form
  end, prepare)
end

---------------------------------------------------------------------------------------------- the rows both have

-- A field that writes what the person types into the form on the sheet: put(form, value).
function methods:Typed(parent, opts, put)
  return Kit.typedField(parent, opts, function(value)
    if self.form then put(self.form, value) end
  end)
end

-- *For*: which circle a new one is for. spec.leave(form), if given, runs before the form goes to another circle.
function methods:ForRow()
  local view, width = self.view, Frame.CONTENT
  view.who = view.form:Add(Kit.block(view.form.body, width, O.TEXT.who))
  view.whoChips = view.who:Hold(Kit.chips(view.who, { width = width, onPick = function(key)
    local c = ns.Sync.find(key or nil, self.circles)
    if not c then return end
    if self.spec.leave and c.slug ~= self.form.circle then self.spec.leave(self.form) end
    self.spec.place(self.form, c)
    self:Refill()
  end }), 26)
end

-- Shown for a new one with more than one place to write.
function methods:ShowFor(env)
  local view, f = self.view, self.form
  local who = not f.editing and #self.circles >= 2
  view.who:SetShown(who)
  if who then view.who:Tall(view.whoChips:SetChoices(T.circleChoices(env, self.circles), f.circle or false)) end
end

function methods:TitleRow()
  local view, width = self.view, Frame.CONTENT
  local row = view.form:Add(Kit.block(view.form.body, width, O.TEXT.title))
  view.title = row:Hold(self:Typed(row, { width = width, maxLetters = 80 }, function(f, v) f.title = v end), 30)
end

-- The month the form's day is chosen from, and open(anchor), which shows it under `anchor`. onPick() runs once a day
-- is clicked and is the form's. onClose() when it shuts.
function methods:DayMonth(onPick, onClose)
  local month = Kit.month({
    weekdays = E.DOW,
    month = function(shift) return E.month(Frame.env(), shift) end,
    usable = function(cell) return O.canPickDay(Frame.env(), cell.stamp) end,
    chosen = function(cell) return O.sameDay(date, cell.stamp, self.form.stamp) end,
    onPick = function(cell)
      self.form.stamp = cell.stamp
      onPick()
    end,
    onClose = onClose,
  })
  return month, function(anchor) month:Open(anchor, O.monthShift(date, time(), self.form.stamp)) end
end

-- A writing sheet. spec: where (the draw's name in the error log), cancelText, backLabel, title(form);
-- make(form, view) its rows, fill() and show() (the whole form into the widgets; what follows a choice);
-- kind ("event" or "bulletin"), create and edit (Edit's functions), held(env, form, circle) (the form of what is held
-- now, or nil), check(form, env), fields(form, env, circle), place(form, circle) and leave(form); notOfficer (the line
-- when I may not, if not the events');
-- closed() and saved() draw the tab again.
function UI.officerSheet(spec)
  local sheet = { spec = spec, drafts = {} }
  for name, fn in pairs(methods) do sheet[name] = fn end
  return sheet
end

return UI.officerSheet
