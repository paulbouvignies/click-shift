-- Hammerspoon side of Click Shift. Load it from ~/.hammerspoon/init.lua:
--   dofile("/path/to/click-shift/click_shift.lua")
--
-- click_shift.py asks Hammerspoon to send keys and to draw the overlay, because
-- Hammerspoon already has the Accessibility permission.
--   GET  http://127.0.0.1:8788/<action>   run an action
--   GET  http://127.0.0.1:8788/key/<key>  send one key to MyWhoosh
--   POST http://127.0.0.1:8788/hud        new overlay values (JSON)

local folder = debug.getinfo(1, "S").source:sub(2):match("(.*/)")

local function myWhoosh() return hs.application.get("com.whoosh.whooshgame") end

-- Send the key to MyWhoosh itself, so shifting can work while another app is in front.
local function gameKey(key)
  local app = myWhoosh()
  if app and not app:isFrontmost() then
    hs.eventtap.keyStroke({}, key, 20000, app)
  else
    hs.eventtap.keyStroke({}, key, 20000)
  end
end

local clickShiftActions = {
  shift_up = function() gameKey("k") end,   -- MyWhoosh: harder gear
  shift_down = function() gameKey("i") end, -- MyWhoosh: easier gear
  hud_toggle = function() clickShiftHud.toggle() end,
}
for action, key in pairs({
  volume_up = "SOUND_UP", volume_down = "SOUND_DOWN", mute = "MUTE",
  play_pause = "PLAY", next_track = "NEXT", previous_track = "PREVIOUS",
}) do
  clickShiftActions[action] = function()
    hs.eventtap.event.newSystemKeyEvent(key, true):post()
    hs.eventtap.event.newSystemKeyEvent(key, false):post()
  end
end

-- MyWhoosh values above the other apps (hud.lua).
clickShiftHud = dofile(folder .. "hud.lua").start(function(screen)
  local app = myWhoosh()
  if not (app and app:isFrontmost()) then return false end
  local window = app:mainWindow()
  return window == nil or window:screen() == screen
end)

clickShiftServer = hs.httpserver.new(false, false)
clickShiftServer:setInterface("localhost")
clickShiftServer:setPort(8788)
clickShiftServer:setCallback(function(method, path, _, body)
  if method == "POST" and path == "/hud" then return clickShiftHud.update(body) end
  -- /key/x: one plain key, for MyWhoosh only
  local key = path:match("^/key/(%w+)$")
  if key and (#key == 1 or ({ up = 1, down = 1, left = 1, right = 1, space = 1 })[key]) then
    if not myWhoosh() then return "MyWhoosh is not running", 409, {} end
    gameKey(key)
    return "ok", 200, {}
  end
  local run = clickShiftActions[path:match("^/([%w_]+)$")]
  if not run then return "unknown action", 404, {} end
  run()
  return "ok", 200, {}
end)
clickShiftServer:start()
