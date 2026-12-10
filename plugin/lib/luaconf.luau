--!nonstrict
-- Best-effort hotkey extraction from common Lua config files:
-- WezTerm, Neovim (vim.keymap.set / nvim_set_keymap / map) and Awesome.
-- Purely heuristic, line-scoped with small look-ahead windows for descriptions.
--
-- Same `fs` adapter contract as lib/hyprland.luau, plus:
--   fs.fileExists(path) -> boolean

local M = {}

local MOD_MAP = {
  CTRL = "Ctrl",
  CONTROL = "Ctrl",
  SHIFT = "Shift",
  ALT = "Alt",
  SUPER = "Super",
  CMD = "Super",
  WIN = "Super",
  META = "Meta",
  LEADER = "Leader",
  MODKEY = "Super",
  MOD1 = "Alt",
  MOD4 = "Super",
}

local VIM_KEY_MAP = {
  CR = "Enter",
  ENTER = "Enter",
  RETURN = "Enter",
  ESC = "Esc",
  ESCAPE = "Esc",
  TAB = "Tab",
  SPACE = "Space",
  BS = "Backspace",
  LEADER = "Leader",
  LEADERLEADER = "Leader Leader",
}

local function trim(s)
  return (s:gsub("^%s*(.-)%s*$", "%1"))
end

local function prettyMod(m)
  return MOD_MAP[m:upper()] or (m:sub(1, 1):upper() .. m:sub(2))
end

local function prettyMods(spec, separator)
  separator = separator or "|"
  local out = {}
  for m in spec:gmatch("[^" .. separator .. "%s]+") do
    table.insert(out, prettyMod(m))
  end
  return table.concat(out, " + ")
end

local function prettyVimKey(k)
  local rest = k:match("^<[lL][eE][aA][dD][eE][rR]>(.+)$")
  if rest then
    return "Leader + " .. prettyVimKey(rest)
  end
  local inner = k:match("^<(.+)>$")
  if inner then
    local up = inner:upper()
    if VIM_KEY_MAP[up] then
      return VIM_KEY_MAP[up]
    end
    if up:sub(1, 5) == "PLUG(" then
      return inner
    end
    return prettyMod(inner)
  end
  return k
end

local function findAhead(text, from, pattern, window, stopPatterns)
  local chunk = text:sub(from, from + window)
  if stopPatterns then
    local cut = nil
    for _, stopPattern in ipairs(stopPatterns) do
      local p = chunk:find(stopPattern)
      if p and (cut == nil or p < cut) then
        cut = p
      end
    end
    if cut then
      chunk = chunk:sub(1, cut - 1)
    end
  end
  return chunk:match(pattern)
end

local function addBinding(bindings, t)
  if t.keys and t.keys ~= "" then
    t.category = t.category or t.source
    table.insert(bindings, t)
  end
end

function M.scanWezTerm(text, bindings)
  local pos = 1
  while true do
    local s, e, key, mods = text:find('key%s*=%s*"([^"]*)"%s*,%s*mods%s*=%s*"([^"]*)"', pos)
    if not s then
      break
    end
    pos = e + 1
    local keys = prettyMods(mods, "|")
    if keys ~= "" then
      keys = keys .. " + "
    end
    keys = keys .. key
    local action = findAhead(text, e, 'action%s*=%s*([^,%n]+)', 160, { 'key%s*=' })
    local desc = action and ("WezTerm: " .. trim(action:gsub('[%s%,]+$', ""))) or "WezTerm keybind"
    addBinding(bindings, {
      keys = keys,
      desc = desc,
      command = "",
      source = "WezTerm",
    })
  end
end

local function addVimBinding(bindings, mode, lhs, desc)
  local keys = prettyVimKey(lhs)
  if keys == "" then
    return
  end
  local modeNames = { n = "normal", i = "insert", v = "visual", x = "visual", c = "command", t = "terminal", o = "operator", s = "select" }
  local modeName = modeNames[mode] or mode
  addBinding(bindings, {
    keys = keys,
    desc = desc ~= nil and desc .. (" (%s mode)"):format(modeName) or ("Neovim, " .. modeName .. " mode"),
    command = "",
    source = "Neovim",
  })
end

