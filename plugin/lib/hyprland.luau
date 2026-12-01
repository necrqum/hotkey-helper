--!nonstrict
-- Hyprland config parser.
-- Recursively follows `source =` directives, resolves $variables, and extracts
-- every bind (including bindd/binde/bindl/bindm and friends) into a plain table:
--   { keys, desc, command, dispatcher, flags, category, source }
--
-- All filesystem access goes through the injected `fs` adapter so this module
-- is testable without Noctalia:
--   fs.readFile(path)    -> contents | nil, err
--   fs.listDir(path)     -> { names } | nil, err
--   fs.expandPath(path)  -> absolute path (expands ~)

local M = {}

local MOD_NAMES = {
  SUPER = "Super",
  META = "Meta",
  HYPER = "Hyper",
  CTRL = "Ctrl",
  CONTROL = "Ctrl",
  ALT = "Alt",
  SHIFT = "Shift",
}

local KEY_NAMES = {
  RETURN = "Enter",
  ENTER = "Enter",
  ESCAPE = "Esc",
  SPACE = "Space",
  BACKSPACE = "Backspace",
  TAB = "Tab",
  CAPSLOCK = "Caps Lock",
  LEFT = "Left",
  RIGHT = "Right",
  UP = "Up",
  DOWN = "Down",
  HOME = "Home",
  END = "End",
  PAGEUP = "Page Up",
  PAGEDOWN = "Page Down",
  INSERT = "Insert",
  DELETE = "Delete",
  PRINT = "Print",
  SCROLLLOCK = "Scroll Lock",
  PAUSE = "Pause",
  SUPER_L = "Super L",
  SUPER_R = "Super R",
  XF86AUDIORAISEVOLUME = "Vol +",
  XF86AUDIOLOWERVOLUME = "Vol -",
  XF86AUDIOMUTE = "Mute",
  XF86AUDIOPLAY = "Play",
  XF86AUDIOSTOP = "Stop",
  XF86AUDIONEXT = "Next",
  XF86AUDIOPREV = "Prev",
  XF86AUDIOREW = "Rewind",
  XF86AUDIOFF = "Fast Forward",
  XF86AUDIOMICMUTE = "Mic Mute",
  XF86MONBRIGHTNESSUP = "Brightness +",
  XF86MONBRIGHTNESSDOWN = "Brightness -",
  XF86POWEROFF = "Power",
  XF86SLEEP = "Sleep",
  XF86CALCULATOR = "Calculator",
  XF86MAIL = "Mail",
  XF86SEARCH = "Search",
  XF86WWW = "WWW",
  XF86TOUCHPADTOGGLE = "Touchpad",
}

local MOUSE_NAMES = {
  ["272"] = "Mouse Left",
  ["273"] = "Mouse Right",
  ["274"] = "Mouse Middle",
  ["275"] = "Mouse Back",
  ["276"] = "Mouse Forward",
}

local FLAG_NAMES = {
  l = "locked",
  e = "repeat",
  n = "non-consuming",
  r = "release",
  m = "mouse",
  d = "described",
  c = "long-press",
}

local function trim(s)
  return (s:gsub("^%s*(.-)%s*$", "%1"))
end

local function substVars(text, vars)
  local names = {}
  for name in pairs(vars) do
    table.insert(names, name)
  end
  table.sort(names, function(a, b)
    return #a > #b
  end)
  for _, name in ipairs(names) do
    text = text:gsub("%$" .. name, vars[name])
  end
  return text
end

local function splitBindArgs(s)
  local parts = {}
  local cur = {}
  local inQuotes = false
  for i = 1, #s do
    local c = s:sub(i, i)
    if c == '"' then
      inQuotes = not inQuotes
      table.insert(cur, c)
    elseif c == "," and not inQuotes then
      table.insert(parts, trim(table.concat(cur)))
      cur = {}
    else
      table.insert(cur, c)
    end
  end
  table.insert(parts, trim(table.concat(cur)))
  return parts
end

local function describeFlags(flags)
  local out = {}
  for letter in flags:gmatch("%a") do
    local name = FLAG_NAMES[letter]
    if name then
      table.insert(out, name)
    end
  end
  return table.concat(out, ", ")
end

function M.prettyMod(mod)
  return MOD_NAMES[mod:upper()] or mod
end

function M.prettyKey(key)
  key = trim(key)
  local button = key:match("^mouse:(%d+)$")
  if button then
    return MOUSE_NAMES[button] or ("Mouse " .. button)
  end
  local up = key:upper()
  if #up == 1 then
    return up
  end
  if KEY_NAMES[up] then
    return KEY_NAMES[up]
  end
  if up:sub(1, 5) == "CODE:" then
    return key
  end
  return key
end

