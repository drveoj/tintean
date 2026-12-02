-- The officers' side of the Events tab: who may plan and change events, in which circle, what the list offers them
-- (Plan an event on the Coming up line, and a click on an empty day of the month), and what they may do on an event's
-- page (UI/EventPage.lua draws it): Edit event, Cancel event, Reopen and Undo. Offered only to officer ranks. The form
-- itself is UI/EventForm.lua. Sheets: docs/mockups/addon/Officer.html, EventsList.html and rebuild/EventPage.html.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, O, ET, E = UI.Frame, UI.Officers, UI.EventsTab, UI.Events

local T = {}
UI.OfficersTab = T

-- ask: { key = } the page whose Cancel question is showing. undo: events I cancelled while the window has been open.
local P = { undo = {}, told = {}, ask = nil }

-- One plain boolean from the game, or nil (missing, erroring, secret or not a boolean).
local function plainBool(fn)
  local ok, v = ns.call("officer", fn)
  if not ok or type(v) ~= "boolean" then return nil end
  if type(issecretvalue) == "function" and issecretvalue(v) == true then return nil end
  return v
end

-- The game's own answer for the logged-in player, as its interface code asks it (guild leader, else guild officer):
-- true if either says yes; false if officer says no and leader does not say yes; nil when it can't answer.
function T.gameSays()
  local leader = plainBool(IsGuildLeader)
  if leader == true then return true end
  local info = C_GuildInfo
  if type(info) ~= "table" then return nil end
  return plainBool(info.IsGuildOfficer) -- true, false or nil
end

