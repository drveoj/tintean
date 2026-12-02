-- The button on the minimap's rim (docs/mockups/addon/Minimap.html): left-click opens the window, right-click
-- opens settings, drag moves it round the rim. The tooltip is the game's own (GameTooltip).
-- The count is a square: no mask file is named, because a mask the game lacks would hide the
-- texture and nothing in Lua can tell. Round is a follow-up once a shipped mask is checked in game.
-- Made at PLAYER_LOGIN, a child of Minimap; unless the saved setting hides it.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Button = {}
UI.Button = Button

local C = UI.COLORS
local KIND = { title = C.title, dim = C.muted, plain = C.ink, hint = C.moss }

-- The tooltip's lines, added to `tip` (the button's, or the one a launcher's host passes).
local function addLines(tip)
  for _, l in ipairs(UI.tooltip(Frame.env())) do
    local c = KIND[l[2]] or C.ink
    tip:AddLine(l[1] == "" and " " or l[1], c[1], c[2], c[3], true)
  end
end

local function showTip(self)
  if not GameTooltip then return end
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  addLines(GameTooltip)
  GameTooltip:Show()
end

local function hideTip()
  if GameTooltip then GameTooltip:Hide() end
end

-- On a left-click: Events, or Bulletins when only a bulletin waits.
function Button.click(btn)
  if btn == "RightButton" then
    Frame.show("settings")
    return
  end
  local events, bulletins = UI.waiting()
  Frame.toggle(events == 0 and bulletins > 0 and "bulletins" or "events")
end

-- Puts the button at `angle` degrees round the rim.
function Button.place(angle)
  local b = Button.frame
  if not b then return end
  local w = Minimap:GetWidth()
  local x, y = UI.rim(angle, (type(w) == "number" and w or 140) / 2 + 4)
  b:ClearAllPoints()
  b:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function dragging()
  local cx, cy = Minimap:GetCenter()
  local mx, my = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  if type(cx) ~= "number" or type(mx) ~= "number" or type(scale) ~= "number" or scale == 0 then return end
  local angle = UI.angleOf(mx / scale - cx, my / scale - cy)
  Button.angle = angle
  Button.place(angle)
end

function Button.build()
  if Button.frame or not Minimap then return Button.frame end
  local b = CreateFrame("Button", "TinteanMinimapButton", Minimap)
  Button.frame = b
  b:SetSize(32, 32)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  -- the mark on its own round ground (brand/minimap-32.png, shipped as a TGA)
  -- The picture is the button's normal texture and `b.icon`, the two places a minimap-button collector looks for
  -- one. A collector that finds neither falls back to the first letter of the button's name.
  local path = "Interface\\AddOns\\Tintean\\minimap"
  b:SetNormalTexture(path)
  local art = b:GetNormalTexture()
  if type(art) ~= "table" then
    art = b:CreateTexture(nil, "ARTWORK")
    art:SetTexture(path)
  end
  art:SetAllPoints()
  b.icon, b.Icon = art, art
  -- a gold ring of our own over the edge (a drawn TGA, so no Blizzard art and no mask)
  local edge = b:CreateTexture(nil, "OVERLAY")
  edge:SetTexture("Interface\\AddOns\\Tintean\\minimap-ring")
  edge:SetAllPoints()
  Button.dot = Frame.badge(b, 18)
  Button.dot.frame:SetPoint("CENTER", b, "TOPRIGHT", -2, -2)
  Button.dot.frame:SetFrameLevel(10)
  ns.setScript(b, "OnClick", "click minimap", function(_, btn) Button.click(btn) end)
  ns.setScript(b, "OnEnter", "enter minimap", showTip)
  ns.setScript(b, "OnLeave", "leave minimap", hideTip)
  ns.setScript(b, "OnDragStart", "drag minimap", function(self)
    hideTip()
    ns.setScript(self, "OnUpdate", "drag minimap update", dragging)
  end)
  ns.setScript(b, "OnDragStop", "drop minimap", function(self)
    self:SetScript("OnUpdate", nil)
    if Button.angle then UI.saveAngle(Button.angle) end
  end)
  Button.place(UI.loadAngle())
  if UI.minimapHidden() then b:Hide() end
  Frame.onRefresh = Button.refresh
  Button.refresh()
  return b
end

-- The red count: events to answer this week plus bulletins not seen.
function Button.refresh(events, bulletins)
  if not Button.dot then return end
  if not events then events, bulletins = UI.waiting() end
  Frame.setBadge(Button.dot, events + bulletins)
end

-- A launcher for the addons that list launchers (a minimap-button collector reads `icon` from it), registered through
-- the embedded LibDataBroker-1.1 (Libs/). Someone else's code, so each call of it goes through ns.call: if LibStub or
-- the library is missing, nothing happens. Draws nothing: the button above is the only one.
function Button.launcher()
  local lib = _G.LibStub
  if not lib then return nil end
  -- LibStub is a callable table, which ns.call doesn't take as it is
  local ok, ldb = ns.call("data broker", function() return lib("LibDataBroker-1.1", true) end)
  if not (ok and type(ldb) == "table") then return nil end
  local ok2, obj = ns.call("data broker", ldb.NewDataObject, ldb, "Tintean", {
    type = "launcher",
    text = UI.TEXT.wordmark,
    icon = "Interface\\AddOns\\Tintean\\minimap",
    OnClick = ns.guarded("click launcher", function(_, btn) Button.click(btn) end),
    OnTooltipShow = ns.guarded("tooltip launcher", addLines),
  })
  Button.object = ok2 and obj or nil
  return Button.object
end

if type(CreateFrame) == "function" then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_LOGIN")
  ns.onEvent(ev, "Minimap", function()
    ns.guard("build minimap button", Button.build) -- the launcher is made even if the button isn't
    Button.launcher()
  end)
end
