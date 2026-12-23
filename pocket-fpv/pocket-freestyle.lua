-- TNS|Pocket Freestyle|TNE
--
-- Pocket Freestyle: open world FPV simulator for EdgeTX radios with a 128x64
-- B&W screen. No gates and no clock: fly gaps, do tricks, chain them.
--
-- Install: copy to SD card /SCRIPTS/TOOLS/pocket-freestyle.lua, SYS -> Tools.
-- Menu:    wheel = select, ENTER = change / start, RTN = exit.
-- Flight:  ENTER = restart, RTN = menu.
--
-- The radio keeps transmitting while this runs: unplug the real drone first.
--
-- World axes: x = right, y = forward, z = up (metres). Times are in 10 ms
-- units, like getTime(). The flight code is the same as in pocket-fpv.lua, but
-- copied: one file per tool keeps memory use low and the install simple.

local RATE_RP = 600     -- roll / pitch at full stick, degrees per second
local RATE_YAW = 350    -- yaw at full stick, degrees per second
local EXPO = 0.6        -- 0 = linear, higher = softer around the centre
local MAX_ANGLE = 50    -- tilt at full stick in ANGLE mode, degrees
local THRUST = 40       -- full throttle acceleration, m/s2 (hover = 25 %)
local DRAG = 0.5        -- air resistance, 1/s
local GRAVITY = 9.81
local SOFT_HIT = 3      -- m/s, slower wall hits bounce instead of crashing
local SLOW_FPS = 14     -- draw less when the radio is slower than this
local COMBO_TIME = 300  -- a combo ends this long after its last trick

-- Everything solid is a box: x1, x2, y1, y2, z1, z2, distance between floor
-- lines (optional). The start is at 0, 0, looking along y.
local BOXES = {
  { -7, 7, 65, 79, 0, 45, 9 }, -- tower
  -- abandoned building: three slabs, corner pillars and a core
  { 25, 45, 20, 45, 4, 4.5 }, { 25, 45, 20, 45, 8.5, 9 }, { 25, 45, 20, 45, 13, 13.5 },
  { 25, 26, 20, 21, 0, 13 }, { 44, 45, 20, 21, 0, 13 },
  { 25, 26, 44, 45, 0, 13 }, { 44, 45, 44, 45, 0, 13 },
  { 33, 37, 30, 35, 0, 13 },
  -- wall with a window
  { 4, 8, 35, 36, 0, 7 }, { 12, 16, 35, 36, 0, 7 },
  { 8, 12, 35, 36, 0, 2.5 }, { 8, 12, 35, 36, 5.5, 7 },
  -- container tunnel
  { -30, -27.6, 20, 32, 0, 2.6 }, { -23.4, -21, 20, 32, 0, 2.6 },
  { -30, -21, 20, 32, 2.6, 5.2 },
  -- arch
  { -30, -28, 50, 52, 0, 15 }, { -16, -14, 50, 52, 0, 15 }, { -30, -14, 50, 52, 15, 17 },
  -- hangar, open at both ends
  { -60, -59, 10, 40, 0, 8 }, { -46, -45, 10, 40, 0, 8 }, { -60, -45, 10, 40, 8, 8.5 },
  -- crane
  { -45, -43, 80, 82, 0, 35 }, { -60, -20, 80, 82, 35, 37 },
  -- two apartment blocks with an alley between them
  { 50, 62, 60, 90, 0, 20, 5 }, { 66, 78, 60, 90, 0, 20, 5 },
  -- bridge
  { -50, 50, 108, 114, 12, 13 }, { -30, -28, 109, 113, 0, 12 }, { 28, 30, 109, 113, 0, 12 },
  -- two chimneys
  { 20, 23, 130, 133, 0, 30, 10 }, { 28, 31, 130, 133, 0, 30, 10 },
}
-- x, y, height, crown radius
local TREES = {
  { -10, 18, 7, 2 }, { -14, 25, 8, 2.5 }, { -8, 48, 7, 2 }, { 18, 55, 9, 2.5 },
  { 30, 60, 8, 2.5 }, { -40, 62, 9, 3 }, { 10, 95, 8, 2.5 }, { -15, 98, 9, 3 },
}
-- Name, points, axis (1 = crossed along x, 2 = along y), position on that
-- axis, then the opening: from, to on the other axis, from, to in height.
local GAPS = {
  { "WINDOW", 250, 2, 35.5, 8, 12, 2.5, 5.5 },
  { "TUNNEL", 250, 2, 26, -27.6, -23.4, 0, 2.6 },
  { "BANDO", 200, 1, 30, 21, 44, 0, 13 },
  { "BANDO", 200, 1, 40, 21, 44, 0, 13 },
  { "HANGAR", 150, 2, 25, -59, -46, 0, 8 },
  { "ALLEY", 150, 2, 75, 62, 66, 0, 20 },
  { "CHIMNEYS", 150, 2, 131.5, 23, 28, 0, 30 },
  { "BRIDGE", 100, 2, 111, -28, 28, 0, 12 },
  { "ARCH", 100, 2, 51, -28, -16, 0, 15 },
}
local MID_X, MID_Y, MID_Z = 0, 72, 20 -- the arrow points here from far away
local FAR_AWAY = 130

