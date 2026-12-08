-- The Tinteán window: our own frame, dusk colours, no Blizzard frame art (README, "The frame"). The shell, its
-- sheets and Escape are Kit.window's (Kit/Window.lua); the header, the tabs and the status line are painted here.
-- Made once at PLAYER_LOGIN, hidden; opening and closing it only shows and hides it, so both work in combat.
-- No protected frame is touched. What fails here lands in the guard of whatever called (decisions.md, M41.2).
-- Tabs come from UI.registerTab (Model.lua); a tab's panel is a child frame handed to its `build(panel)`.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = {}
UI.Frame = Frame
UI.Kit = {} -- the widgets in UI/Kit/, which load after this file

Frame.NAME = "TinteanFrame"
Frame.W, Frame.H = 720, 660 -- the design size; Kit.window makes it smaller on a short screen
Frame.PAD = 16              -- the screens' left margin
Frame.CONTENT = Frame.W - 34 -- their content's width: the margin each side, inside the window's line
local TITLE_H, TABS_H, FOOT_H = 100, 36, 30 -- TITLE_H is the painted header's height
local TAB_ICON, TAB_ICON_W = { events = true, bulletins = true, roster = true }, 21 -- 15 px icon + 6 before the word
local NAME_W = 380 -- the most the header's name takes
local HEAD_SCALE = 1.25 -- the least the header's 512 x 128 texels are drawn at; more where the window is wider

local C = UI.COLORS

local function color(c) return c[1], c[2], c[3], c[4] end

local function fill(parent, c, layer)
  local t = parent:CreateTexture(nil, layer or "BACKGROUND")
  t:SetColorTexture(color(c))
  return t
end

-- Our font on a font string or an edit box where it can be drawn, the game's own otherwise.
local function setFont(obj, size, which)
  local path = UI.ownFont(which or "body", GetLocale())
  if not (path and obj:SetFont(path, size, "")) then obj:SetFont(STANDARD_TEXT_FONT, size, "") end
end
Frame.setFont = setFont

-- A line of text in that font.
local function text(parent, size, c, which)
  local fs = parent:CreateFontString(nil, "OVERLAY")
  setFont(fs, size, which)
  fs:SetTextColor(color(c))
  fs:SetJustifyH("LEFT")
  return fs
end
Frame.text = text
Frame.color = color

-- How far a view can scroll: what the content has beyond it. An offset is kept between the top and there.
function Frame.scrollRange(view, content) return math.max(content - view, 0) end
function Frame.scrollClamp(offset, view, content)
  return math.min(math.max(offset, 0), Frame.scrollRange(view, content))
end

local function number(v) return type(v) == "number" and v or 0 end

-- Moves a scroll frame over `child` to `offset`, kept within the content.
function Frame.scrollTo(sf, child, offset)
  sf:SetVerticalScroll(Frame.scrollClamp(offset, number(sf:GetHeight()), number(child:GetHeight())))
end

-- The mouse wheel on a scroll frame over `child`: `step` pixels a notch (40). `after`, if given, runs once it has moved.
function Frame.wheel(sf, child, step, after)
  sf:EnableMouseWheel(true)
  ns.setScript(sf, "OnMouseWheel", "scroll", function(self, delta)
    Frame.scrollTo(self, child, number(self:GetVerticalScroll()) - delta * (step or 40))
    if after then after() end
  end)
end

-- Pure parts. The header's texture coordinates for a window `w` wide: the picture is cropped, never stretched, and a
-- window narrower than the picture shows less of its width, moved right so the fire stays clear of the name.
function Frame.headerCrop(w)
  local scale = math.max(HEAD_SCALE, (w - 2) / UI.Art.HEADER.w)
  return UI.Art.header((w - 2) / scale, TITLE_H / scale, 1)
end

-- The faction chip: its word and ink for the game's English faction name, nothing when the game doesn't say.
function Frame.chipFor(faction)
  if faction == "Horde" then return UI.TEXT.horde, C.hordeInk end
  if faction == "Alliance" then return UI.TEXT.alliance, C.allianceInk end
  return nil
end

