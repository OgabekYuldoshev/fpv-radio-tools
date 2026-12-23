-- TNS|FPV Finder|TNE
--
-- FPV Finder: lost-drone finder for EdgeTX B&W radios (RadioMaster Pocket,
-- Boxer, Zorro, TX12 ...) with ELRS / Crossfire telemetry.
--
-- Works like a Geiger counter: the stronger the signal from the drone's
-- receiver, the faster and higher the beeps. Walk in the direction where the
-- beeps speed up.
--
-- Install: copy to SD card /SCRIPTS/TOOLS/fpv-finder.lua, then SYS -> Tools.
-- Keys:    wheel = signal source (RX / TX), ENTER = sound on/off, RTN = exit.
--          PAGE = switch between the finder and the VTX page. On the VTX page
--          ENTER = VTX off / back on (Betaflight only), RTN = back to finder.
--
-- VTX off means pit mode, or the lowest power level if the VTX has no usable
-- pit mode. Nothing is saved to the flight controller's flash, so a battery
-- replug also brings the VTX back.

local DBM_MIN = -110 -- weakest signal, 0 % on the bar
local DBM_MAX = -30  -- strongest signal, 100 % on the bar
local SMOOTH = 0.25  -- 0..1, higher reacts faster but jitters more
local SAMPLE_TICKS = 20 -- graph sample period, 10 ms units (20 = 200 ms)

local TREND_SAMPLES = 15 -- trend window: 15 samples = 3 s
local TREND_UP = 3       -- dB gained over the window = getting closer
local TREND_DOWN = -4    -- dB lost over the window = going away

-- TX: how well the radio hears the drone's telemetry (TRSS). Default, because
-- the radio's own dynamic power does not change it.
-- RX: how well the drone hears the radio (1RSS/2RSS, best antenna wins).
local sources = {
  { name = "TX", sensors = { "TRSS" }, lq = "TQly", ids = {} },
  { name = "RX", sensors = { "1RSS", "2RSS" }, lq = "RQly", ids = {} },
}

local srcIdx = 1
local soundOn = true
local smoothed = nil
local peak = nil
local nextBeep = 0
local nextSample = 0
local nextLookup = 0
local history = {}
local histLen = 0
local histPos = 0
local trendBuf = {}

local function fieldId(name)
  local info = getFieldInfo(name)
  if info then
    return info.id
  end
  return nil
end

