-- MyWhoosh values above the other apps, styled like the MyWhoosh HUD. Loaded by
-- click_shift.lua; click_shift.py posts the values to /hud.
-- Ctrl+Alt+H turns the overlay on or off.
--
-- The overlay goes to the TV when one is connected, else to the Mac screen. It is
-- hidden while MyWhoosh is in front on that same screen.

local folder = debug.getinfo(1, "S").source:sub(2):match("(.*/)")
hs.styledtext.loadFont(folder .. "fonts/HudSemiBold.ttf")
hs.styledtext.loadFont(folder .. "fonts/HudExtraBold.ttf")

local WHITE, DARK = { white = 1 }, { hex = "#1f2430" }
local TOP_FILL, BOTTOM_FILL = { hex = "#1f2430", alpha = 0.88 }, { white = 1 }
local CLEAR = { white = 1, alpha = 0 }
local ZONES = { "#b2bbc6", "#5bb8f5", "#5fd38a", "#ffd23f", "#ff9a3d", "#ff6b6b" }

-- name, unit, room for the text (in font sizes)
local TOP_RIGHT = { { "grade", "%", 3.2 }, { "profile", "", 8 } } -- "profile" is the elevation graph
local TOP_LEFT = { { "speed", "km/h", 3.1 }, { "distance", "km", 3.9 }, { "time", "", 3.8 } }
local GEAR = { { "gear", "", 1.5 } }
local BOTTOM = { { "heart_rate", "", 2.1 }, { "power", "", 4.6 }, { "cadence", "", 2.1 } }
local ICON, ICON_GAP, PADDING = 0.9, 0.3, 0.55 -- in font sizes

local module = {}
local isGameInFront
local enabled, updatedAt = true, 0
local bars, cells = {}, {}
local lastValues, gearTimer = {}, nil
local profile, profileBox -- elevation graph: canvas and drawing area

local function styled(text, size, color, bold)
  return hs.styledtext.new(text, { font = { name = bold and "HudExtraBold" or "HudSemiBold", size = size }, color = color })
end

