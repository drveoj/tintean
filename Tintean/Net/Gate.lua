-- The gate (formats/game.md section 5): when sending is allowed. Nothing is sent while the game holds addon
-- messages (chat lockdown, an instance, any combat, an Encounter or Chat restriction). Fails shut: a check that is
-- missing, raises or answers anything but exactly false counts as shut, and the reason says "unknown".
local _, ns = ...
ns = ns or {}

local Gate = {}
ns.Gate = Gate

-- Whether a restriction is on, as the game says (new, and not on every client): ok, its answer.
function Gate.restriction(kind)
  local types = Enum and Enum.AddOnRestrictionType
  if not types then return false end
  local api = C_RestrictedActions
  return ns.call("restriction", api and api.IsAddOnRestrictionActive, types[kind])
end

-- In the order they are asked; the first that is shut names the reason. Each answers ok, the game's answer.
Gate.CHECKS = {
  { "lockdown", function() return ns.call("chat lockdown", C_ChatInfo and C_ChatInfo.InChatMessagingLockdown) end },
  { "instance", function() return true, (IsInInstance()) end },
  { "combat", function() return true, InCombatLockdown() end },
  { "encounter", function() return Gate.restriction("Encounter") end },
  { "chat", function() return Gate.restriction("Chat") end },
}

-- The reason sending is shut ("lockdown", "instance", "combat", "encounter", "chat"), or nil when it is open.
-- A check that could not be read at all names "unknown" (still shut).
function Gate.reason()
  for _, check in ipairs(Gate.CHECKS) do
    local ok, v = check[2]()
    if not (ok and v == false) then return (ok and v == true) and check[1] or "unknown" end
  end
  return nil
end

-- Whether the Encounter restriction is on (a boss fight), asked on its own: reason() names whichever shut check
-- comes first, and an instance or combat check comes before it.
function Gate.encounter()
  local ok, v = Gate.restriction("Encounter")
  return ok and v == true
end

function Gate.shut() return Gate.reason() ~= nil end

-- Words for the check window.
Gate.WORDS = {
  lockdown = "the game's chat lockdown",
  instance = "an instance",
  combat = "combat",
  encounter = "a boss fight",
  chat = "a chat restriction",
  unknown = "the game holding addon messages",
}

-- "not sent: ..." endings for the debug echo.
Gate.NOT_SENT = {
  lockdown = "the game is holding addon messages.",
  instance = "you're in an instance.",
  combat = "you're in combat.",
  encounter = "you're in a boss fight.",
  chat = "the game is restricting chat.",
  unknown = "the game is holding addon messages.",
}

return Gate