-- A colour moved toward white (t > 0) or black (t < 0).
function Frame.mix(c, t)
  local target = t > 0 and 1 or 0
  t = math.abs(t)
  return { c[1] + (target - c[1]) * t, c[2] + (target - c[2]) * t, c[3] + (target - c[3]) * t, c[4] }
end

-- What a button looks like: lit has a gold edge and a step lighter; pressed is a step darker and sits a pixel lower.
-- look = { bg, edge }, or { wash = true } for a link or a row (with `lit` and `pressed` where the dusk washes wouldn't
-- show). Returns face colour, edge colour, label offset.
function Frame.feelColors(look, hot, down)
  if look.wash then
    if down then return look.pressed or C.washDown, C.clear, -1 end
    return hot and (look.lit or C.wash) or C.clear, C.clear, 0
  end
  if down then return Frame.mix(look.bg, -.3), look.edge, -1 end
  if hot then return Frame.mix(look.bg, .08), C.gold, 0 end
  return look.bg, look.edge, 0
end

local function guildName(g)
  if g and type(g.name) == "string" then return g.name end
  local name = GetGuildInfo("player")
  return type(name) == "string" and name or ""
end

-- The inputs of the status line and the tooltip, read from what the addon holds now.
function Frame.env()
  local g = ns.Sync.guild()
  local noGuild = UI.guildless()
  local peer = ns.lastPeer
  if noGuild then peer = ns.lastGroupPeer end
  local _, online = GetNumGuildMembers() -- total, online
  return { guild = g, circles = ns.Sync.live(), guildName = guildName(g), noGuild = noGuild,
    peer = peer, now = time(), date = date, inbox = ns.inbox, groupsInbox = ns.inboxGroupsState,
    player = (UnitName("player")), character = ns.Receive.myName(), boss = ns.Gate.encounter() == true,
    note = UI.statusNote, online = type(online) == "number" and online or nil }
end

-- The red count: a round disc (the white disc on ui.tga tinted C.count; a plain colour rectangle for a sheet without
-- one) with the number over it. Used by the tab badges and the minimap button. Starts hidden.
function Frame.badge(parent, size)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(size, size)
  local bg = f:CreateTexture(nil, "ARTWORK")
  if not Frame.sprite(bg, "disc", C.count) then bg:SetColorTexture(color(C.count)) end
  bg:SetAllPoints()
  local fs = text(f, 11, C.countInk)
  fs:SetPoint("CENTER", 0, 0)
  fs:SetJustifyH("CENTER")
  local b = { frame = f, fs = fs }
  -- text set while the frame is hidden is drawn blank: give it again each time the frame is shown
  ns.setScript(f, "OnShow", "show badge", function() if b.s then b.fs:SetText(b.s) end end)
  f:Hide()
  return b
end

-- Shows n on a badge, or hides it for none. Shown first, then the text.
function Frame.setBadge(b, n)
  local s = UI.countText(n)
  b.s = s
  if s then
    b.frame:Show()
    b.fs:SetText(s)
  else
    b.frame:Hide()
  end
end

-- Draws a button in its state. Needs b.edge and b.face (coloured rectangles), optionally b.under, b.label, b.anchor.
function Frame.paint(b)
  local look = b.look
  local dy = 0
  if look then
    local face, edge
    face, edge, dy = Frame.feelColors(look, b.hot, b.down)
    if b.face then b.face:SetColorTexture(color(face)) end
    if b.edge then b.edge:SetColorTexture(color(edge)) end
  end
  if b.under then
    if look and look.chosen then b.under:Show() else b.under:Hide() end
  end
  local a = b.anchor
  if a and b.label then
    b.label:ClearAllPoints()
    b.label:SetPoint(a[1], a[2], a[3] + dy)
  end
end