function M.categorize(dispatcher, command, key)
  local d = (dispatcher or ""):lower()
  local c = (command or ""):lower()
  local k = (key or ""):upper()
  if c:find("noctalia", 1, true) then
    return "Noctalia"
  end
  if d == "exec" or d == "execr" then
    if k:find("XF86AUDIO") or c:find("playerctl") or c:find("wpctl") or c:find("pamixer") then
      return "Media"
    end
    if k:find("BRIGHTNESS") or c:find("brightnessctl") or c:find("ddcutil") then
      return "Display"
    end
    if c:find("grim") or c:find("slurp") or c:find("screenshot") or c:find("wl%-copy") or c:find("hyprshot") then
      return "Screenshots"
    end
    return "Launch"
  end
  if d:find("workspace", 1, true) or d:find("special", 1, true) then
    return "Workspaces"
  end
  if d:find("layout", 1, true) or d:find("split", 1, true) or d:find("orientation", 1, true) then
    return "Layout"
  end
  if d:find("exit", 1, true) or d:find("lock", 1, true) or d:find("logout", 1, true) or d:find("forcerendererreload", 1, true) then
    return "Session"
  end
  if d:find("mouse", 1, true) then
    return "Mouse"
  end
  if d:find("move", 1, true)
    or d:find("resize", 1, true)
    or d:find("window", 1, true)
    or d:find("cycle", 1, true)
    or d:find("focus", 1, true)
    or d:find("swap", 1, true)
    or d:find("fullscreen", 1, true)
    or d:find("pin", 1, true)
    or d:find("kill", 1, true)
    or d:find("group", 1, true)
    or d:find("toggleswallow", 1, true) then
    return "Windows"
  end
  if d:find("switch", 1, true) or d:find("touchpad", 1, true) or d:find("disablebuiltin", 1, true) then
    return "Devices"
  end
  return "Other"
end

function M.parseBind(flags, rest, vars)
  rest = substVars(rest, vars)
  local parts = splitBindArgs(rest)
  if #parts < 3 then
    return nil
  end
  local modSpec = parts[1]
  local key = parts[2]
  local idx = 3
  local desc = nil
  if flags:find("d", 1, true) then
    desc = parts[idx]
    idx = idx + 1
  end
  local dispatcher = parts[idx] or ""
  local argParts = {}
  for i = idx + 1, #parts do
    table.insert(argParts, parts[i])
  end
  local arg = table.concat(argParts, ", ")
  local command = dispatcher
  if arg ~= "" then
    command = dispatcher .. " " .. arg
  end
  if key == "" then
    return nil
  end

  local mods = {}
  for m in modSpec:gsub("&", " "):gmatch("%S+") do
    table.insert(mods, M.prettyMod(m))
  end
  local keys = table.concat(mods, " + ")
  if keys ~= "" then
    keys = keys .. " + "
  end
  keys = keys .. M.prettyKey(key)

  if desc == nil or desc == "" then
    desc = command ~= "" and command or ("Hyprland " .. dispatcher)
  end

  return {
    keys = keys,
    desc = desc,
    command = command,
    dispatcher = dispatcher,
    flags = describeFlags(flags),
    category = M.categorize(dispatcher, command, key),
  }
end

local function globToPattern(s)
  local out = s:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0")
  out = out:gsub("%*", ".*")
  out = out:gsub("%?", ".")
  return "^" .. out .. "$"
end

local function resolveGlob(fs, pattern)
  local segments = {}
  for seg in pattern:gmatch("[^/]+") do
    table.insert(segments, seg)
  end
  local prefix = ""
  if pattern:sub(1, 1) == "/" then
    prefix = "/"
  end
  local dirs = { prefix }
  for _, seg in ipairs(segments) do
    local nextDirs = {}
    if seg:find("%*") or seg:find("%?") then
      local pat = globToPattern(seg)
      for _, dir in ipairs(dirs) do
        local names = fs.listDir(dir)
        if names then
          for _, name in ipairs(names) do
            if name:match(pat) then
              local joined = dir
              if joined ~= "/" then
                joined = joined .. (joined:sub(-1) == "/" and "" or "/")
              end
              table.insert(nextDirs, joined .. name)
            end
          end
        end
      end
    else
      for _, dir in ipairs(dirs) do
        table.insert(nextDirs, dir .. (dir:sub(-1) == "/" and "" or "/") .. seg)
      end
    end
    dirs = nextDirs
  end
  return dirs
end

function M.parse(rootPath, fs)
  local vars = {}
  local out = {}
  local visited = {}

  local function process(path)
    local full = fs.expandPath(path)
    if visited[full] then
      return
    end
    visited[full] = true
    local content = fs.readFile(full)
    if not content then
      return
    end
    local dir = full:match("^(.*)/") or "."
    for rawline in content:gmatch("[^\r\n]+") do
      local line = rawline
      local hash = line:find("#", 1, true)
      if hash then
        line = line:sub(1, hash - 1)
      end
      line = trim(line)
      if line ~= "" then
        local flags, rest = line:match("^bind([%a]*)%s*=%s*(.+)$")
        if flags then
          local binding = M.parseBind(flags, rest, vars)
          if binding then
            binding.source = full:match("[^/]+$")
            table.insert(out, binding)
          end
        else
          local src = line:match("^source%s*=%s*(.+)$")
          if src then
            src = substVars(src, vars)
            if src:sub(1, 1) == "~" then
              src = fs.expandPath(src)
            end
            if src:sub(1, 1) ~= "/" then
              src = dir .. "/" .. src
            end
            if src:find("%*") or src:find("%?") then
              for _, match in ipairs(resolveGlob(fs, src)) do
                process(match)
              end
            else
              process(src)
            end
          else
            local name, value = line:match("^%$?([%w_]+)%s*=%s*(.+)$")
            if name then
              vars[name] = substVars(value, vars)
            end
          end
        end
      end
    end
  end

  process(rootPath)
  return out
end

return M
