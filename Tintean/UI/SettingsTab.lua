-- Settings and the first-run steps, drawn on the kit from UI.Settings (the model): one sheet over the window, never a
-- tab. Settings apply at once. A Clear button asks first, under itself. Also the /tintean commands. Sheets:
-- docs/mockups/addon/rebuild/Settings.html, FirstRun.html, Slash.html; the tour's look: addon-look/Empty.html (a scene
-- per step).
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, St = UI.Frame, UI.Kit, UI.Settings
local C = UI.COLORS

local T = {}
UI.SettingsTab = T

local X, W = Frame.PAD, Frame.CONTENT
local PAD = 14                                   -- words in from a panel's sides
local WIDE = W - 2 * PAD
local ROW_H = 34                                 -- a toggle's row
local HELP_X = 28                                -- a help line, in line with its toggle's sentence
local SIZE_W = 140
local TOUR_TEXT_X = PAD + 144                    -- the tour's words, beside its scene

local Sheet = setmetatable({}, Kit.Screen)
Sheet.__index = Sheet

local sheet, screen                              -- the window's sheet and what is drawn on it, once made
local mode, step                                 -- "settings", "tour" or nil; the step shown
local asked                                      -- the store whose Clear question is open
local least                                      -- how far down the body its button stays, at least
local cleared = {}                               -- stores cleared since Settings opened: they say so

local render

local function applyMinimap()
  local b = UI.Button and UI.Button.frame
  if b then b:SetShown(not UI.minimapHidden()) end
end

-- Opens the sheet, or draws its band again: Settings has Back and its own foot line, the tour its step count and no Back.
local function sync()
  local tour = mode == "tour"
  sheet:Open({ title = UI.TEXT[mode], count = tour and St.step(step, "").count or nil,
    backLabel = St.TEXT.back, back = not tour, foot = not tour and St.statusLine() or nil })
end

-- A question, and the word that one was answered, last only while Settings does.
local function forget()
  asked, cleared = nil, {}
end

function T.close()
  mode = nil
  forget()
  if sheet then sheet:Close() end
end
local close = T.close

local function finishTour()
  St.markTour(time())
  close()
end

---------------------------------------------------------------------------------------------- clearing

-- Each click looks again at what is held: it may be newer than what was drawn.

-- The question's own Clear must never come under the pointer that asked, or a double click would clear unread. It
-- stands well below its button, so it is enough that the button never moves up the screen: closing another question
-- (or a line going) above it is made up by scrolling, and where there isn't that much to scroll back, by leaving room
-- above the button for as long as its question is open.
local function askToClear(block)
  asked, least = nil, nil
  if not (block.store and St.held(block.slug) == block.store) then return render() end
  asked, cleared[block.store] = block.store, nil
  local was, offset = block.buttonY, sheet.scroll:Offset()
  render()
  local want = offset + block.buttonY - was -- the place that leaves the button where it was
  if want < 0 then
    least, want = was - offset, 0
    render()
  end
  sheet.scroll:ScrollTo(want) -- one past the end is brought back, which only moves the button down
end

local function confirmClear(block)
  local store = asked
  asked = nil
  if store == block.store and St.confirmClear(block.slug, store) then
    cleared[store] = true
    Frame.refresh(true)
  end
  render()
end

local function keep()
  asked = nil
  render()
end

-- A Clear button and what comes under it: a line about it, its question, or "Cleared.".
local function makeClear(parent)
  local block = CreateFrame("Frame", nil, parent)
  block.rule = Frame.topRule(block) -- between one group and the next
  block.button = Kit.button(block, { kind = "danger", onClick = function() askToClear(block) end })
  block.note = Kit.text(block, { size = 12, color = C.muted, width = WIDE })
  block.ask = CreateFrame("Frame", nil, block)
  Frame.topRule(block.ask)
  block.question = Kit.text(block.ask, { color = C.title, width = WIDE })
  block.yes = Kit.button(block.ask, { text = St.TEXT.confirmClear, kind = "danger",
    onClick = function() confirmClear(block) end })
  block.no = Kit.button(block.ask, { text = St.TEXT.keep, onClick = keep })
  block.done = Kit.text(block, { text = St.TEXT.cleared, size = 13, width = WIDE })
  return block
end

-- Shows `part` at `y` in `block` with `words`, or hides it for none; answers where what follows it starts.
local function under(block, part, words, y, gap)
  part:SetShown(words ~= nil)
  if not words then return y end
  Kit.place(part, block, 0, y + gap)
  part:SetLabel(words)
  return y + gap + part:GetHeight()
end