-- Makes a button answer the pointer. Scripts are set once; state lives on the button.
function Frame.feel(b)
  local function set(k, v) return function() b[k] = v; if k == "hot" and not v then b.down = false end; Frame.paint(b) end end
  ns.setScript(b, "OnEnter", "enter button", set("hot", true))
  ns.setScript(b, "OnLeave", "leave button", set("hot", false))
  ns.setScript(b, "OnMouseDown", "press button", set("down", true))
  ns.setScript(b, "OnMouseUp", "release button", set("down", false))
  -- one hidden under the pointer gets no OnLeave, and must not come back lit. b.onHidden: what else its owner does
  ns.setScript(b, "OnHide", "hide button", function()
    b.hot, b.down = false, false
    Frame.paint(b)
    if b.onHidden then b.onHidden(b) end
  end)
end

-- The two rectangles a button or a box is drawn with: b.edge, and b.face a pixel inside it.
function Frame.faces(b)
  b.edge, b.face = fill(b, C.line, "BACKGROUND"), fill(b, C.line, "BACKGROUND")
  b.edge:SetAllPoints()
  b.face:SetPoint("TOPLEFT", 1, -1)
  b.face:SetPoint("BOTTOMRIGHT", -1, 1)
  b.face:SetDrawLayer("BACKGROUND", 1)
end

-- The gold underline of a chosen pill or chip: b.under.
function Frame.underline(b)
  b.under = fill(b, C.gold, "OVERLAY")
  b.under:SetPoint("BOTTOMLEFT", 1, 1)
  b.under:SetPoint("BOTTOMRIGHT", -1, 1)
  b.under:SetHeight(2)
end

-- One line of a chevron (two make it: sign 1 and -1; our fonts have no arrow glyphs). Its point is at (x, y) from
-- `rel`'s `relPoint`, and dir -1 points left, 1 right; when `upright` (a caret), -1 points down, 1 up. Eight pixels
-- across the point; the caller colours it.
function Frame.chevronLine(t, rel, relPoint, x, y, dir, sign, upright)
  local back, out = -dir * 2.1, sign * 2.1 -- along the way it points, and across it
  t:SetSize(6, 2)
  t:SetPoint("CENTER", rel, relPoint, x + (upright and out or back), y + (upright and back or out))
  if t.SetRotation then t:SetRotation(math.rad(45) * sign * -dir) end -- without it the lines lie flat
end

-- The line that divides a row of a list, or a bar, from what is above it; on `layer` ("ARTWORK").
function Frame.topRule(f, layer)
  local rule = fill(f, C.line, layer or "ARTWORK")
  rule:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
  rule:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
  rule:SetHeight(1)
  return rule
end

-- A whole chevron in `c`: two textures of `parent`, placed as Frame.chevronLine says.
function Frame.chevron(parent, c, relPoint, x, y, dir)
  for _, sign in ipairs({ 1, -1 }) do
    Frame.chevronLine(Frame.fill(parent, c, "ARTWORK"), parent, relPoint, x, y, dir, sign)
  end
end

-- The dark line a pixel round a frame, so that it holds against what is under it.
function Frame.outerLine(f)
  local outer = fill(f, C.outer, "BACKGROUND")
  outer:SetPoint("TOPLEFT", -1, 1)
  outer:SetPoint("BOTTOMRIGHT", 1, -1)
  outer:SetDrawLayer("BACKGROUND", -8)
end

-- A cross `size` across, in the middle of `parent`, drawn as two lines.
function Frame.cross(parent, c, size)
  for _, turn in ipairs({ 45, -45 }) do
    local line = fill(parent, c, "ARTWORK")
    line:SetSize(size, 2)
    line:SetPoint("CENTER")
    if line.SetRotation then line:SetRotation(math.rad(turn)) end
  end
end

-- Draws a sprite of ui.tga on a texture, tinted. False, and nothing done, for a name the sheet hasn't got.
function Frame.sprite(t, name, tint)
  local l, r, top, bottom = UI.Art.sprite(name)
  if not l then return false end
  t:SetTexture(UI.Art.path(UI.Art.UI))
  t:SetTexCoord(l, r, top, bottom)
  t:SetVertexColor(color(tint))
  return true
end

