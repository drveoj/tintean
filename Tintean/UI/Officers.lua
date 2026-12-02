-- What Plan an event says and does. Pure: no widgets. Who may plan (the guild's officer ranks, as the website sets
-- them), the form's starting values, the checks before it is sent, and the edit it makes. Words are the README's
-- strings table (docs/mockups/addon, Officers); the few the table lacks are marked "for Joe to read".
-- Times are on the player's own clock: the guild's time zone is not carried into the game.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local O = {}
UI.Officers = O

local E, R = UI.Events, UI.Roster
local DAY = 86400

O.TEXT = {
  heading = "Plan an event", title = "Title", what = "What", day = "Day", how = "How long", size = "Size",
  who = "For", -- which circle a new event is for, when there is more than one; for Joe to read
  dungeon = "Dungeon", raid = "Raid", -- the place's label, by the activity (the website's)
  plan = "The plan", create = "Create event", cancel = "Cancel",
  edit = "Edit event", save = "Save event", cancelEvent = "Cancel event", undo = "Undo", -- the Officers table's
  reopen = "Reopen event", keep = "Keep it", -- Reopen event is the website's; Keep it is the bulletin question's
  alreadyCancelled = "It has already been cancelled.", cantReopen = "It has ended, so it can't be reopened.",
  cancelledNow = "Guildmates online see it cancelled now.", -- the Officers table's
  starts = "Starts, your time", -- for Joe to read: the table's "Starts, the guild's time", but the game has only the player's clock
  none = "None", -- for Joe to read: Where when no place is chosen (the bulletin sheet's "None")
  after = "Guildmates with the addon see the event straight away. The website gets it at the next logout by anyone with the desktop app.",
  -- The two for a group's own circle, for Joe to read.
  afterGroup = "Members online with the addon see the event straight away. The website gets it at the next logout by anyone with the desktop app.",
  cancelledGroup = "Members online see it cancelled now.",
  roles = { "Tanks", "Healers", "Damage" },
  noTitle = "Give the event a title.", badTime = "Use a time like 20:00.", past = "That start has passed.",
  tooMany = "The roles add up to more than the group size.", -- the four for Joe to read
  notOfficer = "Only officers can change events.", -- the formats README's `forbidden`, as the Refused sheet has it
  notOnRoster = "Tinteán doesn't have this character on the roster yet.", -- for Joe to read
}

O.TEXT.cancelQ = "Cancel this event? It shows as cancelled in the game now and on the website after the next sync, " ..
  "but nobody is sent a notice. You can reopen it until it would have ended."

-- Beside Undo after a cancel. A group's own says members see it only when it was sent on the group's channel.
function O.cancelledText(status, group)
  if not group then return O.TEXT.cancelledNow end
  return status == "sent" and O.TEXT.cancelledGroup or E.TEXT.sentLocal
end

O.ACTIVITIES = {
  { "levelling", "Levelling" }, { "dungeon", "Dungeon" }, { "raid", "Raid" }, { "quest_chain", "Quest chain" },
  { "pvp", "PvP" }, { "profession", "Profession" }, { "social", "Social" }, { "other", "Other" },
}
O.SIZES = { { 5, "5" }, { 10, "10" }, { 20, "20" }, { false, "Any" } }
O.LENGTHS = { 60, 90, 120, 150, 180, 240, 300, 360 } -- minutes, as the How long list runs
local HALVES = { [90] = "An hour and a half", [150] = "Two and a half hours" }

local function bodyOf(r) return type(r) == "table" and type(r.body) == "table" and r.body or {} end