-- Places `block` in `panel` (which is `top` down the body) at `at`, and fills it. o: slug (a group's; none for the
-- guild), store, label, question, note, split (a line above it). Answers where it ends in the panel.
local function fillClear(block, panel, top, at, o)
  block.slug, block.store = o.slug, o.store
  block:Show()
  block.rule:SetShown(o.split == true)
  local y = o.split and 10 or 0
  local asking = o.store ~= nil and asked == o.store
  if asking and least then at = math.max(at, least - top - y) end
  block.buttonY = top + at + y
  Kit.place(block, panel, PAD, at)
  block.button:SetLabel(o.label)
  Kit.row(block, { block.button }, 0, y)
  y = under(block, block.note, o.note, y + block.button.height, 6)
  block.ask:SetShown(asking)
  if asking then
    Kit.place(block.ask, block, 0, y + 10)
    Kit.place(block.question, block.ask, 0, 10)
    block.question:SetLabel(o.question)
    local choices = 10 + block.question:GetHeight() + 8
    Kit.row(block.ask, { block.yes, block.no }, 0, choices)
    block.ask:SetSize(WIDE, choices + block.yes.height)
    y = y + 10 + choices + block.yes.height
  end
  y = under(block, block.done, o.store ~= nil and cleared[o.store] and St.TEXT.cleared or nil, y, 8)
  block:SetSize(WIDE, y)
  return at + y
end

---------------------------------------------------------------------------------------------- the widgets

local function toggle(parent, entry)
  local key = entry[1]
  local t = Kit.toggle(parent, { text = entry[2], width = WIDE, onChange = function(_, on)
    St.set(key, on)
    if key == "minimap" then applyMinimap() end
    render()
  end })
  t.key = key
  return t
end

local function pickSize(_, percent)
  if UI.saveSize(percent) then Frame.frame:Fit() end
  render()
end

local TOUR_ACTIONS = {
  next = function() step = step + 1; sync(); render() end,
  back = function() step = step - 1; sync(); render() end,
  skip = finishTour, done = finishTour,
  openSettings = function() finishTour(); T.open("settings") end,
}
local PRIMARY = { next = true, done = true }

local function makeSettings(w, body)
  local function heading() return Kit.heading(body, W) end
  local function panel() return Kit.surface(body, C.lineStrong) end
  local function text(parent, size, ink, width)
    return Kit.text(parent, { size = size, color = ink or C.muted, width = width })
  end

  w.noticesHeading, w.notices, w.waits = heading(), panel(), text(body, 12, nil, W)
  w.toggles = {}
  for i, entry in ipairs(St.TOGGLES) do w.toggles[i] = toggle(w.notices, entry) end

  w.windowHeading, w.window = heading(), panel()
  w.sizeLabel = Kit.text(w.window, { text = St.TEXT.size, color = C.title })
  w.size = Kit.dropdown(w.window, { width = SIZE_W, items = St.sizeItems(), value = UI.loadSize(), onChange = pickSize })
  w.sizeNote = text(w.window, 12, nil, WIDE)

  w.sharingHeading, w.sharing, w.chatFact = heading(), panel(), text(body, 12, nil, W)
  w.share, w.moments = toggle(w.sharing, St.SHARE), toggle(w.sharing, St.MOMENTS)
  w.shareNote = text(w.sharing, 12, nil, WIDE - HELP_X)
  w.momentsHelp = text(w.sharing, 12, nil, WIDE - HELP_X)
  w.combatLog = toggle(w.sharing, St.COMBATLOG)
  w.combatLogHelp = text(w.sharing, 12, nil, WIDE - HELP_X)
  w.sendChat = toggle(w.sharing, St.CHAT)
  w.sendChatHelp = text(w.sharing, 12, nil, WIDE - HELP_X)

  w.dataHeading, w.data = heading(), panel()
  w.refills = text(w.data, 13, C.body, WIDE)
  w.guildClear = makeClear(w.data)

  w.groupsHeading, w.groups = heading(), panel()
  w.groupRefills = text(w.groups, 13, C.body, WIDE)
  w.groupClears = Kit.pool(function() return makeClear(w.groups) end)

  w.paste = Kit.button(body, { text = St.TEXT.paste, onClick = function() close(); UI.Paste.open() end })
  w.tour = Kit.button(body, { text = St.TEXT.tour, onClick = function() T.open("tour") end })
end

local function makeTour(w, body)
  w.tourHeading = Kit.heading(body, W)
  w.step = Kit.surface(body, C.lineStrong)
  w.scene = Kit.scene(w.step)
  Kit.place(w.scene, w.step, PAD - 1, PAD - 1)
  w.lines = {}
  for i = 1, 2 do w.lines[i] = Kit.text(w.step, { color = C.title, width = W - TOUR_TEXT_X - PAD }) end
  w.tourButtons = {}
  for key, act in pairs(TOUR_ACTIONS) do
    w.tourButtons[key] = Kit.button(body, { text = St.TEXT[key], kind = PRIMARY[key] and "primary" or "ghost",
      onClick = act })
  end