local function button(parent, w, h, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  b:RegisterForClicks("LeftButtonUp")
  ns.setScript(b, "OnClick", "click", function() onClick() end)
  return b
end

Frame.fill, Frame.button = fill, button

-- A button on a window's top strip, `w` by 28: its own face and edge, answering the pointer.
function Frame.headButton(parent, w, onClick)
  local b = button(parent, w, 28, onClick)
  Frame.faces(b)
  b.look = { bg = C.headBtn, edge = C.headEdge }
  Frame.feel(b)
  Frame.paint(b)
  return b
end

-- The one that shuts a window: a cross.
function Frame.closeButton(parent, onClick)
  local b = Frame.headButton(parent, 28, onClick)
  Frame.cross(b, C.body, 14)
  return b
end

local function select_(key)
  if Frame.onSelect then Frame.onSelect(key) end -- a tab lets go of the keyboard when another is chosen
  Frame.current = key
  for k, t in pairs(Frame.tabs or {}) do
    local on = k == key
    t.panel:SetShown(on)
    t.rule:SetColorTexture(color(C.gold))
    t.rule:SetShown(on)
    if t.icon then t.icon:SetVertexColor(color(on and C.title or C.body)) end
    t.label:SetTextColor(color(on and C.title or C.body))
  end
  local def = UI.tabs[key]
  if def and def.refresh then def.refresh(Frame.tabs[key].panel) end
end

-- The quieter gold rule (2 px, .45) under a button's word while the pointer is on it. `applies()` (optional) says
-- whether it shows (a chosen tab keeps its own rule); `onHover(on)` (optional) lets the button light more of itself.
function Frame.hoverRule(b, name, applies, onHover)
  local rule = fill(b, C.gold, "OVERLAY")
  rule:SetPoint("BOTTOMLEFT", 0, 0)
  rule:SetPoint("BOTTOMRIGHT", 0, 0)
  rule:SetHeight(2)
  rule:Hide()
  ns.setScript(b, "OnEnter", "enter " .. name, function()
    if applies and not applies() then return end
    rule:SetColorTexture(C.gold[1], C.gold[2], C.gold[3], .45)
    rule:Show()
    if onHover then onHover(true) end
  end)
  ns.setScript(b, "OnLeave", "leave " .. name, function()
    if applies and not applies() then return end
    rule:Hide()
    if onHover then onHover(false) end
  end)
  return rule
end

-- Makes the button and panel for a tab that has none yet; later registrations of the same key bring a `build`.
local function makeTab(f, def)
  local key = def.key
  local t = {}
  local b = button(f, 90, TABS_H, function() select_(key) end)
  t.button = b
  if TAB_ICON[key] and UI.Art.sprite(key) then
    t.icon = b:CreateTexture(nil, "ARTWORK")
    Frame.sprite(t.icon, key, C.body)
    t.icon:SetSize(15, 15)
    t.icon:SetPoint("LEFT", 12, 0)
  end
  t.iconW = t.icon and TAB_ICON_W or 0
  t.label = text(b, 14, C.body)
  t.label:SetPoint("LEFT", 12 + t.iconW, 0)
  t.label:SetText(def.label)
  local w = t.label:GetStringWidth()
  t.textW = type(w) == "number" and w or 60
  t.badge = Frame.badge(b, 18)
  t.badge.frame:SetPoint("LEFT", b, "LEFT", 12 + t.iconW + t.textW + 6, 0)
  t.rule = Frame.hoverRule(b, "tab", function() return Frame.current ~= key end)
  local panel = CreateFrame("Frame", nil, f)
  panel:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -(TITLE_H + TABS_H + 2))
  panel:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, FOOT_H + 2)
  panel:Hide()
  local head = text(panel, 20, C.title, "display")
  head:SetPoint("TOPLEFT", 16, -14)
  local hr = fill(panel, C.gold, "ARTWORK")
  hr:SetPoint("TOPLEFT", 16, -42)
  hr:SetSize(28, 2)
  t.panel, t.head, t.hr = panel, head, hr
  return t
end

