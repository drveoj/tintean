-- The error policy (docs/decisions.md, M41.2): the boundary guard, the error ring's way in and /tintean check's lines.
-- Our own code runs unwrapped; each place the game calls us goes through ns.guard once. `where` is a fixed literal at
-- the call site: it never holds a name, a note or a message's text.
local _, ns = ...
ns = ns or {}

local Errors = {}
ns.Errors = Errors

Errors.WHERE_MAX, Errors.TEXT_MAX = 40, 300
Errors.RING = 50     -- entries kept, and held before SavedVars loads
Errors.SEEN = Errors.RING -- distinct errors remembered in a session
Errors.FORWARDS = 10 -- distinct errors passed to the game's error handler in a session
Errors.FRAMES = 5
Errors.SHOWN = 10    -- by /tintean check
Errors.FAILED = { "Tinteán couldn't show this.", "Type /tintean check for the details." }
Errors.early = {}    -- recorded before the saved data is loaded

local seen, seenCount, forwarded = {}, 0, 0

-- An error as the ring keeps it: its first line, without the AddOns path.
function Errors.message(err)
  local line = tostring(err):match("^[^\r\n]*")
  return (line:gsub("^Interface[/\\]AddOns[/\\]", "")):sub(1, Errors.TEXT_MAX)
end

-- Our own frames of a debugstack, as "File.lua:line"; nil when there is none.
function Errors.frames(stack)
  local out = {}
  for line in tostring(stack):gmatch("[^\r\n]+") do
    local file, n = line:match("Tintean[/\\][^:]-([%w_]+%.lua)[^:%d]*:(%d+)")
    if file then out[#out + 1] = file .. ":" .. n end
    if #out == Errors.FRAMES then break end
  end
  if #out == 0 then return nil end
  return table.concat(out, ", "):sub(1, Errors.TEXT_MAX)
end

-- Puts an error in a ring: the same where and msg again adds to the entry held (`n` times, 1 unless given), which
-- moves to the end. Kept to the caps, the oldest going first.
function Errors.add(ring, at, where, msg, stack, n)
  where, msg = tostring(where):sub(1, Errors.WHERE_MAX), tostring(msg):sub(1, Errors.TEXT_MAX)
  n = n or 1
  for i, e in ipairs(ring) do
    if e.where == where and e.msg == msg then
      e.n, e.at = (e.n or 1) + n, at
      table.remove(ring, i)
      ring[#ring + 1] = e
      return
    end
  end
  ring[#ring + 1] = { at = at, where = where, msg = msg, n = n, v = ns.version,
    stack = stack and stack:sub(1, Errors.TEXT_MAX) or nil }
  while #ring > Errors.RING do table.remove(ring, 1) end
end

local function record(where, msg, stack)
  local diag = ns.state and ns.state.db and ns.state.db.diag
  local ring = type(diag) == "table" and type(diag.errors) == "table" and diag.errors or Errors.early
  Errors.add(ring, time(), where, msg, stack)
end

-- What was recorded before the saved data was there goes into it, oldest first.
function Errors.flush(db)
  local early = Errors.early
  Errors.early = {}
  for _, e in ipairs(early) do Errors.add(db.diag.errors, e.at, e.where, e.msg, e.stack, e.n) end
end

-- Records only; the game's error handler is not told.
function ns.noteError(where, err, stack)
  record(where, Errors.message(err), stack)
end

-- Runs inside xpcall's handler, while the stack is still there. If it fails, xpcall still answers false.
local function report(where, err)
  local msg = Errors.message(err)
  local key = where .. "\0" .. msg
  -- Past SEEN distinct errors a new one is only recorded: by then none is passed on (FORWARDS is lower).
  if seen[key] or seenCount >= Errors.SEEN then return record(where, msg) end
  seen[key], seenCount = true, seenCount + 1
  -- 3: past this function and the handler that called it.
  record(where, msg, type(debugstack) == "function" and Errors.frames(debugstack(3)) or nil)
  if forwarded < Errors.FORWARDS and type(geterrorhandler) == "function" then
    forwarded = forwarded + 1
    pcall(geterrorhandler(), err) -- someone else's code
  end
end

-- Runs fn(...) as a boundary: true, or false after the error is recorded and passed on. fn's returns are discarded, so
-- xpcall answers one value however many fn does (the Forever stack hazard). Busted's xpcall takes no arguments.
function ns.guard(where, fn, ...)
  local n = select("#", ...)
  local args = n > 0 and { ... }
  local function runner()
    if args then fn(unpack(args, 1, n)) else fn() end
  end
  return (xpcall(runner, function(err) report(where, err) end))
end

-- ns.guard, keeping fn's first answer: ok, answer. For one part (a circle, a queued message) whose failure must not
-- cost the rest, and whose answer is wanted.
function ns.guardValue(where, fn, ...)
  local answer
  local ok = ns.guard(where, function(...) answer = fn(...) end, ...)
  return ok, answer
end

-- For C_Timer and other callbacks the game makes.
function ns.guarded(where, fn)
  return function(...) ns.guard(where, fn, ...) end
end

-- A widget script, guarded. Nothing for a widget that wasn't made.
function ns.setScript(widget, script, where, fn)
  if type(widget) == "table" then widget:SetScript(script, ns.guarded(where, fn)) end
end

-- A frame's OnEvent, guarded; the event's name joins `where`.
function ns.onEvent(frame, where, fn)
  frame:SetScript("OnEvent", function(self, event, ...)
    ns.guard(where .. " " .. tostring(event), fn, self, event, ...)
  end)
end

-- One volatile game API with at most four returns: ok, then its returns. A missing function is false and unrecorded.
function ns.call(where, fn, ...)
  if type(fn) ~= "function" then return false end
  local ok, a, b, c, d = pcall(fn, ...)
  if not ok then
    ns.noteError(where, a)
    return false
  end
  return true, a, b, c, d
end

function Errors.checkLines(db, dateFn)
  local ring = db and db.diag and db.diag.errors
  if not ring or #ring == 0 then return {} end
  local lines = { ns.tag .. " errors recorded: " .. #ring .. "." }
  for i = #ring, math.max(1, #ring - Errors.SHOWN + 1), -1 do
    local e = ring[i]
    local line = ns.tag .. " " .. tostring(dateFn("%d %b %H:%M", e.at)) .. " " .. (e.v and (e.v .. " ") or "")
      .. e.where .. ": " .. e.msg
    if (e.n or 1) > 1 then line = line .. " (" .. e.n .. " times)" end
    if e.stack then line = line .. " at " .. e.stack end
    lines[#lines + 1] = line
  end
  return lines
end

local baseCheck = ns.check
function ns.check()
  if baseCheck then baseCheck() end
  for _, l in ipairs(Errors.checkLines(ns.state and ns.state.db, date)) do ns.out(l) end
end

-- /tintean debug fail: an error inside a guarded timer, for the in-game check.
ns.registerDebug("fail", function()
  C_Timer.After(0, ns.guarded("debug fail", function() error("a test error from /tintean debug fail") end))
end)

return Errors
