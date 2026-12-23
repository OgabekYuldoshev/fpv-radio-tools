-- Flight Report: telemetry script for EdgeTX B&W radios with ELRS / Crossfire.
--
-- Runs in the background, records every flight and shows the last ones. It also
-- saves the last GPS position, which FPV Finder uses to find a lost drone.
--
-- Install: copy to SD card /SCRIPTS/TELEMETRY/flight.lua, then in the model
-- open Display and set a screen to Script > flight.
-- Keys:    wheel = older / newer flight.
--
-- A flight starts when the arm switch is on and Betaflight reports that it is
-- armed, and ends when either one says disarmed.

local ARM_SWITCH = "sa" -- lower case; armed when the switch is down
local MIN_TIME = 10     -- seconds, shorter flights are not recorded
local MIN_SATS = 5      -- fewer satellites = position not trusted
local HOME_TIME = 10    -- seconds after arming in which takeoff can be set

local GPS_FILE = "/SCRIPTS/TOOLS/lastgps.dat" -- read by fpv-finder.lua
local DATA_FILE = "/SCRIPTS/TELEMETRY/flight.dat"
local CSV_FILE = "/LOGS/flights.csv"
local KEEP = 5          -- flights kept for the screen; the CSV keeps all

-- fields of a flight, in file order
local DATE, CLOCK, TIME, LQ, RSSI, VOLT, AMP, MAH, SPEED, DIST, LOST =
  1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
local FIELDS = 11

local flights = {}      -- newest first
local shown = 1
local cur = nil         -- flight in progress
local startTime = 0
local startMah = nil
local wasLive = false
local disarmedAt = nil
local lat, lon = nil, nil
local homeLat, homeLon = nil, nil
local nextUpdate = 0

local function number(name)
  local v = getValue(name)
  if type(v) == "number" then
    return v
  end
  return 0
end

local function round(v)
  return math.floor(v + 0.5)
end

-- ---------- files ----------

-- Numbers are stored as 100000 + value, so they are always 6 digits long.
local function pack(v)
  return 100000 + math.max(0, math.min(899999, v))
end

local function modelName()
  local info = model.getInfo()
  return string.sub((info and info.name or "") .. "      ", 1, 6)
end

local function loadFlights()
  local f = io.open(DATA_FILE, "r")
  if not f then
    return
  end
  for i = 1, KEEP do
    local name = io.read(f, 6)
    if not name or #name < 6 then
      break
    end
    local flight = { name = name }
    for j = 1, FIELDS do
      local v = tonumber(io.read(f, 6))
      if not v or v < 100000 or v > 999999 then
        io.close(f)
        return -- damaged file, keep what was read so far
      end
      flight[j] = math.floor(v) - 100000
    end
    flights[i] = flight
  end
  io.close(f)
end

local function saveFlights()
  local f = io.open(DATA_FILE, "w")
  if not f then
    return
  end
  for i = 1, #flights do
    io.write(f, flights[i].name)
    for j = 1, FIELDS do
      io.write(f, pack(flights[i][j]))
    end
  end
  io.close(f)
end

local function appendCsv(flight)
  local f = io.open(CSV_FILE, "r")
  local isNew = not f
  if f then
    io.close(f)
  end
  f = io.open(CSV_FILE, "a")
  if not f then
    return
  end
  if isNew then
    io.write(f, "date,time,model,seconds,min_lq,min_rssi_dbm,min_volts,",
      "max_amps,mah,max_kmh,max_distance_m,link_losses\n")
  end
  local t = getDateTime()
  io.write(f, string.format("%04d-%02d-%02d,%02d:%02d,", t.year, t.mon, t.day,
    math.floor(flight[CLOCK] / 100), flight[CLOCK] % 100))
  io.write(f, string.format("%s,%d,%d,%d,%.1f,%.1f,%d,%d,%d,%d\n", flight.name,
    flight[TIME], flight[LQ], -flight[RSSI], flight[VOLT] / 10, flight[AMP] / 10,
    flight[MAH], flight[SPEED], flight[DIST], flight[LOST]))
  io.close(f)
end

-- Degrees are stored as 1500000000 + millionths, always 10 digits. Takeoff is
-- 0, 0 when it is not known.
local function packDegrees(v)
  return 1500000000 + math.floor(v * 1000000)
end

local function saveGps()
  if not lat then
    return
  end
  local f = io.open(GPS_FILE, "w")
  if not f then
    return
  end
  local t = getDateTime()
  io.write(f, packDegrees(lat), packDegrees(lon),
    packDegrees(homeLat or 0), packDegrees(homeLon or 0),
    pack(t.mon * 100 + t.day), pack(t.hour * 100 + t.min))
  io.close(f)
end

-- ---------- recording ----------

-- Betaflight ends the flight mode text with "*" while disarmed.
local function saysDisarmed()
  local fm = getValue("FM")
  if type(fm) ~= "string" or fm == "" then
    return false
  end
  return string.sub(fm, -1) == "*" or fm == "WAIT" or fm == "!ERR"
end

local function begin(now)
  local t = getDateTime()
  cur = { name = modelName() }
  for i = 1, FIELDS do
    cur[i] = 0
  end
  cur[DATE] = t.mon * 100 + t.day
  cur[CLOCK] = t.hour * 100 + t.min
  startTime = now
  startMah = nil
  disarmedAt = nil
  lat, lon, homeLat, homeLon = nil, nil, nil, nil
  shown = 1
