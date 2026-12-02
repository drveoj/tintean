-- The clock moments are stamped with (formats/moments/README.md, section 2): the realm's GetServerTime(), the same for every
-- player, so two players' notes of one night agree. Where the call is missing or gives nothing usable, time() is used and
-- the batch says "local".
local _, ns = ...
ns = ns or {}
ns.Moments = ns.Moments or {}

local Clock = {}
ns.Moments.Clock = Clock

local function whole(v)
  return type(v) == "number" and v == math.floor(v) and v > 0 and v < 4294967296
end

-- Whether a value from the game can be read: false for one `issecretvalue` flags.
function Clock.plain(v)
  return v ~= nil and not ns.secret(v)
end

-- Returns epoch seconds and "server" or "local"; nil when neither clock gives a usable time.
function Clock.now()
  if type(GetServerTime) == "function" then
    local v = GetServerTime()
    if Clock.plain(v) and whole(v) then return v, "server" end
  end
  local v = time()
  if whole(v) then return v, "local" end
  return nil
end

return Clock
