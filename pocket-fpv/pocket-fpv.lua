-- TNS|Pocket FPV|TNE
--
-- Pocket FPV: tiny FPV simulator for EdgeTX radios with a 128x64 B&W screen.
-- Fly laps through wireframe gates with the real sticks.
--
-- Install: copy to SD card /SCRIPTS/TOOLS/pocket-fpv.lua, then SYS -> Tools.
-- Menu:    wheel = select, ENTER = change / start, RTN = exit.
-- Flight:  ENTER = restart, RTN = menu.
--
-- The radio keeps transmitting while this runs: unplug the real drone first.
--
-- World axes: x = right, y = forward, z = up (metres). Headings are in degrees,
-- 0 = forward, 90 = right. Times are in 10 ms units, like getTime().

local RATE_RP = 400     -- roll / pitch at full stick, degrees per second
local RATE_YAW = 250    -- yaw at full stick, degrees per second
local EXPO = 0.6        -- 0 = linear, higher = softer around the centre
local MAX_ANGLE = 50    -- tilt at full stick in ANGLE mode, degrees
local THRUST = 25       -- full throttle acceleration, m/s2 (hover = 39 %)
local DRAG = 0.5        -- air resistance, 1/s
local GRAVITY = 9.81

local GATE_IN = 1.6     -- half size of the gate opening
local GATE_OUT = 2.0    -- half size of the outer frame
local START_DIST = 15   -- distance from the start to the first gate
local SLOW_FPS = 14     -- draw less when the radio is slower than this

-- Gates in flying order: x, y, height, heading. The last leads to the first.
local TRACKS = {
  { name = "OVAL", gates = {
    { 0, 15, 3, 0 }, { 0, 40, 3, 0 }, { 20, 60, 3, 90 },
    { 40, 40, 3, 180 }, { 40, 15, 3, 180 }, { 20, -5, 3, 270 },
  } },
  { name = "SLALOM", gates = {
    { 0, 15, 3, 0 }, { 8, 30, 3, 15 }, { 0, 45, 3, -15 },
    { 10, 62, 4, 60 }, { 27, 60, 4, 135 }, { 32, 42, 3, 190 },
    { 24, 27, 3, 180 }, { 30, 10, 3, 190 }, { 14, -5, 3, 280 },
  } },
  { name = "TOWER", gates = {
    { 0, 15, 2.5, 0 }, { 0, 33, 6, 0 }, { 16, 50, 10, 90 },
    { 32, 33, 6, 180 }, { 32, 15, 2.5, 180 }, { 16, -3, 5, 270 },
  } },
  { name = "ENDLESS" }, -- no gates: made while flying, score = gates passed
}
local ENDLESS_DIST = 20
local ENDLESS_TURNS = { 0, 25, -30, 15, 40, -20, -40, 10 }
local ENDLESS_HEIGHTS = { 3, 3, 4, 2.5, 5, 3.5, 2.5, 4 }

local MODES = { "ANGLE", "ACRO" }
local CAMERAS = { 10, 20, 30, 40 }
local SAVE_FILE = "/SCRIPTS/TOOLS/pocket-fpv.dat"

local GROUND = 0.2      -- height of the drone when it stands on the ground
local GRID = 8          -- distance between ground dots
local FOCAL = 64        -- 90 degrees horizontal view on a 128 px screen
local NEAR = 0.2
local CX = LCD_W / 2
local CY = LCD_H / 2
local MAX_X = LCD_W - 1
local MAX_Y = LCD_H - 1

local rad = math.pi / 180
local tiltC, tiltS = 1, 0

local state = "menu"    -- "menu", "fly" or "crash"
local row = 4           -- selected menu row, 4 = START
local trackIdx, modeIdx, camIdx = 1, 1, 2
local records = {}      -- best lap or gate count, 0 = none, see recordIdx()
local dirty = false     -- records or settings are not saved yet
local hint, hintUntil = nil, 0

local score, laps = 0, 0
local lapStart, lastLap = nil, nil
local newRecord = false

local lastTime = 0
local fps, frames, fpsStart = 0, 0, 0
local detail = 2        -- 2 = everything, 0 = least