-- Brings the tab strip in line with the registry: new tabs made, tabs shown or hidden by their `visible()`,
-- and a tab registered again takes its new heading and `build`. Cheap when nothing changed.
function Frame.syncTabs()
  local f = Frame.frame
  if not f then return end
  for key, def in pairs(UI.tabs) do
    local t = Frame.tabs[key]
    if not t then
      t = makeTab(f, def)
      Frame.tabs[key] = t
    end
    if t.def ~= def then
      t.def = def
      t.head:SetText(def.heading or def.label)
      t.label:SetText(def.label)
    end
    if def.build and t.built ~= def.build then
      t.built = def.build
      ns.guard("build " .. key, def.build, t.panel) -- one that fails leaves the rest of the window to be made
    end
  end
  local list = UI.tabList()
  local sig, left, shown = {}, 8, {}
  for _, def in ipairs(list) do
    local t = Frame.tabs[def.key]
    sig[#sig + 1] = def.key
    shown[def.key] = true
    local width = 12 + t.iconW + t.textW + 12 + (def.count and 24 or 0)
    t.button:SetWidth(width)
    t.button:ClearAllPoints()
    t.button:SetPoint("TOPLEFT", f, "TOPLEFT", left, -(TITLE_H + 1))
    t.button:SetShown(not f.sheet) -- a sheet's band takes the tab strip's place, and their red counts
    left = left + width + 2
  end
  if f.gear then f.gear:SetShown(not f.sheet) end
  for key, t in pairs(Frame.tabs) do
    if not shown[key] then
      t.button:Hide()
      t.panel:Hide()
    end
  end
  local joined = table.concat(sig, ",")
  local changed = Frame.layout ~= joined
  Frame.layout = joined
  if Frame.current and not shown[Frame.current] then
    Frame.current = nil
    if list[1] then select_(list[1].key) end
  end
  return changed
end
UI.onTabs = function() Frame.syncTabs() end

-- The line at the foot: the open sheet's own (its head's `foot`), else the status line.
function Frame.drawFoot(env)
  local f = Frame.frame
  if not (f and f.status) then return end
  local head = f.sheet and f.sheet.head
  f.status:SetText(head and head.foot or UI.statusLine(env or Frame.env()))
end

