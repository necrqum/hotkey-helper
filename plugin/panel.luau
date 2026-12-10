--!nonstrict
-- Hotkey Helper panel: a searchable, fuzzy-filtered cheat sheet of every
-- hotkey found in your Hyprland and Lua config files. Every color is a
-- Noctalia palette role, so the panel follows your wallpaper-derived,
-- day/night-switching theme automatically.
--
-- Noctalia gives every Luau callback a small CPU budget (~25 ms), so the
-- config scan is chunked: each update() tick feeds a few dozen lines to the
-- parsers and ticks run faster (30 ms) while a scan is in progress. Results
-- swap in when the scan finishes, so an already-filled list never flashes.

local hyprland = require("./lib/hyprland.luau")
local luaconf = require("./lib/luaconf.luau")

local fs = {
  expandPath = function(p)
    return noctalia.expandPath(p)
  end,
  readFile = function(p)
    return noctalia.readFile(p)
  end,
  listDir = function(p)
    return noctalia.listDir(p)
  end,
  fileExists = function(p)
    return noctalia.fileExists(p)
  end,
}

local CAT_ORDER = {
  "Launch",
  "Windows",
  "Workspaces",
  "Layout",
  "Media",
  "Display",
  "Screenshots",
  "Session",
  "Devices",
  "Noctalia",
  "Other",
}

local SCAN_CHUNK = 40
local PAGE_STEP = 12
local SCAN_INTERVAL = 30
local IDLE_INTERVAL = 1000
local REPEAT_TICK = 20
local REPEAT_START_VEL = 8
local REPEAT_ACCEL = 50
local REPEAT_MAX_VEL = 75
local REPEAT_MAX_DT = 0.05

local bindings = {}
local filtered = {}
local scanError = nil
local query = ""
local selected = 1
local category = "All"
local catOptions = { "All" }
local flashUntil = nil
local flashText = nil
local openCount = 0
local checkedPaths = {}
local scanState = nil
local panelOpen = false
local rowCache = {}
local repeatDir = nil
local repeatDelta = 0
local repeatVel = 0
local repeatAccum = 0
local repeatLast = 0
local repeatEma = 0
local repeatFrameEma = 0
local repeatUseFrame = false

local function catRank(name)
  for i, candidate in ipairs(CAT_ORDER) do
    if candidate == name then
      return i
    end
  end
  return #CAT_ORDER + 1
end

local function sortBindings(a, b)
  local ra = catRank(a.category)
  local rb = catRank(b.category)
  if ra ~= rb then
    return ra < rb
  end
  -- Categories outside CAT_ORDER (dynamic `---- SECTION ----` headers from
  -- binds.lua) share a rank: group them by name, alphabetically.
  if (a.category or "") ~= (b.category or "") then
    return (a.category or "") < (b.category or "")
  end
  if (a.desc or "") ~= (b.desc or "") then
    return (a.desc or "") < (b.desc or "")
  end
  return (a.keys or "") < (b.keys or "")
end

local function applyFilter()
  local result = {}
  if query == "" then
    for i, b in ipairs(bindings) do
      if category == "All" or b.category == category then
        table.insert(result, i)
      end
    end
  else
    local scored = {}
    for i, b in ipairs(bindings) do
      if category == "All" or b.category == category then
        local haystack = table.concat({
          b.desc or "",
          b.keys or "",
          b.command or "",
          b.category or "",
        }, " ")
        local score = noctalia.fuzzyScore(query, haystack)
        if score then
          table.insert(scored, { index = i, score = score })
        end
      end
    end
    table.sort(scored, function(x, y)
      return x.score > y.score
    end)
    for _, entry in ipairs(scored) do
      table.insert(result, entry.index)
    end
  end

  local changed = #result ~= #filtered
  if not changed then
    for i = 1, #result do
      if result[i] ~= filtered[i] then
        changed = true
        break
      end
    end
  end
  if changed then
    filtered = result
    rowCache = {}
  end
  if #filtered == 0 then
    selected = 0
  elseif selected < 1 or selected > #filtered then
    selected = 1
  end
end

local function budgetAbort(err)
  return tostring(err):find("CPU budget", 1, true) ~= nil
end

local function beginHlFile(state, text)
  state.lines = {}
  for rawline in text:gmatch("[^\r\n]+") do
    table.insert(state.lines, rawline)
  end
  state.ln = 1
  state.scanner = luaconf.hlScanner(state.target)
end

