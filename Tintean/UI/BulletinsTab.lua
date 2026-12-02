-- The Bulletins tab, on the kit, drawn from UI.Bulletins (the model): the figures, Up now with Write a bulletin at the
-- end of its heading line for an officer, and a page for each bulletin. Pages are parchment (what is written), the
-- figures and heading are dusk. Reading a bulletin is *Seen*, which goes through Edit.seen like any other edit; the red
-- counts follow it at once. Sheet: docs/mockups/addon-look/Others.html.
-- A page is as tall as its words, so every page is built (only the bulletins that are up), each kept by its bulletin's
-- key: a redraw leaves the one under the pointer lit.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, B = UI.Frame, UI.Kit, UI.Bulletins
local C = UI.COLORS

local T = {}
UI.BulletinsTab = T
-- The officers' (BulletinOfficersTab.lua): canWrite(env), write(), and tools(page, y, env), which draws an officer's
-- tools on `page` (its bulletin is page.item) from `y` down and answers the new y.
T.hooks = {}

local X, W = Frame.PAD, Frame.CONTENT
local TOP, GAP, HEADING_STEP = Kit.Screen.TOP, Kit.Screen.GAP, Kit.Screen.HEADING_STEP
local INSET = 18 -- a page's words, in from its sides
local WIDE = W - 2 * INSET
local PAGE_GAP, FOOT_ROW, SIDE_GAP = 10, 34, 18
local ART = 20 -- the painting beside an event's link
local TITLE_X = 4 + ART + 2 + 6 -- the event's title in its link, past the painting
local LINK_END = 22 -- room for the chevron after it

local List = setmetatable({ where = "draw Bulletins" }, Kit.Screen)
List.__index = List
local list, panel, sig

local render

---------------------------------------------------------------------------------------------- actions

-- A refusal that only says "you had already" is no refusal; any other is the Events tab's plain line.
local function markSeen(p)
  local res = ns.Edit.seen(p.id, p.slug)
  if not (res == "sent" or res == "kept" or res == "refused: already_seen") then
    UI.statusNote = { text = UI.Events.TEXT.refused, untilAt = time() + 30 }
  end
  Frame.refresh(true)
  render()
end

---------------------------------------------------------------------------------------------- a page

local function words(page, size, ink, font, width)
  return Kit.text(page, { size = size, color = ink, font = font, width = width })
end

-- The link to a bulletin's event: the place's painting, the title and a chevron.
local function makeEventLink(page)
  local link = Kit.clickable(page, Kit.LOOKS.sheetLink.look, function()
    UI.EventsTab.open(page.item.event.id, page.item.event.slug)
  end)
  link.art = Kit.painting(link, ART)
  link.art:SetPoint("LEFT", link, "LEFT", 4, 0)
  link.title = Frame.text(link, 13, C.sea)
  link.title:SetPoint("LEFT", link, "LEFT", TITLE_X, 0)
  link.title:SetWordWrap(false)
  Frame.chevron(link, C.sea, "RIGHT", -8, 0, 1)
  return link
end

local function makePage(body)
  local page = CreateFrame("Frame", nil, body)
  page:SetSize(W, 1)
  Frame.fill(page, C.sheet, "BACKGROUND"):SetAllPoints()
  page.title = words(page, 19, C.sheetInk, "display", WIDE)
  page.text = words(page, 14, C.sheetInk, nil, WIDE)
  page.foot = words(page, 12, C.sheetMuted, nil, WIDE)
  page.seen = Kit.button(page, { text = B.TEXT.seen, kind = "sheet", size = 12, height = 26, minWidth = 70,
    onClick = function() markSeen(page.item) end })
  page.seenAfter = Kit.text(page, { size = 12, color = C.sheetMuted })
  page.event = makeEventLink(page)
  return page
end

local function at(page, widget, x, y)
  widget:ClearAllPoints()
  widget:SetPoint("TOPLEFT", page, "TOPLEFT", x, -y)
end

-- Shows a page's words at (INSET, y) and answers their height.
local function put(page, widget, text, y)
  at(page, widget, INSET, y)
  widget:Show()
  widget:SetLabel(text)
  return widget:GetHeight()
end

-- Seen or "You've seen this" at the right of the foot's line; answers the width it takes (none for a character who
-- can't mark it).
local function drawSeen(page, p, y)
  page.seen:SetShown(p.state == "unseen")
  page.seenAfter:SetShown(p.state == "seen")
  local widget, down = page.seen, -1
  if p.state == "seen" then
    widget, down = page.seenAfter, 5
    widget:SetLabel(B.TEXT.seenAfter)
  elseif p.state ~= "unseen" then
    return 0
  else
    widget:Refresh()
  end
  widget:ClearAllPoints()
  widget:SetPoint("TOPRIGHT", page, "TOPRIGHT", -INSET, -(y + down))
  return widget:GetWidth() or 0
end

