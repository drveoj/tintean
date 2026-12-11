-- Tintean: the addon table, the version and the /tintean command.
-- No network, no chat posting, no hooks. The rule for guarding calls is docs/decisions.md, M41.2.
local _, ns = ...
ns = ns or {}

ns.version = "1.1.3"
ns.tag = "Tinteán:"

-- A new table with `t`'s fields (not copies of what they hold).
function ns.shallow(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

-- Whether `issecretvalue` flags a value the game won't let us read. It answers for any value.
function ns.secret(v)
  return type(issecretvalue) == "function" and issecretvalue(v) == true
end

local function pack(...) return { n = select("#", ...), ... } end
local function packed(fn, ...) return pack(fn(...)) end -- inside pcall, so that pcall answers one table

-- fn(...)'s returns, or nothing for a missing function or an error. Safe however many there are: Lua 5.1's pcall pushes
-- its boolean without checking stack room and Forever's client asserts on that, so about twenty or more values through
-- pcall crash the game. A call with a long or unknown return list goes through here, or is made directly.
-- Never hand ns.collect, or a function that ends in it, to pcall.
function ns.collect(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, r = pcall(packed, fn, ...)
  if not ok then
    ns.noteError("collect", r)
    return nil
  end
  return unpack(r, 1, r.n)
end

-- A gate check that fails shut: true unless fn ran and answered exactly false.
-- A missing function, an error or a non-boolean answer all count as shut.
function ns.closed(fn, ...)
  local ok, v = ns.call("closed", fn, ...)
  return not (ok and v == false)
end

function ns.print(text)
  print(tostring(text))
end

-- Everything the debug commands say: printed to chat, kept in a ring of the last
-- 50 lines for /tintean debug report, and gathered so the command's lines open in
-- the copy window together.
ns.RING_MAX = 50
ns.ring = {}
ns.pending = nil

function ns.out(text)
  text = tostring(text)
  ns.print(text)
  local ring = ns.ring
  ring[#ring + 1] = text
  if #ring > ns.RING_MAX then table.remove(ring, 1) end
  if ns.pending then ns.pending[#ns.pending + 1] = text end
end

local function buildDate()
  local ver, num = GetBuildInfo()
  return tostring(ver or "?") .. " (" .. tostring(num or "?") .. ")"
end

function ns.reportText()
  local lines = { "Tinteán " .. ns.version .. ", game " .. buildDate() .. ", " .. date("%Y-%m-%d %H:%M:%S") }
  for _, l in ipairs(ns.ring) do lines[#lines + 1] = l end
  for _, fn in ipairs(ns.reportExtra or {}) do
    for _, l in ipairs(fn()) do lines[#lines + 1] = tostring(l) end
  end
  return table.concat(lines, "\n")
end

-- Later tasks add commands under /tintean debug <name>.
ns.debugCommands = {}

function ns.registerDebug(name, fn)
  ns.debugCommands[name] = fn
end

-- Runs a command that speaks through ns.out, then opens what it said in the copy window. It is a boundary of its own,
-- so the lines said before a failure still show. False when it failed.
local function runShown(where, fn, ...)
  ns.pending = {}
  local ok = ns.guard(where, fn, ...)
  local lines = ns.pending
  ns.pending = nil
  if #lines > 0 and ns.CopyBox then ns.CopyBox.show("Check", table.concat(lines, "\n")) end
  return ok
end

local function runDebug(rest)
  local name, args = rest:match("^(%S+)%s*(.-)%s*$")
  local fn = name and ns.debugCommands[name]
  if fn and not runShown("slash debug", fn, args) then ns.print(ns.tag .. " debug " .. name .. " failed.") end
end

function ns.handleSlash(msg)
  msg = (msg or ""):match("^%s*(.-)%s*$")
  local word, rest = msg:match("^(%S+)%s*(.*)$")
  if word and word:lower() == "debug" then
    runDebug(rest)
    return
  end
  if word and word:lower() == "check" and ns.check then
    runShown("slash check", ns.check)
    return
  end
  if ns.slash and ns.slash(msg) then return end
  if msg == "" and ns.UI and ns.UI.Frame and ns.UI.Frame.show() then return end
  ns.print(ns.tag .. " " .. ns.version .. ".")
end

SLASH_TINTEAN1 = "/tintean"
if type(SlashCmdList) == "table" then
  -- Errors.lua loads next, so ns.guard is looked up when the command is typed.
  SlashCmdList["TINTEAN"] = function(msg) ns.guard("slash", ns.handleSlash, msg) end
end

-- /tintean debug report: everything the debug commands printed this session, in one block.
ns.registerDebug("report", function()
  if ns.CopyBox then ns.CopyBox.show("Check", ns.reportText()) end
end)
