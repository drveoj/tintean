-- Kit.button: a button as wide as its words (or as told), its label centred by an anchor, with the three states of
-- docs/mockups/addon-look/Frame.html: at rest, lit under the pointer, pressed. The painting is Frame.paint's.
-- In a pool: make it once, give onClick then, and set the label (and chosen) on every Get; onClick is handed the
-- button, so it can read the row's item off it.
local _, ns = ...
ns = ns or {}

local UI = ns.UI
local Frame = UI.Frame
local Kit = UI.Kit
local C = UI.COLORS

-- "primary" is the sea button, "ghost" the quiet one, "link" words with a wash behind them when lit. "sheet" and
-- "sheetLink" are the quiet button and the words on parchment, where the dusk wash wouldn't show.
Kit.LOOKS = {
  primary = { look = { bg = C.sea, edge = C.sea }, ink = C.title },
  ghost = { look = { bg = C.ground, edge = C.lineStrong }, ink = C.ink },
  danger = { look = { bg = C.ground, edge = C.flame }, ink = C.flame }, -- Cancel event
  link = { look = { wash = true }, ink = C.moss },
  sheet = { look = { bg = C.sheet, edge = C.sheetEdge }, ink = C.sheetInk },
  sheetLink = { look = { wash = true, lit = C.sheetWash, pressed = C.sheetWashDown }, ink = C.sheetInk },
}

-- A button that answers the pointer, drawn with two rectangles: what every clickable kit widget starts from.
-- onClick(button) runs inside the click's guard.
function Kit.clickable(parent, look, onClick)
  local b
  b = Frame.button(parent, 1, 1, function() if b.onClick then b.onClick(b) end end)
  b.onClick, b.look = onClick, look
  Frame.faces(b)
  Frame.feel(b)
  return b
end

local function setLabel(self, text)
  self.text = text or ""
  self:Refresh()
end

local function refresh(self)
  local o = self.opts
  self.label:SetText(self.text)
  local w, owners = Kit.ownWidth(self, o.width or math.max(Kit.width(self.label) + 2 * self.pad, o.minWidth or self.height))
  -- in a width that was given, longer words are cut, still centred
  if o.width or owners then self.label:SetWidth(math.max(w - 2 * self.pad, 1)) end
  self:SetHeight(self.height)
  Frame.paint(self)
end

-- opts: text, kind ("ghost"), ink (the kind's), size (13), height (32), pad (12, each side), width (else measured),
-- minWidth, onClick
function Kit.button(parent, opts)
  opts = opts or {}
  local kind = Kit.LOOKS[opts.kind or "ghost"]
  local b = Kit.clickable(parent, kind.look, opts.onClick)
  b.opts, b.height, b.pad = opts, opts.height or 32, opts.pad or 12
  b.label = Frame.text(b, opts.size or 13, opts.ink or kind.ink)
  b.label:SetJustifyH("CENTER")
  b.label:SetWordWrap(false)
  b.anchor = { "CENTER", 0, 0 } -- paint moves it down a pixel while pressed
  b.SetLabel, b.Refresh = setLabel, refresh
  Kit.refreshOnShow(b)
  b:SetLabel(opts.text)
  return b
end

-- The × that closes a notice, 26 square: `kind` is "link", or "sheetLink" on parchment.
function Kit.cross(parent, kind, ink, onClick)
  local b = Kit.clickable(parent, Kit.LOOKS[kind].look, onClick)
  b:SetSize(26, 26)
  Frame.cross(b, ink, 11)
  Frame.paint(b)
  return b
end

-- A small text link in a list or under its rows, as wide as its words. kind ("link") and ink are Kit.button's.
function Kit.link(parent, words, onClick, kind, ink)
  return Kit.button(parent, { text = words, kind = kind or "link", ink = ink, size = 12, height = 22, pad = 6,
    onClick = onClick })
end