function Frame.build()
  if Frame.frame then return Frame.frame end
  local f = UI.Kit.window({
    name = Frame.NAME, width = Frame.W, height = Frame.H, header = TITLE_H, band = TABS_H, footer = FOOT_H,
    loadPlace = UI.loadPosition, savePlace = UI.savePosition,
    size = function() return UI.loadSize() / 100 end,
    hide = function() Frame.hide() end,
    -- If anything other than Frame.show ever shows the window, the tab still draws (the signature skips a repeat)
    onShow = function() Frame.refreshTab() end,
    onHide = function() if Frame.onHide then Frame.onHide() end end,
    onSheet = function() Frame.syncTabs(); Frame.drawFoot() end,
  })
  Frame.frame, Frame.tabs = f, {}

  -- the painted header: the picture cropped to the window (never stretched), the mark and the word over it
  local bar = fill(f, C.surface, "BACKGROUND")
  bar:SetPoint("TOPLEFT", 1, -1)
  bar:SetPoint("TOPRIGHT", -1, -1)
  bar:SetHeight(TITLE_H)
  local pic = f:CreateTexture(nil, "ARTWORK")
  pic:SetDrawLayer("ARTWORK", -1)
  pic:SetTexture(UI.Art.path(UI.Art.HEADER))
  pic:SetTexCoord(Frame.headerCrop(Frame.W))
  pic:SetPoint("TOPLEFT", 1, -1)
  pic:SetPoint("TOPRIGHT", -1, -1)
  pic:SetHeight(TITLE_H)
  local rule = fill(f, C.line, "BORDER")
  rule:SetPoint("TOPLEFT", 1, -(TITLE_H + 1))
  rule:SetPoint("TOPRIGHT", -1, -(TITLE_H + 1))
  rule:SetHeight(1)
  -- the mark, 24 px (brand/README.md); the dusk colours it is drawn in
  local mark = f:CreateTexture(nil, "ARTWORK")
  mark:SetTexture("Interface\\AddOns\\Tintean\\mark")
  mark:SetSize(24, 24)
  mark:SetPoint("LEFT", f, "TOPLEFT", 12, -20)
  local wm = text(f, 14, C.body, "display")
  wm:SetPoint("LEFT", mark, "RIGHT", 10, 0)
  wm:SetText(UI.TEXT.wordmark)
  wm:SetShadowOffset(1, -1)
  wm:SetShadowColor(0, 0, 0, .6)
  -- the big name at the bottom (UI.headerName), with the faction chip beside it
  f.headerName = text(f, 26, C.title, "display")
  f.headerName:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 14, -(TITLE_H - 10))
  f.headerName:SetWidth(NAME_W)
  f.headerName:SetWordWrap(false)
  f.headerName:SetShadowOffset(1, -1)
  f.headerName:SetShadowColor(0, 0, 0, .6)
  local chip = CreateFrame("Frame", nil, f)
  chip:SetSize(60, 20)
  chip:SetPoint("BOTTOMLEFT", f.headerName, "BOTTOMRIGHT", 10, 3)
  fill(chip, C.headEdge, "BACKGROUND"):SetAllPoints()
  local face = fill(chip, C.headBtn, "BACKGROUND")
  face:SetPoint("TOPLEFT", 1, -1)
  face:SetPoint("BOTTOMRIGHT", -1, 1)
  face:SetDrawLayer("BACKGROUND", 1)
  f.chipText = text(chip, 10, C.muted)
  f.chipText:SetPoint("CENTER")
  f.chipText:SetJustifyH("CENTER")
  chip:Hide()
  f.chip = chip

  local x = Frame.closeButton(f, function() Frame.hide() end)
  x:SetPoint("RIGHT", f, "TOPRIGHT", -7, -20)
  f.close = x
  -- Settings: the last word of the tab band, at its right end (option C). A sheet's band takes the strip's place, so
  -- the word goes while one is open and Back is the way out.
  local gear = button(f, 80, TABS_H, function() Frame.show("settings") end)
  gear:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -(TITLE_H + 1))
  local cog = gear:CreateTexture(nil, "ARTWORK")
  Frame.sprite(cog, "cog", C.body)
  cog:SetSize(16, 16)
  cog:SetPoint("LEFT", 12, 0)
  gear.icon = cog
  local gl = text(gear, 14, C.body)
  gl:SetPoint("LEFT", 12 + 16 + 6, 0)
  gl:SetText(UI.TEXT.settings)
  local gw = gl:GetStringWidth()
  gear:SetWidth((type(gw) == "number" and gw or 60) + 12 + 16 + 6 + 12) -- the band's own 12 px each side of the content
  gear.label = gl
  Frame.hoverRule(gear, "settings", nil, function(on) cog:SetVertexColor(color(on and C.gold or C.body)) end)
  f.gear = gear

  -- foot: the status line
  local foot = fill(f, C.surface, "BACKGROUND")
  foot:SetPoint("BOTTOMLEFT", 1, 1)
  foot:SetPoint("BOTTOMRIGHT", -1, 1)
  foot:SetHeight(FOOT_H)
  local frule = fill(f, C.line, "BORDER")
  frule:SetPoint("BOTTOMLEFT", 1, FOOT_H + 1)
  frule:SetPoint("BOTTOMRIGHT", -1, FOOT_H + 1)
  frule:SetHeight(1)
  f.status = text(f, 12, C.muted)
  f.status:SetPoint("LEFT", f, "BOTTOMLEFT", 14, FOOT_H / 2 + 1)
  f.status:SetWidth(Frame.W - 28)
  f.status:SetWordWrap(false)

  -- tabs and their panels
  local trule = fill(f, C.line, "BORDER")
  trule:SetPoint("TOPLEFT", 1, -(TITLE_H + TABS_H + 1))
  trule:SetPoint("TOPRIGHT", -1, -(TITLE_H + TABS_H + 1))
  trule:SetHeight(1)
  Frame.syncTabs()
  Frame.refresh(true)
  return f
end