local function startScan()
  if scanState ~= nil then
    return
  end
  scanState = {
    target = {},
    tasks = {},
    ti = 1,
    lines = nil,
    ln = 0,
    scanner = nil,
    checked = {},
    error = nil,
  }
  rowCache = {}

  table.insert(scanState.tasks, { kind = "hypr", path = "~/.config/hypr/hyprland.conf" })
  for _, candidate in ipairs(luaconf.CANDIDATES) do
    table.insert(scanState.tasks, { kind = "lua", app = candidate.app, path = candidate.path })
  end
  local extras = noctalia.getConfig("extra_sources") or {}
  for _, path in ipairs(extras) do
    if type(path) == "string" and path ~= "" then
      if path:match("%.lua[wu]?$") then
        table.insert(scanState.tasks, { kind = "luatext", path = path })
      else
        table.insert(scanState.tasks, { kind = "hypr", path = path })
      end
    end
  end

  pcall(noctalia.setUpdateInterval, SCAN_INTERVAL)
end

local function scanTick()
  if scanState == nil then
    return
  end

  while scanState.ti <= #scanState.tasks and scanState.scanner == nil do
    local task = scanState.tasks[scanState.ti]
    local advanced = false
    local yield = false

    if task.kind == "hypr" then
      local full = fs.expandPath(task.path)
      if noctalia.fileExists(full) then
        table.insert(scanState.checked, task.path)
        local ok, result = pcall(hyprland.parse, task.path, fs)
        if ok and result then
          for _, b in ipairs(result) do
            table.insert(scanState.target, b)
          end
        elseif not ok and not budgetAbort(result) then
          scanState.error = tostring(result)
        end
        yield = true
      else
        table.insert(scanState.checked, task.path .. " (missing)")
      end
      advanced = true
    elseif task.kind == "luatext" then
      local full = fs.expandPath(task.path)
      if not noctalia.fileExists(full) then
        table.insert(scanState.checked, task.path .. " (missing)")
        advanced = true
      else
        table.insert(scanState.checked, task.path)
        local text = fs.readFile(full)
        if text and text:find("hl%.bind") then
          beginHlFile(scanState, text)
        else
          if text then
            local ok = pcall(luaconf.parseText, text, scanState.target)
            if not ok then
              scanState.error = "Failed to parse " .. task.path
            end
          end
          advanced = true
          yield = true
        end
      end
    else
      local full = fs.expandPath(task.path)
      if not noctalia.fileExists(full) then
        table.insert(scanState.checked, task.path .. " (missing)")
        advanced = true
      else
        table.insert(scanState.checked, task.path)
        local text = fs.readFile(full)
        if not text then
          advanced = true
        elseif task.app == "hl" then
          beginHlFile(scanState, text)
        else
          pcall(luaconf.scanApp, task.app, text, scanState.target)
          advanced = true
          yield = true
        end
      end
    end

    if advanced then
      scanState.ti = scanState.ti + 1
    end
    if yield then
      break
    end
  end

  if scanState.scanner ~= nil then
    local fed = 0
    while fed < SCAN_CHUNK and scanState.ln <= #scanState.lines do
      local ok, err = pcall(scanState.scanner.feedLine, scanState.lines[scanState.ln])
      if ok or not budgetAbort(err) then
        scanState.ln = scanState.ln + 1
      end
      fed = fed + 1
    end
    if scanState.ln > #scanState.lines then
      scanState.scanner = nil
      scanState.lines = nil
      scanState.ti = scanState.ti + 1
    end
  end

  if scanState ~= nil and scanState.ti > #scanState.tasks then
    bindings = scanState.target
    checkedPaths = scanState.checked
    scanError = scanState.error
    scanState = nil
    table.sort(bindings, sortBindings)
    if repeatDir == nil then
      pcall(noctalia.setUpdateInterval, IDLE_INTERVAL)
    end
    applyFilter()
    render()
  end
end

local function switchCategory(delta)
  local n = #catOptions
  if n < 2 then
    return
  end
  local idx = 1
  for i, c in ipairs(catOptions) do
    if c == category then
      idx = i
      break
    end
  end
  idx = idx + delta
  if idx < 1 then
    idx = n
  elseif idx > n then
    idx = 1
  end
  category = catOptions[idx]
  selected = 1
  render()
end

local function moveSelection(delta)
  if #filtered == 0 then
    return
  end
  local target = selected + delta
  if target < 1 then
    target = 1
  elseif target > #filtered then
    target = #filtered
  end
  if target ~= selected then
    selected = target
    render()
  end
end