-- Sensors may be discovered after the script starts, so look them up again
-- every second until all of them are found.
local function lookupSensors()
  for _, src in ipairs(sources) do
    src.ids = {}
    for _, name in ipairs(src.sensors) do
      local id = fieldId(name)
      if id then
        src.ids[#src.ids + 1] = id
      end
    end
    src.lqId = fieldId(src.lq)
  end
  -- selected source has no sensors: use the other one if it has
  local other = srcIdx % #sources + 1
  if #sources[srcIdx].ids == 0 and #sources[other].ids > 0 then
    srcIdx = other
  end
end

local function resetStats()
  smoothed = nil
  peak = nil
  histLen = 0
  histPos = 0
  trendBuf = {}
end

local function pushTrend(dbm)
  -- the "table" library does not exist on B&W radios, so shift by hand
  if #trendBuf >= TREND_SAMPLES then
    for i = 1, TREND_SAMPLES - 1 do
      trendBuf[i] = trendBuf[i + 1]
    end
    trendBuf[TREND_SAMPLES] = dbm
  else
    trendBuf[#trendBuf + 1] = dbm
  end
end

local function trendText()
  if #trendBuf < TREND_SAMPLES then
    return "Start walking..."
  end
  local diff = trendBuf[#trendBuf] - trendBuf[1]
  if diff >= TREND_UP then
    return "++ GETTING CLOSER"
  elseif diff <= TREND_DOWN then
    return "-- TURN AROUND"
  end
  return "== No change"
end

-- Returns the strongest reading in dBm (negative number), or nil when the
-- receiver is not answering.
local function readDbm(src)
  local rssi = getRSSI()
  if not rssi or rssi == 0 then
    return nil
  end
  local best = nil
  for _, id in ipairs(src.ids) do
    local v = getValue(id)
    if type(v) == "number" and v ~= 0 then
      if v > 0 then
        v = -v
      end
      if best == nil or v > best then
        best = v
      end
    end
  end
  return best
end

local function toPercent(dbm)
  local pct = (dbm - DBM_MIN) * 100 / (DBM_MAX - DBM_MIN)
  if pct < 0 then
    return 0
  elseif pct > 100 then
    return 100
  end
  return pct
end

local function pushHistory(pct)
  histPos = histPos % (LCD_W - 2) + 1
  history[histPos] = pct
  if histLen < LCD_W - 2 then
    histLen = histLen + 1
  end
end

local function drawGraph(top, bottom)
  local height = bottom - top
  lcd.drawRectangle(0, top, LCD_W, height + 1)
  local width = LCD_W - 2
  for i = 0, histLen - 1 do
    -- i = 0 is the newest sample, drawn at the right edge
    local idx = (histPos - 1 - i) % width + 1
    local h = math.floor(history[idx] * (height - 2) / 100)
    if h > 0 then
      local x = LCD_W - 2 - i
      lcd.drawLine(x, bottom - 1, x, bottom - h, SOLID, FORCE)
    end
  end
end

-- ---------- MSP over CRSF: one request at a time ----------
local MSP_VTX_CONFIG = 88
local MSP_SET_VTX_CONFIG = 89
local ADDR_FC = 0xC8
local ADDR_RADIO = 0xEA
local FRAME_MSP_REQ = 0x7A
local FRAME_MSP_RESP = 0x7B
local FRAME_MSP_WRITE = 0x7C
local MSP_CHUNK = 8       -- MSP bytes per CRSF frame, status byte included
local MSP_TIMEOUT = 200   -- 10 ms units
local MSP_TRIES = 4

local req = nil           -- request in progress
local txSeq = 0
local rxBuf = nil         -- reply being assembled, nil when none
local rxSize = 0
local rxSeq = 0
local delayAt = nil       -- time to call delayFn
local delayFn = nil

-- plain arithmetic, so that no bit library is needed
local function xor(a, b)
  local res, bit = 0, 1
  while a > 0 or b > 0 do
    if a % 2 ~= b % 2 then
      res = res + bit
    end
    a = math.floor(a / 2)
    b = math.floor(b / 2)
    bit = bit * 2
  end
  return res
end

-- cb gets the reply bytes, or nil when there was no valid answer
local function mspRequest(cmd, payload, write, cb)
  local bytes = { #payload, cmd }
  local crc = xor(#payload, cmd)
  for i = 1, #payload do
    bytes[#bytes + 1] = payload[i]
    crc = xor(crc, payload[i])
  end
  bytes[#bytes + 1] = crc
  req = {
    cmd = cmd, bytes = bytes, pos = 1, tries = 1, sentAt = getTime(), cb = cb,
    frame = write and FRAME_MSP_WRITE or FRAME_MSP_REQ,
  }
  rxBuf = nil
end

local function mspFinish(reply)
  local cb = req.cb
  req = nil
  rxBuf = nil
  cb(reply)
end

local function mspSend()
  if req.pos > #req.bytes then
    return
  end
  local status = 0x20 + txSeq -- MSP v1
  if req.pos == 1 then
    status = status + 0x10 -- first chunk
  end
  local out = { ADDR_FC, ADDR_RADIO, status }
  for i = 0, MSP_CHUNK - 2 do
    out[#out + 1] = req.bytes[req.pos + i] or 0
  end
  if crossfireTelemetryPush(req.frame, out) then
    txSeq = (txSeq + 1) % 16
    req.pos = req.pos + MSP_CHUNK - 1
  end
end

local function mspReceive(data)
  local status = data[3]
  if not status then
    return
  end
  local seq = status % 16
  local first
  if math.floor(status / 16) % 2 == 1 then
    if data[5] ~= req.cmd then
      rxBuf = nil
      return
    end
    if status >= 128 then
      mspFinish(nil) -- the flight controller rejected the command
      return
    end
    rxBuf = {}
    rxSize = data[4]
    first = 6
  elseif rxBuf and seq == (rxSeq + 1) % 16 then
    first = 4
  else
    rxBuf = nil
    return
  end
  rxSeq = seq
  for i = first, #data do
    if #rxBuf < rxSize then
      rxBuf[#rxBuf + 1] = data[i]
    end
  end
  if #rxBuf >= rxSize then
    mspFinish(rxBuf)
  end
end

local function mspTick()
  local now = getTime()
  if delayAt and now >= delayAt then
    local fn = delayFn
    delayAt, delayFn = nil, nil
    fn()
  end
  if not req then
    return
  end
  mspSend()
  for _ = 1, 6 do
    local cmd, data = crossfireTelemetryPop()
    if not cmd then
      break
    end
    if cmd == FRAME_MSP_RESP and data[1] == ADDR_RADIO and data[2] == ADDR_FC then
      mspReceive(data)
      if not req then
        return
      end
    end
  end
  if now - req.sentAt > MSP_TIMEOUT then
    if req.tries >= MSP_TRIES then
      mspFinish(nil)
    else
      req.tries = req.tries + 1
      req.pos = 1
      req.sentAt = now
      rxBuf = nil
    end
  end
end

-- ---------- VTX ----------
-- "on", "busy", "pit", "low" (lowest power) or "unknown" (a command was sent
-- but not confirmed, so the VTX may be off)
local vtxState = "on"
local vtxOrig = nil -- settings to put back; kept until the restore is confirmed
local vtxMsg = nil
local vtxMsgUntil = 0
local leaving = false     -- RTN pressed, restoring the VTX first
local restoreFailed = false
local VTX_LABEL = { busy = "V...", pit = "VOFF", low = "VLOW", unknown = "V ??" }

local function vtxSet(state, msg)
  vtxState = state
  vtxMsg = msg
  vtxMsgUntil = getTime() + 800
  if state == "on" then
    vtxOrig = nil
  end
end

local function vtxWrite(power, pit, cb)
  local freq = vtxOrig.freq
  mspRequest(MSP_SET_VTX_CONFIG,
    { freq % 256, math.floor(freq / 256), power, pit }, true, cb)
end

-- The VTX needs a moment to obey: read back up to 4 times, 0.6 s apart.
-- cb(true) = confirmed, cb(false) = VTX did not obey, cb(nil) = no reply.
local function vtxConfirm(power, pit, cb, attempt)
  attempt = attempt or 1
  delayAt = getTime() + 60
  delayFn = function()
    mspRequest(MSP_VTX_CONFIG, {}, false, function(d)
      if d and d[4] == power and d[5] == pit then
        cb(true)
      elseif not d then
        cb(nil)
      elseif attempt < 4 then
        vtxConfirm(power, pit, cb, attempt + 1)
      else
        cb(false)
      end
    end)
  end
end

local function vtxLowPower()
  local power = vtxOrig.power > 1 and 1 or vtxOrig.power
  vtxWrite(power, 0, function(ok)
    if not ok then
      vtxSet("unknown", "No reply, VTX unknown")
      return
    end
    vtxConfirm(power, 0, function(done)
      if not done then
        vtxSet("unknown", "VTX not confirmed")
      elseif power == vtxOrig.power then
        vtxSet("on", "No pit, already min power")
      else
        vtxSet("low", "No pit mode: min power")
      end
    end)
  end)
end

local function vtxOff()
  vtxSet("busy", "Asking drone...")
  mspRequest(MSP_VTX_CONFIG, {}, false, function(d)
    if not d or #d < 7 then
      vtxSet("on", "No reply from Betaflight")
      return
    elseif d[1] == 0 or d[1] == 255 then
      vtxSet("on", "FC can't control VTX")
      return
    end
    local freq
    if d[2] > 0 and d[3] > 0 then
      freq = (d[2] - 1) * 8 + d[3] - 1 -- band/channel form
    else
      freq = d[6] + d[7] * 256 -- MHz
    end
    vtxOrig = { freq = freq, power = d[4], wasPit = d[5] == 1 }
    if vtxOrig.wasPit then
      vtxSet("pit", "VTX was already off")
      return
    end
    vtxWrite(d[4], 1, function(ok)
      if not ok then
        vtxSet("unknown", "No reply, VTX unknown")
        return
      end
      vtxConfirm(vtxOrig.power, 1, function(done)
        if done then
          vtxSet("pit", "VTX OFF (pit mode)")
        elseif done == false then
          vtxLowPower()
        else
          vtxSet("unknown", "VTX not confirmed")
        end
      end)
    end)
  end)
end

local function vtxOn()
  local power = vtxOrig.power
  vtxSet("busy", "Turning VTX on...")
  vtxWrite(power, 0, function(ok)
    if not ok then
      vtxSet("unknown", "No reply, VTX still off?")
      return
    end
    vtxConfirm(power, 0, function(done)
      if done then
        vtxSet("on", "VTX is back on")
      else
        vtxSet("unknown", "VTX still off?")
      end
    end)
  end)
end

local confirmUntil = 0 -- a second key press before this time skips the check

-- Betaflight normally ends the flight mode text with "*" while disarmed, but
-- not every firmware does, so this is only a hint: the user can override it.
-- Returns the flight mode text when the drone may be armed, else nil.
local function maybeArmed()
  local fm = getValue("FM")
  if not string or type(fm) ~= "string" or fm == "" then
    return nil
  elseif fm == "!FS!" or fm == "!ERR" or fm == "WAIT" then
    return nil -- failsafe, or states that only exist while disarmed
  elseif string.sub(fm, -1) == "*" then
    return nil
  end
  return fm
end

local function vtxToggle()
  if vtxState == "busy" then
    return
  elseif not crossfireTelemetryPush or not crossfireTelemetryPop then
    vtxSet("on", "Needs ELRS / Crossfire")
  elseif vtxState ~= "on" then
    vtxOn()
  else
    local fm = maybeArmed()
    if fm and getTime() >= confirmUntil then
      confirmUntil = getTime() + 500
      vtxSet("on", "Armed? " .. fm .. " ENTER=yes")
      return
    end
    confirmUntil = 0
    vtxOff()
  end
end

local function vtxNeedsRestore()
  return vtxState == "busy" or (vtxState ~= "on" and not vtxOrig.wasPit)
end

-- Returns true when the script may close.
local function leaveTick()
  if vtxState == "busy" then
    return false
  elseif not vtxNeedsRestore() then
    return true
  elseif leaving == "restoring" then
    leaving = false
    restoreFailed = true
    return false
  end
  leaving = "restoring"
  vtxOn()
  return false
end

local function drawLeaving()
  lcd.clear()
  if restoreFailed then
    lcd.drawText(2, 2, "VTX STILL OFF?", MIDSIZE)
    lcd.drawText(2, 20, "No confirmation from drone", SMLSIZE)
    lcd.drawText(2, 30, "Replug battery to reset it", SMLSIZE)
    lcd.drawText(2, 44, "ENTER = back to finder", SMLSIZE)
    lcd.drawText(2, 54, "RTN = exit anyway", SMLSIZE)
  else
    lcd.drawText(2, 16, "Turning VTX", MIDSIZE)
    lcd.drawText(2, 32, "back on...", MIDSIZE)
  end
end

local onVtxPage = false

local function isPageKey(event)
  return event ~= 0 and (event == EVT_VIRTUAL_NEXT_PAGE
    or event == EVT_VIRTUAL_PREV_PAGE)
end

local VTX_TITLE = {
  on = "VTX ON", busy = "WAIT...", pit = "VTX OFF", low = "LOW POWER",
  unknown = "NOT SURE",
}

local function drawVtxPage()
  lcd.clear()
  lcd.drawFilledRectangle(0, 0, LCD_W, 9)
  lcd.drawText(1, 1, "VTX", SMLSIZE + INVERS)
  lcd.drawText(2, 13, VTX_TITLE[vtxState], MIDSIZE)
  if vtxMsg then
    lcd.drawText(2, 30, vtxMsg, SMLSIZE)
  end
  if vtxState == "on" then
    lcd.drawText(2, 44, "ENTER = turn off", SMLSIZE)
  elseif vtxState ~= "busy" then
    lcd.drawText(2, 44, "ENTER = turn on", SMLSIZE)
  end
  lcd.drawText(2, 54, "PAGE = finder", SMLSIZE)
end

local function init()
  vtxSet("on", "PAGE = VTX page")
  lookupSensors()
end

local function run(event)
  mspTick()

  if restoreFailed then
    if event == EVT_VIRTUAL_EXIT then
      return 1
    elseif event == EVT_VIRTUAL_ENTER then
      restoreFailed = false
    end
    drawLeaving()
    return 0
  end
  if onVtxPage and event == EVT_VIRTUAL_EXIT then
    onVtxPage = false
    event = 0
  end
  if event == EVT_VIRTUAL_EXIT and not leaving then
    leaving = true
  end
  if leaving then
    if leaveTick() then
      return 1
    end
    drawLeaving()
    return 0
  end

  if isPageKey(event) then
    onVtxPage = not onVtxPage
    if onVtxPage and vtxState == "on" then
      vtxMsg = nil -- drop the start hint and old messages
    end
  elseif onVtxPage then
    if event == EVT_VIRTUAL_ENTER then
      vtxToggle()
    end
  elseif event == EVT_VIRTUAL_NEXT or event == EVT_VIRTUAL_PREV then
    srcIdx = srcIdx % #sources + 1
    resetStats()
  elseif event == EVT_VIRTUAL_ENTER then
    soundOn = not soundOn
  end

  local now = getTime()
  if now >= nextLookup then
    lookupSensors()
    nextLookup = now + 100
  end

  local src = sources[srcIdx]
  local dbm = readDbm(src)
  local pct = 0

  if dbm then
    if smoothed then
      smoothed = smoothed + (dbm - smoothed) * SMOOTH
    else
      smoothed = dbm
    end
    if peak == nil or smoothed > peak then
      peak = smoothed
    end
    pct = toPercent(smoothed)

    if soundOn and now >= nextBeep then
      -- weak signal: slow low beeps, strong signal: fast high beeps
      playTone(math.floor(400 + pct * 14), 40, 0, PLAY_NOW)
      nextBeep = now + math.floor(100 - pct * 0.94)
    end
  else
    smoothed = nil
    trendBuf = {}
  end

  if now >= nextSample then
    pushHistory(pct)
    if smoothed then
      pushTrend(smoothed)
    end
    nextSample = now + SAMPLE_TICKS
  end

  if onVtxPage then
    drawVtxPage()
    return 0
  end

  lcd.clear()
  lcd.drawFilledRectangle(0, 0, LCD_W, 9)
  lcd.drawText(1, 1, "FPV FINDER", SMLSIZE + INVERS)
  if VTX_LABEL[vtxState] then
    lcd.drawText(60, 1, VTX_LABEL[vtxState], SMLSIZE + INVERS)
  end
  lcd.drawText(LCD_W - 38, 1, src.name, SMLSIZE + INVERS)
  lcd.drawText(LCD_W - 20, 1, soundOn and "SND" or "---", SMLSIZE + INVERS)

  if #src.ids == 0 then
    lcd.drawText(2, 14, "No sensors found", 0)
    lcd.drawText(2, 26, "Model > Telemetry >", SMLSIZE)
    lcd.drawText(2, 34, "Discover new", SMLSIZE)
  elseif not smoothed then
    lcd.drawText(2, 12, "NO SIGNAL", MIDSIZE + BLINK)
    if peak then
      lcd.drawText(2, 29, "Max:", SMLSIZE)
      lcd.drawNumber(24, 29, math.floor(peak + 0.5), SMLSIZE)
    end
  else
    lcd.drawNumber(2, 11, math.floor(smoothed + 0.5), DBLSIZE)
    lcd.drawText(70, 11, "dBm", SMLSIZE)
    if src.lqId then
      lcd.drawText(92, 11, "LQ", SMLSIZE)
      lcd.drawNumber(105, 11, getValue(src.lqId), SMLSIZE)
    end
    lcd.drawText(70, 20, "Max:", SMLSIZE)
    lcd.drawNumber(92, 20, math.floor(peak + 0.5), SMLSIZE)
    lcd.drawGauge(0, 30, LCD_W, 8, math.floor(pct), 100)
  end
  if vtxMsg and now < vtxMsgUntil then
    lcd.drawText(2, 40, vtxMsg, SMLSIZE)
  elseif smoothed then
    lcd.drawText(2, 40, trendText(), SMLSIZE)
  end

  drawGraph(49, LCD_H - 1)
  return 0
end

return { init = init, run = run }
