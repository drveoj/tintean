-- An event's page (docs/mockups/addon/rebuild/EventPage.html), on the kit, drawn from UI.Events' page (the model). It
-- is a sheet over the window: the band has ‹ Events and the event's title. Under the painting come the actions, what
-- the event asks, a word, your sign-up, who's in and the plan. The widgets are made at the first draw.
-- It sends nothing of its own accord: only a pill, a role chip or Save, or Enter in the note, asks its owner to, and a
-- redraw never writes over a note that is half typed.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, E = UI.Frame, UI.Kit, UI.Events
local C = UI.COLORS

local Page = setmetatable({ where = "draw Event page" }, Kit.Screen)
Page.__index = Page
UI.EventPage = Page

local X, W = Frame.PAD, Frame.CONTENT
local TOP, GAP, HEADING_STEP = Kit.Screen.TOP, Kit.Screen.GAP, Kit.Screen.HEADING_STEP
local PAD = 14             -- words in from a panel's sides
local ROW, ROW_SUBBED = 40, 44
local PILL_W, NOTE_MAX = 90, 200
local ACCENT = { .506, .345, .102, 1 } -- the parchment's accent (--sheet-accent)

local trim = ns.Validate.trim -- as an edit's text is trimmed

-- The note as it would be sent: what is in the box, without the space round it.
function Page:Note() return self.widgets and trim(self.widgets.note:Value()) or "" end

function Page:Blur()
  if self.widgets then self.widgets.note:Blur() end
end

---------------------------------------------------------------------------------------------- a panel of lines

local place = Kit.place

-- A panel of wrapped lines, `width` of words each. face: the parchment, else the dusk panel.
local function makeBox(body, width, face)
  local box = face and CreateFrame("Frame", nil, body) or Kit.surface(body, C.lineStrong)
  if face then Frame.fill(box, face, "BACKGROUND"):SetAllPoints() end
  box.pools = {}
  box.width = width or W - 2 * PAD
  return box
end

-- Lays `items` ({ words, size, ink }) in the box from `y` down, `x` in; answers where they end. The box must be shown.
local function setLines(box, items, y, x)
  for _, pool in pairs(box.pools) do pool:Begin() end
  for i, item in ipairs(items) do
    local size = item[2] or 14
    local pool = box.pools[size]
    if not pool then
      pool = Kit.pool(function() return Kit.text(box, { size = size, width = box.width }) end)
      pool:Begin()
      box.pools[size] = pool
    end
    local line = pool:Get(i)
    place(line, box, x or PAD, y)
    line.fs:SetTextColor(Frame.color(item[3] or C.body))
    line:SetLabel(item[1])
    y = y + line:GetHeight() + 4
  end
  for _, pool in pairs(box.pools) do pool:End() end
  return y
end

-- Shows `box` at the left margin from `y`, `height` tall, and answers where what follows it starts.
local function sized(box, y, height)
  box:SetSize(W, height)
  return y + height + GAP
end

local function openBox(self, box, y)
  self:Put(box, X, y)
  box:Show()
end

-- A box that is only lines.
local function drawLines(self, box, items, y)
  openBox(self, box, y)
  return sized(box, y, setLines(box, items, 10) + 6)
end

-- The page's lines where the first is the main one.
local function titled(lines)
  local items = {}
  for i, words in ipairs(lines) do items[i] = { words, i == 1 and 14 or 13, i == 1 and C.title or C.body } end
  return items
end

---------------------------------------------------------------------------------------------- the widgets

local function makeActions(self, w)
  local act, O = self.opts.act, UI.Officers.TEXT
  local function button(label, kind, onClick) return Kit.button(self.body, { text = label, kind = kind, onClick = onClick }) end
  w.post = button(E.TEXT.post, "ghost", function() act.post(self.p) end)
  w.edit = button(O.edit, "ghost", function() self.officer.edit() end)
  w.cancel = button(O.cancelEvent, "danger", function() self.officer.ask() end)
  w.undo = button(O.undo, "primary", function() self.officer.undo() end)
  w.reopen = button(O.reopen, "primary", function() self.officer.reopen() end)
  w.undone = Kit.text(self.body, { size = 13, width = W - 100 })
  w.question = Kit.text(self.body, { size = 13, width = W })
  w.confirm = button(O.cancelEvent, "danger", function() self.officer.confirm() end)
  w.keep = button(O.keep, "ghost", function() self.officer.keep() end)
  w.told = Kit.text(self.body, { size = 13, color = C.flame, width = W })
  w.shut = Kit.notice(self.body, W, function()
    self.opts.state.shut[self.p.key] = nil
    self.opts.redraw()
  end)
