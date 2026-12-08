-- The two lines said at login (Joe, 8 Dec: every drveoj addon says it has loaded, as Lattice does).
local _, ns = ...
ns = ns or {}

local UI = ns.UI

function UI.greeting()
  local function hi(s) return UI.tinted(UI.COLORS.gold, s) end
  return {
    ns.tag .. " v" .. ns.version .. " loaded",
    ns.tag .. " Open: " .. hi("/tintean") .. " · Reporting a bug: copy what " .. hi("/tintean check")
      .. " shows · Help: " .. hi("discord.gg/drveoj"),
  }
end

if type(CreateFrame) == "function" then
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("PLAYER_LOGIN")
  ns.onEvent(frame, "greet", function()
    for _, line in ipairs(UI.greeting()) do ns.print(line) end
  end)
end
