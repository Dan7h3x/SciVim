-- Runs inside the debuggee Neovim.
local A = {}
local uv = vim.uv
local self = vim.fs.normalize(debug.getinfo(1, 'S').source:sub(2))
local parent, session = 1, 0
local queue, breaks, hits, refs = {}, {}, {}, {}
local mode, target = 'run', 0
local paths = {}

local function send(event)
  vim.rpcnotify(parent, 'nvim_exec_lua', 'EpackDebugEvent(...)', { session, event })
end

local function path_of(source)
  local p = paths[source]
  if p == nil then
    p = source:sub(1, 1) == '@' and vim.fs.normalize(vim.fn.fnamemodify(source:sub(2), ':p')) or false
    paths[source] = p
  end
  return p
end

local function user_path(path)
  local runtime = vim.fs.normalize(vim.env.VIMRUNTIME)
  return path and path ~= self and not vim.startswith(path, runtime)
end

local function short(v)
  local t = type(v)
  if t == 'string' then
    local s = string.format('%q', v):gsub('\\\n', '\\n')
    return #s > 120 and (s:sub(1, 117) .. '…"') or s
  end
  if t == 'table' then
    local n = 0
    for _ in pairs(v) do n = n + 1 if n > 999 then break end end
    return ('table (%s item%s)'):format(n > 999 and '999+' or n, n == 1 and '' or 's')
  end
  if t == 'function' then
    local info = debug.getinfo(v, 'S')
    return info.what == 'C' and 'function [C]' or ('function %s:%d'):format(info.short_src, info.linedefined)
  end
  return tostring(v)
end