function M.scanNvim(text, bindings)
  local function scanOne(pattern)
    local pos = 1
    while true do
      local s, e, mode, lhs = text:find(pattern, pos)
      if not s then
        break
      end
      pos = e + 1
      local desc = findAhead(text, e, 'desc%s*=%s*"([^"]*)"', 220, { 'vim%.keymap%.set', 'vim%.api%.nvim_set_keymap', '%f[%w]map%s*%(' })
      if mode:sub(1, 1) == "{" then
        for m in mode:gmatch('"([^"]*)"') do
          addVimBinding(bindings, m, lhs, desc)
        end
      else
        addVimBinding(bindings, mode, lhs, desc)
      end
    end
  end
  scanOne('vim%.keymap%.set%s*%(%s*"(.-)"%s*,%s*"(.-)"')
  scanOne('vim%.keymap%.set%s*%(%s*({[^}]-})%s*,%s*"(.-)"')
  scanOne('vim%.api%.nvim_set_keymap%s*%(%s*"(.-)"%s*,%s*"(.-)"')
  scanOne('%f[%w]map%s*%(%s*"(.-)"%s*,%s*"(.-)"')
end

local function awesomeMods(modstr)
  local out = {}
  for m in modstr:gmatch("[%w_]+") do
    table.insert(out, prettyMod(m))
  end
  return table.concat(out, " + ")
end

function M.scanAwesome(text, bindings)
  local pos = 1
  while true do
    local s, e, modstr, key = text:find('awful%.key%s*%(%s*{([^}]-)}%s*,%s*"(.-)"', pos)
    if not s then
      break
    end
    pos = e + 1
    local desc = findAhead(text, e, 'description%s*=%s*"([^"]*)"', 300, { 'awful%.key' })
    local group = findAhead(text, e, 'group%s*=%s*"([^"]*)"', 300, { 'awful%.key' })
    local keys = awesomeMods(modstr)
    if keys ~= "" then
      keys = keys .. " + "
    end
    keys = keys .. prettyMod(key)
    addBinding(bindings, {
      keys = keys,
      desc = desc or "Awesome keybind",
      command = "",
      category = group or "Awesome",
      source = "Awesome",
    })
  end
end

local function prettifyTitle(s)
  return (s:lower():gsub("(%a)([%a']*)", function(a, b)
    return a:upper() .. b
  end))
end

local HL_KEY_ALIASES = {
  mouse_up = "Mouse Up",
  mouse_down = "Mouse Down",
  mouse_left = "Mouse Left",
  mouse_right = "Mouse Right",
}

local function stripQuotes(p)
  if #p >= 2 then
    local q = p:sub(1, 1)
    if (q == '"' or q == "'") and p:sub(-1) == q then
      return p:sub(2, -2)
    end
  end
  return nil
end

local function splitConcat(s)
  local parts = {}
  local cur = {}
  local depth = 0
  local q = nil
  local i = 1
  while i <= #s do
    local c = s:sub(i, i)
    if q then
      table.insert(cur, c)
      if c == q then
        q = nil
      end
      i = i + 1
    elseif c == '"' or c == "'" then
      q = c
      table.insert(cur, c)
      i = i + 1
    elseif c == "(" or c == "{" or c == "[" then
      depth = depth + 1
      table.insert(cur, c)
      i = i + 1
    elseif c == ")" or c == "}" or c == "]" then
      depth = depth - 1
      table.insert(cur, c)
      i = i + 1
    elseif depth == 0 and c == "." and s:sub(i + 1, i + 1) == "." then
      table.insert(parts, trim(table.concat(cur)))
      cur = {}
      i = i + 2
    else
      table.insert(cur, c)
      i = i + 1
    end
  end
  table.insert(parts, trim(table.concat(cur)))
  return parts
end

local function substituteVars(expr, vars)
  return (expr:gsub("%f[%w_][%w_]+", function(word)
    local v = vars[word]
    if v then
      return '"' .. v .. '"'
    end
    return nil
  end))
end

local function resolveExpr(expr, vars)
  local substituted = substituteVars(expr, vars)
  local out = ""
  for _, piece in ipairs(splitConcat(substituted)) do
    if piece ~= "" then
      local literal = stripQuotes(piece)
      out = out .. (literal ~= nil and literal or piece)
    end
  end
  return out
end

