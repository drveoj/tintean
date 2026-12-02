-- What moments and guild chat share (formats/moments/README.md sections 2 and 6; formats/chat/README.md section 2): a
-- table of streams, `all[<circle key>][<roster key>] = { stream, seq, list, dropped, clock, ... }`, each list in `seq`
-- order, held until the server acknowledges it. What is in a list, and each kind's caps, are its own store's. Pure.
local _, ns = ...
ns = ns or {}

local Streams = {}
ns.Streams = Streams

local Ids = ns.Ids

Streams.MAX_SEQ = 2147483647

function Streams.bump(counters, name, n)
  if counters then counters[name] = (counters[name] or 0) + (n or 1) end
end
local bump = Streams.bump

local function is(e)
  return type(e) == "table" and type(e.stream) == "string" and #e.stream == 16 and type(e.seq) == "number"
    and type(e.list) == "table"
end

-- db[field][gkey][ckey]; with `create`, made when missing, with `create`'s fields besides the stream's own.
function Streams.entry(db, field, gkey, ckey, create)
  if type(db[field]) ~= "table" then
    if not create then return nil end
    db[field] = {}
  end
  gkey = tostring(gkey)
  local g = db[field][gkey]
  if type(g) ~= "table" then
    if not create then return nil end
    g = {}
    db[field][gkey] = g
  end
  local e = g[ckey]
  if not is(e) then
    if not create then return nil end
    e = ns.shallow(create)
    e.stream, e.seq, e.list, e.dropped, e.clock = Ids.cid(), 0, {}, 0, "server"
    g[ckey] = e
  end
  return e
end

-- Calls fn(e) for every sound stream of every circle.
function Streams.each(all, fn)
  for _, g in pairs(type(all) == "table" and all or {}) do
    for _, e in pairs(type(g) == "table" and g or {}) do
      if is(e) then fn(e) end
    end
  end
end

-- Appends `item` as the stream's next `seq`, stamped by `clock` ("server" or "local"; one local time makes the whole
-- held list "local"). Returns the seq, or nil when the stream has used them all.
function Streams.push(e, item, clock)
  if e.seq >= Streams.MAX_SEQ then return nil end
  e.seq = e.seq + 1
  if #e.list == 0 then e.clock = clock or "server" elseif e.clock ~= clock then e.clock = "local" end
  item.seq = e.seq
  e.list[#e.list + 1] = item
  return e.seq
end

-- `n` items from index `from` go, counted in the stream's `dropped` and in `counters[name]`.
function Streams.drop(e, from, n, counters, name)
  for _ = 1, n do table.remove(e.list, from) end
  e.dropped = (e.dropped or 0) + n
  bump(counters, name, n)
end

-- The stream and index of the oldest held item that `may` allows (every one, without it). Each list is in time order:
-- its first that may go is its oldest.
function Streams.oldest(entries, may)
  local from, index, at
  for _, e in ipairs(entries) do
    for i, m in ipairs(e.list) do
      if not may or may(m) then
        if not at or m.at < at then from, index, at = e, i, m.at end
        break
      end
    end
  end
  return from, index
end

-- `acks` as the inbox and the web snapshot give them: { { stream, acked }, ... }. Drops seq <= acked from the stream
-- it names. Returns how many items went.
function Streams.ack(all, acks)
  local n = 0
  if type(acks) ~= "table" then return 0 end
  for _, a in ipairs(acks) do
    local acked = type(a) == "table" and type(a.acked) == "number" and a.acked
    -- Not finite, negative, or above any seq this stream issued: ignored (a seq above ours was never ours to drop).
    if type(a) == "table" and type(a.stream) == "string" and acked and acked == acked and acked >= 0
        and acked < math.huge then
      acked = math.floor(acked)
      Streams.each(all, function(e)
        if e.stream == a.stream and acked <= e.seq then
          local keep = {}
          for _, m in ipairs(e.list) do
            if m.seq > acked then keep[#keep + 1] = m else n = n + 1 end
          end
          e.list = keep
        end
      end)
    end
  end
  return n
end

-- Shape repair and age. A circle or stream of the wrong shape goes (a stream counted in `counters[o.damaged]`), as does
-- an item that is not a table with a number `at` and `seq` that `o.sound` (optional) passes; one older than `oldest` goes
-- and is counted in `dropped`. `o.each(e)` then repairs what the kind adds.
function Streams.prune(all, oldest, counters, o)
  for gk, g in pairs(all) do
    if type(g) ~= "table" then
      all[gk] = nil
    else
      for ck, e in pairs(g) do
        if not is(e) then
          g[ck] = nil
          bump(counters, o.damaged)
        else
          if type(e.dropped) ~= "number" then e.dropped = 0 end
          local keep = {}
          for _, m in ipairs(e.list) do
            if type(m) == "table" and type(m.at) == "number" and type(m.seq) == "number" and (not o.sound or o.sound(m)) then
              if m.at >= oldest then keep[#keep + 1] = m else e.dropped = e.dropped + 1 end
            end
          end
          e.list = keep
          if o.each then o.each(e) end
        end
      end
    end
  end
end

-- One circle's streams for the export, { { ckey, e }, ... } by character: those holding something whose every item
-- passes `sound`. A damaged list is left out whole, never half sent.
function Streams.held(g, sound)
  local held = {}
  for ckey, e in pairs(type(g) == "table" and g or {}) do
    if type(ckey) == "string" and type(e) == "table" and type(e.list) == "table" and e.list[1]
        and type(e.stream) == "string" then
      local ok = true
      for _, m in ipairs(e.list) do
        if type(m) ~= "table" or type(m.seq) ~= "number" or type(m.at) ~= "number" or not sound(m) then
          ok = false
          break
        end
      end
      if ok then held[#held + 1] = { ckey = ckey, e = e } end
    end
  end
  table.sort(held, function(a, b) return ns.Order.compareBytes(a.ckey, b.ckey) < 0 end)
  return held
end

-- The fields every batch has; `from` is the lowest seq held, whatever `list` carries, so the server sees what is missing.
function Streams.batch(e, ckey, list)
  return { v = 1, stream = e.stream, char = ckey, clock = e.clock or "server", from = e.list[1] and e.list[1].seq or e.seq + 1,
    dropped = e.dropped or 0, list = list }
end

-- Totals for /tintean check: streams, held, dropped, and the clocks in use.
function Streams.summary(all)
  local s = { streams = 0, held = 0, dropped = 0, clocks = {} }
  Streams.each(all, function(e)
    s.streams, s.held, s.dropped = s.streams + 1, s.held + #e.list, s.dropped + (e.dropped or 0)
    s.clocks[e.clock or "server"] = true
  end)
  return s
end

return Streams