end

local function makeWord(self, w)
  local act = self.opts.act
  local box = makeBox(self.body, W - 60, C.sheet)
  local bar = Frame.fill(box, C.flame, "ARTWORK")
  bar:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
  bar:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 0)
  bar:SetWidth(3)
  box.ask = Kit.text(box, { text = E.TEXT.ask, size = 12, color = C.sheetInk })
  box.signUp = Kit.button(box, { text = E.TEXT.signUp, kind = "primary", height = 26, size = 12,
    onClick = function() act.signUpAnyway(self.p, self.word) end })
  box.notNow = Kit.button(box, { text = E.TEXT.notNow, kind = "sheet", height = 26, size = 12,
    onClick = function() act.notNow(self.p) end })
  box.close = Kit.cross(box, "sheetLink", C.sheetMuted, function() act.dismiss(self.p) end)
  box.close:SetPoint("TOPRIGHT", box, "TOPRIGHT", -6, -6)
  w.word = box
end

local function words(parent, size, ink, point, x, y)
  local fs = Frame.text(parent, size, ink)
  fs:SetPoint(point or "TOPLEFT", parent, point or "TOPLEFT", x, -y)
  fs:SetWordWrap(false)
  return fs
end

local function makeSignup(self, w)
  local act = self.opts.act
  local box = makeBox(self.body)
  w.signup = box
  self:Put(box, X, 0)
  box:Show() -- before the field is made: words given to what can't be seen may stay blank
  box.icon = Kit.classIcon(box, E.SIZE.me)
  box.name = words(box, 14, C.title, "TOPLEFT", 0, 0)
  box.class = words(box, 12, C.muted, "TOPLEFT", 0, 0)
  box.roles = Kit.pool(function()
    return Kit.chip(box, { onClick = function(chip) act.role(self.p, chip.role) end })
  end)
  box.pills = {}
  for i, pill in ipairs(E.TEXT.pills) do
    local chip = Kit.chip(box, { text = pill[2], width = PILL_W, height = 30, size = 13,
      onClick = function() act.signUp(self.p, pill[1]) end })
    chip:SetPoint("TOPLEFT", box, "TOPLEFT", PAD + (i - 1) * (PILL_W + 6), -64)
    box.pills[i] = chip
  end
  w.save = Kit.button(box, { text = E.TEXT.save, kind = "primary", height = 28, onClick = function() act.save() end })
  w.note = Kit.field(box, { maxLetters = NOTE_MAX, size = 13,
    onChange = function(field, byUser)
      if not byUser then return end
      local typed = field:Value()
      -- over a held note the box can't show, an emptied box is typed too: a pill then takes that note off
      local differs = self.noteHidden or trim(typed) ~= self.noteSent
      self.opts.state.drafts[self.noteKey] = differs and typed or nil
      self:fitNote()
    end,
    onEnter = function() act.save() end })
end

-- Save shows once I'm signed up, while the box differs from the note that was sent; the box gives it room.
function Page:fitNote()
  local w, me = self.widgets, self.p and self.p.me
  if not (w and me) then return end
  local differs = me.status ~= nil and self:Note() ~= self.noteSent
  w.save:SetShown(differs)
  w.note:SetWidth(W - 2 * PAD - (differs and (w.save:GetWidth() or 0) + 8 or 0))
end

-- The box holds the note typed for this event and not sent, else the one held. It is written only when it doesn't hold
-- that already, so a redraw leaves the person's place alone.
local function fillNote(self, p)
  local field, sent, drafts = self.widgets.note, p.note.text or "", self.opts.state.drafts
  local other = self.noteKey ~= p.key
  if other then field:Blur() end
  self.noteKey, self.noteSent, self.noteHidden = p.key, trim(sent), p.note.hidden
  if not p.note.hidden and drafts[p.key] and trim(drafts[p.key]) == self.noteSent then drafts[p.key] = nil end -- held now
  local draft = drafts[p.key]
  local holds
  if draft then holds = field:Value() == draft else holds = trim(field:Value()) == self.noteSent end
  field.edit:SetMaxLetters(p.note.max or NOTE_MAX)
  field.opts.placeholder = p.note.hint
  if other or not holds then field:SetValue(draft or sent) else field:Refresh() end
