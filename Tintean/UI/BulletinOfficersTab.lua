-- The officers' side of the Bulletins tab: whether Write a bulletin is offered at the end of Up now's line, and the
-- tools on a bulletin's page. The form itself is UI/BulletinForm.lua. Taking down and pinning go through Edit like any
-- edit; Post in guild chat is one line, from the click only. Sheet: docs/mockups/addon/Officer.html.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, O, BT, E = UI.Frame, UI.Kit, UI.Officers, UI.BulletinsTab, UI.Events
local C = UI.COLORS
local B = O.BTEXT

local T = {}
UI.BulletinOfficersTab = T

local INSET, WIDE = 18, Frame.CONTENT - 36
local LINK_PAD = 6 -- a link's words sit this far in from its edge
-- told, shut: words for a bulletin's page, kept while the window is open. ask: the page whose question is showing.
local P = { told = {}, shut = {}, ask = nil }

---------------------------------------------------------------------------------------------- actions

-- Take it down: one edit (a deletion is the format's tombstone); a refusal is told in plain words.
-- Take it down asks first: the link becomes a question with Take it down and Keep it, and nothing is sent until the first.
-- The question is dropped by Keep it, by another action, and when the window closes.
local function takeDown(p)
  P.ask = nil
  P.told[p.key] = O.outcome(ns.Edit.takeDownBulletin(p.id, p.slug))
  Frame.refresh(true)
  BT.draw()
end

-- A page is known by its key (UI.Bulletins): two circles may hold the same id.
function T.ask(p) P.ask = p.key; P.told[p.key] = nil; BT.draw() end
function T.keep() P.ask = nil; BT.draw() end
function T.asking(key) return P.ask == key end
T.confirm = takeDown

-- Pin or Unpin: one edit of the bulletin's `pinned`; a refusal is told in plain words.
local function pin(p)
  P.ask = nil
  P.told[p.key] = O.outcome(ns.Edit.editBulletin(p.id, { pinned = not p.pinned }, p.slug))
  Frame.refresh(true)
  BT.draw()
end

-- Post in guild chat: during the chat lockdown (or if the game refuses it) nothing is sent and the page says so; the
-- button is never greyed.
local function postInChat(p)
  local line = UI.Arrivals.postBulletin(p)
  if not line then return end
  P.shut[p.key] = (not Frame.postInGuildChat(line)) or nil
  BT.draw()
end

-- Write a bulletin, or with a page's id and circle its Edit. A question left on a page is dropped.
local function write(id, slug)
  P.ask = nil
  UI.BulletinForm.open(id, slug)
end

---------------------------------------------------------------------------------------------- the Bulletins tab's hooks

BT.hooks.canWrite = function(env) return #UI.OfficersTab.officerCircles(env) > 0 end
BT.hooks.write = function() write() end

-- The tools' widgets, made once for each page that has needed them. Each acts on the bulletin the page shows now.
local function makeTools(page)
  local function link(words, fn, ink)
    return Kit.link(page, words, function() fn(page.item) end, "sheetLink", ink)
  end
  local tools = {
    edit = link(B.edit, function(p) write(p.id, p.slug) end),
    pin = link(B.pinLink, pin),
    down = link(B.takeDownLink, T.ask, C.flame),
    question = Kit.text(page, { size = 12, color = C.sheetInk }),
    confirm = link(B.takeDownLink, takeDown, C.flame),
    keep = link(B.keep, T.keep),
    post = link(E.TEXT.post, postInChat),
    said = Kit.text(page, { size = 13, color = C.flame, width = WIDE }),
  }
  tools.all = { tools.edit, tools.pin, tools.down, tools.question, tools.confirm, tools.keep, tools.post, tools.said }
  return tools
end

-- Inside a bulletin's page, under its foot, for an officer of its circle: Edit, Pin or Unpin and Take it down, and on
-- the guild's own Post in guild chat (a group's has none), as text links on one line (as the sheet has them), and the
-- words if one failed.
BT.hooks.tools = function(page, y, env)
  local p = page.item
  local officer = UI.OfficersTab.officerCircle(env, p.slug) ~= nil
  if not (officer or page.tools) then return y end
  page.tools = page.tools or makeTools(page)
  local t = page.tools
  local asking = P.ask == p.key
  local A = UI.Arrivals.TEXT
  local said = P.told[p.key] or (P.shut[p.key] and (A.shut .. " " .. A.line)) or nil
  local row = { t.edit, t.pin }
  if asking then
    row[3], row[4], row[5] = t.question, t.confirm, t.keep
  else
    row[3] = t.down
  end
  if not p.slug then row[#row + 1] = t.post end

  -- only what this draw leaves out is hidden: hiding what stays would put out the link under the pointer
  local on = {}
  if officer then
    for _, w in ipairs(row) do on[w] = true end
    if said then on[t.said] = true end
  end
  for _, w in ipairs(t.all) do w:SetShown(on[w] == true) end
  if not officer then return y end

  t.pin:SetLabel(p.pinned and B.unpin or B.pinLink)
  t.question:SetLabel(B.takeDownQ)
  local last
  for _, w in ipairs(row) do
    w:ClearAllPoints()
    if last then w:SetPoint("LEFT", last, "RIGHT", LINK_PAD, 0)
    else w:SetPoint("TOPLEFT", page, "TOPLEFT", INSET - LINK_PAD, -y) end
    last = w
  end
  y = y + 28
  if said then
    t.said:ClearAllPoints()
    t.said:SetPoint("TOPLEFT", page, "TOPLEFT", INSET, -y)
    t.said:SetLabel(said)
    y = y + t.said:GetHeight() + 6
  end
  return y
end

-- The window is closed: old words go.
local hidden = Frame.onHide
Frame.onHide = function() if hidden then hidden() end P.told, P.shut, P.ask = {}, {}, nil end

return T
