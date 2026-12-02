-- Copy and paste (docs/mockups/addon/Paste.html), drawn on the kit from UI.Paste (the model): a sheet over the window,
-- reached from Settings and /tintean paste, never a tab. A panel for what comes from the website (Ctrl+V, then Enter or
-- Import, which is in the foot bar with the line that says what happened) and one for each string that goes to it (the
-- guild's and each group's; selected for Ctrl+C). What was pasted and not imported stays in its box (Q244).
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, P = UI.Frame, UI.Kit, UI.Paste
local C = UI.COLORS

local T = {}
UI.PasteTab = T

local W = Frame.CONTENT
local PAD_X, PAD_Y, FIELD_GAP = 14, 12, 8
local WIDE = W - 2 * PAD_X
local FROM_H, COPY_H, STRING_GAP = 72, 96, 8

local view -- the widgets, once made

local function close()
  Kit.blurField()
  view.form.sheet:Close()
end

---------------------------------------------------------------------------------------------- the panels

-- A panel of words, with the field under them where it has one.
local function makePanel(parent)
  local panel = Kit.surface(parent, C.lineStrong)
  panel:SetWidth(W)
  panel.words = Kit.text(panel, { size = 13, width = WIDE })
  panel.words:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, -PAD_Y)
  return panel
end

-- Writes `words`, puts `field` (if given) under them, and answers the height the panel then has.
local function fillPanel(panel, words, field)
  panel.words:SetLabel(words)
  local y = PAD_Y + panel.words:GetHeight()
  if field then
    field:ClearAllPoints()
    field:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD_X, -(y + FIELD_GAP))
    y = y + FIELD_GAP + field:GetHeight()
  end
  y = y + PAD_Y
  panel:SetHeight(y)
  return y
end

-- One string for the website. Its field is made with the first string the panel has to hold.
local function showString(panel, o)
  if o.text and not panel.field then
    panel.field = Kit.copyField(panel, { multi = true, width = WIDE, height = COPY_H, size = 12 })
  end
  if panel.field then panel.field:SetShown(o.text ~= nil) end
  if o.text then panel.field:SetCopy(o.text) end
  return fillPanel(panel, o.line, o.text and panel.field or nil)
end

---------------------------------------------------------------------------------------------- drawing

-- What there is to send now.
local function gather()
  local env = Frame.env()
  return P.outgoingAll(env.guild and ns.Sync.slug() or nil, env.guild, ns.state and ns.state.db, env.now)
end

-- The whole sheet from what is held now. The website's box is left as it is.
local function draw()
  view.from.rowH = fillPanel(view.from, P.TEXT.fromHelp, view.box)
  local list, y = view.strings, 0
  local fields = { view.box }
  view.fields = fields
  list.pool:Begin()
  for i, o in ipairs(gather()) do
    if i > 1 then y = y + STRING_GAP end
    local panel = list.pool:Get(o.key)
    panel:ClearAllPoints()
    panel:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
    y = y + showString(panel, o)
    if o.text then fields[#fields + 1] = panel.field end
  end
  list.pool:End()
  list.rowH = y
  list:SetHeight(y)
  Kit.tabOrder(fields)
  view.form:Layout()
end

---------------------------------------------------------------------------------------------- the action

local function context()
  local env = Frame.env()
  local st = ns.state
  return { db = st and st.db, readOnly = st and st.readOnly, slug = ns.Sync.slug(), guildName = env.guildName,
    character = ns.Receive.myName(), now = env.now, boss = env.boss, counters = st and st.counters, date = env.date }
end

local function doImport()
  local good, line
  -- guarded on its own, so that the sheet still says something. What was pasted is only cleared by an import that went.
  if not ns.guard("paste import", function() good, line = P.import(view.box:Value(), context()) end) then
    good, line = false, P.TEXT.unreadable
  end
  if good then
    view.box:SetValue("")
    view.box:Blur()
    -- a pasted group counts at once: its channel, and what waited on its roster
    ns.guard("paste groups changed", ns.Inbox.groupsChanged)
    Frame.refresh(true)
    view.form:Draw(draw)
  end
  view.form:SetError(line, good and C.moss or nil)
end

---------------------------------------------------------------------------------------------- the widgets

local function make()
  local form = Kit.form(Frame.frame, { where = "draw Paste", width = W, close = close, submit = doImport })
  view = { form = form }
  local body = form.body
  local function heading(words)
    local h = form:Add(Kit.heading(body, W))
    h:SetLabel(words)
  end
  heading(P.TEXT.from)
  view.from = form:Add(makePanel(body))
  view.box = Kit.field(view.from, { multi = true, enterSubmits = true, onEnter = doImport, width = WIDE,
    height = FROM_H, size = 12,
    maxLetters = ns.Pack.MAX_CHARS + 1024 }) -- more than the codec reads: a longer paste is cut and refused as cut off
  heading(P.TEXT.forSite)
  view.strings = form:Add(CreateFrame("Frame", nil, body))
  view.strings:SetWidth(W)
  view.strings.pool = Kit.pool(function() return makePanel(view.strings) end)
  form:Add(Kit.text(body, { text = P.TEXT.app, size = 12, color = C.muted, width = W }))
  form.primary:SetLabel(P.TEXT.import)

  -- A sheet left open while the window was shut: what there is to send may have changed since, and the line is old.
  local root = form.sheet.frame
  ns.setScript(root, "OnHide", "hide Paste", function()
    view.away = root:IsShown() -- still "shown" when it is the window that was hidden
  end)
  ns.setScript(root, "OnShow", "show Paste", function()
    if not view.away then return end
    view.away = false
    form:SetError(nil)
    form:Draw(draw)
  end)
end

-- Opens the sheet, what is held for the site selected; the website's box holds what was left in it.
function T.open()
  if not Frame.frame then return false end
  if not view then make() end
  local form = view.form
  view.away = false -- it is drawn below
  form:Open({ title = P.TEXT.title, backLabel = UI.Settings.TEXT.back, back = true })
  form:SetError(nil)
  if form:Draw(draw) and view.fields[2] then view.fields[2]:Focus() end
  return true
end

-- /tintean paste and the Settings button: the window opens (on the tab it was on) and the sheet goes over it.
P.open = function()
  if not Frame.show() then return false end
  return T.open()
end

return T