-- The status line, the header's name and the red counts, from what the addon holds now. What is waiting is
-- worked out once and fed to the tab badges and the minimap's. A shut window is not drawn into unless `force`.
function Frame.refresh(force)
  local f = Frame.frame
  if not f then return end
  local events, bulletins = UI.waiting()
  if force or Frame.isShown() then
    Frame.syncTabs()
    local env = Frame.env()
    local name = UI.headerName(env)
    f.headerName:SetWidth(NAME_W) -- measured at full width: the last name may have been shorter
    f.headerName:SetText(name or "")
    local gw = f.headerName:GetStringWidth()
    if type(gw) == "number" and gw > 0 then f.headerName:SetWidth(math.min(gw + 2, NAME_W)) end
    local word, ink = Frame.chipFor((UnitFactionGroup("player")))
    if word and name then
      f.chipText:SetText(word)
      f.chipText:SetTextColor(color(ink))
      f.chip:Show()
    else
      f.chip:Hide()
    end
    Frame.drawFoot(env)
    for key, t in pairs(Frame.tabs or {}) do
      local def = UI.tabs[key]
      local n = def and def.count and def.count(events, bulletins) or nil
      Frame.setBadge(t.badge, n)
    end
  end
  if Frame.onRefresh then Frame.onRefresh(events, bulletins) end
end

-- Takes away the painted heading of tab `key`, for one that draws its headings with its content.
function Frame.hideHeading(key)
  local tab = Frame.tabs[key]
  if tab then tab.head:Hide(); tab.hr:Hide() end
end

-- *Post in guild chat*: `line`, as the player, and only from a click. During the chat lockdown nothing is sent. True
-- when the game took it.
function Frame.postInGuildChat(line)
  local info = type(C_ChatInfo) == "table" and C_ChatInfo or {}
  local ok, locked = ns.call("chat lockdown", info.InChatMessagingLockdown)
  if ok and locked == true then return false end
  return (ns.call("guild chat", info.SendChatMessage or SendChatMessage, line, "GUILD"))
end

function Frame.isShown()
  return Frame.frame ~= nil and Frame.frame:IsShown() == true
end

-- Opens on `key` (a tab on the strip; anything else keeps the tab it was on, else the first).
function Frame.show(key)
  local f = Frame.build()
  local sheet = key == "settings" and key or nil -- not a tab: the sheet laid over the one that is open
  local list, listed = UI.tabList(), false
  for _, def in ipairs(list) do listed = listed or def.key == key end -- with no guild, some are left off
  if not listed then key = Frame.current or (list[1] or {}).key
  else f:CloseSheets() end -- a tab was asked for: its sheets give way
  f:Fit() -- the screen, or the interface's scale, may have changed since
  f:Show() -- shown first: text is set only where it can be seen (the header, status line, tabs, EventsTab render)
  Frame.refresh(true)
  if key then select_(key) end
  if sheet and UI.openSheet then UI.openSheet(sheet) end
  return true
end

function Frame.hide()
  if Frame.frame then Frame.frame:Hide() end -- first: the window shuts even if what follows fails
  if Frame.onHide then Frame.onHide() end
end

-- Opening again comes back to a sheet that was left open (a form half filled), whatever tab `key` names.
function Frame.toggle(key)
  if Frame.isShown() then return Frame.hide() end
  if Frame.frame and Frame.frame.sheet then key = nil end
  Frame.show(key)
end

-- Every five seconds; not at all in combat, where nothing here needs to be right.
function Frame.tick()
  if InCombatLockdown() then return end
  Frame.refresh()
  if Frame.isShown() then Frame.refreshTab() end
end

-- The open tab draws itself again from what the addon holds (a sign-up from a guildmate, a clock moving on).
function Frame.refreshTab()
  local t = Frame.current and Frame.tabs[Frame.current]
  local def = Frame.current and UI.tabs[Frame.current]
  if t and def and def.refresh then def.refresh(t.panel) end
end

if type(CreateFrame) == "function" then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_LOGIN")
  ns.onEvent(ev, "Frame", function()
    -- the counts and the status line follow the store; nothing is drawn while the window is shut but the button
    -- (the ticker first: a build that fails must not stop it)
    if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(5, ns.guarded("Frame tick", function() Frame.tick() end)) end
    Frame.build()
  end)
end