end

-- Every part either layout may place on the body.
local function parts(w)
  local list = { w.noticesHeading, w.notices, w.waits, w.windowHeading, w.window, w.sharingHeading, w.sharing,
    w.chatFact, w.dataHeading, w.data, w.groupsHeading, w.groups, w.paste, w.tour, w.tourHeading, w.step }
  for _, b in pairs(w.tourButtons) do list[#list + 1] = b end
  return list
end

---------------------------------------------------------------------------------------------- drawing

-- A heading at `y`; answers where what is under it starts.
local function head(self, widget, words, y)
  self:Say(widget, words, X, y)
  return y + Kit.Screen.HEADING_STEP
end

-- Shows a panel at `y`, to be filled and then closed with `closed`.
local function open(self, panel, y)
  self:Put(panel, X, y)
  panel:Show()
end

local function closed(panel, y, height)
  panel:SetSize(W, height)
  return y + height
end

-- Words at (x, y) in `panel`; answers where they end.
local function line(widget, panel, words, x, y)
  Kit.place(widget, panel, x, y)
  widget:SetLabel(words)
  return y + widget:GetHeight()
end

local function placeToggle(t, panel, y)
  Kit.place(t, panel, PAD, y)
  t:SetOn(St.get(t.key))
  t:Refresh()
  return y + t:GetHeight()
end

local function layoutNotices(self, w, y)
  y = head(self, w.noticesHeading, St.TEXT.notices, y)
  open(self, w.notices, y)
  local at = 4
  for _, t in ipairs(w.toggles) do at = placeToggle(t, w.notices, at) end
  y = closed(w.notices, y, at + 4) + 6
  return y + self:Say(w.waits, St.TEXT.waits, X, y) + Kit.Screen.GAP
end

local function layoutWindow(self, w, y)
  y = head(self, w.windowHeading, St.TEXT.window, y)
  open(self, w.window, y)
  Kit.place(w.sizeLabel, w.window, PAD, 4 + (ROW_H - w.sizeLabel:GetHeight()) / 2)
  Kit.place(w.size, w.window, W - PAD - SIZE_W, 6)
  w.size:SetValue(UI.loadSize())
  local at = line(w.sizeNote, w.window, St.TEXT.sizeNote, PAD, 4 + ROW_H + 6)
  return closed(w.window, y, at + 10) + Kit.Screen.GAP
end

local function layoutSharing(self, w, y)
  y = head(self, w.sharingHeading, St.TEXT.sharing, y)
  open(self, w.sharing, y)
  local at = 4
  for _, row in ipairs({ { w.share, w.shareNote, St.TEXT.shareNote },
    { w.moments, w.momentsHelp, St.TEXT.momentsHelp }, { w.combatLog, w.combatLogHelp, St.TEXT.combatLogHelp },
    { w.sendChat, w.sendChatHelp, St.TEXT.chatHelp } }) do
    at = placeToggle(row[1], w.sharing, at)
    at = line(row[2], w.sharing, row[3], PAD + HELP_X, at - 4) + 8
  end
  y = closed(w.sharing, y, at + 4) + 6
  return y + self:Say(w.chatFact, St.TEXT.chatFact, X, y) + Kit.Screen.GAP
end

local function layoutData(self, w, env, y)
  y = head(self, w.dataHeading, St.TEXT.data, y)
  open(self, w.data, y)
  local at = line(w.refills, w.data, St.TEXT.refills, PAD, PAD) + 10
  at = fillClear(w.guildClear, w.data, y, at,
    { store = env.guild, label = St.TEXT.clear, question = St.TEXT.askClear })
  return closed(w.data, y, at + PAD) + Kit.Screen.GAP
end

local function layoutGroups(self, w, groups, y)
  y = head(self, w.groupsHeading, St.TEXT.groups, y)
  open(self, w.groups, y)
  local at = line(w.groupRefills, w.groups, St.TEXT.groupRefills, PAD, PAD) + 10
  w.groupClears:Begin()
  for i, g in ipairs(groups) do -- one to a row: a group's name can be long
    local block = w.groupClears:Get(g.slug)
    if i > 1 then at = at + 10 end
    at = fillClear(block, w.groups, y, at, { slug = g.slug, store = g.group, label = g.label, question = g.question,
      note = g.note, split = i > 1 })
  end
  w.groupClears:End()
  return closed(w.groups, y, at + PAD) + Kit.Screen.GAP
end

local function layoutSettings(self, env)
  local w = self.widgets
  local y = layoutNotices(self, w, Kit.Screen.TOP)
  y = layoutWindow(self, w, y)
  y = layoutSharing(self, w, y)
  -- with no guild there is no guild data to head or clear
  local guild = not env.noGuild and env.guild or nil
  local groups = St.groups()
  if not env.noGuild then y = layoutData(self, w, env, y) end
  if #groups > 0 then y = layoutGroups(self, w, groups, y) end
  -- a question goes with what it was about: it doesn't come back if that does
  local there = asked ~= nil and asked == guild
  for _, g in ipairs(groups) do there = there or asked == g.group end
  if not there then asked = nil end
  self:Row({ w.paste, w.tour }, y)
  return y + w.paste.height + 8
end

local function layoutTour(self, env)
  local w, s = self.widgets, St.step(step, env.guildName)
  local y = head(self, w.tourHeading, s.title, Kit.Screen.TOP)
  open(self, w.step, y)
  w.scene:SetArt(s.scene)
  local at = PAD
  for i, words in ipairs(w.lines) do
    words:SetShown(s.body[i] ~= nil)
    if s.body[i] then at = line(words, w.step, s.body[i], TOUR_TEXT_X, at) + 8 end
  end
  y = closed(w.step, y, math.max(at, PAD + w.scene:GetHeight()) + PAD) + Kit.Screen.GAP
  local buttons = {}
  for i, key in ipairs(s.buttons) do buttons[i] = w.tourButtons[key] end
  self:Row(buttons, y)
  return y + buttons[1].height + 8
end

-- Every widget, made at the first draw (inside its boundary).
local function make(body)
  local w = {}
  makeSettings(w, body)
  makeTour(w, body)
  w.parts = parts(w)
  for _, part in ipairs(w.parts) do part:Hide() end
  return w
end

function Sheet:layout(env)
  self.widgets = self.widgets or make(self.body)
  local height = (mode == "tour" and layoutTour or layoutSettings)(self, env)
  self:HideUnplaced(self.widgets.parts)
  return height
end

function render()
  -- nothing is drawn where it can't be seen: text given to what is hidden may stay blank
  if not (mode and sheet and sheet.frame:IsVisible()) then return end
  screen.where = mode == "tour" and "draw Tour" or "draw Settings"
  screen:Draw(Frame.env())
end

local function build()
  sheet = Frame.frame:Sheet({ close = T.close })
  screen = Kit.screen(setmetatable({}, Sheet), sheet.frame, nil, sheet.scroll)
  ns.setScript(sheet.frame, "OnHide", "hide Settings", T.close) -- the window shut: the sheet is not still open
end

-- Opens the sheet ("settings" or "tour") over the window.
function T.open(which)
  if not Frame.frame then return false end
  if not sheet then build() end
  mode, step = which, 1
  forget()
  sync()
  screen:Top()
  render()
  return true
end

-- The window on `tab`, or on the sheet ("settings"), as Frame.show(key) asks.
UI.openSheet = function(which) return T.open(which) end

---------------------------------------------------------------------------------------------- commands

local function say(s) ns.print(s) end

-- Handles a /tintean line the loader doesn't own. True when it did something.
function ns.slash(msg)
  local r = St.route(msg)
  local k = r[1]
  if k == "open" then return Frame.show()
  elseif k == "tab" then return Frame.show(r[2])
  elseif k == "settings" then return Frame.show("settings")
  elseif k == "tour" then Frame.show(); return T.open("tour")
  elseif k == "minimap" then
    St.flip("minimap")
    applyMinimap()
    render()
    return true
  elseif k == "paste" then
    if UI.Paste and UI.Paste.open then UI.Paste.open(); return true end
  elseif k == "help" then
    say(ns.tag .. " " .. ns.version .. ". " .. St.TEXT.helpHead)
    for _, l in ipairs(St.HELP) do say(l) end
    return true
  end
  say(St.unknown(r[2] or "paste"))
  return true
end

-- Once, ten seconds after the first login with the addon, never in combat (retried every ten seconds until it can).
local attempt

local function attemptLater()
  if C_Timer and C_Timer.After then C_Timer.After(10, ns.guarded("tour timer", function() attempt() end)) end
end

function attempt()
  if not St.tourDue() then return end
  if InCombatLockdown() or not (ns.state and ns.state.db) then return attemptLater() end
  if Frame.show() then T.open("tour") end
end
T.attempt = attempt

if type(CreateFrame) == "function" then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_LOGIN")
  ns.onEvent(ev, "tour", attemptLater)
end

return T