local function beginRepeat(delta)
  if #filtered == 0 then
    return
  end
  repeatDir = delta > 0 and "down" or "up"
  repeatDelta = delta
  repeatVel = REPEAT_START_VEL / math.abs(delta)
  repeatAccum = 0
  repeatFrameEma = 0
  repeatEma = REPEAT_TICK / 1000
  repeatLast = noctalia.nowMs()
  -- Frame ticks (API 18) fire once per rendered frame and carry the exact
  -- frame delta — fast and regular enough that one row per step reads as
  -- real scrolling. The update()-timer path stays as the fallback for hosts
  -- without frame tick support.
  repeatUseFrame = panel.setNeedsFrameTick ~= nil
  if repeatUseFrame then
    pcall(panel.setNeedsFrameTick, true)
  else
    pcall(noctalia.setUpdateInterval, REPEAT_TICK)
  end
end

local function stepRepeat(deltaMs)
  local dt
  if deltaMs ~= nil and deltaMs > 0 then
    dt = deltaMs / 1000
  else
    local now = noctalia.nowMs()
    dt = (now - repeatLast) / 1000
    repeatLast = now
  end
  if dt <= 0 then
    return
  end
  if dt > REPEAT_MAX_DT then
    dt = REPEAT_MAX_DT
  end
  local absDelta = math.abs(repeatDelta)
  repeatFrameEma = repeatFrameEma > 0 and repeatFrameEma + (dt - repeatFrameEma) * 0.1 or dt
  local stepMax = math.min(REPEAT_MAX_VEL / absDelta, 0.95 / math.max(repeatFrameEma, 0.001))
  repeatVel = math.min(stepMax, repeatVel + (REPEAT_ACCEL / absDelta) * dt)
  repeatAccum = repeatAccum + repeatVel * dt
  if repeatAccum >= 1 then
    local steps = math.floor(repeatAccum)
    repeatAccum = repeatAccum - steps
    moveSelection(repeatDelta * steps)
  end
end

function onFrameTick(deltaMs)
  if repeatDir == nil or not repeatUseFrame then
    return
  end
  pcall(stepRepeat, tonumber(deltaMs))
end

local function stopRepeat()
  if repeatDir == nil then
    return
  end
  repeatDir = nil
  if repeatUseFrame and panel.setNeedsFrameTick ~= nil then
    pcall(panel.setNeedsFrameTick, false)
  end
  if scanState ~= nil then
    pcall(noctalia.setUpdateInterval, SCAN_INTERVAL)
  else
    pcall(noctalia.setUpdateInterval, IDLE_INTERVAL)
  end
end