local MODES = { "ANGLE", "ACRO" }
local CAMERAS = { 10, 20, 30, 40 }
local SAVE_FILE = "/SCRIPTS/TOOLS/pocket-freestyle.dat"
local VIEW = { [0] = 70, 110, 170 } -- draw distance for each detail level

local GROUND = 0.2      -- height of the drone when it stands on the ground
local MARGIN = 0.25     -- half size of the drone for collisions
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
local row = 3           -- selected menu row, 3 = START
local modeIdx, camIdx = 2, 3
local best = 0          -- best combo
local dirty = false     -- best combo or settings are not saved yet
local newRecord = false
local hint, hintUntil = nil, 0

local score = 0
local comboPoints, comboCount, comboUntil = 0, 0, 0
local comboId = 0
local gapCombo = {}     -- combo in which each gap was last used
local rollSum, pitchSum, yawSum = 0, 0, 0
local flipLow, flipHigh = 0, 0
local diveTop = nil

local lastTime = 0
local fps, frames, fpsStart = 0, 0, 0
local detail = 2        -- 2 = everything, 0 = least

local px, py, pz, vx, vy, vz
local standZ            -- drone height on the surface it can rest on
-- body axes: right, forward, up
local rx, ry, rz, fx, fy, fz, ux, uy, uz
-- camera forward and up (right is the same as the body)
local cfx, cfy, cfz, cux, cuy, cuz

local function show(text)
  hint, hintUntil = text, getTime() + 150
end

-- ---------- saved data ----------