local px, py, pz, vx, vy, vz
-- body axes: right, forward, up
local rx, ry, rz, fx, fy, fz, ux, uy, uz
-- camera forward and up (right is the same as the body)
local cfx, cfy, cfz, cux, cuy, cuz
-- next gate and the one after it: x, y, z, heading, dx, dy
local gate, gateAfter
local gateIdx

local function show(text)
  hint, hintUntil = text, getTime() + 200
end

local function timeText(t)
  local c = t % 100
  return math.floor(t / 100) .. (c < 10 and ".0" or ".") .. c
end

-- ---------- saved data ----------

local function isEndless()
  return TRACKS[trackIdx].gates == nil
end

local function recordIdx()
  return (trackIdx - 1) * #MODES + modeIdx
end

-- Every number is stored as 100000 + value, so it is always 6 digits long.
local function load()
  for i = 1, #TRACKS * #MODES do
    records[i] = 0
  end
  local f = io.open(SAVE_FILE, "r")
  if not f then
    return
  end
  local values = {}
  for i = 1, #records + 3 do
    local v = tonumber(io.read(f, 6))
    if not v or v < 100000 or v > 999999 then
      break
    end
    values[i] = math.floor(v) - 100000
  end
  io.close(f)
  local n = #records
  if #values < n + 3 then
    return -- damaged or old file
  end
  for i = 1, n do
    records[i] = values[i]
  end
  trackIdx = math.max(1, math.min(#TRACKS, values[n + 1]))
  modeIdx = math.max(1, math.min(#MODES, values[n + 2]))
  camIdx = math.max(1, math.min(#CAMERAS, values[n + 3]))
end

-- Writing to the SD card is slow, so this is never called during a flight.
local function save()
  if not dirty then
    return
  end
  dirty = false
  local f = io.open(SAVE_FILE, "w")
  if not f then
    return
  end
  for i = 1, #records do
    io.write(f, 100000 + math.min(records[i], 899999))
  end
  io.write(f, 100000 + trackIdx, 100000 + modeIdx, 100000 + camIdx)
  io.close(f)
end

local function checkRecord(value)
  local i = recordIdx()
  local old = records[i]
  if old == 0 or (isEndless() and value > old)
    or (not isEndless() and value < old) then
    records[i] = value
    dirty = true
    newRecord = true
    return true
  end
  return false
end

-- ---------- gates ----------

local function makeGate(x, y, z, heading)
  return { x = x, y = y, z = z, h = heading,
    dx = math.sin(heading * rad), dy = math.cos(heading * rad) }
end

local function trackGate(i)
  local gates = TRACKS[trackIdx].gates
  local g = gates[(i - 1) % #gates + 1]
  return makeGate(g[1], g[2], g[3], g[4])
end

local function endlessGate(from, i)
  i = (i - 1) % #ENDLESS_TURNS + 1
  local g = makeGate(0, 0, ENDLESS_HEIGHTS[i], from.h + ENDLESS_TURNS[i])
  g.x = from.x + g.dx * ENDLESS_DIST
  g.y = from.y + g.dy * ENDLESS_DIST
  return g
end

local function firstGates()
  gateIdx = 1
  if isEndless() then
    gate = makeGate(0, START_DIST, ENDLESS_HEIGHTS[1], 0)
    gateAfter = endlessGate(gate, 2)
  else
    gate, gateAfter = trackGate(1), trackGate(2)
  end
end

local function nextGate()
  gateIdx = gateIdx + 1
  gate = gateAfter
  if isEndless() then
    gateAfter = endlessGate(gate, gateIdx + 1)
  else
    gateAfter = trackGate(gateIdx + 1)
  end
end

local function updateCamera()
  cfx, cfy, cfz = fx * tiltC + ux * tiltS, fy * tiltC + uy * tiltS, fz * tiltC + uz * tiltS
  cux, cuy, cuz = ux * tiltC - fx * tiltS, uy * tiltC - fy * tiltS, uz * tiltC - fz * tiltS
end

local function reset()
  local tilt = CAMERAS[camIdx] * rad
  tiltC, tiltS = math.cos(tilt), math.sin(tilt)
  firstGates()
  px, py = gate.x - gate.dx * START_DIST, gate.y - gate.dy * START_DIST
  pz, vx, vy, vz = GROUND, 0, 0, 0
  fx, fy, fz = gate.dx, gate.dy, 0
  rx, ry, rz = fy, -fx, 0
  ux, uy, uz = 0, 0, 1
  score, laps = 0, 0
  lapStart, lastLap = nil, nil
  newRecord = false
  hint = nil
  updateCamera()
end

local function stick(name)
  local v = getValue(name)
  if type(v) ~= "number" then
    return 0
  end
  v = v / 1024
  if v > 1 then
    return 1
  elseif v < -1 then
    return -1
  end
  return v
end

local function curve(v)
  return v * (1 - EXPO) + v * v * v * EXPO
end

-- ---------- physics ----------

local function rotate(roll, pitch, yaw)
  local c, s = math.cos(pitch), math.sin(pitch) -- positive = nose down
  fx, fy, fz, ux, uy, uz =
    fx * c - ux * s, fy * c - uy * s, fz * c - uz * s,
    ux * c + fx * s, uy * c + fy * s, uz * c + fz * s
  c, s = math.cos(roll), math.sin(roll) -- positive = right side down
  rx, ry, rz, ux, uy, uz =
    rx * c - ux * s, ry * c - uy * s, rz * c - uz * s,
    ux * c + rx * s, uy * c + ry * s, uz * c + rz * s
  c, s = math.cos(yaw), math.sin(yaw) -- positive = nose right
  fx, fy, fz, rx, ry, rz =
    fx * c + rx * s, fy * c + ry * s, fz * c + rz * s,
    rx * c - fx * s, ry * c - fy * s, rz * c - fz * s

  -- remove rounding errors, so that the axes stay perpendicular
  local n = 1 / math.sqrt(fx * fx + fy * fy + fz * fz)
  fx, fy, fz = fx * n, fy * n, fz * n
  local d = rx * fx + ry * fy + rz * fz
  rx, ry, rz = rx - fx * d, ry - fy * d, rz - fz * d
  n = 1 / math.sqrt(rx * rx + ry * ry + rz * rz)
  rx, ry, rz = rx * n, ry * n, rz * n
  ux, uy, uz = ry * fz - rz * fy, rz * fx - rx * fz, rx * fy - ry * fx
end

local function levelOut()
  local n = math.sqrt(fx * fx + fy * fy)
  if n < 0.01 then
    return
  end
  fx, fy, fz = fx / n, fy / n, 0
  rx, ry, rz = fy, -fx, 0
  ux, uy, uz = 0, 0, 1
end

local function crash()
  state = "crash"
  if isEndless() and score > 0 then
    checkRecord(score)
  end
  playTone(200, 300, 0, PLAY_NOW)
  if playHaptic then
    playHaptic(200, 0)
  end
  save()
end

local function passGate(time)
  score = score + 1
  local tone = 1500
  if not isEndless() and (gateIdx - 1) % #TRACKS[trackIdx].gates == 0 then
    -- gate 1 is the start and finish line
    if lapStart then
      laps = laps + 1
      lastLap = time - lapStart
      tone = 2000
      if checkRecord(lastLap) then
        tone = 2600
        show("BEST LAP " .. timeText(lastLap))
      else
        show("LAP " .. timeText(lastLap))
      end
    end
    lapStart = time
  end
  playTone(tone, tone > 1500 and 250 or 80, 0, PLAY_NOW)
  nextGate()
end

local function checkGate(ox, oy, oz, now, dt)
  local g = gate
  local before = (ox - g.x) * g.dx + (oy - g.y) * g.dy
  local after = (px - g.x) * g.dx + (py - g.y) * g.dy
  if before >= 0 or after < 0 then
    return
  end
  -- exact point where the path crosses the gate
  local t = before / (before - after)
  local x, y, z = ox + (px - ox) * t, oy + (py - oy) * t, oz + (pz - oz) * t
  local side = math.abs((x - g.x) * g.dy - (y - g.y) * g.dx)
  local off = math.max(side, math.abs(z - g.z))
  if off < GATE_IN then
    passGate(now - math.floor((1 - t) * dt * 100 + 0.5))
  elseif off < GATE_OUT then
    crash()
  end
end

-- Turn rate (rad/s) that brings the tilt to the angle the stick asks for.
-- "down" is the z part of the axis that dips when tilting.
local function angleRate(input, down)
  local now = math.asin(math.max(-1, math.min(1, -down)))
  local rate = (input * MAX_ANGLE * rad - now) * 8
  local limit = RATE_RP * rad
  return math.max(-limit, math.min(limit, rate))
end

local function step(dt, now)
  local grounded = pz <= GROUND
  local roll, pitch = 0, 0
  if not grounded then
    roll, pitch = stick("ail"), stick("ele")
    if MODES[modeIdx] == "ANGLE" then
      roll, pitch = angleRate(roll, rz), angleRate(pitch, fz)
    else
      roll, pitch = curve(roll) * RATE_RP * rad, curve(pitch) * RATE_RP * rad
    end
  end
  rotate(roll * dt, pitch * dt, curve(stick("rud")) * RATE_YAW * rad * dt)

  local thrust = (stick("thr") + 1) / 2 * THRUST
  vx = vx + (ux * thrust - vx * DRAG) * dt
  vy = vy + (uy * thrust - vy * DRAG) * dt
  vz = vz + (uz * thrust - GRAVITY - vz * DRAG) * dt

  local ox, oy, oz = px, py, pz
  px, py, pz = px + vx * dt, py + vy * dt, pz + vz * dt

  if pz <= GROUND then
    pz = GROUND
    if not grounded and (vz < -5 or uz < 0.5) then
      crash()
    else
      vx, vy, vz = 0, 0, 0
      levelOut()
    end
  end
  if state == "fly" then
    checkGate(ox, oy, oz, now, dt)
  end
  updateCamera()
end

-- ---------- drawing ----------

-- The firmware does not clip lines, so cut them at the screen edges here.
local function line2(x1, y1, x2, y2, pattern)
  local dx, dy = x2 - x1, y2 - y1
  local t0, t1 = 0, 1
  for i = 1, 4 do
    local p, q
    if i == 1 then
      p, q = -dx, x1
    elseif i == 2 then
      p, q = dx, MAX_X - x1
    elseif i == 3 then
      p, q = -dy, y1
    else
      p, q = dy, MAX_Y - y1
    end
    if p == 0 then
      if q < 0 then
        return
      end
    else
      local t = q / p
      if p < 0 then
        if t > t0 then t0 = t end
      elseif t < t1 then
        t1 = t
      end
    end
  end
  if t0 > t1 then
    return
  end
  -- max: rounding errors can put a clipped end just below 0
  lcd.drawLine(math.max(0, math.floor(x1 + dx * t0)),
    math.max(0, math.floor(y1 + dy * t0)),
    math.max(0, math.floor(x1 + dx * t1)),
    math.max(0, math.floor(y1 + dy * t1)), pattern or SOLID, FORCE)
end

-- world point to camera: right, up, depth
local function toCamera(x, y, z)
  x, y, z = x - px, y - py, z - pz
  return x * rx + y * ry + z * rz,
    x * cux + y * cuy + z * cuz,
    x * cfx + y * cfy + z * cfz
end

local function line3(x1, y1, z1, x2, y2, z2, pattern)
  if z1 < NEAR and z2 < NEAR then
    return
  end
  if z1 < NEAR then
    local t = (NEAR - z1) / (z2 - z1)
    x1, y1, z1 = x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, NEAR
  elseif z2 < NEAR then
    local t = (NEAR - z2) / (z1 - z2)
    x2, y2, z2 = x2 + (x1 - x2) * t, y2 + (y1 - y2) * t, NEAR
  end
  line2(CX + x1 * FOCAL / z1, CY - y1 * FOCAL / z1,
    CX + x2 * FOCAL / z2, CY - y2 * FOCAL / z2, pattern)
end

local function drawSquare(g, half, pattern)
  local sx, sy = g.dy * half, -g.dx * half
  local ax, ay, az = toCamera(g.x - sx, g.y - sy, g.z + half)
  local bx, by, bz = toCamera(g.x + sx, g.y + sy, g.z + half)
  local cx, cy, cz = toCamera(g.x + sx, g.y + sy, g.z - half)
  local dx, dy, dz = toCamera(g.x - sx, g.y - sy, g.z - half)
  line3(ax, ay, az, bx, by, bz, pattern)
  line3(bx, by, bz, cx, cy, cz, pattern)
  line3(cx, cy, cz, dx, dy, dz, pattern)
  line3(dx, dy, dz, ax, ay, az, pattern)
end

local function drawGates()
  local g = gate
  drawSquare(g, GATE_IN)
  drawSquare(g, GATE_OUT)
  if detail < 2 then
    return
  end
  local sx, sy = g.dy * GATE_OUT, -g.dx * GATE_OUT
  for side = -1, 1, 2 do
    local x, y = g.x + sx * side, g.y + sy * side
    local ax, ay, az = toCamera(x, y, g.z - GATE_OUT)
    local bx, by, bz = toCamera(x, y, 0)
    line3(ax, ay, az, bx, by, bz)
  end
  drawSquare(gateAfter, GATE_IN, DOTTED)
end

-- arrow at the screen edge while the next gate is out of view
local function drawArrow()
  local x, y, z = toCamera(gate.x, gate.y, gate.z)
  if z > 0 and math.abs(x) < z and math.abs(y) < z / 2 then
    return
  end
  local tipX, tipY, backX, backY = CX, CY, 0, 0
  if z > 0 and math.abs(x) < z then
    tipY = y > 0 and 18 or MAX_Y - 2
    backY = y > 0 and 5 or -5
  else
    tipX = x < 0 and 2 or MAX_X - 2
    backX = x < 0 and 5 or -5
  end
  tipX, tipY = math.floor(tipX), math.floor(tipY)
  for side = -5, 5, 10 do
    local x2 = tipX + (backX ~= 0 and backX or side)
    local y2 = tipY + (backY ~= 0 and backY or side)
    lcd.drawLine(tipX, tipY, x2, y2, SOLID, FORCE)
  end
end

local function drawHorizon()
  local n = rz * rz + cuz * cuz
  if n < 0.001 then
    return -- looking straight up or down
  end
  local k = -FOCAL * cfz / n
  local x, y = CX + k * rz, CY - k * cuz
  local s = 300 / math.sqrt(n)
  line2(x - cuz * s, y - rz * s, x + cuz * s, y + rz * s)
end

local function drawGround()
  -- dots around a point ahead of the drone
  local x0 = (math.floor((px + fx * 16) / GRID) - 2) * GRID
  local y0 = (math.floor((py + fy * 16) / GRID) - 2) * GRID
  local skip = detail == 0 and 2 or 1
  for i = 0, 5, skip do
    for j = 0, 5 do
      local x, y, z = toCamera(x0 + i * GRID, y0 + j * GRID, 0)
      if z > NEAR then
        x, y = math.floor(CX + x * FOCAL / z), math.floor(CY - y * FOCAL / z)
        if x >= 0 and x <= MAX_X and y >= 0 and y <= MAX_Y then
          lcd.drawPoint(x, y, FORCE)
        end
      end
    end
  end
end

local function recordText()
  local v = records[recordIdx()]
  if v == 0 then
    return "no record"
  end
  return isEndless() and v .. " gates" or timeText(v) .. " s"
end

local function drawMenu(now)
  lcd.drawFilledRectangle(0, 0, LCD_W, 9)
  lcd.drawText(1, 1, "POCKET FPV", SMLSIZE + INVERS)
  local labels = { "Track", "Mode", "Camera" }
  local values = { TRACKS[trackIdx].name, MODES[modeIdx], CAMERAS[camIdx] .. " deg" }
  for i = 1, 3 do
    local y = 3 + i * 9
    lcd.drawText(2, y, labels[i], SMLSIZE)
    lcd.drawText(42, y, values[i], SMLSIZE + (row == i and INVERS or 0))
  end
  lcd.drawText(2, 40, "START", SMLSIZE + (row == 4 and INVERS or 0))
  lcd.drawText(42, 40, "Best: " .. recordText(), SMLSIZE)
  lcd.drawText(2, 54, hint and now < hintUntil and hint or "Unplug real drone first",
    SMLSIZE)
end

local function drawFlight(now)
  drawHorizon()
  drawGround()
  drawGates()
  if state == "crash" then
    lcd.drawFilledRectangle(4, 12, 120, 42, ERASE)
    lcd.drawRectangle(4, 12, 120, 42)
    lcd.drawText(8, 15, newRecord and "NEW RECORD" or "CRASH", MIDSIZE)
    lcd.drawText(8, 28, isEndless() and score .. " gates" or laps .. " laps", SMLSIZE)
    lcd.drawText(50, 28, "Best " .. recordText(), SMLSIZE)
    lcd.drawText(8, 36, hint and now < hintUntil and hint or "ENTER = again", SMLSIZE)
    lcd.drawText(8, 44, "RTN = menu", SMLSIZE)
    return
  end

  drawArrow()
  if isEndless() then
    lcd.drawText(1, 1, "Gates " .. score, SMLSIZE)
  elseif lapStart then
    lcd.drawText(1, 1, timeText(now - lapStart), SMLSIZE)
  else
    lcd.drawText(1, 1, "0.00", SMLSIZE)
  end
  if hint and now < hintUntil then
    lcd.drawText(1, 9, hint, SMLSIZE)
  end
  lcd.drawText(1, 57, math.floor(pz + 0.5) .. "m", SMLSIZE)
  lcd.drawText(LCD_W - 28, 57, fps .. "fps", SMLSIZE)
end

-- ---------- control ----------

local function start(now)
  -- a live link means that a real drone would follow the sticks
  local rssi = getRSSI()
  if rssi and rssi ~= 0 then
    show("DRONE IS ON! Unplug it")
  elseif stick("thr") > -0.9 then
    show("Throttle down!")
  else
    save()
    reset()
    state = "fly"
    lastTime = now
  end
end

local function changeSetting()
  if row == 1 then
    trackIdx = trackIdx % #TRACKS + 1
  elseif row == 2 then
    modeIdx = modeIdx % #MODES + 1
  else
    camIdx = camIdx % #CAMERAS + 1
  end
  dirty = true
end

local function measureFps(now)
  frames = frames + 1
  if now - fpsStart < 100 then
    return
  end
  fps = math.floor(frames * 100 / (now - fpsStart) + 0.5)
  frames, fpsStart = 0, now
  if state == "fly" and fps < SLOW_FPS and detail > 0 then
    detail = detail - 1
  end
end

local function init()
  load()
  reset()
  lastTime = getTime()
  fpsStart = lastTime
end

local function run(event)
  local now = getTime()
  if event == EVT_VIRTUAL_EXIT then
    if state == "menu" then
      save()
      return 1
    end
    if state == "fly" and isEndless() and score > 0 then
      checkRecord(score)
    end
    save()
    state = "menu"
    hint = nil
  elseif event == EVT_VIRTUAL_ENTER then
    if state == "menu" and row < 4 then
      changeSetting()
    else
      if state == "fly" and isEndless() and score > 0 then
        checkRecord(score)
      end
      start(now)
    end
  elseif state == "menu" then
    if event == EVT_VIRTUAL_NEXT then
      row = row % 4 + 1
    elseif event == EVT_VIRTUAL_PREV then
      row = (row - 2) % 4 + 1
    end
  end

  measureFps(now)
  local dt = (now - lastTime) / 100
  lastTime = now
  if state == "fly" and dt > 0 then
    step(math.min(dt, 0.1), now) -- a long pause must not throw the drone away
  end

  lcd.clear()
  if state == "menu" then
    drawMenu(now)
  else
    drawFlight(now)
  end
  return 0
end

return { init = init, run = run }