-- The foot's line with the event's link after it, or under it when the two don't fit beside what is at the right.
local function drawFoot(page, p, y)
  local right = drawSeen(page, p, y)
  local room = WIDE - (right > 0 and right + SIDE_GAP or 0)
  page.foot:SetWidth(room)
  local footH = put(page, page.foot, p.foot, y + 5)
  local tall = math.max(FOOT_ROW, footH + 16)
  local link = page.event
  link:SetShown(p.event ~= nil)
  if not p.event then return y + tall end
  link:SetSize(1, 24) -- shown and sized before its title is measured
  link.art:SetArt(p.event.art)
  link.title:SetWidth(0)
  link.title:SetText(p.event.title)
  local titleW = Kit.width(link.title)
  local after = Kit.width(page.foot.fs) + SIDE_GAP
  local beside = after + TITLE_X + titleW + LINK_END <= room
  local space = beside and room - after or WIDE
  local shown = math.max(math.min(titleW, space - TITLE_X - LINK_END), 1)
  link.title:SetWidth(shown)
  link:SetSize(TITLE_X + shown + LINK_END, 24)
  if beside then
    at(page, link, INSET + after, y)
    return y + tall
  end
  local under = y + 5 + footH + 4
  at(page, link, INSET - 4, under)
  return math.max(under + 24 + 6, y + tall)
end

local function drawPage(page, p, env)
  if page.shownAs ~= p.key then -- a page kept from another bulletin comes back at rest
    page.shownAs = p.key
    for _, button in ipairs({ page.seen, page.event }) do
      button.hot, button.down = false, false
      Frame.paint(button)
    end
  end
  page.item = p
  local y = 12
  y = y + put(page, page.title, p.title, y) + 4
  page.text:SetShown(p.text ~= "")
  if p.text ~= "" then y = y + put(page, page.text, p.text, y) + 10 end
  y = drawFoot(page, p, y)
  if T.hooks.tools then y = T.hooks.tools(page, y, env) end
  page:SetHeight(y)
  return y
end

---------------------------------------------------------------------------------------------- the list

local function makeWidgets(self)
  local w = { figures = Kit.figures(self.body, W), heading = Kit.heading(self.body, W), scene = Kit.scene(self.body),
    empty = Kit.text(self.body, { width = W - Kit.Screen.SCENE_TEXT_X }),
    pages = Kit.pool(function() return makePage(self.body) end) }
  w.write = Kit.headingButton(w.heading, UI.Officers.BTEXT.heading, function() T.hooks.write() end)
  return w
end

-- Lays everything out from the top and answers the height.
function List:layout(env)
  self.widgets = self.widgets or makeWidgets(self)
  local w = self.widgets
  local tab = B.tab(env)
  local y = TOP
  self:Put(w.figures, X, y)
  local tall = w.figures:Set(tab.strip)
  if tall > 0 then y = y + tall + GAP end
  self:Say(w.heading, UI.tabs.bulletins.heading, X, y)
  w.write:SetShown(T.hooks.canWrite ~= nil and T.hooks.canWrite(env) == true)
  y = y + HEADING_STEP
  if #tab.pages == 0 then
    self:Scene(w.scene, "book", y)
    y = self:Beside(w.empty, B.TEXT.empty, y)
  end
  w.pages:Begin()
  for _, p in ipairs(tab.pages) do
    local page = w.pages:Get(p.key)
    self:Put(page, X, y) -- placed first: its words wrap to where it is
    y = y + drawPage(page, p, env) + PAGE_GAP
  end
  w.pages:End()
  self:HideUnplaced({ w.scene, w.empty })
  return y
end

---------------------------------------------------------------------------------------------- the tab

-- A drawing depends on the guild's table, the store's touches, the minute, the window's width and the status note.
local function signature(env)
  return { env.guild, ns.Sync.rev, math.floor((env.now or 0) / 60), Frame.W, UI.statusNote and UI.statusNote.text }
end

-- Every action draws again (render()); the tab's own refresh (every few seconds) draws only if something has changed.
function render(quiet)
  if not list then return end
  if not panel:IsVisible() then sig = nil; return end -- nothing is drawn where it can't be seen (M20.15)
  local env = Frame.env()
  local s = signature(env)
  if quiet and Kit.same(s, sig, 5) then return end
  sig = s
  if not list:Draw(env) then sig = nil end -- again at the next refresh
end
T.render = function() render(true) end
T.draw = function() render() end -- after an officer's action: draw again at once

function T.build(panelFrame)
  Frame.hideHeading("bulletins") -- the heading is drawn with the content
  panel = panelFrame
  list = Kit.screen(setmetatable({}, List), panelFrame)
  list:SetShown(true)
  render()
end

UI.registerTab("bulletins", { label = "Bulletins", heading = "Up now", order = 20, build = T.build, refresh = T.render,
  count = function(_, bulletins) return bulletins end })

return T