-- Who decided: "game" (the game's own answer is yes), "record" (the game could not answer, so the held records say yes)
-- or "no". `gameSays` is the game's answer for the logged-in player: true, false, or nil when it could not answer.
-- Rank index `rank` (nil when the game can't say) and `me`, the roster record, only matter when the game did not answer.
function O.officerSource(g, rank, me, gameSays)
  if type(g) ~= "table" then return "no" end
  if gameSays == true then return "game" end
  if gameSays == false or me == nil then return "no" end
  local held
  if rank == nil then held = bodyOf(me).officer == true else held = R.officers(g)[rank] == true end
  return held and "record" or "no"
end

-- May the player plan events: the game's answer when it has one, else the held records' (an officer rank).
function O.canPlan(g, rank, me, gameSays)
  return O.officerSource(g, rank, me, gameSays) ~= "no"
end

-- Am I an officer of the group whose circle is `c`: only its roster says (the leader and officers). The game's guild
-- ranks never count there.
function O.officerOfGroup(c)
  local me = ns.Edit.me(c.g)
  return O.canPlan(c.g, nil, me, nil)
end

-- The /tintean check line on why Plan an event is or isn't offered. Same rule as canPlan; `rank` is nil when the game can't say.
O.CHECK = {
  line = "Officer: %s. Rank: %s. Officer ranks held: %s. Roster record: %s.", -- for Joe to read
  groupLine = "Officer in %s: %s. Roster record: %s.", -- for Joe to read
  found = "found", notFound = "not found",
  cantSay = "the game can't say",
  game = "yes (the game says so)", record = "yes (held record)", no = "no", -- for Joe to read
}
function O.officerLine(g, rank, me, gameSays)
  local held = {}
  if type(g) == "table" then
    for i in pairs(R.officers(g)) do held[#held + 1] = i end
    table.sort(held)
  end
  local list = #held > 0 and table.concat(held, ", ") or "none"
  return O.CHECK.line:format(O.CHECK[O.officerSource(g, rank, me, gameSays)], rank == nil and O.CHECK.cantSay or tostring(rank),
    list, me ~= nil and O.CHECK.found or O.CHECK.notFound)
end

-- The same for the group whose circle is `c`, named `name`: officerOfGroup's rule, with no game rank to tell.
function O.groupOfficerLine(c, name)
  local me = ns.Edit.me(c.g)
  return O.CHECK.groupLine:format(name, O.CHECK[O.officerSource(c.g, nil, me, nil)],
    me ~= nil and O.CHECK.found or O.CHECK.notFound)
end

-- "20:00" or "9:30" as hour, minute; nil otherwise.
function O.parseTime(s)
  if type(s) ~= "string" then return nil end
  local h, m = s:match("^%s*(%d%d?):(%d%d)%s*$")
  h, m = tonumber(h), tonumber(m)
  if not h or h > 23 or m > 59 then return nil end
  return h, m
end

-- A form for `stamp` (any moment on the day; nil is tomorrow): a dungeon at 20:00 for two hours, nothing else chosen.
-- `place` is the chosen entry of UI.Officers.places (nil: none).
function O.new(env, stamp)
  return { title = "", activity = "dungeon", stamp = stamp or (env.now + DAY), time = "20:00", minutes = 120, size = false,
    sizeTouched = false, want = { "", "", "" }, notes = "" }
end

-- The places Where offers: the list's for the form's activity and a character of `faction`, with the place the edited
-- event has now (`form.kept`) while the activity is still its own.
function O.places(form, faction)
  local kept = form.kept
  if not kept or kept.kind ~= form.activity then kept = {} end
  return ns.Places.options(form.activity, faction, kept.place, kept.g)
end

-- The chosen place, or nil: one chosen for another activity does not count until the activity is back.
function O.chosen(form)
  local p = form.place
  if p and p.kind == form.activity then return p end
  return nil
end

local function sizeChip(n)
  for _, s in ipairs(O.SIZES) do
    if s[1] == n then return n end
  end
  return false
end

-- Size follows the chosen place as on the website (app/src/lib/sessions/roles-fill.ts): until a size has been chosen,
-- it is the place's own where there is a chip for it, else Any.
local function followSize(form)
  local p = O.chosen(form)
  if not form.sizeTouched then form.size = sizeChip(p and p.groupSize) end
end

-- A place picked (nil: cleared), with `ref` the listed entry itself. It fills an empty Title with its name.
function O.choosePlace(form, ref)
  form.place = ref
  if ref and ref.name ~= "" and (form.title or ""):match("^%s*$") then form.title = ref.name end
  followSize(form)
end

-- An activity chip pressed: a place chosen for another activity stops counting, and so does its size.
function O.chooseActivity(form, activity)
  form.activity = activity
  followSize(form)
end

-- A size chip pressed: from now on the size is the person's own.
function O.chooseSize(form, size)
  form.size, form.sizeTouched = size, true
end

-- Whether two values hold the same, tables by what is in them.
local function same(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  for k, v in pairs(a) do
    if not same(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

-- A form's own tables are replaced when it changes, never written into, so a copy one deep is enough.
local function copyOf(form)
  local out = {}
  for k, v in pairs(form) do out[k] = v end
  return out
end

-- Brings an Edit's draft `d` ({ form, fresh: the form as it was first made }) up to what is held now (`new`, the form
-- made from that): whatever the person left alone takes the new value, so that saving undoes nobody's change; what
-- they changed stays theirs. The numbers wanted are merged role by role; some parts go together.
function O.rebase(d, new)
  local form, fresh = d.form, d.fresh
  local mine = {} -- parts that stay as the form has them, changed or not
  -- "Take it down on": a day they ticked or moved is sent as they saw it, even when a blank form's day has moved on
  if form.down and (form.down ~= fresh.down or form.stamp ~= fresh.stamp) then mine.down, mine.stamp = true, true end
  -- a place belongs to its activity
  if not same(form.place, fresh.place) then mine.activity = true end
  local want
  if form.want then
    want, mine.want = {}, true
    for i = 1, 3 do
      local from = form.want[i] == fresh.want[i] and new or form
      want[i] = from.want[i]
    end
  end
  local keys = {}
  for _, t in ipairs({ form, fresh, new }) do
    for k in pairs(t) do keys[k] = true end
  end
  for k in pairs(keys) do
    if not mine[k] and same(form[k], fresh[k]) then form[k] = new[k] end
  end
  if want then form.want = want end
  d.fresh = copyOf(new)
end

-- The form for `key` in `drafts`, the forms kept this session (never saved; only Cancel or a save takes one out). An
-- Edit left there is rebased on make()'s. A new one left there comes back if anything in it was changed; else it is
-- made again.
function O.draft(drafts, key, make)
  local d = drafts[key]
  if d and d.form.editing then
    O.rebase(d, make())
    return d.form
  end
  if d and not same(d.form, d.fresh) then return d.form end
  local form = make()
  drafts[key] = { form = form, fresh = copyOf(form) }
  return form
end

-- A form holding what event `ev` of store `g` says now (Edit event). Saving it edits that event.
function O.fromEvent(env, ev, g)
  local b = bodyOf(ev)
  local form = O.new(env, type(b.starts) == "number" and b.starts or nil)
  form.editing, form.origStarts = ev.id, b.starts
  form.title = type(b.title) == "string" and b.title or ""
  if type(b.activity) == "string" then form.activity = b.activity end
  form.time = UI.dated(env.date, "%H:%M", b.starts) or form.time
  if type(b.minutes) == "number" and b.minutes > 0 then form.minutes = b.minutes end
  form.size = type(b.size) == "number" and b.size or false
  form.sizeTouched = form.size ~= false
  local want = type(b.want) == "table" and b.want or {}
  for i, k in ipairs({ "tank", "healer", "dps" }) do
    form.want[i] = type(want[k]) == "number" and tostring(want[k]) or ""
  end
  form.notes = type(b.notes) == "string" and b.notes or ""
  form.place = ns.Places.keep(b.place, form.activity, g)
  if form.place then form.kept = { place = b.place, kind = form.activity, g = g } end
  return form
end

-- Whether the day holding `stamp` can be chosen: never one before today.
function O.canPickDay(env, stamp) return stamp >= env.now - 12 * 3600 end

-- The form's day moved by n days; never before today.
function O.shiftDay(form, env, n)
  local t = env.date("*t", form.stamp)
  local s = time({ year = t.year, month = t.month, day = t.day + n, hour = t.hour, min = t.min, sec = t.sec })
  if O.canPickDay(env, s) then form.stamp = s end
end

-- How many months from the one holding `now` to the one holding `stamp`.
function O.monthShift(date, now, stamp)
  local a, b = date("*t", stamp), date("*t", now)
  return (a.year - b.year) * 12 + a.month - b.month
end

function O.sameDay(date, a, b) return date("%Y%m%d", a) == date("%Y%m%d", b) end

function O.dayLabel(date, stamp)
  return UI.noNought(UI.dated(date, "%a %d %b", stamp)) or ""
end

-- "One hour", "An hour and a half", "Two hours"; a length the list hasn't got, set on the website, in minutes.
function O.lengthLabel(minutes)
  if HALVES[minutes] then return HALVES[minutes] end
  if minutes % 60 ~= 0 then return minutes .. " minutes" end
  local h = minutes / 60
  local w = UI.number(h)
  return w .. (h == 1 and " hour" or " hours")
end

-- How long's list, as Kit.dropdown takes it: O.LENGTHS, with the form's own length in its place if it is another.
function O.lengthItems(minutes)
  local out, held = {}, false
  local function add(m) out[#out + 1] = { value = m, label = O.lengthLabel(m) } end
  for _, m in ipairs(O.LENGTHS) do
    if not held and minutes <= m then
      held = true
      if minutes < m then add(minutes) end
    end
    add(m)
  end
  if not held then add(minutes) end
  return out
end

-- When the form starts, seconds since the epoch on the player's clock: the time typed on the form's day, which the
-- game's time() works out from the date, so that a day the clocks change is right. An edit that leaves the day and the
-- time alone keeps the start the event had. nil if the time can't be read or the clock can't be read as a date.
function O.starts(form, date)
  local h, m = O.parseTime(form.time)
  if not h then return nil end
  local t = date("*t", form.stamp)
  if type(t) ~= "table" then return nil end
  local held = form.editing and form.origStarts
  if held and O.sameDay(date, form.stamp, held) and date("%H:%M", held) == ("%02d:%02d"):format(h, m) then return held end
  return time({ year = t.year, month = t.month, day = t.day, hour = h, min = m, sec = 0 })
end

local function wantNumbers(form)
  local out, sum, any = {}, 0, false
  for i, k in ipairs({ "tank", "healer", "dps" }) do
    local s = (form.want[i] or ""):match("^%s*(.-)%s*$")
    if s ~= "" then
      local n = tonumber(s)
      if not n or n % 1 ~= 0 or n < 0 or n > 40 then return nil end
      out[k], sum, any = n, sum + n, true
    end
  end
  return out, sum, any
end

-- nil when the form can be sent, else the line that says why not (the first problem).
function O.check(form, env)
  if (form.title or ""):match("^%s*$") then return O.TEXT.noTitle end
  local at = O.starts(form, env.date)
  if not at then return O.TEXT.badTime end
  if at < env.now and not (form.editing and at == form.origStarts) then return O.TEXT.past end -- an event under way can still be edited
  if form.group then return nil end
  local w, sum = wantNumbers(form)
  if not w or (form.size and sum > form.size) then return O.TEXT.tooMany end
  return nil
end

-- The fields Edit.createEvent takes; nil when the form isn't good (O.check). `g` is the store of the event's circle.
function O.fields(form, env, g)
  if O.check(form, env) then return nil end
  local null = ns.Json.null
  local f = { title = form.title:match("^%s*(.-)%s*$"), activity = form.activity, starts = O.starts(form, env.date),
    minutes = form.minutes }
  local edit = form.editing ~= nil -- an edit says what is cleared too: null where a new event leaves the field out
  if form.group then
    -- A group's event has no size or roles, and its plan never reaches the game: in an edit, null leaves it as it is.
    if edit then f.size, f.want, f.notes = null, null, null end
  else
    if form.size then f.size = form.size elseif edit then f.size = null end
    local w, _, any = wantNumbers(form)
    if any then f.want = ns.Json.object({ tank = w.tank or null, healer = w.healer or null, dps = w.dps or null })
    elseif edit then f.want = null end
    local notes = (form.notes or ""):match("^%s*(.-)%s*$")
    if notes ~= "" then f.notes = notes elseif edit then f.notes = null end
  end
  local p = O.chosen(form)
  if p then f.place = ns.Places.wire(p, g) elseif edit then f.place = null end
  return f
end

-- The plain line for a refusal; nil for "sent" and "kept". `officers`: the line for a refusal of rank, when what was
-- refused isn't a change to an event.
function O.refusal(status, officers)
  if status == "sent" or status == "kept" then return nil end
  if status == "refused: not_officer" or status == "refused: forbidden" then return officers or O.TEXT.notOfficer end
  if status == "refused: not_on_roster" then return O.TEXT.notOnRoster end
  if status == "refused: cancelled" then return O.TEXT.alreadyCancelled end
  if status == "refused: ended" then return O.TEXT.cantReopen end
  return E.TEXT.refused
end

-- The plain line for the result of a bulletin's pin or take-down; nil when the edit was taken.
function O.outcome(status)
  return O.refusal(status, UI.Notices.TEXT.bulletinOfficers)
end

---------------------------------------------------------------------------------------------- Write a bulletin

O.BTEXT = {
  heading = "Write a bulletin", post = "Post bulletin", cancel = "Cancel",
  takeDown = "Take it down on", takeDownLink = "Take it down", countOf = " of 600 characters", -- the Officers table's
  after = "Guildmates with the addon see it straight away. The website and Discord get it at the next logout by anyone with the desktop app.",
  afterGroup = "Members online with the addon see it straight away. The website and Discord get it at the next logout by anyone with the desktop app.", -- for Joe to read
  noTitle = "Give the bulletin a title.", noText = "Write something under the title.",
  text = "Text", tooLong = "Keep it to 600 characters.", badDate = "That date has passed.", -- for Joe to read, with the two above
  edit = "Edit", unpin = "Unpin", about = "About an event", -- the Officers table's
  pin = "Pin it to the top", pinLink = "Pin", -- the Officers table's; "Pin": for Joe to read, the link that undoes Unpin
  takeDownQ = "Take this bulletin down?", keep = "Keep it", -- the question that replaces the Take it down link
}

-- A blank bulletin form; the take-down day is a week ahead.
function O.newBulletin(env)
  local form = { title = "", text = "", pinned = false, down = false, stamp = env.now }
  O.shiftDay(form, env, 7)
  return form
end

-- A form holding what bulletin `r` says now (Edit). Saving it edits that bulletin.
function O.bulletinFromRecord(env, r)
  local b = bodyOf(r)
  local f = O.newBulletin(env)
  f.editing = r.id
  f.title = type(b.title) == "string" and b.title or ""
  f.text = type(b.text) == "string" and b.text or ""
  f.pinned = b.pinned == true
  if type(b.expires) == "number" then
    f.down, f.stamp, f.origStamp, f.origExpires = true, b.expires, b.expires, b.expires
  end
  if type(b.event) == "string" then f.event = b.event end
  return f
end

-- The length of a bulletin's title or text as the server counts what is sent: pipes dropped, line ends and ends
-- trimmed as its rule does (non-breaking spaces too), in characters, not bytes.
local function characters(text)
  local sent = ((text or ""):gsub("|", "")):gsub("\r\n", "\n")
  return ns.Validate.len(ns.Validate.trim(sent))
end
function O.countLine(text) return characters(text) .. O.BTEXT.countOf end
function O.overLong(text) return characters(text) > 600 end

-- The upcoming events of `circle`'s own that a bulletin there can be about (never another circle's, nor a group's
-- shown in the guild), soonest first (at most 20); `keep` is the one it is about now, listed even if it has gone.
-- Kit.dropdown's items too: { id, value (the id), title, starts, label (the title), detail (the day) }.
function O.eventChoices(circle, now, date, keep)
  local out = {}
  for _, ev in ipairs(E.held(circle.g)) do
    local b = bodyOf(ev)
    if type(b.title) == "string" and type(b.starts) == "number" and not ns.Sync.shared(circle, b)
      and ((b.starts >= now and b.cancelled ~= true) or ev.id == keep) then
      local title = E.bound(b.title, 30) or ""
      out[#out + 1] = { id = ev.id, value = ev.id, title = title, starts = b.starts, label = title,
        detail = O.dayLabel(date, b.starts) }
    end
  end
  table.sort(out, function(a, c) if a.starts ~= c.starts then return a.starts < c.starts end return a.id < c.id end)
  while #out > 20 do table.remove(out) end
  return out
end

-- About an event on or off: on picks the soonest; nothing happens when there is none to pick.
function O.toggleAbout(form, choices)
  if form.event then form.event = nil elseif choices[1] then form.event = choices[1].id end
end

-- When "Take it down on" falls: the last minute of the chosen day on the player's clock; nil if it can't be read.
-- An edit that leaves the day alone keeps the time the bulletin already had.
function O.bulletinExpires(form, env)
  if form.origExpires and O.sameDay(env.date, form.stamp, form.origStamp) then return form.origExpires end
  local t = env.date("*t", form.stamp)
  if type(t) ~= "table" then return nil end
  return time({ year = t.year, month = t.month, day = t.day, hour = 23, min = 59, sec = 59 })
end

-- nil when the bulletin can be sent, else the line that says why not (the first problem).
function O.bulletinCheck(form, env)
  if characters(form.title) == 0 then return O.BTEXT.noTitle end -- empty as the server would find it
  if characters(form.text) == 0 then return O.BTEXT.noText end
  if O.overLong(form.text) then return O.BTEXT.tooLong end
  if form.down then
    local at = O.bulletinExpires(form, env)
    if not at or at <= env.now then return O.BTEXT.badDate end
  end
  return nil
end

-- The fields Edit.createBulletin takes (pipes dropped: the game reads them as codes); nil when the form isn't good.
function O.bulletinFields(form, env)
  if O.bulletinCheck(form, env) then return nil end
  local f = { title = form.title:gsub("|", ""):match("^%s*(.-)%s*$"), text = form.text:gsub("|", ""):match("^%s*(.-)%s*$"),
    pinned = form.pinned == true }
  local edit, null = form.editing ~= nil, ns.Json.null -- an edit says what is cleared too
  if form.down then f.expires = O.bulletinExpires(form, env) elseif edit then f.expires = null end
  if form.event then f.event = form.event elseif edit then f.event = null end
  return f
end

return O