local function splitTopLevel(s)
  local parts = {}
  local cur = {}
  local depth = 0
  local q = nil
  for i = 1, #s do
    local c = s:sub(i, i)
    if q then
      table.insert(cur, c)
      if c == q then
        q = nil
      end
    elseif c == '"' or c == "'" then
      q = c
      table.insert(cur, c)
    elseif c == "(" or c == "{" or c == "[" then
      depth = depth + 1
      table.insert(cur, c)
    elseif c == ")" or c == "}" or c == "]" then
      depth = depth - 1
      table.insert(cur, c)
    elseif c == "," and depth == 0 then
      table.insert(parts, trim(table.concat(cur)))
      cur = {}
    else
      table.insert(cur, c)
    end
  end
  table.insert(parts, trim(table.concat(cur)))
  return parts
end

local function extractCallArgs(s)
  local open = s:find("(", 1, true)
  if not open then
    return nil
  end
  local depth = 0
  local q = nil
  for i = open, #s do
    local c = s:sub(i, i)
    if q then
      if c == q then
        q = nil
      end
    elseif c == '"' or c == "'" then
      q = c
    elseif c == "(" then
      depth = depth + 1
    elseif c == ")" then
      depth = depth - 1
      if depth == 0 then
        return s:sub(open + 1, i - 1)
      end
    end
  end
  return nil
end

local function prettyHlKeys(spec, vars)
  local resolved = spec:gsub("digitCode%s*%(%s*(%d+)%s*%)", function(d)
    d = tonumber(d)
    return '"code:' .. (d == 0 and 19 or 9 + d) .. '"'
  end)
  resolved = resolved:gsub("digitCode%s*%(%s*[%w_]+%s*%)", '"code:?"')
  local combined = resolveExpr(resolved, vars)
  local out = {}
  for part in combined:gmatch("[^+]+") do
    local p = trim(part)
    if p ~= "" then
      local lower = p:lower()
      if lower:sub(1, 5) == "code:" or lower:sub(1, 6) == "mouse:" then
        table.insert(out, p)
      elseif HL_KEY_ALIASES[lower] then
        table.insert(out, HL_KEY_ALIASES[lower])
      else
        table.insert(out, prettyMod(p))
      end
    end
  end
  return table.concat(out, " + ")
end

-- Returns the trailing `-- Title` comment of a code line, ignoring `--`
-- sequences inside string literals (e.g. inside exec_cmd('...')).
local function trailingComment(line)
  local q = nil
  local i = 1
  while i <= #line do
    local c = line:sub(i, i)
    if q then
      if c == q then
        q = nil
      end
    elseif c == '"' or c == "'" then
      q = c
    elseif c == "-" and line:sub(i + 1, i + 1) == "-" then
      local rest = trim(line:sub(i + 2))
      rest = rest:gsub("^%[%[", ""):gsub("%]%]$", "")
      rest = trim(rest)
      if rest ~= "" then
        return rest
      end
      return nil
    end
    i = i + 1
  end
  return nil
end

local function hlCategory(expr)
  local e = expr:lower()
  if e:find("window") or e:find("focus") or e:find("cycle") or e:find("fullscreen") or e:find("float") then
    return "Windows"
  end
  if e:find("layout") or e:find("split") then
    return "Layout"
  end
  if e:find("workspace") or e:find("special") then
    return "Workspaces"
  end
  return nil
end