-- Every number is stored as 100000 + value, so it is always 6 digits long.
local function load()
  local f = io.open(SAVE_FILE, "r")
  if not f then
    return
  end
  local values = {}
  for i = 1, 3 do
    local v = tonumber(io.read(f, 6))
    if not v or v < 100000 or v > 999999 then
      break
    end
    values[i] = math.floor(v) - 100000
  end
  io.close(f)
  if #values == 3 then
    best = values[1]
    modeIdx = math.max(1, math.min(#MODES, values[2]))
    camIdx = math.max(1, math.min(#CAMERAS, values[3]))
  end
end

-- Writing to the SD card is slow, so this is never called during a flight.
local function save()
  if not dirty then
    return
  end
  dirty = false
  local f = io.open(SAVE_FILE, "w")
  if f then
    io.write(f, 100000 + math.min(best, 899999), 100000 + modeIdx, 100000 + camIdx)
    io.close(f)
  end
end

-- ---------- tricks ----------

local function trick(name, points)
  comboCount = comboCount + 1
  comboPoints = comboPoints + points
  comboUntil = getTime() + COMBO_TIME
  show(name .. " +" .. points)
  playTone(1200 + math.min(comboCount, 10) * 150, 80, 0, PLAY_NOW)
end

local function endCombo(keep)
  if comboCount > 0 and keep then
    local total = comboPoints * comboCount
    score = score + total
    if total > best then
      best = total
      dirty = true
      newRecord = true
      show("BEST COMBO " .. total)
      playTone(2600, 250, 0, PLAY_NOW)
    end
  end
  comboPoints, comboCount = 0, 0
  comboId = comboId + 1
end

local function resetTricks()
  rollSum, pitchSum, yawSum = 0, 0, 0
  diveTop = nil
end

-- Adds up a turn for as long as it goes on. Returns the new sum and whether a
-- full turn is complete.
local function addTurn(sum, angle, dt)
  if math.abs(angle) < 50 * rad * dt or sum * angle < 0 then
    return 0, false
  end
  sum = sum + angle
  if math.abs(sum) > 345 * rad then
    return 0, true
  end
  return sum, false
end

local function checkTurns(roll, pitch, yaw, dt)
  local done
  rollSum, done = addTurn(rollSum, roll, dt)
  if done then
    trick("ROLL", 100)
  end
  if pitchSum == 0 then
    flipLow, flipHigh = pz, pz
  end
  flipLow, flipHigh = math.min(flipLow, pz), math.max(flipHigh, pz)
  pitchSum, done = addTurn(pitchSum, pitch, dt)
  if done then
    if flipHigh - flipLow > 6 then
      trick("LOOP", 200)
    else
      trick("FLIP", 100)
    end
  end
  yawSum, done = addTurn(yawSum, yaw, dt)
  if done then
    trick("SPIN", 80)
  end
end

local function checkDive()
  if vz < -8 then
    diveTop = diveTop or pz
  elseif diveTop and vz > -3 then
    if diveTop - pz > 20 and pz - standZ < 15 then
      trick("DIVE", 250)
    end
    diveTop = nil
  end
end

local function checkGaps(ox, oy, oz)
  for i = 1, #GAPS do
    local g = GAPS[i]
    local from, to, a, b = ox, px, oy, py
    if g[3] == 2 then
      from, to, a, b = oy, py, ox, px
    end
    local pos = g[4]
    if (from < pos) ~= (to < pos) and gapCombo[i] ~= comboId then
      local t = (pos - from) / (to - from)
      local side, height = a + (b - a) * t, oz + (pz - oz) * t
      if side > g[5] and side < g[6] and height > g[7] and height < g[8] then
        gapCombo[i] = comboId
        trick(g[1], g[2])
      end
    end
  end
end

local function updateCamera()
  cfx, cfy, cfz = fx * tiltC + ux * tiltS, fy * tiltC + uy * tiltS, fz * tiltC + uz * tiltS
  cux, cuy, cuz = ux * tiltC - fx * tiltS, uy * tiltC - fy * tiltS, uz * tiltC - fz * tiltS
end

local function reset()
  local tilt = CAMERAS[camIdx] * rad
  tiltC, tiltS = math.cos(tilt), math.sin(tilt)
  px, py, pz, vx, vy, vz = 0, 0, GROUND, 0, 0, 0
  standZ = GROUND
  rx, ry, rz = 1, 0, 0
  fx, fy, fz = 0, 1, 0
  ux, uy, uz = 0, 0, 1
  score = 0
  newRecord = false
  hint = nil
  endCombo(false)
  resetTricks()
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
  endCombo(false)
  playTone(200, 300, 0, PLAY_NOW)
  if playHaptic then
    playHaptic(200, 0)
  end
  save()
end

-- Part of the move o .. o + d (0 .. 1) that is between lo and hi
local function slab(o, d, lo, hi)
  if d == 0 then
    if o <= lo or o >= hi then
      return 2, -1
    end
    return -1, 2
  end
  local a, b = (lo - o) / d, (hi - o) / d
  if a > b then
    return b, a
  end
  return a, b
end

-- First box in the way of the last move: box, axis of the side that was hit
local function findHit(ox, oy, oz)
  local dx, dy, dz = px - ox, py - oy, pz - oz
  local first, hit, axis = 2, nil, 0
  for i = 1, #BOXES do
    local b = BOXES[i]
    local lo, hi = b[1] - MARGIN, b[2] + MARGIN
    if (px > lo or ox > lo) and (px < hi or ox < hi) then
      local ax, bx = slab(ox, dx, lo, hi)
      local ay, by = slab(oy, dy, b[3] - MARGIN, b[4] + MARGIN)
      local az, bz = slab(oz, dz, b[5] - MARGIN, b[6] + MARGIN)
      local t0 = math.max(ax, ay, az)
      if t0 >= 0 and t0 <= 1 and t0 < math.min(bx, by, bz) and t0 < first then
        first, hit = t0, b
        axis = t0 == az and 3 or t0 == ay and 2 or 1
      end
    end
  end
  return hit, axis
end

local function hitTree()
  for i = 1, #TREES do
    local t = TREES[i]
    local x, y, z, r = px - t[1], py - t[2], pz - t[3] + t[4], t[4]
    if math.abs(x) < r and x * x + y * y + z * z < r * r then
      return true
    end
  end
  return false
end

local function land(height)
  if vz < -5 or uz < 0.5 then
    crash()
    return
  end
  standZ, pz = height, height
  vx, vy, vz = 0, 0, 0
  levelOut()
  resetTricks()
end

local function collide(ox, oy, oz)
  local box, axis = findHit(ox, oy, oz)
  if box then
    local speed = axis == 1 and vx or axis == 2 and vy or vz
    px, py, pz = ox, oy, oz
    if axis == 3 and speed < 0 then
      land(box[6] + MARGIN + 0.01)
    elseif math.abs(speed) > SOFT_HIT then
      crash()
    elseif axis == 1 then
      vx = -vx * 0.4
    elseif axis == 2 then
      vy = -vy * 0.4
    else
      vz = -vz * 0.4
    end
  elseif pz <= GROUND then
    pz = GROUND
    land(GROUND)
  elseif hitTree() then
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
  local grounded = pz <= standZ
  local roll, pitch = 0, 0
  if not grounded then
    roll, pitch = stick("ail"), stick("ele")
    if MODES[modeIdx] == "ANGLE" then
      roll, pitch = angleRate(roll, rz), angleRate(pitch, fz)
    else
      roll, pitch = curve(roll) * RATE_RP * rad, curve(pitch) * RATE_RP * rad
    end
  end
  local yaw = curve(stick("rud")) * RATE_YAW * rad * dt
  roll, pitch = roll * dt, pitch * dt
  rotate(roll, pitch, yaw)

  local thrust = (stick("thr") + 1) / 2 * THRUST
  vx = vx + (ux * thrust - vx * DRAG) * dt
  vy = vy + (uy * thrust - vy * DRAG) * dt
  vz = vz + (uz * thrust - GRAVITY - vz * DRAG) * dt

  if grounded and vz <= 0 then
    vx, vy, vz = 0, 0, 0 -- not enough throttle to take off
  else
    local ox, oy, oz = px, py, pz
    px, py, pz = px + vx * dt, py + vy * dt, pz + vz * dt
    standZ = GROUND
    collide(ox, oy, oz)
    if state == "fly" and pz > standZ then
      checkTurns(roll, pitch, yaw, dt)
      checkDive()
      checkGaps(ox, oy, oz)
    end
  end
  if comboCount > 0 and now > comboUntil then
    endCombo(true)
  end
  updateCamera()
end

-- ---------- drawing ----------

-- The firmware does not clip lines, so cut them at the screen edges here.
local function line2(x1, y1, x2, y2, pattern)
  if (x1 < 0 and x2 < 0) or (y1 < 0 and y2 < 0)
    or (x1 > MAX_X and x2 > MAX_X) or (y1 > MAX_Y and y2 > MAX_Y) then
    return
  end
  if x1 >= 0 and x1 <= MAX_X and y1 >= 0 and y1 <= MAX_Y
    and x2 >= 0 and x2 <= MAX_X and y2 >= 0 and y2 <= MAX_Y then
    lcd.drawLine(math.floor(x1), math.floor(y1), math.floor(x2), math.floor(y2),
      pattern or SOLID, FORCE)
    return
  end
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

-- Box corners are numbered 1 + (x2 side) + 2 * (y2 side) + 4 * (z2 side).
-- Faces: 1 = x1, 2 = x2, 3 = y1, 4 = y2, 5 = z1, 6 = z2.
local edgeA, edgeB, edgeF, edgeG = {}, {}, {}, {} -- two corners, two faces
local cornerX, cornerY, cornerZ = {}, {}, {}
local visible = {}
local segs = {}           -- edges to draw, 4 numbers each
local top, bottom = {}, {} -- outline of the current box for each column
local firstCol, lastCol = 999, -1 -- columns that the outline covers
local order, keys = {}, {} -- things to draw, nearest last
local info = {}           -- centre and radius of each box, 4 numbers each

local function addEdge(a, b, f, g)
  local i = #edgeA + 1
  edgeA[i], edgeB[i], edgeF[i], edgeG[i] = a, b, f, g
end

local function initDrawing()
  for i = 0, 1 do
    for j = 0, 1 do
      addEdge(1 + 2 * i + 4 * j, 2 + 2 * i + 4 * j, 3 + i, 5 + j)
      addEdge(1 + i + 4 * j, 3 + i + 4 * j, 1 + i, 5 + j)
      addEdge(1 + i + 2 * j, 5 + i + 2 * j, 1 + i, 3 + j)
    end
  end
  for x = 0, MAX_X do
    top[x], bottom[x] = 999, -999
  end
  for i = 1, #BOXES do
    local b = BOXES[i]
    local w, d, h = b[2] - b[1], b[4] - b[3], b[6] - b[5]
    local n = i * 4 - 3
    info[n], info[n + 1], info[n + 2] = b[1] + w / 2, b[3] + d / 2, b[5] + h / 2
    info[n + 3] = math.sqrt(w * w + d * d + h * h) / 2
  end
end

local function outline(x1, y1, x2, y2, size)
  if x1 > x2 then
    x1, y1, x2, y2 = x2, y2, x1, y1
  end
  if x2 < 0 or x1 > MAX_X or x1 == x2 then
    return
  end
  local a = x1 <= 0 and 0 or math.ceil(x1)
  local b = x2 >= MAX_X and MAX_X or math.floor(x2)
  a = a + a % size
  if a < firstCol then
    firstCol = a
  end
  if b > lastCol then
    lastCol = b
  end
  local slope = (y2 - y1) / (x2 - x1)
  local y = y1 + (a - x1) * slope
  slope = slope * size
  for x = a, b, size do
    if y < top[x] then
      top[x] = y
    end
    if y > bottom[x] then
      bottom[x] = y
    end
    y = y + slope
  end
end

-- Clears the inside of the outline, so that the box hides what is behind it.
local function eraseInside(size)
  for x = firstCol, lastCol, size do
    local b = bottom[x]
    if b > -999 then
      local a = top[x]
      top[x], bottom[x] = 999, -999
      if a <= MAX_Y and b >= 0 then
        a = a < 0 and 0 or math.floor(a)
        b = b > MAX_Y and MAX_Y or math.floor(b)
        if size == 1 then
          lcd.drawLine(x, a, x, b, SOLID, ERASE)
        else
          lcd.drawFilledRectangle(x, a, size, b - a + 1, ERASE)
        end
      end
    end
  end
  firstCol, lastCol = 999, -1
end

local function drawFloors(b)
  local x1, x2, y1, y2 = b[1], b[2], b[3], b[4]
  local xSide = visible[1] and x1 or visible[2] and x2
  local ySide = visible[3] and y1 or visible[4] and y2
  for z = b[5] + b[7], b[6] - 1, b[7] do
    if xSide then
      local ax, ay, az = toCamera(xSide, y1, z)
      local bx, by, bz = toCamera(xSide, y2, z)
      line3(ax, ay, az, bx, by, bz, DOTTED)
    end
    if ySide then
      local ax, ay, az = toCamera(x1, ySide, z)
      local bx, by, bz = toCamera(x2, ySide, z)
      line3(ax, ay, az, bx, by, bz, DOTTED)
    end
  end
end

local function drawBox(b)
  local w, d, h = b[2] - b[1], b[4] - b[3], b[6] - b[5]
  local x, y, z = toCamera(b[1], b[3], b[5])
  local X, Y, Z = cornerX, cornerY, cornerZ
  X[1], Y[1], Z[1] = x, y, z
  X[2], Y[2], Z[2] = x + w * rx, y + w * cux, z + w * cfx
  x, y, z = d * ry, d * cuy, d * cfy
  X[3], Y[3], Z[3] = X[1] + x, Y[1] + y, Z[1] + z
  X[4], Y[4], Z[4] = X[2] + x, Y[2] + y, Z[2] + z
  x, y, z = h * rz, h * cuz, h * cfz
  for i = 1, 4 do
    X[i + 4], Y[i + 4], Z[i + 4] = X[i] + x, Y[i] + y, Z[i] + z
  end
  visible[1], visible[2] = px < b[1], px > b[2]
  visible[3], visible[4] = py < b[3], py > b[4]
  visible[5], visible[6] = pz < b[5], pz > b[6]

  local size = detail == 2 and 1 or detail == 1 and 2 or 0 -- 0 = see-through
  local n = 0
  local cutX, cutY = nil, nil
  for i = 1, 12 do
    local v1, v2 = visible[edgeF[i]], visible[edgeG[i]]
    if v1 or v2 then
      local a, c = edgeA[i], edgeB[i]
      local x1, y1, z1, x2, y2, z2 = X[a], Y[a], Z[a], X[c], Y[c], Z[c]
      if z1 >= NEAR or z2 >= NEAR then
        local cut = z1 < NEAR or z2 < NEAR
        if z1 < NEAR then
          x1, y1, z1, x2, y2, z2 = x2, y2, z2, x1, y1, z1
        end
        if cut then
          local t = (NEAR - z2) / (z1 - z2)
          x2, y2, z2 = x2 + (x1 - x2) * t, y2 + (y1 - y2) * t, NEAR
        end
        z1, z2 = FOCAL / z1, FOCAL / z2
        x1, y1 = CX + x1 * z1, CY - y1 * z1
        x2, y2 = CX + x2 * z2, CY - y2 * z2
        segs[n + 1], segs[n + 2], segs[n + 3], segs[n + 4] = x1, y1, x2, y2
        n = n + 4
        if v1 ~= v2 and size > 0 then
          -- edge of the outline
          outline(x1, y1, x2, y2, size)
          if cut then
            if cutX then
              outline(cutX, cutY, x2, y2, size)
            end
            cutX, cutY = x2, y2
          end
        end
      end
    end
  end
  if size > 0 then
    eraseInside(size)
  end
  for i = 1, n, 4 do
    line2(segs[i], segs[i + 1], segs[i + 2], segs[i + 3])
  end
  if b[7] and detail == 2 then
    drawFloors(b)
  end
end

local function drawTree(t)
  local r = t[4]
  local ax, ay, az = toCamera(t[1], t[2], 0)
  local bx, by, bz = toCamera(t[1], t[2], t[3] - 2 * r)
  line3(ax, ay, az, bx, by, bz)
  local x, y, z = toCamera(t[1], t[2], t[3] - r)
  if z < 1 then
    return
  end
  x, y, r = CX + x * FOCAL / z, CY - y * FOCAL / z, r * FOCAL / z
  local c = r * 0.7
  line2(x, y - r, x + c, y - c)
  line2(x + c, y - c, x + r, y)
  line2(x + r, y, x + c, y + c)
  line2(x + c, y + c, x, y + r)
  line2(x, y + r, x - c, y + c)
  line2(x - c, y + c, x - r, y)
  line2(x - r, y, x - c, y - c)
  line2(x - c, y - c, x, y - r)
end

local function inView(x, y, z, r)
  x, y, z = toCamera(x, y, z)
  return z > -r and z - r < VIEW[detail]
    and math.abs(x) - z < r * 1.42 and math.abs(y) - z / 2 < r * 1.12
end

local function outside(v, lo, hi)
  return v < lo and lo - v or v > hi and v - hi or 0
end

-- Inserts a thing in drawing order. Trees have negative numbers.
local function addThing(count, id, key)
  local i = count
  while i > 0 and keys[i] < key do
    order[i + 1], keys[i + 1] = order[i], keys[i]
    i = i - 1
  end
  order[i + 1], keys[i + 1] = id, key
  return count + 1
end

local function drawWorld()
  local count = 0
  for i = 1, #BOXES do
    local n = i * 4 - 3
    if inView(info[n], info[n + 1], info[n + 2], info[n + 3]) then
      local b = BOXES[i]
      local x, y = outside(px, b[1], b[2]), outside(py, b[3], b[4])
      local z = outside(pz, b[5], b[6])
      count = addThing(count, i, x * x + y * y + z * z)
    end
  end
  for i = 1, #TREES do
    local t = TREES[i]
    if inView(t[1], t[2], t[3] / 2, t[3] / 2) then
      local x, y = px - t[1], py - t[2]
      count = addThing(count, -i, x * x + y * y)
    end
  end
  for i = 1, count do
    local id = order[i]
    if id > 0 then
      drawBox(BOXES[id])
    else
      drawTree(TREES[-id])
    end
  end
end

-- arrow back to the city from far away
local function drawArrow()
  local dx, dy = px - MID_X, py - MID_Y
  if dx * dx + dy * dy < FAR_AWAY * FAR_AWAY then
    return
  end
  local x, _, z = toCamera(MID_X, MID_Y, MID_Z)
  if z > 0 and math.abs(x) < z then
    return
  end
  local tip = x < 0 and 2 or MAX_X - 2
  local back = x < 0 and 7 or MAX_X - 7
  lcd.drawLine(tip, 32, back, 27, SOLID, FORCE)
  lcd.drawLine(tip, 32, back, 37, SOLID, FORCE)
end

local function drawMenu(now)
  lcd.drawFilledRectangle(0, 0, LCD_W, 9)
  lcd.drawText(1, 1, "POCKET FREESTYLE", SMLSIZE + INVERS)
  lcd.drawText(2, 13, "Mode", SMLSIZE)
  lcd.drawText(42, 13, MODES[modeIdx], SMLSIZE + (row == 1 and INVERS or 0))
  lcd.drawText(2, 22, "Camera", SMLSIZE)
  lcd.drawText(42, 22, CAMERAS[camIdx] .. " deg", SMLSIZE + (row == 2 and INVERS or 0))
  lcd.drawText(2, 31, "START", SMLSIZE + (row == 3 and INVERS or 0))
  lcd.drawText(2, 42, "Best combo: " .. best, SMLSIZE)
  lcd.drawText(2, 54, hint and now < hintUntil and hint or "Unplug real drone first",
    SMLSIZE)
end

local function drawFlight(now)
  drawHorizon()
  drawGround()
  drawWorld()
  if state == "crash" then
    lcd.drawFilledRectangle(4, 12, 120, 42, ERASE)
    lcd.drawRectangle(4, 12, 120, 42)
    lcd.drawText(8, 15, newRecord and "NEW RECORD" or "CRASH", MIDSIZE)
    lcd.drawText(8, 28, "Score " .. score, SMLSIZE)
    lcd.drawText(66, 28, "Best " .. best, SMLSIZE)
    lcd.drawText(8, 36, hint and now < hintUntil and hint or "ENTER = again", SMLSIZE)
    lcd.drawText(8, 44, "RTN = menu", SMLSIZE)
    return
  end

  drawArrow()
  if comboCount > 0 then
    lcd.drawText(1, 1, comboPoints .. " x" .. comboCount, SMLSIZE)
  else
    lcd.drawText(1, 1, score, SMLSIZE)
  end
  if hint and now < hintUntil then
    lcd.drawText(1, 9, hint, SMLSIZE)
  end
  local speed = math.sqrt(vx * vx + vy * vy + vz * vz) * 3.6
  lcd.drawText(1, 57, math.floor(pz + 0.5) .. "m", SMLSIZE)
  lcd.drawText(28, 57, math.floor(speed + 0.5) .. "km/h", SMLSIZE)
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
    endCombo(true)
    save()
    reset()
    state = "fly"
    lastTime = now
  end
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
  initDrawing()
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
    endCombo(true)
    save()
    state = "menu"
    hint = nil
  elseif event == EVT_VIRTUAL_ENTER then
    if state ~= "menu" or row == 3 then
      start(now)
    else
      if row == 1 then
        modeIdx = modeIdx % #MODES + 1
      else
        camIdx = camIdx % #CAMERAS + 1
      end
      dirty = true
    end
  elseif state == "menu" then
    if event == EVT_VIRTUAL_NEXT then
      row = row % 3 + 1
    elseif event == EVT_VIRTUAL_PREV then
      row = (row - 2) % 3 + 1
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
