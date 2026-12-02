-- The Events tab: the list (UI/EventsList.lua) and an event's page (UI/EventPage.lua, a sheet over the window), both on
-- the kit and drawn from UI.Events (the model), and what the page's clicks do. Everything is drawn again from what the
-- addon holds after each action (a sign-up shows at once, pending or not). Our own widgets only: no Blizzard frame
-- art, no protected frame. Sheets: docs/mockups/addon/EventsList.html and rebuild/EventPage.html.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame, Kit, E = UI.Frame, UI.Kit, UI.Events

local T = {}
UI.EventsTab = T

-- The officers' tools (UI/OfficersTab.lua): on the list canPlan(env), plan(), planDay(stamp) and listShown(); on an
-- event's page officer(p, env), what an officer may do there; hidden().
T.hooks = {}
-- What the tab remembers while the window is open: the open event, the month shown, and for a page what was dismissed
-- and what the last send said (`said` why it wasn't taken, `sent` where it has got to). By event, until sent: `role`, a
-- role chosen with nothing to send yet ({ role, held: the role sent when it was chosen }), and `drafts`, a note typed and
-- not sent, which is kept for the session.
-- `day` is the day of the shown month whose events are the only ones listed (nil: the whole list).
local S = { shift = 0, earlier = false, role = {}, drafts = {}, closed = {}, away = {}, said = {}, sent = {}, shut = {} }
T.state = S

local render
local drawn, listed -- what the page's and the list's last whole draws depended on

---------------------------------------------------------------------------------------------- an event's page

local function pageOpen()
  local f = Frame.frame
  return T.sheet ~= nil and (f.sheet == T.sheet or f.under == T.sheet)
end

local function blur()
  if T.page then T.page:Blur() end
end

-- Takes the page's sheet away; what is on it stays for when it is asked for again.
local function shutPage()
  blur()
  drawn = nil
  if pageOpen() then T.sheet:Close() end
end

-- ‹ Events, Escape, or a tab asked for.
local function leave()
  S.page, S.slug, S.away, S.said, S.sent, S.shut = nil, nil, {}, {}, {}, {}
  shutPage()
  if T.list then T.list:Top() end
  render()
end

local function openEvent(id, slug)
  blur()
  S.page, S.slug, drawn = id, slug, nil
  if T.page then T.page:Top() end
  render()
end

T.open = function(id, slug)
  if Frame.show("events") then openEvent(id, slug) end -- the window first: a sheet that gives way leaves its page
end

local function signedUp(me) return me.status == "yes" or me.status == "maybe" end

-- The page as held now, with the role chosen on it. A choice is dropped once I'm signed up (a chip sends then), or when
-- the role held has changed under it.
local function pageNow(env)
  local key = ns.Sync.ref(S.page, S.slug)
  local pick = S.role[key]
  local p = E.page(env, S.page, pick and pick.role, S.slug)
  if pick and p and p.me and (signedUp(p.me) or p.me.held ~= pick.held) then
    S.role[key] = nil
    p = E.page(env, S.page, nil, S.slug)
  end
  return p
end

---------------------------------------------------------------------------------------------- actions

-- After an edit: the page shows what is held now (a pending sign-up is held), and says under it where it has got to.
-- Once one is taken, the role chosen has gone with it, and so has the typed note when `noted` (the edit carried the box).
local function after(p, res, noted)
  local key = p.key
  local taken = res == "sent" or res == "kept"
  S.said[key], S.sent[key] = nil, nil
  if taken then
    S.role[key] = nil
    if noted then S.drafts[key] = nil end
    if p.ownGroup then S.sent[key] = res == "sent" and E.TEXT.sentOwn or E.TEXT.sentLocal
    elseif res == "sent" then S.sent[key] = E.TEXT.sent
    elseif p.groupEvent then S.sent[key] = E.TEXT.sentGroup end
  else
    S.said[key] = res == "refused: note" and E.TEXT.noteLong or E.TEXT.refused
  end
  Frame.refresh(true)
  render()
end

-- Sends my sign-up on page `p` as `status` with `extra` (Words.signUp's): without a note, the one held stays.
local function send(p, status, extra, noted)
  after(p, ns.Words.signUp(p.id, status, extra, p.slug), noted)
end

local function boxNote()
  local note = T.page:Note()
  return note ~= "" and note or ns.Json.null
end

-- Each click reads the page again: what is held may be newer than what was drawn.

-- A pill (and Sign up on a word of what the server would raise): the role chosen, and the note in the box if one was
-- typed (else the one held stays, even one too long for the box). Only this accepts a warning: Words.signUp adds the
-- refs of the ones shown to a yes.
local function signUp(_, status)
  local p = pageNow(Frame.env())
  if not (p and p.me) then return end
  local note
  if S.drafts[p.key] then note = boxNote() end
  send(p, status, { role = p.me.role, note = note }, true)
end

-- A role chip, Save and Enter accept no warning: an empty `ack` keeps Words.signUp from adding any.

-- A role chip. Signed up (I'm in or Maybe), a role that wasn't sent goes at once, with the note held and not the one being
-- typed; before that, and after Can't, the chip only changes, for the next answer (Q247).
local function pickRole(_, role)
  local p = pageNow(Frame.env())
  local me = p and p.me
  if me and signedUp(me) then
    if role ~= me.held then return send(p, me.status, { role = role, ack = {} }) end
  elseif me then
    S.role[p.key] = { role = role, held = me.held }
  end
  render()
end

-- Save, or Enter in the note: the answer held, sent again with the note typed. Nothing before the first answer (the note
-- goes with the pill), and nothing unless one was typed that differs from the one sent.
local function save()
  local p = pageNow(Frame.env())
  local me = p and p.me
  local draft = p and S.drafts[p.key]
  if not (me and me.status and draft) or ns.Validate.trim(draft) == ns.Validate.trim(p.note.text or "") then return end
  send(p, me.status, { role = me.role, note = boxNote(), ack = {} }, true)
end

local function signUpAnyway(p, word)
  if word.ahead then return signUp(p, "yes") end -- the warnings the server would raise: a plain sign-up carries their refs
  after(p, ns.Words.signUpAnyway(p.id, p.slug))
end

-- *Post in guild chat*: one line, as the player, from this click only. During the chat lockdown (or if the game
-- refuses it) nothing is sent and the page says so; the button is never greyed.
local function postInChat(p)
  local line = UI.Arrivals.post(p, date)
  if not line then return end
  S.shut[p.key] = (not Frame.postInGuildChat(line)) or nil
  render()
end

local function notNow(p)
  ns.Words.notNow(p.id)
  S.away[p.key] = true
  render()
end

-- Dismiss writes the clock into the export; with no clock it is left alone (M20.13b).
local function dismiss(p)
  local t = time()
  if type(t) == "number" and t > 0 then ns.Words.dismiss(p.id, p.slug) end
  render()
end

---------------------------------------------------------------------------------------------- the tab

-- What a drawing depends on, apart from what the user just did: the guild's table, the store's touches (Sync.rev, which
-- every edit, inbox read and dismissal makes), the minute, the month, the day and what the inbox said.
local function signature(env)
  return { env.guild, ns.Sync.rev, math.floor((env.now or 0) / 60), S.page and ns.Sync.ref(S.page, S.slug), S.shift,
    S.earlier, UI.statusNote and UI.statusNote.text, Frame.W, S.day, env.guildName,
    type(env.inbox) == "table" and env.inbox.state or nil }
end
local SIGNATURE_N = 11

-- The page, on its sheet. False when its event isn't held or can't be read, and the page has been let go.
local function drawEvent(env, quiet)
  local f = Frame.frame
  local p = pageNow(env)
  if not p then
    S.page, S.slug = nil, nil
    shutPage()
    return false
  end
  if not pageOpen() then
    if f.sheet or Frame.current ~= "events" then return true end -- another sheet is up: the page waits
    drawn = nil
  elseif f.sheet ~= T.sheet then -- covered: it draws when it is back
    drawn = nil
    return true
  end
  local sig = signature(env)
  if quiet and Kit.same(sig, drawn, SIGNATURE_N) then return true end
  T.list:SetShown(false)
  -- the band first, and each time: the event's title may have changed
  T.sheet:Open({ title = p.title, backLabel = E.TEXT.back, back = true })
  drawn = T.page:Show(env, p) and sig or nil -- one that failed is tried again at the next refresh
  return true
end

local function drawList(env, quiet)
  local sig = signature(env)
  if quiet and Kit.same(sig, listed, SIGNATURE_N) then return end
  T.list:SetShown(true)
  listed = T.list:Draw(env) and sig or nil
end

-- Every action draws again (render()); the tab's own refresh (every few seconds) draws only if something has changed.
function render(quiet)
  if not T.list then return end
  -- Nothing is drawn where it can't be seen. The client lays a line of text out, and loads its font, when it is
  -- shown; text given to one in a shut window can stay blank until it is given again (the day numbers on the
  -- first open, M20.15). So a shut window draws nothing, and the draw waits for the first time it is open.
  if not T.panel:IsVisible() then
    drawn, listed = nil, nil
    return
  end
  local env = Frame.env()
  if S.page then
    listed = nil
    if drawEvent(env, quiet) then return end
    quiet = false
  end
  drawList(env, quiet)
end
T.render = function() render(true) end
T.draw = function() render() end -- after an officer's action: draw again at once

-- The window or the tab goes away: the note box lets go of the keyboard, and a chosen day is let go.
Frame.onHide = function()
  blur()
  S.day, drawn = nil, nil
  if T.hooks.hidden then T.hooks.hidden() end
end
Frame.onSelect = function(key)
  if key ~= "events" then
    blur()
    S.day = nil
  end
end

function T.build(panelFrame)
  Frame.hideHeading("events") -- the headings are drawn with the content
  T.panel = panelFrame
  T.sheet = Frame.frame:Sheet({ close = leave, stays = true })
  T.page = UI.EventPage.new(T.sheet, { state = S, hooks = T.hooks, redraw = function() render() end,
    act = { post = postInChat, signUp = signUp, role = pickRole, save = save, signUpAnyway = signUpAnyway,
      notNow = notNow, dismiss = dismiss } })
  T.list = UI.EventsList.new(panelFrame, { state = S, open = openEvent, redraw = function() render() end, hooks = T.hooks })
  render()
end

UI.registerTab("events", { label = "Events", heading = "Coming up", order = 10, build = T.build, refresh = T.render,
  count = function(events) return events end })

return T
