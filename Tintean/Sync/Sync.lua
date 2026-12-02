-- Hellos and catch-up between addons (formats/game.md section 7; fixture game/catchup.json), and the pending-edit
-- exchange: `chg` (checked by Sync/Checks.lua before an edit is held), `pc` in `want` and `done`, and the pending-only
-- pull (fixtures game/relay.json, game/catchup.json case 3).
-- It works over a circle (the game guild, or a group): everything about who has been heard and what is on its way is
-- held per circle (Sync.circle); the send queue and its budget are one for all of them. A group's circle talks on its
-- own chat channel (Net/Channels.lua), which starts it and lets it go.
-- Everything a guildmate sends is untrusted: each field is checked, work and memory are bounded, nothing raises.
local _, ns = ...
ns = ns or {}

local Sync = {}
ns.Sync = Sync

local Json, Store, Digest, Inbox, Receive, Order = ns.Json, ns.Store, ns.Digest, ns.Inbox, ns.Receive, ns.Order
local Checks, Validate = ns.Checks, ns.Validate
local KINDS = Store.KINDS
local null = Json.null

Sync.K = {
  LOGIN_DELAY = 20, LOGIN_SPREAD = 10, RETRY = { 60, 180 }, PERIOD = 900, PERIOD_SPREAD = 60,
  REPLY_BASE = 1, PULL_BASE = 2, SPREAD_MAX = 20, HEARD_FOR = 1800, WANT_TIMEOUT = 20, UNRESPONSIVE = 300,
  ABANDON = 60, BATCH_BYTES = 6000, BATCH_STORED = 5700, WANT_RECORDS = 400, WAITING_MAX = 4, INC_MAX = 4, INC_RECORDS = 5000,
  INC_BATCHES = 1000, REC_PER_MESSAGE = 200, PAIR_WINDOW = 1800, WANTS_PER = 12, WANTS_WINDOW = 600,
  PEERS_MAX = 200, OUT_DEADLINE = 420, INFLIGHT = 600, SWEEP = 5, ATTEMPTS = 3, NOTICED_MAX = 200,
  CANCEL_GRACE = 15, REPLY_COOLDOWN = 30, HELLOS_PER = 8, HELLO_WINDOW = 600, ROUNDS = 10, SENDER_RECORDS = 5000,
  SENDER_WINDOW = 600, LOG_MAX = 500, DIGEST_TTL = 10, CANDIDATES_MAX = 8,
  PC_MAX = 100, PENDING_PER = 60, CHG_BYTES = 3000, CHG_PER_MESSAGE = 30, EDITS_PER = 60, EDITS_WINDOW = 600,
  RESEND = 60, RELAY_SPREAD = 5, RELAY_COOLDOWN = 30, RELAYED_MAX = 500, HI_RECENT = 60, HELD_PER_SENDER = 60,
  DONES_PER = 8, OVERHEARD_MAX = 100, OVERHEARD_FOR = 60,
}
local K = Sync.K

Sync.rand = function() return math.random() end -- the specs fix it; draws are taken in the order the rules say
local function newStats()
  return { hiSent = 0, hiHeard = 0, wantSent = 0, wantHeard = 0, wantAnswered = 0, recSent = 0, recsSent = 0,
    recIn = 0, recsIn = 0, transfers = 0, chgIn = 0 }
end

-- What has been counted. The guild's is Sync's own, which /tintean check calls "from guildmates"; the groups' is apart.
Sync.counters = {}
Sync.stats = newStats()
Sync.noticed = {}    -- senders already shown the newer-version line this session
Sync.dropped = {}    -- sender -> { reason -> n }: edits the local checks refused
Sync.refusedLater = {} -- sender -> n: edits they relayed that the website later refused
Sync.groupTally = { counters = {}, stats = newStats(), dropped = {}, refusedLater = {} }

local function newCircle(kind, slug)
  return {
    kind = kind, slug = slug, -- a group's slug; the guild's is found by Sync.slug()
    peers = {},      -- sender -> { at, hiAt, digest, fp, src, srcAt, v, bad (unresponsive until) }
    pairs = {},      -- sender "\0" kind -> when an inconsistent want went out
    wantLog = {},    -- sender -> times of wants answered or queued for them
    inc = {},        -- transfers coming in: key -> { sender, x, at, batches, nb, ids, recs, done }
    waiting = {},    -- wants for me, waiting their turn: { sender, x, k }
    hiLog = {},      -- sender -> times of hellos heard
    recLog = {},     -- sender -> { t0, n }: records taken from them in this window
    editLog = {},    -- sender -> { t0, n }: edits taken from them in this window (rule 6)
    sentAt = {},     -- cid -> when I last sent that pending edit in an exchange
    overheard = {},  -- sender "\0" x -> when a want to someone else was heard (its pending-only done is then expected)
    doneLog = {},    -- sender -> times of pending-only dones heard
    relayed = {},    -- cid -> when a `chg` with it was last heard (cancels my planned relay of it)
    -- Also, while there is one: heardAt, hiSentAt, inflight, out, wantSlot, replySlot, relaySlot, lastReply, lastRelay.
  }
end

local function newHome()
  local c = newCircle("guild")
  c.candidates = {} -- slug -> { sender = true }: named by hellos that show no source of their own
  return c
end

-- The game guild's. It alone has `guildKey` (the guild it is about, once the game has named one), `candidates`, and
-- `learned` (a slug taken from a hello) with `learnedFor` (the guild it was heard in).
Sync.home = newHome()
Sync.circles = {}              -- group slug -> its circle

local homeNow -- the guild's circle, a new one once the character's guild is another (below)

function Sync.circle(kind, slug)
  if kind == "guild" then return homeNow() end
  local c = Sync.circles[slug]
  if not c then
    c = newCircle("group", slug)
    Sync.circles[slug] = c
  end
  return c
end

local function tallyOf(c) return c.kind == "guild" and Sync or Sync.groupTally end

-- Whose counts go up. What a circle was heard to say is handled under `within`; outside it, the guild's.
local into = Sync
local function within(c, where, fn, ...)
  local was = into
  into = tallyOf(c)
  local ok, res = ns.guardValue(where, fn, ...)
  into = was
  return ok, res
end

local function count(name, n) into.counters[name] = (into.counters[name] or 0) + (n or 1) end
-- The same from a timer or the send queue, which run under no `within`.
local function countFor(c, name)
  local counters = tallyOf(c).counters
  counters[name] = (counters[name] or 0) + 1
end

-- A group's roster is what its channel is read by, and the website's alone: no peer adds to it or takes from it, and it
-- is neither compared, asked for nor sent.
local function shares(c, kind) return c.kind == "guild" or kind ~= "roster" end
-- A digest as circle `c` compares it: a kind that isn't shared reads as nothing on both sides.
local function unshared(c, dig)
  if not shares(c, "roster") then dig.d.roster = Digest.parse().d.roster end
  return dig
end

local function mono() return GetTime() end -- for what is timed within a session
local function wall() return time() end    -- for what is kept
local function after(delay, fn)
  if C_Timer and C_Timer.After then C_Timer.After(delay, ns.guarded("Sync timer", function() fn() end)) end
end
local function uniform(a, b)
  local d = Sync.rand()
  if type(d) ~= "number" or d ~= d then d = 0 end
  return a + math.max(0, math.min(1, d)) * (b - a)
end
local function int(x, max) return type(x) == "number" and x == math.floor(x) and x >= 0 and x <= (max or 9007199254740991) end
local function nameOk(s) return type(s) == "string" and #s >= 1 and #s <= 100 end
local function idOk(x) return type(x) == "string" and x:find("^[A-Za-z0-9_%-][A-Za-z0-9_%-][A-Za-z0-9_%-][A-Za-z0-9_%-]$") ~= nil end
local function isObj(t) return type(t) == "table" and t ~= null and not Json.isArray(t) end

local function sharing()
  local st = ns.state
  return not (st and st.db and st.db.settings and st.db.settings.share == false)
end

---------------------------------------------------------------------------------------------- my guild

local function guildName()
  local name = GetGuildInfo("player")
  if type(name) == "string" and name ~= "" then return name end
end

-- The key of the guild the game says the character is in now, or nil while it names none.
local function guildKey()
  local name = guildName()
  return name and Inbox.key(name) or nil
end
Sync.guildKey = guildKey

-- My Tintean guild slug: the inbox's, else the guild held for this game guild, else one learned from a hello. Each only
-- for the guild the game names now (the character may have left or changed guild since), and none while it names none.
-- A slug whose held store is another guild's is never mine.
function Sync.slug()
  local key = guildKey()
  if not key then return nil end
  local guilds = ns.state and ns.state.db and ns.state.db.guilds or {}
  local function mine(slug)
    local g = slug and guilds[slug]
    if g and g.key ~= nil and g.key ~= key then return nil end
    return slug
  end
  local inbox = ns.inbox
  if type(inbox) == "table" and type(inbox.slug) == "string" and type(inbox.guild) == "string"
      and Inbox.key(inbox.guild) == key then
    return mine(inbox.slug)
  end
  for slug, g in pairs(guilds) do
    if g.key == key then return slug end
  end
  if Sync.home.learnedFor == key then return mine(Sync.home.learned) end
  return nil
end
Receive.mine = Sync.slug