function render()
  applyFilter()

  local categoryValid = category == "All"
  if not categoryValid then
    for _, b in ipairs(bindings) do
      if (b.category or "Other") == category then
        categoryValid = true
        break
      end
    end
  end
  if not categoryValid then
    category = "All"
    applyFilter()
  end

  local categories = {}
  local seen = {}
  for _, b in ipairs(bindings) do
    local c = b.category or "Other"
    if not seen[c] then
      seen[c] = true
      table.insert(categories, c)
    end
  end
  table.sort(categories, function(a, b)
    local ra = catRank(a)
    local rb = catRank(b)
    if ra ~= rb then
      return ra < rb
    end
    return a < b
  end)
  catOptions = { "All" }
  for _, c in ipairs(categories) do
    table.insert(catOptions, c)
  end
  local catIndex = 1
  for i, c in ipairs(catOptions) do
    if c == category then
      catIndex = i
      break
    end
  end

  -- ui.select is 0-based: both selectedIndex and the onChange index count
  -- from 0 (see the official example panel).

  local rows = {}
  for n, bindingIndex in ipairs(filtered) do
    table.insert(rows, buildRow(bindings[bindingIndex], n, n == selected))
  end

  local emptyText = ""
  if scanState ~= nil then
    emptyText = "Scanning config files…"
  elseif scanError then
    emptyText = "Could not read your config: " .. scanError
  elseif #bindings == 0 then
    emptyText = "No hotkeys found — checked: " .. table.concat(checkedPaths, ", ")
  elseif #filtered == 0 then
    emptyText = "No matches for \"" .. query .. "\""
  end
  local body
  if #rows > 0 then
    body = ui.scroll({
      flexGrow = 1,
      gap = 2,
      revealKey = "hk-" .. selected,
    }, rows)
  else
    body = ui.column({
      gap = 8,
      padding = 24,
      align = "center",
      justify = "center",
      flexGrow = 1,
    }, {
      ui.glyph({ name = "keyboard-off", size = 28, color = "on_surface/0.3" }),
      ui.label({ text = emptyText, fontSize = 12, color = "on_surface/0.5" }),
    })
  end

  -- flexGrow = 1 on the root is what makes the ui.scroll body overflow and
  -- actually scroll; without it the root shrink-wraps to its content.
  panel.render(ui.column({ gap = 12, padding = 16, flexGrow = 1 }, {
    ui.row({ gap = 10, align = "center" }, {
      ui.glyph({ name = "keyboard", size = 20, color = "primary" }),
      ui.label({ text = "Hotkeys", fontSize = 17, fontWeight = "semibold", flexGrow = 1 }),
      ui.button({
        glyph = "refresh",
        glyphSize = 14,
        variant = "ghost",
        tooltip = "Rescan config files",
        onClick = "onRefresh",
      }),
      ui.button({
        glyph = "x",
        glyphSize = 14,
        variant = "ghost",
        tooltip = "Close (Esc)",
        onClick = "onCloseClicked",
      }),
    }),
    ui.row({ gap = 10, align = "center" }, {
      ui.input({
        key = "search-" .. openCount,
        value = query,
        placeholder = "Search hotkeys…",
        flexGrow = 1,
        controlSize = "md",
        focus = true,
        onChange = function(text)
          stopRepeat()
          query = text
          selected = 1
          render()
        end,
        onSubmit = function()
          copySelected()
        end,
      }),
      ui.select({
        options = catOptions,
        selectedIndex = catIndex - 1,
        controlSize = "md",
        width = 170,
        onChange = function(index, text)
          local nextCategory = nil
          for _, option in ipairs(catOptions) do
            if option == text then
              nextCategory = option
              break
            end
          end
          if nextCategory == nil then
            local idx = tonumber(index)
            nextCategory = idx and catOptions[idx + 1] or category
          end
          category = nextCategory
          selected = 1
          render()
        end,
      }),
    }),
    body,
    ui.row({ gap = 8, align = "center" }, {
      ui.label({
        text = flashText or "Click a row to copy  ·  ↑↓ select  ·  PgUp/PgDn page  ·  ↵ copy  ·  Esc close",
        fontSize = 11,
        color = "on_surface/0.4",
        flexGrow = 1,
        maxLines = 1,
      }),
      ui.label({
        text = #filtered .. " / " .. #bindings,
        fontSize = 11,
        color = "on_surface/0.4",
      }),
    }),
  }))
end

local function flash(text)
  flashText = text
  flashUntil = noctalia.nowMs() + 1400
  render()
end

function copyBinding(n)
  local b = bindings[filtered[n]]
  if not b then
    return
  end
  local text = b.command ~= "" and b.command or b.keys
  noctalia.copyToClipboard(text, "text/plain")
  flash("Copied: " .. text)
end

function copySelected()
  if selected >= 1 then
    copyBinding(selected)
  end
end

function onRefresh()
  startScan()
  render()
end

function onCloseClicked()
  panel.close()
end

-- Rows are immutable node tables, and rebuilding all of them on every hover
-- move eats a large slice of the callback's CPU budget. Cache them by
-- position + selection + content; the cache is dropped whenever the list
-- underneath changes.
function buildRow(b, n, isSelected)
  local cacheKey = tostring(n) .. "|" .. (isSelected and "s" or "n")
    .. "|" .. (b.keys or "") .. "|" .. (b.desc or "") .. "|" .. (b.category or "")
  local cached = rowCache[cacheKey]
  if cached ~= nil then
    return cached
  end
  -- The row title is the bind's description: for hl.bind lines with a
  -- trailing `-- Title` comment that comment wins (see lib/luaconf.luau).
  local title = b.desc ~= "" and b.desc or "(no description)"
  local category = b.category or "Other"
  local meta = b.command or ""
  local node = ui.row({
    key = "hk-" .. n,
    gap = 12,
    align = "center",
    paddingH = 12,
    paddingV = 9,
    radius = 10,
    fill = isSelected and "primary/0.16" or nil,
    onClick = function()
      copyBinding(n)
    end,
    onHover = "onRowHover",
    tooltip = b.command ~= "" and b.command or b.keys,
  }, {
    ui.column({ gap = 2, flexGrow = 1 }, {
      ui.row({ gap = 8, align = "center" }, {
        ui.label({
          text = title,
          fontSize = 13,
          fontWeight = isSelected and "semibold" or "normal",
          maxLines = 1,
          flexGrow = 1,
        }),
        ui.row({
          align = "center",
          fill = "surface_container_high",
          radius = 8,
          paddingH = 8,
          paddingV = 3,
        }, {
          ui.label({
            text = category,
            fontSize = 10,
            color = "on_surface/0.6",
          }),
        }),
      }),
      ui.label({
        text = meta,
        fontSize = 11,
        color = "on_surface/0.45",
        maxLines = 1,
      }),
    }),
    ui.row({
      gap = 6,
      align = "center",
      fill = "surface_container_high",
      radius = 8,
      paddingH = 10,
      paddingV = 5,
    }, {
      ui.label({
        text = b.keys,
        fontSize = 12,
        fontWeight = "medium",
        color = "primary",
      }),
    }),
  })
  rowCache[cacheKey] = node
  return node