-- Bar with slanted sides and round corners; narrow at the bottom, or at the top when flipped.
local function barShape(w, h, flipped)
  local slant, r = h * 0.28, h * 0.3
  local corners = { { 0, 0 }, { w, 0 }, { w - slant, h }, { slant, h } }
  if flipped then corners = { { slant, 0 }, { w - slant, 0 }, { w, h }, { 0, h } } end
  local points = {}
  for i, corner in ipairs(corners) do
    local function toward(other)
      local dx, dy = other[1] - corner[1], other[2] - corner[2]
      local length = math.sqrt(dx * dx + dy * dy)
      return corner[1] + dx / length * r, corner[2] + dy / length * r
    end
    local x1, y1 = toward(corners[(i - 2) % 4 + 1])
    local x2, y2 = toward(corners[i % 4 + 1])
    points[#points + 1] = { x = x1, y = y1 }
    points[#points + 1] = { x = x2, y = y2, c1x = corner[1], c1y = corner[2], c2x = corner[1], c2y = corner[2] }
  end
  points[#points + 1] = { x = points[1].x, y = points[1].y }
  return points
end

local function write(name, value)
  local cell = cells[name]
  local text = styled(value or "–", cell.size, cell.color, name == "power")
  if cell.unit ~= "" then text = text .. styled(" " .. cell.unit, cell.size * 0.56, cell.color) end
  cell.canvas[name].text = text
end

local function cellWidth(item, size)
  if item[1] == "profile" then return item[3] * size end
  return (item[3] + ICON + ICON_GAP + PADDING * 2) * size
end

-- Elevation graph: behind the rider in grey, ahead in orange.
local function addProfile(canvas, left, right, height)
  local function area(id, color)
    return { id = id, type = "segments", closed = true, action = "skip", fillColor = color, coordinates = {} }
  end
  canvas:appendElements(area("past", { hex = "#8b94a3" }), area("ahead", { hex = "#ff8a4c" }), {
    id = "marker", type = "rectangle", action = "skip", fillColor = { hex = "#ffd23f" }, frame = { x = 0, y = 0, w = 1, h = 1 },
  })
  profile = canvas
  profileBox = { left = left, right = right, top = height * 0.16, bottom = height * 0.86 }
end

-- place(width) returns the left edge of the bar; atBottom makes the wide side the lower one
local function addBar(list, place, y, height, size, onWhite, atBottom)
  local side = height * 0.28
  local width = side * 2
  for _, item in ipairs(list) do width = width + cellWidth(item, size) end
  local canvas = hs.canvas.new({ x = place(width), y = y, w = width, h = height })
  canvas:level(hs.canvas.windowLevels.screenSaver)
  canvas:behavior({ "canJoinAllSpaces", "stationary", "fullScreenAuxiliary" })
  canvas:appendElements({
    id = "bar", type = "segments", closed = true, action = "fill", coordinates = barShape(width, height, atBottom),
    fillColor = onWhite and BOTTOM_FILL or TOP_FILL,
  })
  local color = onWhite and DARK or WHITE
  local textHeight = canvas:minimumTextSize(styled("0", size, color)).h
  local textY = (height - textHeight) / 2
  local left = side
  for _, item in ipairs(list) do
    local name = item[1]
    local cellSpace = cellWidth(item, size)
    if name == "profile" then
      addProfile(canvas, left, left + cellSpace, height)
      break -- always the last item
    end
    local lean = height * 0.12
    local textX = left + (PADDING + ICON + ICON_GAP) * size
    canvas:appendElements({
      id = name .. "_back", type = "segments", closed = true, action = "fill", fillColor = CLEAR,
      coordinates = { { x = left + lean, y = 0 }, { x = left + cellSpace + lean, y = 0 },
        { x = left + cellSpace - lean, y = height }, { x = left - lean, y = height } },
    }, {
      id = name .. "_icon", type = "image", imageScaling = "scaleProportionally",
      image = hs.image.imageFromPath(folder .. "icons/" .. name .. (onWhite and "-dark.png" or "-white.png")),
      frame = { x = left + PADDING * size, y = (height - ICON * size) / 2, w = ICON * size, h = ICON * size },
    }, {
      id = name, type = "text", text = "",
      frame = { x = textX, y = textY, w = left + cellSpace - textX + PADDING * size * 0.5, h = textHeight },
    })
    if name == "power" then
      canvas:appendElements({
        id = "zone", type = "text", text = "",
        -- 0.935: font ascent, puts the smaller text on the same baseline
        frame = { x = textX + 2.85 * size, y = textY + 0.935 * 0.25 * size, w = 2 * size, h = textHeight },
      })
    end
    cells[name] = { canvas = canvas, unit = item[2], size = size, color = color }
    left = left + cellSpace
  end
  bars[#bars + 1] = canvas
end

local function drawProfile(data)
  local heights = type(data) == "table" and data.heights
  if not heights or #heights < 2 or type(data.position) ~= "number" then
    for _, id in ipairs({ "past", "ahead", "marker" }) do profile[id].action = "skip" end
    return
  end
  local box = profileBox
  local count = #heights
  local function pointAt(t) -- t from 0 to 1
    local index = math.min(math.max(t, 0), 1) * (count - 1) + 1
    local i = math.min(math.floor(index), count - 1)
    local value = heights[i] + (heights[i + 1] - heights[i]) * (index - i)
    -- keep some thickness at the lowest point
    return { x = box.left + (box.right - box.left) * t, y = box.bottom - (box.bottom - box.top) * (0.12 + 0.88 * value / 100) }
  end
  local function fill(id, from, to)
    local points = { { x = pointAt(from).x, y = box.bottom } }
    points[#points + 1] = pointAt(from)
    for i = 0, count - 1 do
      local t = i / (count - 1)
      if t > from and t < to then points[#points + 1] = pointAt(t) end
    end
    points[#points + 1] = pointAt(to)
    points[#points + 1] = { x = pointAt(to).x, y = box.bottom }
    profile[id].coordinates = points
    profile[id].action = "fill"
  end
  fill("past", 0, data.position)
  fill("ahead", data.position, 1)
  local w = (box.bottom - box.top) * 0.08
  profile.marker.frame = { x = pointAt(data.position).x - w / 2, y = box.top * 0.6, w = w, h = box.bottom - box.top * 0.6 }
  profile.marker.action = "fill"
end

-- A TV is 16:9, the Mac screen is taller.
local function isTv(screen)
  local frame = screen:fullFrame()
  return frame.w / frame.h > 1.7
end

local function hudScreen()
  for _, screen in ipairs(hs.screen.allScreens()) do
    if isTv(screen) then return screen end
  end
  return hs.screen.primaryScreen()
end

local function build()
  if gearTimer then gearTimer:stop() end
  for _, bar in ipairs(bars) do bar:delete() end
  bars, cells = {}, {}
  local screen = hudScreen()
  local f = screen:fullFrame()
  local middle = f.x + f.w / 2
  local function centered(width) return middle - width / 2 end
  if isTv(screen) then
    -- big text, and a margin because some TVs cut the edges of the picture
    local margin = f.h * 0.015
    local height = f.h * 0.072
    local function atRight(width) return f.x + f.w - margin - width end
    local top, bottom = f.y + margin, f.y + f.h - margin - height
    addBar(TOP_LEFT, function() return f.x + margin end, top, height, f.h * 0.052, false)
    addBar(TOP_RIGHT, atRight, top, height, f.h * 0.052, false)
    addBar(BOTTOM, centered, bottom, height, f.h * 0.054, true, true)
    addBar(GEAR, atRight, bottom, height, f.h * 0.054, false, true)
  else
    -- one bar on each side of the notch, the others in the black band under the video
    addBar(TOP_LEFT, function(width) return middle - 98 - width end, f.y, 46, 32, false)
    addBar(TOP_RIGHT, function() return middle + 98 end, f.y, 46, 32, false)
    addBar(BOTTOM, centered, f.y + f.h - 48, 46, 34, true, true)
    addBar(GEAR, function(width) return f.x + f.w - 6 - width end, f.y + f.h - 48, 46, 34, false, true)
  end
end

local function refresh()
  local fresh = hs.timer.secondsSinceEpoch() - updatedAt < 5
  local visible = enabled and fresh and not isGameInFront(hudScreen())
  for _, bar in ipairs(bars) do
    if visible then bar:show() else bar:hide() end
  end
end

local function paintGear(highlight)
  local cell = cells.gear
  cell.color = highlight and DARK or WHITE
  cell.canvas.bar.fillColor = highlight and WHITE or TOP_FILL
  cell.canvas.gear_icon.image = hs.image.imageFromPath(folder .. "icons/gear-" .. (highlight and "dark" or "white") .. ".png")
end

local function draw(values)
  local zone = ZONES[tonumber(values.zone)]
  local power = cells.power
  power.canvas.power_back.fillColor = zone and { hex = zone } or CLEAR
  power.canvas.zone.text = styled(zone and "Z" .. values.zone or "", power.size * 0.75, DARK, true)
  for name in pairs(cells) do write(name, values[name]) end
  drawProfile(values.profile)
end

function module.update(body)
  local ok, values = pcall(hs.json.decode, body)
  if not ok or type(values) ~= "table" then return "bad json", 400, {} end
  for name, value in pairs(values) do
    if type(value) ~= "string" and name ~= "profile" then values[name] = nil end
  end
  if values.grade == "-0" then values.grade = "0" end
  -- the gear turns white for a moment after each change
  if values.gear and lastValues.gear and values.gear ~= lastValues.gear then
    if gearTimer then gearTimer:stop() end
    paintGear(true)
    gearTimer = hs.timer.doAfter(0.7, function()
      paintGear(false)
      write("gear", lastValues.gear)
    end)
  end
  lastValues = values
  updatedAt = hs.timer.secondsSinceEpoch()
  draw(values)
  refresh()
  return "ok", 200, {}
end

function module.toggle()
  enabled = not enabled
  refresh()
  -- the overlay can be hidden for another reason, so always say what the button did
  local text = "HUD masqué"
  if enabled then text = isGameInFront(hudScreen()) and "HUD activé, visible hors de MyWhoosh" or "HUD activé" end
  hs.alert.closeAll()
  hs.alert.show(text, hudScreen(), 1.5)
end

function module.start(gameInFront)
  isGameInFront = gameInFront
  build()
  module.bars = function() return bars end
  module.timer = hs.timer.doEvery(1, refresh)
  module.hotkey = hs.hotkey.bind({ "ctrl", "alt" }, "h", module.toggle)
  -- TV plugged in or removed
  module.watcher = hs.screen.watcher.new(function()
    build()
    draw(lastValues)
    refresh()
  end):start()
  return module
end

return module