end

local function makeWho(self, w)
  local box = makeBox(self.body)
  w.who = box
  box.labels = Kit.pool(function() return Kit.text(box, { size = 10, color = C.gold }) end)
  box.nobody = Kit.pool(function() return Kit.text(box, { text = E.TEXT.nobody, size = 12, color = C.muted }) end)
  box.rows = Kit.pool(function()
    local row = CreateFrame("Frame", nil, box)
    row:SetSize(W - 2, ROW)
    row.icon = Kit.classIcon(row, E.SIZE.who)
    row.name = words(row, 14, C.title, "TOPLEFT", 0, 0)
    row.sub = words(row, 12, C.muted, "TOPLEFT", 0, 0)
    row.status = words(row, 12, C.muted, "RIGHT", -PAD, 0)
    return row
  end)
end

local function makeWidgets(self)
  local w = { art = Kit.painting(self.body, E.SIZE.page), when = Kit.text(self.body, { width = W - E.SIZE.page - 14 }),
    meta = Kit.text(self.body, { size = 12, color = C.muted, width = W - E.SIZE.page - 14 }),
    banner = makeBox(self.body), asked = makeBox(self.body), unlisted = makeBox(self.body),
    plan = makeBox(self.body, nil, C.sheet), figures = Kit.figures(self.body, W),
    signupHeading = Kit.heading(self.body, W), whoHeading = Kit.heading(self.body, W),
    planHeading = Kit.heading(self.body, W), summary = Kit.text(self.body, { size = 12, color = C.muted, width = W }),
    notice = Kit.notice(self.body, W, function()
      self.opts.state.closed[self.p.notice.key] = true
      self.opts.redraw()
    end) }
  w.whoMeta = Kit.text(w.whoHeading, { size = 12, color = C.muted })
  w.whoMeta:SetPoint("TOPRIGHT", w.whoHeading, "TOPRIGHT", 0, -8)
  makeActions(self, w)
  makeWord(self, w)
  makeSignup(self, w)
  makeWho(self, w)
  return w
end

---------------------------------------------------------------------------------------------- drawing

local function drawTop(self, p, y)
  local w = self.widgets
  local alpha = p.faded and .6 or 1
  self:Put(w.art, X, y)
  w.art:Show()
  w.art:SetArt(p.art)
  local tx = X + E.SIZE.page + 14
  local h = self:Say(w.when, p.when, tx, y + 4)
  h = h + 2 + self:Say(w.meta, p.meta, tx, y + 4 + h + 2)
  for _, part in ipairs({ w.art, w.when, w.meta }) do part:SetAlpha(alpha) end
  return y + math.max(h + 4, E.SIZE.page + 2) + GAP
end