end

local function keepLow(i, v)
  if v > 0 and (cur[i] == 0 or v < cur[i]) then
    cur[i] = v
  end
end

local function keepHigh(i, v)
  if v > cur[i] then
    cur[i] = v
  end
end

local function readGps()
  local gps = getValue("GPS")
  if type(gps) ~= "table" or not gps.lat or not gps.lon
    or (gps.lat == 0 and gps.lon == 0) or number("Sats") < MIN_SATS then
    return
  end
  lat, lon = gps.lat, gps.lon
  if not homeLat then
    if cur[TIME] > HOME_TIME then
      return
    end
    homeLat, homeLon = lat, lon
  end
  local y = (lat - homeLat) * 111320
  local x = (lon - homeLon) * 111320 * math.cos(math.rad(lat))
  keepHigh(DIST, round(math.sqrt(x * x + y * y)))
end

local function sample()
  keepLow(LQ, number("RQly"))
  -- best antenna; dBm is negative, so the weakest signal is the largest number
  local a, b = math.abs(number("1RSS")), math.abs(number("2RSS"))
  if a == 0 or (b > 0 and b < a) then
    a = b
  end
  keepHigh(RSSI, a)
  keepLow(VOLT, round(number("RxBt") * 10))
  keepHigh(AMP, round(number("Curr") * 10))
  keepHigh(SPEED, round(number("GSpd")))
  local mah = number("Capa")
  if mah > 0 then
    startMah = startMah or mah
    keepHigh(MAH, mah - startMah)
  end
  readGps()
end

local function finish()
  saveGps()
  if cur[TIME] >= MIN_TIME then
    for i = math.min(#flights, KEEP - 1), 1, -1 do
      flights[i + 1] = flights[i]
    end
    flights[1] = cur
    saveFlights()
    appendCsv(cur)
  end
  cur = nil
end

local function update()
  local now = getTime()
  if now < nextUpdate then
    return
  end
  nextUpdate = now + 10
  local live = getRSSI() ~= 0
  local switchOn = number(ARM_SWITCH) > 0
  local disarmed = live and saysDisarmed()

  if not cur then
    if live and switchOn and not disarmed then
      begin(now)
      wasLive = true
    end
    return
  end

  if live then
    if not disarmed then
      cur[TIME] = math.floor((now - startTime) / 100)
      sample()
    end
  elseif wasLive then
    cur[LOST] = cur[LOST] + 1
    saveGps() -- the drone may be lost, so save the position at once
  end
  wasLive = live

  if not disarmed then
    disarmedAt = nil
  elseif not disarmedAt then
    disarmedAt = now
  end
  if not switchOn or (disarmedAt and now - disarmedAt > 100) then
    finish()
  end
end

-- ---------- screen ----------

local function draw(flight, title)
  lcd.drawFilledRectangle(0, 0, LCD_W, 9)
  lcd.drawText(1, 1, title, SMLSIZE + INVERS)
  lcd.drawText(LCD_W - 32, 1, flight.name, SMLSIZE + INVERS)
  lcd.drawText(2, 12, string.format("%02d-%02d  %02d:%02d",
    math.floor(flight[DATE] / 100), flight[DATE] % 100,
    math.floor(flight[CLOCK] / 100), flight[CLOCK] % 100), SMLSIZE)
  lcd.drawText(72, 12, string.format("Time %d:%02d",
    math.floor(flight[TIME] / 60), flight[TIME] % 60), SMLSIZE)
  lcd.drawText(2, 22, "Min LQ " .. flight[LQ] .. "%", SMLSIZE)
  lcd.drawText(72, 22, -flight[RSSI] .. " dBm", SMLSIZE)
  lcd.drawText(2, 32, string.format("Min %.1fV", flight[VOLT] / 10), SMLSIZE)
  lcd.drawText(72, 32, flight[MAH] .. " mAh", SMLSIZE)
  lcd.drawText(2, 42, string.format("Max %.1fA", flight[AMP] / 10), SMLSIZE)
  lcd.drawText(72, 42, flight[SPEED] .. " km/h", SMLSIZE)
  lcd.drawText(2, 54, "Far " .. flight[DIST] .. "m", SMLSIZE)
  lcd.drawText(72, 54, "Lost " .. flight[LOST] .. "x", SMLSIZE)
end

local function init()
  loadFlights()
end

local function run(event)
  update()
  lcd.clear()
  if cur then
    draw(cur, "FLYING NOW")
    return 0
  end
  if #flights == 0 then
    lcd.drawText(2, 12, "FLIGHT REPORT", MIDSIZE)
    lcd.drawText(2, 32, "No flights yet", SMLSIZE)
    lcd.drawText(2, 42, "Arm and fly to record one", SMLSIZE)
    return 0
  end
  if event == EVT_VIRTUAL_NEXT then
    shown = shown % #flights + 1
  elseif event == EVT_VIRTUAL_PREV then
    shown = (shown - 2) % #flights + 1
  end
  draw(flights[shown], "FLIGHT " .. shown .. "/" .. #flights)
  return 0
end

return { init = init, run = run, background = update }