local function describe(name, v)
  local ref = 0
  if type(v) == 'table' and next(v) ~= nil then
    refs[#refs + 1] = v
    ref = #refs
  end
  return { name = tostring(name), value = short(v), type = type(v), ref = ref }
end

--- Stack level (seen from the caller of this function) of the n-th user frame.
local function level_of(n)
  local level, seen = 2, 0
  while true do
    local info = debug.getinfo(level, 'S')
    if not info then return end
    local p = path_of(info.source)
    if p and p ~= self then
      seen = seen + 1
      if seen == n then return level - 1 end
    end
    level = level + 1
  end
end

local function collect()
  local frames, level = {}, 1
  while #frames < 40 do
    local info = debug.getinfo(level, 'nSlf')
    if not info then break end
    local p = path_of(info.source)
    if p and p ~= self then
      local locals, ups, i = {}, {}, 1
      while true do
        local name, value = debug.getlocal(level, i)
        if not name then break end
        if name:sub(1, 1) ~= '(' then locals[#locals + 1] = describe(name, value) end
        i = i + 1
      end
      i = 1
      while info.func do
        local name, value = debug.getupvalue(info.func, i)
        if not name then break end
        ups[#ups + 1] = describe(name, value)
        i = i + 1
      end
      frames[#frames + 1] = { name = info.name or (info.what == 'main' and 'main chunk' or '?'), path = p,
        line = info.currentline, locals = locals, upvalues = #ups > 0 and ups or nil }
    end
    level = level + 1
  end
  return frames
end

local function depth()
  local n, level = 0, 2
  while true do
    local info = debug.getinfo(level, 'S')
    if not info then return n end
    local p = path_of(info.source)
    if p and p ~= self then n = n + 1 end
    level = level + 1
  end
end

--- Environment of a frame: its locals and upvalues over the globals.
local function environment(n)
  local level = level_of(n)
  local env = {}
  if level then
    local func = debug.getinfo(level, 'f').func
    local i = 1
    while func do
      local name, value = debug.getupvalue(func, i)
      if not name then break end
      env[name] = value
      i = i + 1
    end
    i = 1
    while true do
      local name, value = debug.getlocal(level, i)
      if not name then break end
      env[name] = value
      i = i + 1
    end
  end
  return setmetatable(env, { __index = _G, __newindex = _G })
end

local function evaluate(expr, env)
  local fn, err = loadstring('return ' .. expr)
  if not fn then fn, err = loadstring(expr) end
  if not fn then return false, err end
  setfenv(fn, env)
  return pcall(fn)
end

local function set_variable(n, name, expr)
  local ok, value = evaluate(expr, environment(n))
  if not ok then return false, value end
  local level = level_of(n)
  if not level then return false, 'frame is gone' end
  local index
  local i = 1
  while true do
    local found = debug.getlocal(level, i)
    if not found then break end
    if found == name then index = i end
    i = i + 1
  end
  if index then
    debug.setlocal(level, index, value)
    return true, short(value)
  end
  local func = debug.getinfo(level, 'f').func
  i = 1
  while func do
    local found = debug.getupvalue(func, i)
    if not found then break end
    if found == name then
      debug.setupvalue(func, i, value)
      return true, short(value)
    end
    i = i + 1
  end
  return false, 'no variable named ' .. name
end

function _G.EpackAgent(cmd)
  if cmd.cmd == 'breakpoints' then
    breaks = {}
    for path, list in pairs(cmd.breakpoints) do
      breaks[path] = {}
      for _, b in ipairs(list) do breaks[path][b.line] = b end
    end
  else
    queue[#queue + 1] = cmd
  end
end

local function pause(reason, text)
  refs = {}
  send({ type = 'stopped', reason = reason, text = text, frames = collect() })
  while true do
    vim.wait(60000, function() return #queue > 0 end, 10)
    local cmd = table.remove(queue, 1)
    if cmd then
      if cmd.cmd == 'eval' then
        local ok, value = evaluate(cmd.expr, environment(cmd.frame))
        send({ type = 'result', id = cmd.id, value = ok and short(value) or nil, error = not ok and tostring(value) or nil })
      elseif cmd.cmd == 'set' then
        local ok, value = set_variable(cmd.frame, cmd.name, cmd.expr)
        send({ type = 'result', id = cmd.id, value = ok and value or nil, error = not ok and tostring(value) or nil })
      elseif cmd.cmd == 'children' then
        local t, list = refs[cmd.ref], {}
        for k, v in pairs(t or {}) do
          list[#list + 1] = describe(k, v)
          if #list >= 200 then break end
        end
        table.sort(list, function(a, b)
          local x, y = tonumber(a.name), tonumber(b.name)
          if x and y then return x < y end
          return a.name < b.name
        end)
        send({ type = 'children', id = cmd.id, list = list })
      elseif cmd.cmd == 'next' then
        mode, target = 'next', depth() return
      elseif cmd.cmd == 'step_out' then
        mode, target = 'out', depth() return
      elseif cmd.cmd == 'step_in' then
        mode = 'in' return
      else
        mode = 'run' return
      end
    end
  end
end

local function hook(_, line)
  local info = debug.getinfo(2, 'S')
  local path = info and path_of(info.source)
  if not path or path == self then return end
  local bp = breaks[path] and breaks[path][line]
  if bp then
    local fire = true
    if bp.condition then
      local ok, v = evaluate(bp.condition, environment(1))
      fire = ok and v and true or false
    end
    if fire and bp.hit then
      hits[bp] = (hits[bp] or 0) + 1
      fire = hits[bp] >= bp.hit
    end
    if fire and bp.log then
      local env = environment(1)
      send({ type = 'output', text = bp.log:gsub('{(.-)}', function(e) return short(select(2, evaluate(e, env))) end) .. '\n' })
    elseif fire then
      return pause('breakpoint')
    end
  end
  if mode == 'run' or not user_path(path) then return end
  if mode == 'in' or (mode == 'next' and depth() <= target) or (mode == 'out' and depth() < target) then
    pause(mode == 'in' and 'step' or 'step')
  end
end

function A.start(opts)
  session = opts.id
  jit.off()
  jit.flush()
  EpackAgent({ cmd = 'breakpoints', breakpoints = opts.breakpoints })
  if opts.stop_on_entry then mode = 'in' end
  local function out(text, category) send({ type = 'output', text = text, category = category }) end
  _G.print = function(...)
    local parts = {}
    for i = 1, select('#', ...) do parts[i] = tostring((select(i, ...))) end
    out(table.concat(parts, '\t') .. '\n')
  end
  io.write = function(...) out(table.concat(vim.tbl_map(tostring, { ... }))) return io.stdout end
  vim.notify = function(msg) out(tostring(msg) .. '\n') end
  for _, dir in ipairs(vim.list_extend({ opts.cwd or uv.cwd() }, opts.rtp or {})) do vim.opt.rtp:prepend(dir) end
  vim.schedule(function()
    local chunk, err = loadfile(opts.program)
    if not chunk then
      out(err .. '\n', 'stderr')
      return vim.cmd('cquit 1')
    end
    local failed = false
    debug.sethook(hook, 'l')
    xpcall(chunk, function(e)
      debug.sethook()
      failed = true
      out(debug.traceback(tostring(e), 2) .. '\n', 'stderr')
      pause('exception', tostring(e))
    end)
    -- let scheduled callbacks and timers run so their breakpoints can fire
    if not failed then vim.wait(opts.wait, function() return false end, 10) end
    debug.sethook()
    vim.defer_fn(function() vim.cmd(failed and 'cquit 1' or 'qa!') end, 50)
  end)
end

return A
