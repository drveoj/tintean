-- Kit.combobox (docs/reviews/2026-12-01-addon-ui-review.md, finding 2; docs/mockups/addon/PlanEvent.html): a list of
-- places you can type into, behaving as the website's ContentPicker. The box is a Kit.field that holds only what is
-- typed; the choice is drawn over it while it is empty. The filter and the order are ns.Pick's, the list a Kit.menu.
-- Up, Down, Home and End move, Enter takes the lit one, Escape closes the list and keeps the choice (a second Escape
-- lets go of the keyboard), and × clears.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS
local Pick = ns.Pick

local Combobox = {}
Kit.Combobox = Combobox

UI.TEXT.notDecided = "Not decided"
UI.TEXT.noMatch = "No %s matches that."

local PAD_RIGHT, CLEAR, CLEAR_AT = 52, 18, 28

-- Pure. The label cut where the first typed word that is in it starts and ends, as { before, match }; nil for none.
function Combobox.mark(name, query)
  local lower = name:lower()
  for word in (query or ""):lower():gmatch("%S+") do
    local from, to = lower:find(word, 1, true)
    if from then return { before = name:sub(1, from - 1), match = name:sub(from, to) } end
  end
  return nil
end

-- Pure. Kit.menu's items for the places `query` leaves of `refs`. A ref's name may come from a held place, so it is
-- made safe to show here; one with no painting gets the one for no place.
function Combobox.items(refs, query)
  local items = {}
  for _, group in ipairs(Pick.groupRefs(refs, query)) do
    if group.label then items[#items + 1] = { heading = UI.esc(group.label) } end
    for _, ref in ipairs(group.refs) do
      local parts, mark = Pick.optionParts(ref), Combobox.mark(ref.name, query)
      if mark then mark = { before = UI.esc(mark.before), match = UI.esc(mark.match) } end
      items[#items + 1] = { value = ref.id, label = UI.esc(parts.name), detail = parts.detail,
        art = ref.art or UI.Art.NO_PLACE, indent = group.label ~= nil, mark = mark }
    end
  end
  return items
end

local methods = {}

-- What the shut box says for the choice, as the list words it (a dungeon with wings is "any wing").
local function shown(self)
  local ref = Kit.find(Pick.matches(self.refs, ""), "id", self.value)
  return ref and Pick.optionParts(ref)
end

function methods:Refresh()
  local typed, parts = self.box:Value() ~= "", shown(self)
  self.pick.value:SetShown(not typed)
  if not typed then self.pick:Set(parts and UI.esc(parts.name), parts and parts.detail, self.opts.placeholder or UI.TEXT.notDecided) end
  self.pick:SetOpen(self.menu:IsOpen())
  self.clear:SetShown(parts ~= nil)
end

-- The id chosen, or nil.
function methods:Choice() return self.value end

-- The chosen ref, as it was given; nil when nothing, or nothing known, is chosen.
function methods:Ref() return (Kit.find(self.refs, "id", self.value)) end

function methods:SetChoice(id)
  self.value = id
  self:Refresh()
end

-- New places to choose from (the kind of event changed), with the choice they come with. The list shuts.
function methods:SetRefs(refs, id)
  self:Close()
  self.refs = refs or {}
  self:SetChoice(id)
end

-- What an empty list says: `thing` is "dungeon" or "raid".
function methods:SetThing(thing) self.menu.opts.empty = UI.TEXT.noMatch:format(thing) end

function methods:Close() self.menu:Close() end
function methods:Focus() self.box:Focus() end

-- Opens the list. While nothing is typed the choice is lit; once something is, nothing is until an arrow.
local function open(self)
  if self.menu:IsOpen() or not self.box:IsVisible() then return end
  local query = self.box:Value()
  self.menu:Open(self.box, Combobox.items(self.refs, query), { chosen = self.value, lit = query ~= "" and 0 or nil })
  self:Refresh()
end

local function choose(self, id)
  self:SetChoice(id)
  if self.opts.onChange then self.opts.onChange(self, self:Ref()) end
end

local function clear(self)
  self:Close()
  choose(self, nil)
end

local function typed(self)
  if self.menu:IsOpen() then
    self.menu:SetItems(Combobox.items(self.refs, self.box:Value()), 0)
    self:Refresh()
  else
    open(self)
  end
end

local ARROWS = { UP = -1, DOWN = 1 }

local function arrow(self, key)
  local dir = ARROWS[key]
  if not dir then return end
  if not self.menu:IsOpen() then
    open(self)
    if self.menu.lit > 0 then return end -- it opened on the choice
  end
  self.menu:Move(dir)
end

-- The catcher lies over the box too: a click on the × there clears, one elsewhere on the box leaves the list open,
-- and any other shuts it and lets go of the keyboard.
local function outside(self)
  if self.clear:IsShown() and self.clear:IsMouseOver() then return clear(self) end
  if self.box:IsMouseOver() then return self.box:Focus() end
  self:Close()
  self.box:Blur()
end

local function makeBox(c, width)
  return Kit.field(c, {
    width = width, padRight = PAD_RIGHT,
    -- runs while the field is being made too, before there is anything to draw
    onChange = function(_, byUser)
      if byUser then typed(c) elseif c.clear then c:Refresh() end
    end,
    onFocus = function() open(c) end,
    onClick = function() open(c) end,
    -- a press on one of the list's rows must not shut it before the click lands
    onBlur = function()
      if not (c.menu:IsMouseOver() and IsMouseButtonDown()) then c:Close() end
    end,
    onEscape = function()
      if not c.menu:IsOpen() then return false end
      c:Close()
      return true
    end,
    takesEnter = function()
      if not c.menu:IsOpen() then return false end
      c.entering = true
      c.menu:Take()
      c.entering = false
      return true
    end,
  })
end

-- opts: refs (as ns.Places.options gives them), value (an id), thing ("dungeon" or "raid"), placeholder
-- ("Not decided"), width (280; the owner may anchor both sides), onChange(combobox, ref), run for every pick and for
-- ×, with nil. SetChoice and SetRefs do not call it. In Kit.tabOrder it stands for its box.
function Kit.combobox(parent, opts)
  opts = opts or {}
  local c = CreateFrame("Frame", nil, parent)
  c.opts, c.refs, c.value = opts, opts.refs or {}, opts.value
  for name, fn in pairs(methods) do c[name] = fn end
  local width = opts.width or 280
  c:SetSize(width, Kit.PICK_H)
  c.menu = Kit.menu({
    onPick = function(item)
      choose(c, item.value)
      -- a pick with the mouse gives the keyboard back to the game; one with Enter keeps it, so that Tab goes on
      if not c.entering then c.box:Blur() end
    end,
    -- however it shut, what was typed goes and the choice stays
    onClose = function()
      c.box:SetValue("")
      c:Refresh()
    end,
    onOutside = function() outside(c) end,
  })
  c:SetThing(opts.thing or "dungeon")

  c.box = makeBox(c, width)
  c.box:SetPoint("TOPLEFT", c, "TOPLEFT", 0, 0)
  c.box:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", 0, 0)
  c.tabStop = c.box
  c.box.edit:SetAltArrowKeyMode(false) -- the arrows come to the box without Alt
  ns.setScript(c.box.edit, "OnArrowPressed", "list arrow", function(_, key) arrow(c, key) end)
  ns.setScript(c.box.edit, "OnKeyDown", "list key", function(_, key)
    if c.menu:IsOpen() and (key == "HOME" or key == "END") then c.menu:Jump(key == "END") end
  end)

  c.pick = Kit.pickFace(c.box, PAD_RIGHT)
  c.clear = Kit.clickable(c.box, Kit.LOOKS.link.look, function() clear(c) end)
  c.clear:SetSize(CLEAR, CLEAR)
  c.clear:SetPoint("RIGHT", c.box, "RIGHT", -CLEAR_AT, 0)
  Frame.cross(c.clear, C.muted, 10)
  Frame.paint(c.clear)

  ns.setScript(c, "OnHide", "hide list box", function() c:Close() end)
  Kit.refreshOnShow(c)
  c:Refresh()
  return c
end

return Combobox