-- The guild table; with `create`, made when I hold none yet (a newcomer's first records).
function Sync.guild(create)
  local st, slug = ns.state, Sync.slug()
  if not (st and st.db and slug) then return nil end
  local g = st.db.guilds[slug]
  if not g and create then
    local name = guildName()
    local key = name and Inbox.key(name) or nil
    for other, o in pairs(st.db.guilds) do
      if key and o.key == key and other ~= slug then
        count("guild_key_clash")
        return nil
      end
    end
    g = Store.new(name or slug, wall())
    g.key = key
    st.db.guilds[slug] = g
    Store.pruneGuilds(st.db.guilds, Sync.counters, slug)
  end
  return g, slug
end

---------------------------------------------------------------------------------------------- the circles on screen

-- The screens and the edits made here take a circle as { kind = "guild" | "group", slug (a group's), g = its store }.

-- The groups that count for the character with roster key `key`, by slug, in a guild or not: active, and its live
-- roster holds the character; and only once this session's inbox has been read for groups (`ns.inboxGroups`), because
-- what was saved last time may name a group since left. A read that failed (`ns.inboxGroupsFailed`) leaves no group
-- counting until the next login or reload.
function Sync.myGroups(key)
  local out = {}
  local db = ns.state and ns.state.db
  if not (key and db) or ns.inboxGroups == nil or ns.inboxGroupsFailed then return out end
  local groups = Store.activeGroups(db)
  for _, slug in ipairs(Store.sortedKeys(groups)) do
    local g = groups[slug]
    if Store.onRoster(g, key) then out[#out + 1] = { kind = "group", slug = slug, g = g } end
  end
  return out
end

-- Whether a sign-up for the event, from any character, waits in `pending` to go up.
local function waiting(pending, eventId)
  local prefix = Store.slot("signup", eventId .. ":")
  for slot in pairs(pending or {}) do
    if slot:sub(1, #prefix) == prefix then return true end
  end
  return false
end

-- Whether a sign-up made on this copy of an event isn't finished: one waits to go up from `pending`, or the character
-- `key` has a word about one still to answer (its correction is the version held).
local function unfinished(circle, pending, eventId, key)
  return waiting(pending, eventId) or ns.Words.active(circle, { id = key }, eventId) ~= nil
end

-- What a paste has said this session, over what the inbox file said: slug -> whether the group's copy is current.
Sync.pastedFresh = {}

-- A copy was pasted: the group's, which is then as current as one the inbox carried; or (no `slug`) the guild's, after
-- which no group's copy is known to be as current as the guild's.
function Sync.notePaste(slug)
  if slug then
    Sync.pastedFresh[slug] = true
    return
  end
  local db = ns.state and ns.state.db
  for held in pairs(db and db.groups or {}) do Sync.pastedFresh[held] = false end
end

-- Whether this session's inbox file, or a paste since, carried the group's data. What is held for a group the file only
-- named, or didn't reach, may be older than the guild's copy.
local function carried(slug)
  if Sync.pastedFresh[slug] ~= nil then return Sync.pastedFresh[slug] end
  local read = ns.inboxGroups
  for _, r in ipairs(read and read.list or {}) do
    if r.slug == slug then return r.applied == true or r.skipped == true end
  end
  return false
end

-- Takes the event off `circle`'s screen; `other` is the copy that shows instead.
local function hide(circle, eventId, other)
  circle.hidden = circle.hidden or {}
  circle.hidden[eventId] = { slug = other.slug }
end

-- A group in a guild has its events in the guild's feed too, and one copy shows (formats/game.md section 9). The circle
-- is the one the guild's copy names; a deleted one names none, so each circle holding its id is asked.
local function cover(guild, groups, key)
  local stored = ns.state and ns.state.db and ns.state.db.groups
  if not (stored and next(stored)) then return end
  local bySlug = {}
  for _, c in ipairs(groups) do bySlug[c.slug] = c end
  local pending = type(guild.g.mine) == "table" and guild.g.mine.pending or nil
  for _, r in pairs(guild.g.records) do
    if r.kind == "event" and r.deleted then
      for _, c in ipairs(groups) do
        if Store.current(c.g, "event", r.id) then
          if carried(c.slug) then
            hide(guild, r.id, c) -- so a notice about the guild's copy opens the circle's
          elseif not unfinished(c, c.g.pending, r.id, key) then
            hide(c, r.id, guild)
          end
        end
      end
    elseif r.kind == "event" and Sync.shared(guild, r.body) and type(r.body.group) == "table" then
      local slug = r.body.group.slug
      -- A sign-up waiting in the group, its circle on screen or not, closes the guild's copy to another.
      if stored[slug] and waiting(stored[slug].pending, r.id) then
        guild.closed = guild.closed or {}
        guild.closed[r.id] = true
      end
      local c = bySlug[slug]
      if c and Store.current(c.g, "event", r.id) then
        if unfinished(c, c.g.pending, r.id, key) or (carried(slug) and not unfinished(guild, pending, r.id, key)) then
          hide(guild, r.id, c)
        else
          hide(c, r.id, guild)
        end
      end
    end
  end
end

-- The circles whose events the logged-in character has: the game guild's (when one is held), then its groups.
function Sync.live()
  local me = Receive.myName()
  local key = me and ns.Ids.rosterKey(me) or nil
  local out = Sync.myGroups(key)
  local g = Sync.guild()
  if g then
    local home = { kind = "guild", g = g }
    cover(home, out, key)
    table.insert(out, 1, home)
  end
  return out
end

-- Whether the event `id` shows from another circle than this one (`cover`).
function Sync.hidden(circle, id) return circle.hidden ~= nil and circle.hidden[id] ~= nil end

-- The slug of the circle whose copy of `circle`'s event `id` is on screen (nil: the guild's).
function Sync.showing(circle, id)
  if Sync.hidden(circle, id) then return circle.hidden[id].slug end
  return circle.slug
end

-- Whether this copy of the event takes no sign-up, one waiting in the group it names (`cover`).
function Sync.closed(circle, id) return circle.closed ~= nil and circle.closed[id] == true end

-- The circle named by `slug` (a group's; nil is the guild's) among `circles` (Sync.live() when absent), or nil. A screen
-- and an edit carry their circle's slug with an event's id: two circles may hold the same id, so a circle is never found
-- by it.
function Sync.find(slug, circles)
  for _, c in ipairs(circles or Sync.live()) do
    if c.slug == slug then return c end
  end
  return nil
end

-- One key for an event (or anything of its) in its circle: the id alone in the guild's.
function Sync.ref(id, slug) return slug and (slug .. "|" .. id) or id end

-- Whether an event's body names a group.
function Sync.isGroup(body) return type(body) == "table" and body.group ~= nil and body.group ~= null end

-- Whether an event is a group's shown in the guild's feed: read-only, its sign-ups never there (a member's own are in
-- `mine`). In the group's own circle it is that circle's event like any other.
function Sync.shared(circle, body)
  return circle.kind == "guild" and Sync.isGroup(body)
end

---------------------------------------------------------------------------------------------- a circle

-- The circle's store and slug. A group's is held only while the group is active, and is never made here: a group
-- comes from the inbox or a paste, never from a peer.
local function storeOf(c, create)
  if c.kind == "guild" then
    if c.dead then return nil end -- the character's guild is another now: its store is not this circle's
    return Sync.guild(create)
  end
  local db = ns.state and ns.state.db
  return db and Store.activeGroups(db)[c.slug] or nil, c.slug
end

-- The chat channel a group's messages go to (nil: none known). The guild's go to GUILD and name no channel.
local function channelOf(c)
  if c.kind == "guild" then return nil end
  local g = storeOf(c)
  local channel = g and g.channel
  return channel and channel.name or nil
end

-- A group's can send only while the character is in its channel; one that has been let go (`dead`) never again.
local function canSend(c)
  if c.kind == "guild" then homeNow() end -- one of a guild since left is dead from here
  if Receive.prefixOk ~= true or not ns.Send or c.dead then return false end
  if c.kind == "guild" then return true end
  local channel = channelOf(c)
  return channel ~= nil and ns.Channels.number(channel) ~= nil
end

-- What the queue asks before a message for the guild `key` goes: "other" once the game names another guild (the message
-- is dropped), "wait" while it names none (held).
local function forGuild(key)
  return function()
    local now = guildKey()
    if not now then return "wait" end
    if now ~= key then return "other" end
    return nil
  end
end

-- Every message of a circle is queued here: a group's with no channel is not queued, so it never goes to GUILD, and the
-- guild's carries the guild it is for.
local function enqueue(c, spec)
  spec.channel = channelOf(c)
  if c.dead or (c.kind ~= "guild" and not spec.channel) then return nil end
  if c.guildKey then spec.guild = forGuild(c.guildKey) end
  return ns.Send.enqueue(spec)
end

-- The game roster's ranks count only in the guild: in a group the roster record alone says who is who.
local function rankOf(c) return c.kind == "guild" and Checks.gameRank or nil end

local function online(c)
  local n
  if c.kind == "guild" then
    n = select(2, GetNumGuildMembers()) -- total, online (the third is online and mobile)
  else
    local g = storeOf(c)
    n = g and Store.count(Store.rosterKeys(g))
  end
  if type(n) ~= "number" or n < 1 then return 1 end
  return n
end
local function spread(c) return math.min(K.SPREAD_MAX, online(c) / 10) end

-- Cached a few seconds and until something here changes a store (Sync.touch); a new store table also starts it again.
-- Sync.rev counts the touches: a screen that has drawn from the store can tell, cheaply, whether it has changed since.
Sync.rev = 0
function Sync.touch() Sync.rev = Sync.rev + 1 end
local function myDigest(c)
  local g = storeOf(c)
  local held = c.digest
  if held and held.g == g and held.rev == Sync.rev and mono() - held.at < K.DIGEST_TTL then return held.d end
  local d = unshared(c, Digest.build(g))
  c.digest = { g = g, d = d, rev = Sync.rev, at = mono() }
  return d
end

local function srcOf(g)
  if g and (g.src == "paste" or g.src == "inbox" or g.src == "peer") then return g.src, (g.inbox and g.inbox.at) or 0 end
  if g and g.inbox then return "inbox", g.inbox.at or 0 end
  if g then
    for _, k in ipairs(KINDS) do
      if (g.cursor[k] or 0) > 0 then return "peer", 0 end
    end
  end
  return "none", 0
end

-- My source as the epoch-taking decision sees it (game.md section 7; decisions.md M28.1 point 8): an applied inbox whose
-- fetch time is older than Inbox.OLD_DAYS (the inbox is `old`) counts as a peer's, so a guildmate who stopped running the
-- desktop app is not held on a stale epoch for ever. A paste has no age rule and stays protected. Not what my hello says.
-- It ignores `peerNewer` (Inbox.read's exception; dormant, nothing sets ns.peerNewer): that flag is read once at login, before
-- any hello, so it says nothing about this inbox's age now. Same test as Inbox's `old`: strictly more than OLD_DAYS.
local function epochSrcOf(g)
  local src = srcOf(g)
  if src == "inbox" and g and g.inbox and wall() - (g.inbox.at or 0) > Inbox.OLD_DAYS * 86400 then
    return "peer"
  end
  return src
end

-- The epoch I hold for the circle (0: none), and the one a peer's message names (absent is 0; nil when it is not a whole number).
local function myEpoch(c)
  local g = storeOf(c)
  return g and g.epoch or 0
end

local function epochOf(m)
  if m.e == nil then return 0 end
  if int(m.e) then return m.e end
  return nil
end

---------------------------------------------------------------------------------------------- hellos

local function helloMessage(c, reply)
  local g, slug = storeOf(c)
  local dig = unshared(c, Digest.build(g))
  local src, at = srcOf(g)
  return { p = 1, t = "hi", g = slug or null, v = ns.version, pmax = 1, caps = Json.array({ "J", "Z" }), src = src, at = at,
    e = g and g.epoch or 0, d = dig.d, pd = dig.pd, r = reply and 1 or 0 }
end

function Sync.sendHello(reply, circle)
  local c = circle or Sync.circle("guild")
  if not canSend(c) then return countFor(c, "sync_off") end
  local channel = channelOf(c)
  for _, m in ipairs(ns.Send.queue) do
    -- one waiting already for this circle; it is rebuilt when it goes
    if m.type == "hi" and m.sent == 0 and m.channel == channel and not (m.guild and m.guild() == "other") then return end
  end
  local hello = helloMessage(c, reply)
  -- Rebuilt for the guild, nothing comes of it while the game names no guild, or once the slug it had can't be told.
  local function rebuild()
    local fresh = helloMessage(c, reply)
    if c.kind == "guild" and (c.dead or not guildKey() or (hello.g ~= null and fresh.g == null)) then return nil end
    return ns.Send.pack(fresh)
  end
  enqueue(c, { type = "hi", message = hello, rebuild = rebuild,
    onSent = function()
      local stats = tallyOf(c).stats
      stats.hiSent, c.hiSentAt = stats.hiSent + 1, mono()
    end })
end

local function periodic(c)
  after(uniform(0, K.PERIOD_SPREAD), function()
    if c.dead then return end
    local fp, skip = Digest.fingerprint(myDigest(c)), false
    for _, p in pairs(c.peers) do
      if p.hiAt and mono() - p.hiAt <= K.PERIOD and p.fp == fp and p.epoch == myEpoch(c) then skip = true end
    end
    if not skip then Sync.sendHello(false, c) end
    after(K.PERIOD, function() periodic(c) end)
  end)
end

-- A circle's first hello, `delay` and a spread from now, its retries while nothing is heard, then the periodic one.
local function greet(c, delay)
  after(delay + uniform(0, K.LOGIN_SPREAD), function()
    local t0 = mono()
    Sync.sendHello(false, c)
    for _, d in ipairs(K.RETRY) do
      after(d, function()
        if (c.heardAt or -1) < t0 then Sync.sendHello(false, c) end
      end)
    end
    after(K.PERIOD, function() periodic(c) end)
  end)
end

local function login(n)
  if not guildName() then
    if n < 15 then after(2, function() login(n + 1) end) end
    return
  end
  greet(Sync.home, K.LOGIN_DELAY)
end

-- A group's channel has been joined: its circle says hello, once.
function Sync.start(slug)
  local c = Sync.circle("group", slug)
  if c.started then return end
  c.started = true
  greet(c, 0)
end

-- A circle is over: everything heard and under way goes with it, and nothing held by a timer of its own sends again.
local function retire(c)
  c.dead, c.waiting, c.inc, c.inflight = true, {}, {}, nil
  if c.out then c.out.dead, c.out = true, nil end
  if c.wantSlot then c.wantSlot.live, c.wantSlot = false, nil end
  if c.replySlot then c.replySlot.live, c.replySlot = false, nil end
end

-- A group's channel is being let go (the group no longer counts, or it has a new channel). The next channel starts a new
-- circle.
function Sync.forget(slug)
  local c = Sync.circles[slug]
  if not c then return end
  Sync.circles[slug] = nil
  retire(c)
end

-- The guild's circle. Once the game names another guild than the one it is about, the old one is over (its peers, its
-- transfers and what it learned are that guild's) and a new one says hello as at login.
function homeNow()
  local c, key = Sync.home, guildKey()
  if not key or c.guildKey == key then return c end
  if not c.guildKey then
    c.guildKey = key
    return c
  end
  local fresh = newHome()
  fresh.guildKey, Sync.home, ns.lastPeer = key, fresh, nil
  retire(c)
  local asked = ns.Report and ns.Report.state
  if asked then asked.waiting, asked.sawUpdate = false, false end -- a roster asked for there is not this guild's answer
  greet(fresh, K.LOGIN_DELAY)
  return fresh
end

---------------------------------------------------------------------------------------------- pending edits

-- What goes on the wire for a held pending edit: README's change, the whole body I store, `ack` kept.
local function wire(p)
  local c = { cid = p.cid, id = p.id, kind = p.kind, base = p.base, prev = p.prev == nil and null or p.prev,
    author = p.author, at = p.at, deleted = p.deleted == true, body = p.body == nil and null or p.body }
  if p.ack ~= nil then c.ack = p.ack end
  if p.epoch ~= nil then c.epoch = p.epoch end
  return c
end

local function prefixOf(cid) return cid:sub(1, 10) end

-- The prefixes of my pending cids, sorted, at most PC_MAX (carried by `want` and `done`).
local function pcList(g)
  local list = {}
  for _, p in pairs(g and g.pending or {}) do
    if not p.unchecked then list[#list + 1] = prefixOf(p.cid) end -- an unchecked edit is not offered, so it is not listed
  end
  table.sort(list, function(a, b) return Order.compareBytes(a, b) < 0 end)
  while #list > K.PC_MAX do table.remove(list) end
  return Json.array(list)
end

-- A guildmate's list as received: a set of prefixes, or nil when it is missing or damaged.
local function pcSet(list)
  if type(list) ~= "table" or not Json.isArray(list) or #list > K.PC_MAX then return nil end
  local set = {}
  for i = 1, #list do
    if type(list[i]) ~= "string" or #list[i] > 10 then return nil end
    set[list[i]] = true
  end
  return set
end

-- My checked pending edits that `listed` lacks and that I have not sent in the last minute: newest first, at most
-- PENDING_PER. An edit still waiting for its roster is not passed on (it has not been checked).
local function owed(c, g, listed, t)
  local list = {}
  for _, p in pairs(g.pending) do
    local sent = c.sentAt[p.cid]
    if not p.unchecked and not listed[prefixOf(p.cid)] and not (sent and t - sent < K.RESEND) then list[#list + 1] = p end
  end
  table.sort(list, function(a, b)
    if (a.got or 0) ~= (b.got or 0) then return (a.got or 0) > (b.got or 0) end
    return Order.compareBytes(a.cid, b.cid) < 0
  end)
  while #list > K.PENDING_PER do table.remove(list) end
  return list
end

-- True once none of these cids is pending any more: the queue then skips the message (`settled`). The guild's is looked
-- for under the slug the message was made with: while the game says the character is in no guild, the edit is still
-- pending there, and the message is held.
local function nonePending(c, cids, slug)
  return function()
    local g
    if c.kind == "guild" then
      g = slug and ns.state.db.guilds[slug]
    else
      g = storeOf(c)
    end
    if not g then return true end
    for _, p in pairs(g.pending) do
      if cids[p.cid] then return false end
    end
    return true
  end
end

-- `chg` messages for these held edits, about CHG_BYTES of JSON each. `own`: my own edit, just made (priority 1).
local function sendChg(c, list, own)
  if not canSend(c) or #list == 0 then return false end
  local _, slug = storeOf(c)
  local batch, cids, size, t = {}, {}, 0, mono()
  local queued = false
  local function flush()
    if #batch == 0 then return end
    local msg = { p = 1, t = "chg", g = slug or null, c = Json.array(batch) }
    if enqueue(c, { type = "chg", own = own, message = msg, settled = nonePending(c, cids, slug) }) then
      queued = true
      for cid in pairs(cids) do c.sentAt[cid] = t end
    else
      countFor(c, "chg_not_queued")
    end
    batch, cids, size = {}, {}, 0
  end
  for _, p in ipairs(list) do
    local w = wire(p)
    local json = Json.encode(w)
    if json then
      if #batch > 0 and size + #json > K.CHG_BYTES then flush() end
      batch[#batch + 1], cids[p.cid], size = w, true, size + #json
    end
  end
  flush()
  return queued
end

-- An edit made here goes to the circle once, at once (the caller has stored it as pending first).
-- Returns whether anything was queued.
function Sync.sendOwn(p, circle) return sendChg(circle or Sync.circle("guild"), { p }, true) end

-- A `done` lists the source's pending edits. Anyone holding checked edits it lacks sends them after U(0, 5) seconds,
-- minus any that someone else's `chg` carried in the meantime; one such relay at a time, 30 seconds apart.
local function afterPc(c, listed)
  local g = storeOf(c)
  if c.relaySlot or not g or not sharing() or not canSend(c) then return end
  if c.lastRelay and mono() - c.lastRelay < K.RELAY_COOLDOWN then return end
  local t0 = mono()
  if #owed(c, g, listed, t0) == 0 then return end
  c.relaySlot = true
  after(uniform(0, K.RELAY_SPREAD), function()
    c.relaySlot = nil
    local g2, list = storeOf(c), {}
    if not g2 then return end
    for _, p in ipairs(owed(c, g2, listed, mono())) do
      if not (c.relayed[p.cid] and c.relayed[p.cid] >= t0) then list[#list + 1] = p end
    end
    if #list > 0 then
      c.lastRelay = mono()
      sendChg(c, list, false)
    end
  end)
end

---------------------------------------------------------------------------------------------- who to ask

local function fresh(c, p) return mono() - p.at <= K.HEARD_FOR and p.epoch == myEpoch(c) end

local function remember(c, name, p)
  c.peers[name] = p
  local n, oldest, oname = 0, nil, nil
  for k, o in pairs(c.peers) do
    n = n + 1
    if not oldest or o.at < oldest then oldest, oname = o.at, k end
  end
  if n > K.PEERS_MAX then c.peers[oname] = nil end
end

-- Most cursor on the kinds I need, then an inbox source, then the newest inbox time, then the name as bytes.
local function bestSource(c, mine)
  local t, list, needed = mono(), {}, {}
  for name, p in pairs(c.peers) do
    if fresh(c, p) and (p.bad or 0) <= t then
      local behind = Digest.compare(mine, p.digest).behind
      if #behind > 0 then
        list[#list + 1] = { name = name, p = p }
        for _, k in ipairs(behind) do needed[k] = true end
      end
    end
  end
  for _, s in ipairs(list) do
    s.score = 0
    for k in pairs(needed) do s.score = s.score + s.p.digest.d[k][1] end
  end
  table.sort(list, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    local ai, bi = a.p.src == "inbox" and 1 or 0, b.p.src == "inbox" and 1 or 0
    if ai ~= bi then return ai > bi end
    if a.p.srcAt ~= b.p.srcAt then return a.p.srcAt > b.p.srcAt end
    return Order.compareBytes(a.name, b.name) < 0
  end)
  return list[1] and list[1].name, list[1] and list[1].p
end

local function sendWant(c, to, k, attempt, round)
  if not canSend(c) then return end
  local _, slug = storeOf(c)
  local x = ns.Ids.messageId()
  local inflight = { to = to, x = x, k = k, at = mono(), attempt = attempt or 1, round = round or 1 }
  c.inflight = inflight
  local msg = { p = 1, t = "want", g = slug or null, to = to, x = x, k = k, e = myEpoch(c) }
  local pc = pcList(storeOf(c))
  if #pc > 0 then msg.pc = pc end
  local e = enqueue(c, { type = "want", message = msg,
    onSent = function()
      local stats = tallyOf(c).stats
      stats.wantSent = stats.wantSent + 1
      after(K.WANT_TIMEOUT, function()
        if c.inflight ~= inflight or inflight.answered then return end
        c.inflight = nil
        local p = c.peers[to]
        if p then p.bad = mono() + K.UNRESPONSIVE end
        countFor(c, "want_unanswered")
        if inflight.attempt < K.ATTEMPTS then Sync.scheduleWant(c, nil, inflight.attempt + 1) end
      end)
    end,
    onDrop = function() if c.inflight == inflight then c.inflight = nil end end })
  if not e and c.inflight == inflight then c.inflight = nil end
end

local function fireWant(c, slot)
  if not slot.live then return end
  -- Someone's want to a source I could ask holds mine back a little, in case its answer reaches me first.
  if slot.waitUntil and mono() < slot.waitUntil - 1e-6 then
    local wait = slot.waitUntil - mono()
    slot.waitUntil = nil
    return after(wait, function() fireWant(c, slot) end)
  end
  c.wantSlot = nil
  if c.inflight then return end
  if slot.forced then
    local f, t = slot.forced, mono()
    for kind in pairs(f.k) do c.pairs[f.to .. "\0" .. kind] = t end
    return sendWant(c, f.to, f.k, slot.attempt, f.round)
  end
  local mine = myDigest(c)
  local name, p = bestSource(c, mine)
  if not name then return end
  local k = {}
  for _, kind in ipairs(Digest.compare(mine, p.digest).behind) do k[kind] = mine.d[kind][1] end
  sendWant(c, name, k, slot.attempt)
end

-- One wanted pull at a time, after U(2, 2 + min(20, online / 10)) seconds. `forced`: { to, k } for an inconsistent kind.
function Sync.scheduleWant(c, forced, attempt)
  if c.wantSlot or c.inflight or not canSend(c) then return end
  local slot = { live = true, forced = forced, attempt = attempt }
  c.wantSlot = slot
  after(uniform(K.PULL_BASE, K.PULL_BASE + spread(c)), function() fireWant(c, slot) end)
end

-- Whether a transfer from `sourceName` that starts after `from` would serve what I need from that source.
local function serves(c, from, sourceName)
  local p = c.peers[sourceName]
  if not p or not fresh(c, p) then return false end
  local mine = myDigest(c)
  local behind = Digest.compare(mine, p.digest).behind
  if #behind == 0 then return false end
  for _, kind in ipairs(behind) do
    if from[kind] == nil or from[kind] > mine.d[kind][1] then return false end
  end
  return true
end

-- Someone else's want to that source: mine waits up to 15 seconds for its answer, once. Only a batch that
-- has arrived cancels it (a want alone could be a forgery).
local function holdForAnswer(c, from, sourceName)
  local slot = c.wantSlot
  if not slot or not slot.live or slot.forced or slot.held or not serves(c, from, sourceName) then return end
  slot.held, slot.waitUntil = true, mono() + K.CANCEL_GRACE
  count("want_held")
end

-- A rec or done batch has arrived from `sourceName` and serves me too: mine is cancelled.
local function cancelIfServed(c, from, sourceName)
  local slot = c.wantSlot
  if not slot or not slot.live or slot.forced or not serves(c, from, sourceName) then return end
  slot.live, c.wantSlot = false, nil
  count("want_cancelled")
end

local function scheduleReply(c, ahead)
  if c.replySlot or not canSend(c) then return end
  if c.lastReply and mono() - c.lastReply < K.REPLY_COOLDOWN then return count("reply_cooldown") end
  local slot = { live = true, ahead = ahead }
  c.replySlot = slot
  local delay = uniform(K.REPLY_BASE, K.REPLY_BASE + spread(c))
  local g = storeOf(c)
  if g and g.inbox and (g.inbox.at or 0) > wall() - 86400 then delay = delay / 2 end
  after(delay, function()
    if not slot.live then return end
    c.replySlot, c.lastReply = nil, mono()
    Sync.sendHello(true, c)
  end)
end

-- A reply-hello at least as far along on every kind I'd have told them about makes mine unnecessary.
local function cancelReply(c, theirs, mine)
  local slot = c.replySlot
  if not slot or not slot.live then return end
  for _, kind in ipairs(slot.ahead) do
    if theirs.d[kind][1] < mine.d[kind][1] or theirs.d[kind][3] < mine.d[kind][3] then return end
  end
  if theirs.pd[1] ~= mine.pd[1] or theirs.pd[2] ~= mine.pd[2] then return end -- and it has my pending digest
  slot.live, c.replySlot = false, nil
  count("reply_cancelled")
end

---------------------------------------------------------------------------------------------- hearing

local function parseVersion(v)
  if type(v) ~= "string" or #v < 1 or #v > 16 or not v:find("^[0-9.]+$") then return nil end
  local parts = {}
  for n in v:gmatch("%d+") do parts[#parts + 1] = tonumber(n) end
  if #parts == 0 then return nil end
  return parts
end
local function newerThan(a, b)
  for i = 1, math.max(#a, #b) do
    local x, y = a[i] or 0, b[i] or 0
    if x ~= y then return x > y end
  end
  return false
end

-- What I write: only the forms I know, whatever a guildmate reads (a new form is used only when all peers list it).
function Sync.sendEncodings() return { "J", "Z" } end

-- The one place the download sentence is decided (M31.6): only where no app is keeping this copy current. An unread or
-- missing state can't be told yet, so it gets no sentence.
local DOWNLOAD_LINE = "Get it at tintean.net/download."
local NEEDS_DOWNLOAD = { absent = true, never = true, old = true, damaged = true, newer = true }
function Sync.newerNotice(first, v, inboxState)
  local text = first .. " has a newer Tinteán (" .. v .. "). Some of what " .. first .. " sends is left out until you update."
  if NEEDS_DOWNLOAD[inboxState] then text = text .. " " .. DOWNLOAD_LINE end
  return text
end

local function noticeNewer(sender, v)
  local n = 0
  for _ in pairs(Sync.noticed) do n = n + 1 end
  if Sync.noticed[sender] or n >= K.NOTICED_MAX then return false end
  Sync.noticed[sender] = true
  local first = ns.Text.clean(sender:match("^[^%s%-]+") or sender, 40)
  ns.print(ns.tag .. " " .. Sync.newerNotice(first, v, Inbox.forCharacter().state))
  return true
end

local H = {} -- each takes (circle, sender, message)
-- A handler as Receive calls it: the guild's circle unless the caller names another. A group that isn't held and
-- active hears nothing.
local function guard(name, fn)
  return function(sender, m, circle)
    local c = circle or Sync.circle("guild")
    if c.kind ~= "guild" and not storeOf(c) then return count("no_group") end
    if not within(c, "Sync " .. name, fn, c, sender, m) then countFor(c, "handler_error") end
  end
end

local SRC = { inbox = true, paste = true, peer = true, none = true }

local function logSize(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end

-- At most HELLOS_PER hellos from one sender in HELLO_WINDOW; false when over (or the table of senders is full).
local function underHelloRate(c, sender)
  local t, log = mono(), c.hiLog[sender]
  if not log then
    if logSize(c.hiLog) >= K.LOG_MAX then return false end
    log = {}
    c.hiLog[sender] = log
  end
  for i = #log, 1, -1 do
    if t - log[i] > K.HELLO_WINDOW then table.remove(log, i) end
  end
  if #log >= K.HELLOS_PER then return false end
  log[#log + 1] = t
  return true
end

-- A slug from a hello is taken while I hold none, only when that hello shows a real source (a digest, a source
-- other than "none", and some cursor above 0) or two different senders name the same one.
local takeEpoch

local function learnSlug(sender, m, dig)
  local slug, key = m.g, guildKey()
  if not key or Sync.slug() or type(slug) ~= "string" or #slug > 64 or not slug:find("^[a-z0-9%-]+$") then return end
  local real = m.d ~= nil and SRC[m.src] and m.src ~= "none"
  if real then
    real = false
    for _, kind in ipairs(KINDS) do
      if dig.d[kind][1] > 0 then real = true end
    end
  end
  local home = Sync.circle("guild")
  local function learn() home.learned, home.learnedFor, home.candidates = slug, key, {} end
  if real then return learn() end
  local named = home.candidates[slug]
  if not named then
    if logSize(home.candidates) >= K.CANDIDATES_MAX then return end
    named = {}
    home.candidates[slug] = named
  end
  if logSize(named) < 4 then named[sender] = true end
  if logSize(named) >= 2 then learn() end
end
function H.hi(c, sender, m)
  if not nameOk(sender) or Receive.isSelf(sender) then return end
  c.heardAt = mono()
  if not underHelloRate(c, sender) then return count("hello_rate") end
  into.stats.hiHeard = into.stats.hiHeard + 1
  local dig = Digest.parse(m.d, m.pd)
  if not dig then return count("bad_hi") end
  unshared(c, dig)
  local v = parseVersion(m.v)
  local reply = m.r == 1
  local theirs = epochOf(m)
  if not theirs then return count("bad_hi") end
  if c.kind == "guild" then learnSlug(sender, m, dig) end
  if v and newerThan(v, parseVersion(ns.version) or { 0 }) then noticeNewer(sender, m.v) end
  -- Another epoch (game.md section 7): digests are compared only within one. A client with no server's state takes a higher
  -- epoch from a hello whose source is an inbox or a paste; any other hello of another epoch starts nothing.
  -- A group never takes one from a peer: a new epoch drops the roster that says who its channel is read from.
  if theirs ~= myEpoch(c) then
    local g = storeOf(c)
    local mySrc = epochSrcOf(g)
    if not (c.kind == "guild" and theirs > myEpoch(c) and (mySrc == "none" or mySrc == "peer")
        and (m.src == "inbox" or m.src == "paste") and takeEpoch(c, theirs)) then
      c.peers[sender] = nil
      return count("other_epoch")
    end
  end
  remember(c, sender, { epoch = theirs, at = mono(), hiAt = mono(), digest = dig, fp = Digest.fingerprint(dig),
    v = v and m.v or nil, src = SRC[m.src] and m.src or "none", srcAt = int(m.at) and m.at or 0,
    pmax = int(m.pmax, 1000) and m.pmax or 1, bad = c.peers[sender] and c.peers[sender].bad })
  local mine = myDigest(c)
  local cmp = Digest.compare(mine, dig)
  if reply then
    cancelReply(c, dig, mine)
    -- A reply to my hello shows pending differing and nobody ahead: ask that replier for pending edits only.
    if cmp.pendingDiffer and #cmp.behind == 0 and c.hiSentAt and mono() - c.hiSentAt <= K.HI_RECENT then
      Sync.scheduleWant(c, { to = sender, k = {} })
    end
  elseif (#cmp.ahead > 0 or cmp.pendingDiffer) and sharing() then
    scheduleReply(c, cmp.ahead)
  end
  -- Inconsistent: the lower name asks, for that kind from 0, at most once a pair and kind in 30 minutes.
  local me = Receive.myName()
  if #cmp.inconsistent > 0 and me and Order.compareBytes(me, sender) < 0 then
    local k, t = {}, mono()
    for _, kind in ipairs(cmp.inconsistent) do
      local at = c.pairs[sender .. "\0" .. kind]
      if not at or t - at >= K.PAIR_WINDOW then k[kind] = 0 end
    end
    if next(k) then Sync.scheduleWant(c, { to = sender, k = k }) end
  end
  if #cmp.behind > 0 then Sync.scheduleWant(c, nil) end
end

-- Take a higher epoch heard from a peer whose state came from a server: the same drop and rebase as a new epoch from the
-- inbox (Store.newEpoch, Store.rebase); the pull follows as usual. False when there is no store to hold it.
takeEpoch = function(c, epoch)
  local g = storeOf(c, true)
  if not g then return false end
  -- What is tied to the old store goes: a transfer going out, wants waiting, one coming in, my own pull and reply.
  if c.out and Sync.abortOut then Sync.abortOut(c.out, "epoch") end
  c.waiting, c.inc, c.inflight = {}, {}, nil
  if c.wantSlot then c.wantSlot.live, c.wantSlot = false, nil end
  if c.replySlot then c.replySlot.live, c.replySlot = false, nil end
  Store.newEpoch(g, epoch, wall(), into.counters)
  g.src = "peer" -- this epoch came from a peer: a stale inbox of another epoch is refused (Inbox.run)
  Store.rebase(g)
  Store.retop(g)
  Sync.touch()
  count("epoch_taken")
  return true
end

local function parseK(k)
  if not isObj(k) then return nil end
  local out = {}
  for _, kind in ipairs(KINDS) do
    if k[kind] ~= nil then
      if not int(k[kind]) then return nil end
      out[kind] = k[kind]
    end
  end
  return out
end

-- Whether a transfer already running starts at or below this want's cursors (it will serve it too).
local function served(c, k)
  local out = c.out
  if not out then return false end
  local any = false
  for kind, want in pairs(k) do
    local covered = false
    for _, pl in ipairs(out.plan) do
      if pl.kind == kind then
        covered = true
        if pl.from > want then return false end
      end
    end
    if not covered then return false end -- a kind the running plan does not carry is not served
    any = true
  end
  return any
end

local startOut

function H.want(c, sender, m)
  if not nameOk(sender) or not nameOk(m.to) or not idOk(m.x) then return count("bad_want") end
  local k = m.k == nil and {} or parseK(m.k) -- no `k`: a pending-only pull
  if not k then return count("bad_want") end
  local theirs = epochOf(m)
  if not theirs then return count("bad_want") end
  c.heardAt = mono()
  if theirs ~= myEpoch(c) then return count("other_epoch") end
  if not Receive.isSelf(m.to) then
    if next(k) == nil then Sync.noteOverheard(c, m.to, m.x) end
    return holdForAnswer(c, k, m.to)
  end
  into.stats.wantHeard = into.stats.wantHeard + 1
  if not sharing() then return count("share_off") end
  if not storeOf(c) or not canSend(c) then return count("want_ignored") end
  if not c.wantLog[sender] and logSize(c.wantLog) >= K.LOG_MAX then return count("want_rate") end
  local t, log = mono(), c.wantLog[sender] or {}
  for i = #log, 1, -1 do
    if t - log[i] > K.WANTS_WINDOW then table.remove(log, i) end
  end
  if #log >= K.WANTS_PER then return count("want_rate") end
  if (c.out and c.out.requester == sender) then return count("want_busy") end
  for _, w in ipairs(c.waiting) do
    if w.sender == sender then return count("want_busy") end
  end
  local listed, g = pcSet(m.pc) or {}, storeOf(c)
  if next(k) == nil then
    -- Pending only: my edits they lack, then a `done` that lists mine.
    log[#log + 1] = t
    c.wantLog[sender] = log
    sendChg(c, owed(c, g, listed, t), false)
    local _, slug = storeOf(c)
    local done = { p = 1, t = "done", g = slug or null, x = m.x, n = 0, e = myEpoch(c) }
    if #pcList(g) > 0 then done.pc = pcList(g) end
    return enqueue(c, { type = "done", message = done })
  end
  if served(c, k) then return count("want_served") end
  log[#log + 1] = t
  c.wantLog[sender] = log
  sendChg(c, owed(c, g, listed, t), false) -- ahead of the records in the queue (priority 2 before 3)
  if c.out then
    c.waiting[#c.waiting + 1] = { sender = sender, x = m.x, k = k }
    if #c.waiting > K.WAITING_MAX then
      table.remove(c.waiting, 1)
      count("want_dropped")
    end
    return
  end
  startOut(c, sender, m.x, k)
end

---------------------------------------------------------------------------------------------- edits from guildmates

local function noteDrop(sender, reason)
  count("chg_" .. reason)
  local by = into.dropped[sender]
  if not by and logSize(into.dropped) < K.LOG_MAX then
    by = {}
    into.dropped[sender] = by
  end
  if by then by[reason] = (by[reason] or 0) + 1 end
  return reason
end

-- Rule 6: at most EDITS_PER edits from one sender in EDITS_WINDOW.
local function underEditRate(c, sender)
  local t, log = mono(), c.editLog[sender]
  if not log then
    if logSize(c.editLog) >= K.LOG_MAX then return false end
    log = {}
    c.editLog[sender] = log
  end
  for i = #log, 1, -1 do
    if t - log[i] > K.EDITS_WINDOW then table.remove(log, i) end
  end
  if #log >= K.EDITS_PER then return false end
  log[#log + 1] = t
  return true
end

-- Whether a group's circle must refuse a peer's change (game.md section 8): a sign-up or seen mark in the logged-in
-- character's name, or for one that this computer has an edit of its own waiting on, whichever character made it. My
-- own edit coming back is held or settled already, and never gets here. A name that can't be read counts as mine.
local function notForPeers(g, change)
  if not Store.HERE_ONLY[change.kind] then return false end
  if g and Store.madeHere(g.pending[Store.slot(change.kind, change.id)]) then return true end
  local me = Receive.myKey()
  return me == nil or change.author.roster == me
end

-- For the status line: the last guildmate who sent something new, and apart from it the last group member, which is
-- what a character in no guild is told.
local function heardFrom(c, name, at)
  ns[c.kind == "guild" and "lastPeer" or "lastGroupPeer"] = { name = name, at = at }
end

-- One edit from a guildmate's `chg`: known, rate, local checks, then held. Returns what happened: "stored",
-- "duplicate", "settled", "lost", or the reason it was dropped (invalid, unknown_kind, unknown_author, forbidden, flood).
local function take(c, sender, raw, t)
  local g, cid = storeOf(c), Validate.cidOf(raw)
  -- A cid counts as heard (so my planned relay of it is skipped) only once it is stored or recognised.
  local function heard()
    if not cid then return end
    if c.relayed[cid] == nil then
      c.relayedN = (c.relayedN or 0) + 1
      if c.relayedN > K.RELAYED_MAX then c.relayed, c.relayedN = {}, 1 end
    end
    c.relayed[cid] = mono()
  end
  if cid then
    if g and g.settled[cid] then
      heard()
      return "settled"
    end
    for _, p in pairs(g and g.pending or {}) do
      if p.cid == cid then
        heard()
        return "duplicate"
      end
    end
  end
  if not underEditRate(c, sender) then return noteDrop(sender, "flood") end
  local res = Checks.run(g or { records = {}, pending = {}, settled = {} }, raw, { now = t, rank = rankOf(c), group = c.slug })
  if not res.ok then return noteDrop(sender, res.reason) end
  if c.kind ~= "guild" and notForPeers(g, res.change) then return noteDrop(sender, "forbidden") end
  g = g or storeOf(c, true)
  if not g then
    count("no_guild")
    return "no_guild"
  end
  g.notices = g.notices or {}
  local slot = Store.slot(res.change.kind, res.change.id)
  local before = g.pending[slot]
  if not before then
    local held = 0
    for _, p in pairs(g.pending) do
      if p.via == sender and not p.own then held = held + 1 end
    end
    if held >= K.HELD_PER_SENDER then return noteDrop(sender, "flood") end -- one guildmate cannot fill the store
  end
  local isNew = before == nil and g.records[slot] == nil
  local status = Store.applyPending(g, res.change, t, { via = sender, counters = into.counters })
  if status == "stored" or status == "duplicate" then heard() end
  if status == "stored" then
    if isNew and ns.arrived then ns.arrived(g, res.change) end -- an event or bulletin first heard of (the UI decides what it raises)
    heardFrom(c, sender, t)
    if res.unchecked then g.pending[slot].unchecked = true end
    if before and g.pending[slot] ~= before then Inbox.noticeFor(g, before, nil, t) end -- my edit lost to theirs
    into.stats.chgIn = into.stats.chgIn + 1
  elseif status == "lost" then
    count("chg_lost")
  end
  return status
end

function Sync.take(sender, raw, t, circle)
  local c = circle or Sync.circle("guild")
  local _, res = within(c, "Sync take", take, c, sender, raw, t) -- one bad edit leaves the rest of its message
  return res
end

-- A want meant for someone else, heard: its pending-only `done` is then one I expect.
function Sync.noteOverheard(c, to, x)
  if type(to) ~= "string" or type(x) ~= "string" then return end
  local t, n = mono(), 0
  for key, at in pairs(c.overheard) do
    if t - at > K.OVERHEARD_FOR then c.overheard[key] = nil else n = n + 1 end
  end
  if n < K.OVERHEARD_MAX then c.overheard[to .. "\0" .. x] = t end
end

local function underDoneRate(c, sender)
  local t, log = mono(), c.doneLog[sender]
  if not log then
    if logSize(c.doneLog) >= K.LOG_MAX then return false end
    log = {}
    c.doneLog[sender] = log
  end
  for i = #log, 1, -1 do
    if t - log[i] > K.HELLO_WINDOW then table.remove(log, i) end
  end
  if #log >= K.DONES_PER then return false end
  log[#log + 1] = t
  return true
end

function H.chg(c, sender, m)
  if not nameOk(sender) or Receive.isSelf(sender) then return end
  if type(m.c) ~= "table" or not Json.isArray(m.c) then return count("bad_chg") end
  c.heardAt = mono()
  local t = wall()
  for i = 1, math.min(#m.c, K.CHG_PER_MESSAGE) do Sync.take(sender, m.c[i], t, c) end
  if #m.c > K.CHG_PER_MESSAGE then count("chg_over") end
  Sync.touch()
end

-- Edits kept unchecked (no roster or event held when they came) are judged again once records arrive.
local function recheck(c)
  local g = storeOf(c)
  if not g then return end
  local ctx, changed = { now = wall(), rank = rankOf(c), group = c.slug }, false
  for slot, p in pairs(g.pending) do
    if p.unchecked then
      local reason, unchecked = Checks.rules(g, p, ctx)
      if reason then
        g.pending[slot] = nil
        g.settled[p.cid] = wall() -- so a relay that comes later is recognised, not judged and counted again
        noteDrop(p.via or "unknown", reason)
        changed = true
      elseif not unchecked then
        p.unchecked, changed = nil, true
      end
    end
  end
  if changed then Sync.touch() end
end

function Sync.recheck(circle)
  local c = circle or Sync.circle("guild")
  within(c, "Sync recheck", recheck, c)
end

-- The same for every group that counts for anyone, after the inbox has been read for groups.
function Sync.recheckGroups()
  local db = ns.state and ns.state.db
  for slug in pairs(db and Store.activeGroups(db) or {}) do Sync.recheck(Sync.circle("group", slug)) end
end

---------------------------------------------------------------------------------------------- answering

local function nextWaiting(c)
  while not c.out and #c.waiting > 0 do
    local w = table.remove(c.waiting, 1)
    startOut(c, w.sender, w.x, w.k)
  end
end

local function abortOut(t, reason)
  if t.dead then return end
  t.dead = true
  if t.entry then ns.Send.cancel(t.entry) end
  if t.circle.out == t then t.circle.out = nil end
  countFor(t.circle, "transfer_aborted")
  Sync.lastAbort = tostring(reason)
  nextWaiting(t.circle)
end

Sync.abortOut = abortOut

local function finishOut(t)
  if t.dead then return end
  t.dead = true
  local stats = tallyOf(t.circle).stats
  stats.wantAnswered = stats.wantAnswered + 1
  if t.circle.out == t then t.circle.out = nil end
  nextWaiting(t.circle)
end

-- What goes on the wire for a held version: README's record, without what only this client keeps.
local function shape(r)
  return { id = r.id, kind = r.kind, rev = r.rev, cid = r.cid, author = r.author == nil and null or r.author, at = r.at,
    deleted = r.deleted == true, body = r.body == nil and null or r.body }
end

local function byRev(a, b)
  if a.rev ~= b.rev then return a.rev < b.rev end
  return Order.compareBytes(a.id, b.id) < 0
end

local stepOut

local function sendOut(t, msg, last, chunks)
  local e = enqueue(t.circle, { type = msg.t, message = msg, chunks = chunks,
    onSent = function() if last then finishOut(t) else stepOut(t) end end,
    onDrop = function(_, reason) abortOut(t, reason) end })
  if e then t.entry = e else abortOut(t, "not_queued") end
end

local function fromOf(t)
  local from = {}
  for _, pl in ipairs(t.plan) do from[pl.kind] = pl.from end
  return from
end

-- One batch or the closing `done` per step; the next batch is made when the last one has gone, so a requester
-- never has more than a few messages of mine queued.
function stepOut(t)
  if t.circle.out ~= t or t.dead then return end
  local _, slug = storeOf(t.circle)
  -- 6,000 bytes of JSON when the game deflates (about nine chunks); with only our stored blocks (no compression)
  -- 5,700, so the base64 still fits the 32 chunks of one message.
  local codec = ns.Codec and ns.Codec.status
  local limit = t.limit or (((codec and codec.useGameWrite) and K.BATCH_BYTES or K.BATCH_STORED) - 120)
  local batch, size = {}, 0
  local before = { pi = t.pi, sent = t.sent, i = {}, last = {} }
  for n, pl in ipairs(t.plan) do before.i[n], before.last[n] = pl.i, pl.last end
  while t.pi <= #t.plan do
    local pl = t.plan[t.pi]
    if t.sent >= K.WANT_RECORDS and not (pl.full and pl.i > 1) then
      t.more = true
      break
    end
    local rec = pl.recs[pl.i]
    if not rec then
      t.to[pl.kind] = math.max(pl.cursor, pl.want)
      if pl.full then t.full[pl.kind] = true end
      t.pi = t.pi + 1
    else
      local json = Json.encode(shape(rec))
      if not json or #json > limit then
        countFor(t.circle, "record_too_big")
        pl.i, pl.last = pl.i + 1, rec.rev
      elseif size + #json + 1 > limit and #batch > 0 then
        break
      else
        batch[#batch + 1] = shape(rec)
        size, pl.i, pl.last, t.sent = size + #json + 1, pl.i + 1, rec.rev, t.sent + 1
      end
    end
  end
  if #batch > 0 then
    local msg = { p = 1, t = "rec", g = slug or null, x = t.x, from = fromOf(t), n = t.batches + 1, e = t.e, r = Json.array(batch) }
    local chunks, why = ns.Send.pack(msg)
    if not chunks and why == "too_big" and #batch > 1 then
      -- It does not fit 32 chunks (the game's deflate did less than hoped): the same records again, in a smaller batch.
      t.pi, t.sent = before.pi, before.sent
      for n, pl in ipairs(t.plan) do pl.i, pl.last = before.i[n], before.last[n] end
      t.limit = math.floor(limit * 0.6)
      countFor(t.circle, "batch_shrunk")
      return stepOut(t)
    end
    t.batches = t.batches + 1
    local stats = tallyOf(t.circle).stats
    stats.recSent = stats.recSent + 1
    stats.recsSent = stats.recsSent + #batch
    return sendOut(t, msg, false, chunks)
  end
  -- A kind cut at 400 records is vouched for only as far as it went, and never beyond my own cursor.
  local cut = t.more and t.plan[t.pi]
  if cut and cut.i > 1 and not cut.full and (cut.last or 0) > cut.from then t.to[cut.kind] = math.min(cut.last, cut.cursor) end
  local from, to, f, fullKinds = {}, {}, {}, {}
  for _, pl in ipairs(t.plan) do
    if t.full[pl.kind] then fullKinds[#fullKinds + 1] = pl.kind end
    if t.to[pl.kind] then from[pl.kind], to[pl.kind], f[pl.kind] = pl.from, t.to[pl.kind], pl.floor end
  end
  local msg = { p = 1, t = "done", g = slug or null, x = t.x, from = from, to = to, f = f, n = t.batches, full = Json.array(fullKinds), e = t.e }
  if t.more then msg.more = true end
  local pc = pcList(storeOf(t.circle))
  if #pc > 0 then msg.pc = pc end
  sendOut(t, msg, true)
end

function startOut(c, sender, x, k)
  local g = storeOf(c)
  if not g then return end
  local top = {}
  for _, r in pairs(g.records) do
    if r.kind ~= "seen" and (top[r.kind] or 0) < r.rev then top[r.kind] = r.rev end
  end
  local plan = {}
  for _, kind in ipairs(KINDS) do
    local want = k[kind]
    local cursor, floor = g.cursor[kind] or 0, g.floor[kind] or 0
    if want ~= nil and shares(c, kind) and (cursor > want or (top[kind] or 0) > want) then
      -- From 0, or from below my floor: I can't say what was deleted, so the kind goes whole (live records only).
      local full = want == 0 or want < floor
      local recs = {}
      for _, r in pairs(g.records) do
        if r.kind == kind and ((full and not r.deleted) or (not full and r.rev > want)) then recs[#recs + 1] = r end
      end
      table.sort(recs, byRev)
      plan[#plan + 1] = { kind = kind, full = full, want = want, from = full and 0 or want, cursor = cursor, floor = floor,
        recs = recs, i = 1 }
    end
  end
  if #plan == 0 then return count("want_ignored") end
  local t = { circle = c, e = myEpoch(c), requester = sender, x = x, plan = plan, pi = 1, sent = 0, batches = 0, more = false,
    full = {}, to = {}, dead = false, deadline = mono() + K.OUT_DEADLINE }
  c.out = t
  stepOut(t)
end

---------------------------------------------------------------------------------------------- receiving a transfer

-- One transfer in from each sender at most, four in all (the oldest goes); heard or asked for, it is the same.
local function incFor(c, sender, x)
  local key = sender .. "\0" .. x
  local inc = c.inc[key]
  if inc then return inc end
  for k, o in pairs(c.inc) do
    if o.sender == sender then c.inc[k] = nil end
  end
  local n, oldest, okey = 0, nil, nil
  for k, o in pairs(c.inc) do
    n = n + 1
    if not oldest or o.at < oldest then oldest, okey = o.at, k end
  end
  if n >= K.INC_MAX then c.inc[okey] = nil end
  inc = { sender = sender, x = x, at = mono(), batches = {}, nb = 0, ids = {}, recs = 0, key = key }
  c.inc[key] = inc
  return inc
end

local function answered(c, sender, x)
  local f = c.inflight
  if f and f.to == sender and f.x == x then f.answered = true end
end

-- My digest for one kind as it would be with `victims` gone and the cursor at `to`.
local function digestWithout(g, kind, to, victims)
  local view = {}
  for slot, r in pairs(g.records) do
    if r.kind == kind and not victims[slot] then view[slot] = r end
  end
  return Digest.build({ records = view, cursor = { [kind] = to }, floor = {}, pending = {} }).d[kind]
end

-- All batches and `done` are in. Per kind: `to` is held to the cursor the source advertised in its hello; a kind
-- sent whole needs at least one batch and drops what the source did not send; and nothing moves unless my kind
-- then has the count and crc the source advertised (a forged hello or `done` cannot move my cursor or drop my
-- records). The window rule and the caps run only now: a sign-up held before its event arrived would be an orphan.
local function finish(c, inc)
  local d = inc.done
  c.inc[inc.key] = nil
  local g, peer = storeOf(c), c.peers[inc.sender]
  if not g or not peer then return count("done_unknown") end
  if peer.epoch ~= myEpoch(c) then return count("other_epoch") end
  local moved = false
  for _, kind in ipairs(KINDS) do
    local to, from = d.to[kind], d.from[kind]
    local adv = peer.digest.d[kind]
    local cursor = g.cursor[kind] or 0
    if to and from and shares(c, kind) and cursor >= from then
      to = math.min(to, adv[1])
      local whole = d.full[kind]
      if whole and (inc.nb == 0 or to ~= adv[1]) then
        count("done_refused")
      elseif whole or to > cursor then
        local victims = {}
        if whole and to >= cursor then
          local sent = inc.ids[kind] or {}
          for slot, r in pairs(g.records) do
            if r.kind == kind and r.rev <= to and not sent[r.id] then victims[slot] = true end
          end
        end
        local fine = true
        if to == adv[1] then
          local mine = digestWithout(g, kind, to, victims)
          fine = mine[4] == adv[4] and mine[5] == adv[5]
        end
        if not fine then
          count("digest_mismatch")
        else
          for slot in pairs(victims) do
            g.records[slot] = nil
            count("dropped_whole")
          end
          if whole and d.f[kind] then g.floor[kind] = math.max(g.floor[kind] or 0, math.min(d.f[kind], to)) end
          if to > cursor then
            g.cursor[kind] = to
            moved = true
          end
        end
      end
    end
  end
  Store.retop(g)
  Store.prune(g, wall(), into.counters)
  Sync.touch()
  into.stats.transfers = into.stats.transfers + 1
  local f = c.inflight
  if f and f.to == inc.sender and f.x == inc.x then
    c.inflight = nil
    if d.more and moved and f.round < K.ROUNDS then
      -- Asked again from where the cursors are now, if the source is still ahead.
      local mine = myDigest(c)
      local k = {}
      for _, kind in ipairs(Digest.compare(mine, peer.digest).behind) do k[kind] = mine.d[kind][1] end
      if next(k) then Sync.scheduleWant(c, { to = inc.sender, k = k, round = f.round + 1 }) end
    end
  end
end

local function tryFinish(c, inc)
  local d = inc.done
  if not d or inc.nb < d.n then return end
  for i = 1, d.n do
    if not inc.batches[i] then return end
  end
  finish(c, inc)
end

-- At most SENDER_RECORDS records from one sender in SENDER_WINDOW, across transfers.
local function underRecordRate(c, sender, n)
  local t, log = mono(), c.recLog[sender]
  if not log then
    if logSize(c.recLog) >= K.LOG_MAX then return false end
    log = { t0 = t, n = 0 }
    c.recLog[sender] = log
  end
  if t - log.t0 > K.SENDER_WINDOW then log.t0, log.n = t, 0 end
  if log.n + n > K.SENDER_RECORDS then return false end
  log.n = log.n + n
  return true
end

function H.rec(c, sender, m)
  if not nameOk(sender) or not idOk(m.x) or not int(m.n, K.INC_BATCHES) or m.n < 1 then return count("bad_rec") end
  if not isObj(m.from) or type(m.r) ~= "table" or not Json.isArray(m.r) or #m.r > K.REC_PER_MESSAGE then return count("bad_rec") end
  c.heardAt = mono()
  local theirs = epochOf(m)
  if not theirs then return count("bad_rec") end
  if theirs ~= myEpoch(c) then return count("other_epoch") end
  if not underRecordRate(c, sender, #m.r) then return count("rec_rate") end
  answered(c, sender, m.x)
  local inc = incFor(c, sender, m.x)
  if inc.batches[m.n] then return count("dup_batch") end
  inc.at, inc.batches[m.n], inc.nb = mono(), true, inc.nb + 1
  into.stats.recIn = into.stats.recIn + 1
  local t, g = wall(), storeOf(c)
  for i = 1, #m.r do
    if inc.recs >= K.INC_RECORDS then
      c.inc[inc.key] = nil
      return count("transfer_over")
    end
    inc.recs = inc.recs + 1
    local rec = Inbox.checkRecord(m.r[i])
    if not rec then
      count("bad_record")
    elseif rec.kind == "seen" then
      count("seen_in_transfer")
    elseif not shares(c, rec.kind) then
      count("roster_from_peer") -- added or taken down, it changes nothing here
    else
      -- A guild table is made only for a record that passed the checks.
      g = g or storeOf(c, true)
      if not g then return count("no_guild") end
      g.notices = g.notices or {}
      local slot = Store.slot(rec.kind, rec.id)
      local isNew = g.records[slot] == nil and g.pending[slot] == nil
      local res = Store.applyServer(g, rec, t, into.counters, "peer", c.kind ~= "guild")
      if res.status == "stored" then
        heardFrom(c, inc.sender, t)
        if isNew and ns.arrived then ns.arrived(g, rec) end
      end
      for _, p in ipairs(res.dropped) do
        Inbox.noticeFor(g, p, res.tell, t)
        -- A guildmate's relayed edit that the website refused: counted against whoever passed it on.
        if p.via and not p.own and rec.refused and rec.refused.cid == p.cid then
          into.refusedLater[p.via] = (into.refusedLater[p.via] or 0) + 1
        end
      end
      inc.ids[rec.kind] = inc.ids[rec.kind] or {}
      inc.ids[rec.kind][rec.id] = true
      if res.status == "stored" then into.stats.recsIn = into.stats.recsIn + 1 end
    end
  end
  if g then
    Sync.touch()
    if Store.count(g.records) > Store.CAPS.records then Store.capRecords(g, into.counters) end
    Sync.recheck(c) -- a roster or event that has come may settle edits that were kept unchecked
  end
  local from = parseK(m.from)
  if from then cancelIfServed(c, from, sender) end
  tryFinish(c, inc)
end

local function parseKinds(list)
  if type(list) ~= "table" or not Json.isArray(list) or #list > 16 then return nil end
  local out = {}
  for _, kind in ipairs(list) do
    if type(kind) == "string" then out[kind] = true end
  end
  return out
end

-- A `done` is taken only for my own want (to that sender, with that id), or for a transfer I have heard at least one
-- batch of from that sender.
function H.done(c, sender, m)
  if not nameOk(sender) or not idOk(m.x) or not int(m.n, K.INC_BATCHES) then return count("bad_done") end
  local listed = pcSet(m.pc)
  if m.pc ~= nil and not listed then return count("bad_done") end -- more than 100 prefixes, or damaged
  local theirs = epochOf(m)
  if not theirs then return count("bad_done") end
  if theirs ~= myEpoch(c) then return count("other_epoch") end
  if m.from == nil and m.to == nil and m.n == 0 then
    -- The close of a pending-only pull: only for my own want, or one I overheard, and not too often from one sender.
    c.heardAt = mono()
    local mine = c.inflight
    local mineOk = mine and mine.to == sender and mine.x == m.x
    if not mineOk and not c.overheard[sender .. "\0" .. m.x] then return count("done_unknown") end
    if not underDoneRate(c, sender) then return count("done_rate") end
    if mineOk then
      answered(c, sender, m.x)
      c.inflight = nil
    end
    if listed then afterPc(c, listed) end
    return
  end
  local from, to, f, full = parseK(m.from), parseK(m.to), parseK(m.f), parseKinds(m.full)
  if not (from and to and f and full) then return count("bad_done") end
  c.heardAt = mono()
  local mine = c.inflight
  local inc = c.inc[sender .. "\0" .. m.x]
  if not ((mine and mine.to == sender and mine.x == m.x) or (inc and inc.nb >= 1)) then return count("done_unknown") end
  if not storeOf(c) then return count("no_guild") end
  answered(c, sender, m.x)
  inc = inc or incFor(c, sender, m.x)
  inc.at = mono()
  inc.done = { from = from, to = to, f = f, full = full, n = m.n, more = m.more == true }
  cancelIfServed(c, from, sender)
  tryFinish(c, inc)
  if listed then afterPc(c, listed) end -- after the transfer is settled: nothing here may stop it
end

Receive.handlers.hi = guard("hi", H.hi)
Receive.handlers.want = guard("want", H.want)
Receive.handlers.rec = guard("rec", H.rec)
Receive.handlers.done = guard("done", H.done)
Receive.handlers.chg = guard("chg", H.chg)

---------------------------------------------------------------------------------------------- housekeeping

-- Every few seconds: transfers with no batch for 60 s are given up (what came is kept), and so is a request that
-- was never answered; old peers and counters go.
local function sweepCircle(c, t)
  for key, inc in pairs(c.inc) do
    if t - inc.at > K.ABANDON then
      c.inc[key] = nil
      countFor(c, "transfer_abandoned")
      local f = c.inflight
      if f and f.to == inc.sender then c.inflight = nil end
      if c.peers[inc.sender] then c.peers[inc.sender].bad = t + K.UNRESPONSIVE end
    end
  end
  if c.out and t > c.out.deadline then abortOut(c.out, "deadline") end
  if c.inflight and t - c.inflight.at > K.INFLIGHT then c.inflight = nil end
  for name, p in pairs(c.peers) do
    if t - p.at > K.HEARD_FOR and (p.bad or 0) <= t then c.peers[name] = nil end
  end
  for key, at in pairs(c.pairs) do
    if t - at > K.PAIR_WINDOW then c.pairs[key] = nil end
  end
  for name, log in pairs(c.wantLog) do
    if #log == 0 or t - log[#log] > K.WANTS_WINDOW then c.wantLog[name] = nil end
  end
  for name, log in pairs(c.hiLog) do
    if #log == 0 or t - log[#log] > K.HELLO_WINDOW then c.hiLog[name] = nil end
  end
  for name, log in pairs(c.recLog) do
    if t - log.t0 > K.SENDER_WINDOW then c.recLog[name] = nil end
  end
  for name, log in pairs(c.editLog) do
    if #log == 0 or t - log[#log] > K.EDITS_WINDOW then c.editLog[name] = nil end
  end
  for cid, at in pairs(c.sentAt) do
    if t - at > K.RESEND then c.sentAt[cid] = nil end
  end
end

function Sync.sweep()
  local t = mono()
  local function sweep(c) ns.guard("Sync sweep circle", sweepCircle, c, t) end -- one circle's failure leaves the others
  sweep(Sync.circle("guild"))
  for _, c in pairs(Sync.circles) do sweep(c) end
end

---------------------------------------------------------------------------------------------- /tintean check

local KIND_WORDS = { event = "events", signup = "sign-ups", bulletin = "bulletins", roster = "roster", ranks = "rank names" }
local IGNORED = {
  bad_hi = "damaged hellos", bad_want = "damaged requests", bad_rec = "damaged batches", bad_done = "damaged endings",
  bad_record = "damaged records", want_rate = "requests that came too often", want_busy = "repeat requests",
  share_off = "requests while sharing is off", handler_error = "faults", transfer_over = "transfers that ran too long",
  hello_rate = "hellos that came too often", done_rate = "endings that came too often", rec_rate = "batches that came too often",
  digest_mismatch = "transfers that did not add up", done_unknown = "endings with no transfer",
  bad_chg = "damaged edit messages", chg_over = "edit messages with too many edits",
  other_epoch = "messages from another epoch",
}
-- Edits dropped by the local checks (game.md section 8), by reason.
local CHECK_WORDS = {
  chg_invalid = "not valid", chg_unknown_kind = "of a kind this version does not know",
  chg_unknown_author = "from someone not on the roster", chg_forbidden = "not allowed for that rank or person",
  chg_flood = "over the limit for one guildmate", chg_lost = "already out of date",
}

local function plural(n, one, many) return n .. " " .. (n == 1 and one or many) end

function Sync.reportLines()
  local st, lines = Sync.stats, {}
  lines[1] = ns.tag .. " hellos: " .. st.hiSent .. " sent, " .. st.hiHeard .. " heard."
  lines[2] = ns.tag .. " requests for records: " .. st.wantSent .. " sent, " .. st.wantHeard .. " received, "
    .. st.wantAnswered .. " answered."
  lines[3] = ns.tag .. " " .. plural(st.recsIn, "record", "records") .. " taken from guildmates in "
    .. plural(st.recIn, "batch", "batches") .. ", " .. st.recsSent .. " sent in " .. plural(st.recSent, "batch", "batches") .. "."
  local g, parts = Sync.guild(), {}
  for _, kind in ipairs(KINDS) do parts[#parts + 1] = KIND_WORDS[kind] .. " " .. (g and g.cursor[kind] or 0) end
  lines[4] = ns.tag .. " held to rev: " .. table.concat(parts, ", ") .. "."
  lines[5] = ns.tag .. " guildmates online by the game's count: " .. online(Sync.home) .. "."
  local epochDropped = (ns.state and ns.state.counters and ns.state.counters.epoch_dropped or 0) + (Sync.counters.epoch_dropped or 0)
  lines[#lines + 1] = ns.tag .. " epoch " .. (g and g.epoch or 0) .. (epochDropped > 0 and (", " .. plural(epochDropped, "held version", "held versions")
    .. " dropped by a new epoch") or "") .. "."
  local names, total = {}, 0
  for name, label in pairs(IGNORED) do
    local n = Sync.counters[name] or 0
    if n > 0 then
      total = total + n
      names[#names + 1] = label .. " " .. n
    end
  end
  table.sort(names)
  if total > 0 then lines[#lines + 1] = ns.tag .. " ignored from guildmates: " .. table.concat(names, ", ") .. "." end
  local all, mine, unchecked = 0, 0, 0
  for _, p in pairs(g and g.pending or {}) do
    all = all + 1
    if p.own then mine = mine + 1 end
    if p.unchecked then unchecked = unchecked + 1 end
  end
  lines[#lines + 1] = ns.tag .. " pending edits: " .. all .. " (" .. mine .. " made here, " .. (all - mine) .. " from guildmates)"
    .. (unchecked > 0 and (", " .. unchecked .. " not checked yet") or "") .. "."
  local db = ns.state and ns.state.db
  local m = g and g.mine
  lines[#lines + 1] = ns.tag .. " saved data schema " .. (db and db.schema or 0) .. "."
  lines[#lines + 1] = ns.tag .. " group sign-ups held: " .. (m and Store.count(m.records) or 0) .. ", group events open to you: "
    .. (m and #m.may or 0) .. "."
  local badMine = ns.state and ns.state.counters and ns.state.counters.bad_mine or 0
  if badMine > 0 then lines[#lines + 1] = ns.tag .. " damaged rows ignored in your group sign-ups: " .. badMine .. "." end
  local words, dropped = {}, 0
  for name, label in pairs(CHECK_WORDS) do
    local n = Sync.counters[name] or 0
    if n > 0 then
      dropped = dropped + n
      words[#words + 1] = n .. " " .. label
    end
  end
  table.sort(words)
  if dropped > 0 then lines[#lines + 1] = ns.tag .. " edits dropped by the checks: " .. table.concat(words, ", ") .. "." end
  local later = 0
  for _, n in pairs(Sync.refusedLater) do later = later + n end
  if later > 0 then lines[#lines + 1] = ns.tag .. " edits passed on by guildmates that the website refused: " .. later .. "." end
  return lines
end

local baseCheck = ns.check
function ns.check()
  if baseCheck then baseCheck() end
  for _, l in ipairs(Sync.reportLines()) do ns.out(l) end
end

-- /tintean debug hello: say a hello now, for the in-game checks.
ns.registerDebug("hello", function()
  Sync.sendHello(false)
  ns.out(ns.tag .. " hello: queued.")
end)

local frame = type(CreateFrame) == "function" and CreateFrame("Frame") or nil
if frame then
  frame:RegisterEvent("PLAYER_LOGIN")
  ns.onEvent(frame, "Sync", function() login(1) end)
end
if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(K.SWEEP, ns.guarded("Sync sweep", function() Sync.sweep() end))
end

return Sync