-- Am I an officer: the game's answer, else the held records' (my rank, the guild's officer ranks).
-- No roster record is needed for the game's answer; making an edit still needs one, and says so when it is missing.
function T.can(env)
  local g = env and env.guild
  if type(g) ~= "table" then return false end
  local me, name = ns.Edit.me(g)
  return O.canPlan(g, ns.Checks.gameRank(name), me, T.gameSays()) == true
end

-- Am I an officer of circle `c` (so may plan and change its events, and write its bulletins): in the guild's it is
-- T.can; in a group's, its roster says (O.officerOfGroup).
local function officerIn(env, c)
  if c.kind == "guild" then return T.can(env) end
  return O.officerOfGroup(c) == true
end

-- The circles on screen I am an officer of, the guild's first.
function T.officerCircles(env)
  local out = {}
  for _, c in ipairs(UI.circles(env)) do
    if officerIn(env, c) then out[#out + 1] = c end
  end
  return out
end

local function mayPlan(env) return #T.officerCircles(env) > 0 end

-- The circle `slug` (nil: the guild's) when I am an officer of it; else nil.
function T.officerCircle(env, slug)
  local c = ns.Sync.find(slug, UI.circles(env))
  return c and officerIn(env, c) and c or nil
end

-- The circle `slug` (nil: the guild's) when I may change its event `id` there, and the event; else nil. A group's event
-- shown in the guild is read-only.
function T.canChange(env, id, slug)
  local c = T.officerCircle(env, slug)
  local ev = c and ns.Store.current(c.g, "event", id)
  if not ev or ev.deleted or ns.Sync.shared(c, ev.body) then return nil end
  return c, ev
end

-- /tintean check: the same lookups as officerIn, a line for each circle on screen, the guild's first.
function T.checkLines()
  local out = {}
  for _, c in ipairs(ns.Sync.live()) do
    if c.kind == "guild" then
      local me, name = ns.Edit.me(c.g)
      out[#out + 1] = O.officerLine(c.g, ns.Checks.gameRank(name), me, T.gameSays())
    else
      out[#out + 1] = O.groupOfficerLine(c, ns.Inbox.groupName(c.slug, c.g))
    end
  end
  return out
end

local baseCheck = ns.check
function ns.check()
  if baseCheck then baseCheck() end
  for _, line in ipairs(T.checkLines()) do ns.out(ns.tag .. " " .. line) end
end

---------------------------------------------------------------------------------------------- the circle a form is for

-- Which circle `c` really is. The guild's has no slug of its own, so it is named by the guild's, and a form made in one
-- guild is never taken for another's.
local function circleKey(c)
  if c.kind == "group" then return "group " .. c.slug end
  return "guild " .. tostring(ns.Sync.slug())
end

-- The circle among `circles` that `key` names, or nil.
function T.circleOf(key, circles)
  for _, c in ipairs(circles) do
    if circleKey(c) == key then return c end
  end
  return nil
end

-- Puts `form` in circle `c`: `circle` is what an edit is sent to, `to` which circle that was.
function T.address(form, c) form.circle, form.to = c.slug, circleKey(c) end

-- A new event or bulletin left half made for a circle I can no longer post to is dropped: never moved to another.
function T.dropStray(drafts, circles)
  local d = drafts.new
  if d and not T.circleOf(d.form.to, circles) then drafts.new = nil end
end

-- Where `drafts` keeps the form for `id` in circle `c` (nil id: the new one).
function T.draftKey(c, id) return id and (circleKey(c) .. " " .. id) or "new" end

-- *For*'s chips, { { key, name } }, one a circle: the key is its slug, false for the guild's.
function T.circleChoices(env, circles)
  local out = {}
  for i, c in ipairs(circles) do
    out[i] = { c.slug or false, E.bound(c.kind == "group" and (c.g.name or c.slug) or env.guildName, 40) or "" }
  end
  return out
end

---------------------------------------------------------------------------------------------- cancel and reopen

-- The words kept for a refused change to the event known by `key` go.
function T.forget(key) P.told[key] = nil end

-- Cancel event (after a confirm), Reopen and Undo: one edit each; a refusal is told in plain words and nothing changes.
local function change(id, fn, cancelled, slug)
  if not T.canChange(Frame.env(), id, slug) then return end
  local status = fn(id, slug)
  local why, key = O.refusal(status), ns.Sync.ref(id, slug)
  P.told[key] = why
  if not why then P.undo[key] = cancelled and status or nil end -- how the cancel went: "sent" or "kept"
  Frame.refresh(true)
  ET.draw()
end

T.change = change

-- The list's hooks: Plan an event and a click on an empty day.
ET.hooks.canPlan = mayPlan
ET.hooks.plan = function() T.open(nil) end
ET.hooks.planDay = function(stamp) T.open(stamp) end
-- the list is showing, so no event page is: a Cancel question does not wait for a return
ET.hooks.listShown = function() P.ask = nil end

-- True when the event would have ended by now (no reopening then; the server decides in the end).
function T.ended(p, env)
  local c = ns.Sync.find(p.slug, UI.circles(env))
  local b = c and ns.Store.current(c.g, "event", p.id)
  b = b and b.body
  if type(b) ~= "table" or type(b.starts) ~= "number" then return true end
  return b.starts + (type(b.minutes) == "number" and b.minutes or 0) * 60 <= (env.now or time())
end

-- What an officer may do on an open event's page: Edit event, and Cancel event, which asks first (`asking`: the
-- question and its two buttons are up, and nothing is sent until the second Cancel event).
local function onOpen(p)
  if P.ask and P.ask.key ~= p.key then P.ask = nil end -- a question belongs to the page it was asked on
  return { asking = P.ask ~= nil,
    edit = function() T.edit(p.id, p.slug) end,
    ask = function()
      P.ask, P.told[p.key] = { key = p.key }, nil
      ET.draw()
    end,
    confirm = function()
      P.ask = nil
      change(p.id, ns.Edit.cancelEvent, true, p.slug)
    end,
    keep = function()
      P.ask = nil
      ET.draw()
    end }
end

-- On a cancelled one: Undo while the window has been open since I cancelled it (`undone` says how the cancel went),
-- else Reopen event until it would have ended.
local function onCancelled(p, env)
  if P.undo[p.key] then
    return { undone = O.cancelledText(P.undo[p.key], p.ownGroup),
      undo = function() change(p.id, ns.Edit.undoCancel, false, p.slug) end }
  end
  if T.ended(p, env) then return {} end
  return { reopen = function() change(p.id, ns.Edit.reopenEvent, false, p.slug) end }
end

-- What I may do on page `p` as an officer, with `told`, the words for a change that wasn't taken; nil for nothing.
ET.hooks.officer = function(p, env)
  if p.state == "cancelled" then P.ask = nil end -- someone cancelled it meanwhile: no question left over
  if (p.state ~= "open" and p.state ~= "cancelled") or not T.canChange(env, p.id, p.slug) then return nil end
  local tools
  if p.state == "open" then tools = onOpen(p) else tools = onCancelled(p, env) end
  tools.told = P.told[p.key]
  return tools
end

-- The window is closed: Undo is no longer offered, and old words go.
ET.hooks.hidden = function() P.undo, P.told, P.ask = {}, {}, nil end

return T