-- Buttons side by side from the left margin.
-- The actions, and under them the Cancel question, a refusal's words and the notice that chat is shut.
local function drawActions(self, p, y)
  local w, o = self.widgets, self.officer
  local open = p.state == "open"
  local buttons = {}
  if open and not p.ownGroup then buttons[#buttons + 1] = w.post end -- guild chat isn't the group's
  if o and open then buttons[#buttons + 1], buttons[#buttons + 2] = w.edit, w.cancel end
  if o and o.undo then buttons[#buttons + 1] = w.undo end
  if o and o.reopen then buttons[#buttons + 1] = w.reopen end
  if #buttons > 0 then
    local x = self:Row(buttons, y)
    local h = 32
    if o and o.undo then h = math.max(h, self:Say(w.undone, o.undone, x, y + 8) + 8) end
    y = y + h + GAP
  end
  if o and o.asking then
    y = y + self:Say(w.question, UI.Officers.TEXT.cancelQ, X, y) + 8
    self:Row({ w.confirm, w.keep }, y)
    y = y + 32 + GAP
  end
  if o and o.told then y = y + self:Say(w.told, o.told, X, y) + GAP end
  if open and self.opts.state.shut[p.key] then
    local A = UI.Arrivals.TEXT
    openBox(self, w.shut, y)
    y = sized(w.shut, y, w.shut:Fill(A.shut, A.line) + 24)
  end
  return y
end

local function drawAsked(self, p, y)
  if not p.asks then return y end
  local items = { { E.TEXT.asked, 12, C.gold } }
  for _, ask in ipairs(p.asks) do items[#items + 1] = { ask } end
  return drawLines(self, self.widgets.asked, items, y)
end

local function drawWord(self, p, y)
  local w = self.word and E.word(self.word, p.title)
  if not w or self.opts.state.away[p.key] then return y end
  local box = self.widgets.word
  openBox(self, box, y)
  local items = {}
  if not w.relayed then items[1] = { w.heading, 12, ACCENT } end
  for _, text in ipairs(w.relayed and w.lines or w.texts) do items[#items + 1] = { text, 14, C.sheetInk } end
  local yy = setLines(box, items, 10, 18)
  local asks = not w.relayed
  box.ask:SetShown(asks)
  box.signUp:SetShown(asks)
  box.notNow:SetShown(asks)
  box.close:SetShown(asks and w.dismissable == true)
  if asks then
    place(box.ask, box, 18, yy + 8)
    box.ask:Refresh()
    local x = 18 + (box.ask:GetWidth() or 0) + 12
    for _, b in ipairs({ box.signUp, box.notNow }) do
      place(b, box, x, yy + 2)
      b:Refresh()
      x = x + (b:GetWidth() or 0) + 8
    end
    yy = yy + 34
  end
  return sized(box, y, yy + 6)
end

-- Another of my characters is signed up already, until the person closes it.
local function drawNotice(self, p, y)
  if not p.notice or self.opts.state.closed[p.notice.key] then return y end
  local n = self.widgets.notice
  openBox(self, n, y)
  return sized(n, y, n:Fill(p.notice.title, p.notice.line) + 24)
end

local function drawRoles(box, p)
  local x = W - PAD
  box.roles:Begin()
  for i = #p.me.roles, 1, -1 do
    local chip = box.roles:Get(i)
    chip.role = p.me.roles[i]
    chip:SetLabel(E.TEXT.roles[chip.role])
    chip:SetChosen(chip.role == p.me.role)
    x = x - (chip:GetWidth() or 0)
    place(chip, box, x, 18)
    x = x - 6
  end
  box.roles:End()
end

local function drawSignup(self, p, y)
  local w, S = self.widgets, self.opts.state
  self:Say(w.signupHeading, E.TEXT.yourSignup, X, y)
  y = y + HEADING_STEP
  local box, m = w.signup, p.me
  openBox(self, box, y)
  local nx = PAD
  place(box.icon, box, PAD, 8)
  if box.icon:SetClass(m.class) then nx = PAD + E.SIZE.me + 12 end
  place(box.name, box, nx, 12)
  box.name:SetTextColor(Frame.color(m.color or C.title))
  box.name:SetText(m.name)
  place(box.class, box, nx, 32)
  box.class:SetText(m.line or "")
  drawRoles(box, p)
  for i, pill in ipairs(E.TEXT.pills) do
    box.pills[i]:SetChosen(m.status == pill[1])
    box.pills[i]:Refresh()
  end
  place(w.note, box, PAD, 102)
  w.save:ClearAllPoints()
  w.save:SetPoint("TOPRIGHT", box, "TOPRIGHT", -PAD, -103)
  w.save:Refresh()
  fillNote(self, p)
  self:fitNote()
  local items = {}
  for _, line in ipairs(p.lines) do items[#items + 1] = { line, 13 } end
  if S.said[p.key] then items[#items + 1] = { S.said[p.key], 13 } end
  if S.sent[p.key] then items[#items + 1] = { S.sent[p.key], 12, C.muted } end
  return sized(box, y, setLines(box, items, 140) + 8)
end

-- Your sign-up for a character that isn't on the roster: no pills, and the two lines that say why.
local function drawUnlisted(self, p, y)
  self:Say(self.widgets.signupHeading, E.TEXT.yourSignup, X, y)
  return drawLines(self, self.widgets.unlisted, titled(p.unlisted), y + HEADING_STEP)
end

local function fillPerson(row_, r)
  local h = r.sub and ROW_SUBBED or ROW
  row_:SetHeight(h)
  local nx = PAD
  place(row_.icon, row_, PAD, (h - E.SIZE.who) / 2)
  if row_.icon:SetClass(r.class) then nx = PAD + E.SIZE.who + 12 end
  place(row_.name, row_, nx, r.sub and 6 or 12)
  row_.name:SetTextColor(Frame.color(r.color or C.title))
  row_.name:SetText(r.name)
  place(row_.sub, row_, nx, 24)
  row_.sub:SetText(r.sub or "")
  row_.status:SetText(r.status)
  row_.status:SetTextColor(Frame.color(C[UI.EventsList.STATUS_INK[r.status] or "muted"]))
  return h
end

local function drawWho(self, p, y)
  local w, who = self.widgets, p.who
  local alpha = p.faded and .55 or 1
  self:Say(w.whoHeading, E.TEXT.whosIn, X, y)
  w.whoMeta:SetLabel(who.meta)
  w.whoHeading:SetAlpha(alpha)
  y = y + HEADING_STEP
  self:Put(w.figures, X, y)
  w.figures:SetAlpha(alpha)
  local tall = w.figures:Set(who.figs)
  if tall > 0 then y = y + tall + GAP end
  if #who.groups > 0 then
    local box = w.who
    openBox(self, box, y)
    box:SetAlpha(alpha)
    box.labels:Begin()
    box.nobody:Begin()
    box.rows:Begin()
    local yy, n = 1, 0
    for i, g in ipairs(who.groups) do
      local label = box.labels:Get(i)
      place(label, box, PAD, yy + 6)
      label:SetLabel(g.label)
      yy = yy + 24
      if #g.rows == 0 then
        local none = box.nobody:Get(i)
        place(none, box, PAD, yy + 2)
        none:Refresh()
        yy = yy + 24
      end
      for _, r in ipairs(g.rows) do
        n = n + 1
        local person = box.rows:Get(n)
        place(person, box, 1, yy)
        yy = yy + fillPerson(person, r)
      end
    end
    box.labels:End()
    box.nobody:End()
    box.rows:End()
    y = sized(box, y, yy + 4)
  end
  if who.summary then y = y + self:Say(w.summary, who.summary, X, y) + GAP end
  return y
end

local function drawPlan(self, p, y)
  if not p.plan then return y end
  self:Say(self.widgets.planHeading, E.TEXT.plan, X, y)
  return drawLines(self, self.widgets.plan, { { p.plan, 14, C.sheetInk } }, y + HEADING_STEP)
end

local PARTS = { "banner", "asked", "word", "notice", "signup", "signupHeading", "unlisted", "figures", "who",
  "whoHeading", "summary", "plan", "planHeading", "post", "edit", "cancel", "undo", "reopen", "undone", "question",
  "confirm", "keep", "told", "shut" }

-- Lays everything out from the top and answers the height. self.p is the page, set by Show.
function Page:layout(env)
  self.widgets = self.widgets or makeWidgets(self)
  local p, w, hooks = self.p, self.widgets, self.opts.hooks
  self.placed = {} -- making the widgets placed one to show it
  self.officer = hooks.officer and hooks.officer(p, env) or nil
  self.word = nil
  if p.state == "open" or (p.state == "group" and p.me) then self.word = ns.Words.forEvent(p.id, p.slug) end
  local y = drawActions(self, p, drawTop(self, p, TOP))
  if p.banner then y = drawLines(self, w.banner, titled(p.banner), y) end
  y = drawAsked(self, p, y)
  y = drawNotice(self, p, drawWord(self, p, y))
  if p.me then y = drawSignup(self, p, y)
  elseif p.unlisted then y = drawUnlisted(self, p, y) end
  if p.who then y = drawPlan(self, p, drawWho(self, p, y)) end
  local optional = {}
  for i, name in ipairs(PARTS) do optional[i] = w[name] end
  self:HideUnplaced(optional)
  return y
end

-- Draws page `p` (UI.Events.page's answer). True when the draw was whole.
function Page:Show(env, p)
  self.p = p
  return self:Draw(env)
end

-- The page on the sheet `sheet`. opts: state (the tab's: closed, away, said, sent, shut, drafts), redraw(), hooks (officer(p,
-- env): what an officer may do on this page, or nil) and act: post(p), signUp(p, status), role(p, role), save(),
-- signUpAnyway(p, word), notNow(p), dismiss(p).
function Page.new(sheet, opts)
  return Kit.screen(setmetatable({ opts = opts }, Page), sheet.frame, nil, sheet.scroll)
end

return Page