function M.hlScanner(bindings)
  local vars = {}
  local section = nil
  local pendingComment = nil
  return {
    feedLine = function(rawline)
      local line = trim(rawline)
      if line == "" then
        return
      end
      if line:sub(1, 2) == "--" then
        local header = line:match("^%-+%s*(.-)%s*%-+$")
        if header and header:find("%u") and not header:find("%l") and #header >= 3 then
          section = prettifyTitle(trim(header))
          pendingComment = nil
        else
          local c = line:match("^%-+%s*#*%s*(.+)$")
          if c and c:find("%a") and not c:find("hl%.") then
            pendingComment = trim(c)
          end
        end
      else
        if line:sub(1, 5) == "local" then
          local name, value = line:match('^local%s+([%w_]+)%s*=%s*"([^"]*)"')
          if name then
            vars[name] = value
            return
          end
        end
        if line == "end" or line:match("^end%f[^%w]") then
          pendingComment = nil
        end
        local bindPos = line:find("hl%.bind[%a]*%s*%(")
        if bindPos then
          local lineTitle = trailingComment(line)
          local args = extractCallArgs(line:sub(bindPos))
          if args then
            local parts = splitTopLevel(args)
            local keys = prettyHlKeys(parts[1] or "", vars)
            if keys ~= "" then
              local expr = trim(parts[2] or "")
              local command = ""
              local inner = expr:match("exec_cmd%s*%((.*)%)")
              if inner then
                command = resolveExpr(inner, vars)
              end
              local desc, category
              if command ~= "" then
                desc = lineTitle or pendingComment or command
                local lower = command:lower()
                if lower:find("noctalia", 1, true) then
                  category = "Noctalia"
                elseif lower:find("playerctl") or lower:find("wpctl") or lower:find("pamixer") then
                  category = "Media"
                elseif lower:find("brightnessctl") or lower:find("ddcutil") then
                  category = "Display"
                elseif lower:find("grim") or lower:find("slurp") or lower:find("screenshot") or lower:find("hyprshot") then
                  category = "Screenshots"
                else
                  category = "Launch"
                end
              else
                local fnBody = expr:match("^function%s*%b()%s*(.-)%s*end$")
                desc = lineTitle or pendingComment or fnBody or trim(expr:gsub("^hl%.dsp%.", ""):gsub("%s+", " "))
                category = hlCategory(expr) or "Hyprland Lua"
              end
              -- A `---- SECTION ----` header wins over the command heuristics:
              -- the category then follows the file's own organization. Binds
              -- before the first header (or in files without headers) keep
              -- the heuristic category.
              category = section or category
              addBinding(bindings, {
                keys = keys,
                desc = desc,
                command = command,
                category = category,
                source = "binds.lua",
              })
            end
          end
        end
      end
    end,
  }
end

function M.scanHl(text, bindings)
  local scanner = M.hlScanner(bindings)
  for rawline in text:gmatch("[^\r\n]+") do
    scanner.feedLine(rawline)
  end
end

function M.parseText(text, bindings)
  if text:find("vim%.keymap%.set", 1, true) or text:find("nvim_set_keymap", 1, true) then
    M.scanNvim(text, bindings)
  end
  if text:find("hl%.bind") then
    M.scanHl(text, bindings)
  end
  if text:find("wezterm", 1, true) then
    M.scanWezTerm(text, bindings)
  end
  if text:find("awful%.key", 1, true) then
    M.scanAwesome(text, bindings)
  end
end

function M.parseFile(fs, path, bindings)
  local text = fs.readFile(fs.expandPath(path))
  if not text then
    return
  end
  M.parseText(text, bindings)
end

local CANDIDATES = {
  { path = "~/.config/hypr/config/binds.lua", app = "hl" },
  { path = "~/.config/hypr/binds.lua", app = "hl" },
  { path = "~/.wezterm.lua", app = "wezterm" },
  { path = "~/.config/wezterm/wezterm.lua", app = "wezterm" },
  { path = "~/.config/nvim/lua/keymaps.lua", app = "nvim" },
  { path = "~/.config/nvim/lua/config/keymaps.lua", app = "nvim" },
  { path = "~/.config/nvim/init.lua", app = "nvim" },
  { path = "~/.config/awesome/rc.lua", app = "awesome" },
}

M.CANDIDATES = CANDIDATES

function M.scanApp(app, text, bindings)
  if app == "wezterm" then
    M.scanWezTerm(text, bindings)
  elseif app == "hl" then
    M.scanHl(text, bindings)
  elseif app == "nvim" then
    M.scanNvim(text, bindings)
  elseif app == "awesome" then
    M.scanAwesome(text, bindings)
  end
end

function M.scan(fs)
  local bindings = {}
  local checked = {}
  for _, candidate in ipairs(CANDIDATES) do
    local full = fs.expandPath(candidate.path)
    if fs.fileExists(full) then
      table.insert(checked, candidate.path)
      local text = fs.readFile(full)
      if text then
        M.scanApp(candidate.app, text, bindings)
      end
    else
      table.insert(checked, candidate.path .. " (missing)")
    end
  end
  return bindings, checked
end

return M
