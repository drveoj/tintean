-- Kit.pool (docs/reviews/2026-12-01-addon-ui-review.md, "The rebuild"): widgets kept by position or identity, so a list
-- that changes makes only as many as it shows at once. A draw is Begin, a Get for each thing shown, then End, which
-- hides the rest and keeps them for later keys.
-- A widget may come back under another key, and everything on it carries over. So: set its scripts once, in make, and
-- have them read a field (the row's item) that is set on every Get; ClearAllPoints before anchoring it; reset its text,
-- enabled, lit and pressed state on every Get; and since Get always shows it, hide what shouldn't show after the Get.
local _, ns = ...
ns = ns or {}

local Kit = ns.UI.Kit

local Pool = {}
Pool.__index = Pool
Kit.Pool = Pool

function Pool:Begin() self.drawn = {} end

-- The widget for `key`, shown: the one it had in the last draw, else a spare one, else a new one.
function Pool:Get(key)
  local widget = self.held[key]
  if not widget then
    widget = table.remove(self.spare) or self.make()
    self.held[key] = widget
  end
  self.drawn[key] = true
  widget:Show()
  return widget
end

-- Hides every widget this draw didn't ask for. One cut short by an error loses none: the next End finds them.
function Pool:End()
  for key, widget in pairs(self.held) do
    if not self.drawn[key] then
      widget:Hide()
      self.held[key] = nil -- clearing a key during pairs is allowed
      self.spare[#self.spare + 1] = widget
    end
  end
end

function Pool:ReleaseAll()
  self:Begin()
  self:End()
end

-- make() returns a new widget: anything with Show and Hide.
function Kit.pool(make)
  return setmetatable({ make = make, held = {}, spare = {}, drawn = {} }, Pool)
end

return Pool