end

-- Hover moves the selection highlight; Up/Down share the same `selected`
-- state, so keyboard and pointer stay in sync.
function onRowHover(state, key)
  if state ~= "true" or not panelOpen then
    return
  end
  local n = tonumber(tostring(key):match("^hk%-(%d+)$"))
  if n ~= nil and n ~= selected and filtered[n] ~= nil then
    selected = n
    render()
  end
end

function update()
  if scanState ~= nil then
    scanTick()
    if panelOpen then
      render()
    end
  end
  -- Timer fallback for hosts without frame tick support: the same velocity
  -- model, paced by update() ticks. The dt EMA caps it at one row per tick
  -- so a slow host timer slows the scroll instead of turning it into jumps.
  if repeatDir ~= nil and not repeatUseFrame then
    local now = noctalia.nowMs()
    local dt = (now - repeatLast) / 1000
    if dt > 0 then
      local absDelta = math.abs(repeatDelta)
      repeatEma = repeatEma + (dt - repeatEma) * 0.2
      local stepAccel = REPEAT_ACCEL / absDelta
      local stepMax = math.min(REPEAT_MAX_VEL / absDelta, 0.9 / math.max(repeatEma, 0.001))
      repeatVel = math.min(stepMax, repeatVel + stepAccel * dt)
      repeatAccum = math.min(repeatAccum + repeatVel * dt, 1.5)
      local steps = math.floor(repeatAccum)
      if steps >= 1 then
        repeatAccum = repeatAccum - steps
        moveSelection(repeatDelta * steps)
      end
      repeatLast = now
    end
    pcall(noctalia.setUpdateInterval, REPEAT_TICK)
  end
  if flashUntil ~= nil and noctalia.nowMs() > flashUntil then
    flashUntil = nil
    flashText = nil
    render()
  end
end

function onOpen()
  openCount = openCount + 1
  panelOpen = true
  startScan()
  pcall(scanTick)
  query = ""
  selected = 1
  category = "All"
  flashText = nil
  flashUntil = nil
  pcall(panel.setWantsSecondTicks, true)
  render()
end

function onClose()
  panelOpen = false
  stopRepeat()
  flashUntil = nil
  flashText = nil
end

function onKey(chord, pressed)
  local raw = tostring(chord)
  local c = raw:lower()
  local isPress = (pressed == true or tostring(pressed) == "true")
  if noctalia.getConfig("debug_keys") == true then
    flash("key: " .. raw .. " · pressed=" .. tostring(pressed))
  end
  if isPress then
    if c == "escape" then
      stopRepeat()
      panel.close()
    elseif c == "down" then
      moveSelection(1)
      beginRepeat(1)
    elseif c == "up" then
      moveSelection(-1)
      beginRepeat(-1)
    elseif c == "page_down" or c == "pagedown" then
      moveSelection(PAGE_STEP)
      beginRepeat(PAGE_STEP)
    elseif c == "page_up" or c == "pageup" then
      moveSelection(-PAGE_STEP)
      beginRepeat(-PAGE_STEP)
    elseif c == "home" then
      stopRepeat()
      if #filtered > 0 and selected ~= 1 then
        selected = 1
        render()
      end
    elseif c == "end" then
      stopRepeat()
      if #filtered > 0 and selected ~= #filtered then
        selected = #filtered
        render()
      end
    elseif c == "return" or c == "enter" then
      stopRepeat()
      copySelected()
    elseif c == "right" then
      stopRepeat()
      switchCategory(1)
    elseif c == "left" then
      stopRepeat()
      switchCategory(-1)
    end
  else
    if c == "down" or c == "page_down" or c == "pagedown" then
      if repeatDir == "down" then
        stopRepeat()
      end
    elseif c == "up" or c == "page_up" or c == "pageup" then
      if repeatDir == "up" then
        stopRepeat()
      end
    end
  end
end

function onIpc(event)
  if event == "refresh" then
    startScan()
    render()
  end
end

function onConfigChanged()
  startScan()
  render()
end
