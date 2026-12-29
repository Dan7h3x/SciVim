-- Ebug: a small Debug Adapter Protocol client using only builtins.
local U = require('epack.util')
local api, uv = vim.api, vim.uv
local M = {}

local ns_bp = api.nvim_create_namespace('ebug_bp')
local ns_pc = api.nvim_create_namespace('ebug_pc')
local ns_vt = api.nvim_create_namespace('ebug_vt')

local function ask_program()
  return vim.fn.input('Path to executable: ', U.cwd() .. '/', 'file')
end

local function python()
  local venv = vim.env.VIRTUAL_ENV or (uv.fs_stat('.venv') and U.cwd() .. '/.venv')
  if venv then return venv .. '/bin/python' end
  return vim.fn.executable('python3') == 1 and 'python3' or 'python'
end

local defaults = {
  adapters = {
    python = function() return { type = 'stdio', command = python(), args = { '-m', 'debugpy.adapter' } } end,
    -- configure_first: GDB < 16 starts the program on `launch`, so breakpoints must be set before it
    gdb = { type = 'stdio', command = 'gdb', args = { '--interpreter=dap', '--quiet' }, configure_first = true },
    lldb = { type = 'stdio', command = 'lldb-dap' },
    codelldb = { type = 'server', command = 'codelldb', args = { '--port', '${port}' } },
    delve = { type = 'server', command = 'dlv', args = { 'dap', '-l', '127.0.0.1:${port}' } },
    -- built in: no external adapter needed
    nlua = { type = 'lua', backend = function(...) return require('epack.nlua').backend(...) end },
    sbcl = { type = 'lua', requires = 'sbcl', backend = function(...) return require('epack.cl').backend(...) end },
  },
  configurations = {
    python = {
      {
        name = 'Current file',
        type = 'python',
        request = 'launch',
        program = '${file}',
        cwd = '${workspaceFolder}',
        console = 'internalConsole',
        justMyCode = true,
        python = python
      },
    },
    c = {
      { name = 'Launch (gdb)',      type = 'gdb',  request = 'launch', program = ask_program, cwd = '${workspaceFolder}' },
      { name = 'Launch (lldb-dap)', type = 'lldb', request = 'launch', program = ask_program, cwd = '${workspaceFolder}' },
    },
    lua = {
      { name = 'Current file (Neovim Lua)', type = 'nlua', request = 'launch', program = '${file}', cwd = '${workspaceFolder}' },
      { name = 'With my config',            type = 'nlua', request = 'launch', program = '${file}', cwd = '${workspaceFolder}', config = true },
      { name = 'Stop on first line',        type = 'nlua', request = 'launch', program = '${file}', cwd = '${workspaceFolder}', stopOnEntry = true },
    },
    lisp = {
      { name = 'Current file (SBCL)', type = 'sbcl', request = 'launch', program = '${file}', cwd = '${fileDirname}' },
      { name = 'Stop on first form',  type = 'sbcl', request = 'launch', program = '${file}', cwd = '${fileDirname}', stopOnEntry = true },
    },
    go = {
      { name = 'Current file', type = 'delve', request = 'launch', program = '${file}' },
      { name = 'Test package', type = 'delve', request = 'launch', mode = 'test',      program = '${fileDirname}' },
    },
  },
  keys = true,
  panel_width = 45,
  virtual_text = true,
  persist_breakpoints = true,
}
defaults.configurations.cpp = defaults.configurations.c
defaults.configurations.rust = defaults.configurations.c

local cfg
local session          -- current session or nil
local breakpoints = {} -- [extmark id .. ':' .. buf] = { buf, id, condition, hit, log }
local watches = {}
local last_config
local ui = { panel = nil, repl = nil, panel_win = nil, repl_win = nil, rows = {}, open = {} }

local function notify(msg, level) U.notify(msg, level, 'Ebug') end

-- output ------------------------------------------------------------------
local function ensure_bufs()
  if not (ui.panel and api.nvim_buf_is_valid(ui.panel)) then
    ui.panel = api.nvim_create_buf(false, true)
    vim.bo[ui.panel].filetype = 'ebug'
    vim.bo[ui.panel].modifiable = false
    M._panel_keys(ui.panel)
  end
  if not (ui.repl and api.nvim_buf_is_valid(ui.repl)) then
    ui.repl = api.nvim_create_buf(false, true)
    vim.bo[ui.repl].buftype = 'prompt'
    vim.bo[ui.repl].filetype = 'ebug-repl'
    vim.fn.prompt_setprompt(ui.repl, 'dbg> ')
    vim.fn.prompt_setcallback(ui.repl, function(text) M.eval(text) end)
  end
end

local function log(text)
  ensure_bufs()
  local lines = vim.split((text:gsub('\r', ''):gsub('\n$', '')), '\n')
  local n = api.nvim_buf_line_count(ui.repl)
  -- keep the prompt as the last line
  api.nvim_buf_set_lines(ui.repl, n - 1, n - 1, false, lines)
  vim.bo[ui.repl].modified = false
  if ui.repl_win and api.nvim_win_is_valid(ui.repl_win) and api.nvim_get_current_win() ~= ui.repl_win then
    api.nvim_win_set_cursor(ui.repl_win, { api.nvim_buf_line_count(ui.repl), 0 })
  end
end

-- protocol ----------------------------------------------------------------
local function send(s, msg)
  if s.closed then return end
  s.seq = s.seq + 1
  msg.seq = s.seq
  if s.direct then
    s.direct(msg)
    return s.seq
  end
  local body = vim.json.encode(msg)
  s.write(('Content-Length: %d\r\n\r\n%s'):format(#body, body))
  return s.seq
end

local function request(s, command, args, cb)
  if not s or s.closed then return end
  local seq = send(s, { type = 'request', command = command, arguments = args })
  if seq then s.pending[seq] = cb or false end
end

local handlers = {}

local function dispatch(s, msg)
  if s.closed then return end
  if msg.type == 'response' then
    local cb = s.pending[msg.request_seq]
    s.pending[msg.request_seq] = nil
    local e
    if not msg.success then
      local detail = msg.body and msg.body.error and msg.body.error.format
      e = detail or msg.message or 'request failed'
    end
    if cb then cb(e, msg.body or {}) elseif e then log(msg.command .. ': ' .. e) end
  elseif msg.type == 'event' then
    if handlers[msg.event] then handlers[msg.event](s, msg.body or {}) end
  elseif msg.type == 'request' then
    local reply = { type = 'response', request_seq = msg.seq, command = msg.command, success = false }
    if msg.command == 'runInTerminal' then
      local args = msg.arguments
      local ok, eterm = pcall(require, 'eterm')
      if ok then
        local t = eterm.new({ cmd = args.args, cwd = args.cwd ~= '' and args.cwd or nil, name = 'debuggee' })
        reply.success = t ~= nil
        reply.body = t and { processId = vim.fn.jobpid(t.job) } or nil
      end
    end
    send(s, reply)
  end
end

local function feed(s, data)
  s.buffer = s.buffer .. data
  while true do
    local header_end = s.buffer:find('\r\n\r\n', 1, true)
    if not header_end then return end
    local len = tonumber(s.buffer:sub(1, header_end):match('Content%-Length:%s*(%d+)'))
    if not len then
      s.buffer = s.buffer:sub(header_end + 4)
      goto continue
    end
    if #s.buffer < header_end + 3 + len then return end
    local body = s.buffer:sub(header_end + 4, header_end + 3 + len)
    s.buffer = s.buffer:sub(header_end + 4 + len)
    local ok, msg = pcall(vim.json.decode, body, { luanil = { object = true, array = true } })
    if ok then vim.schedule(function() dispatch(s, msg) end) end
    ::continue::
  end
end

-- breakpoints ---------------------------------------------------------------
local function bp_line(bp)
  if not api.nvim_buf_is_valid(bp.buf) then return end
  local pos = api.nvim_buf_get_extmark_by_id(bp.buf, ns_bp, bp.id, {})
  return pos[1] and pos[1] + 1
end

local function bps_for(buf)
  local out = {}
  for key, bp in pairs(breakpoints) do
    if bp.buf == buf then
      local line = bp_line(bp)
      if line then
        out[#out + 1] = { line = line, condition = bp.condition, hitCondition = bp.hit, logMessage = bp.log, key = key }
      else
        breakpoints[key] = nil
      end
    end
  end
  table.sort(out, function(a, b) return a.line < b.line end)
  return out
end

local function sync_buffer(s, buf)
  if not s or not s.ready or not api.nvim_buf_is_valid(buf) then return end
  local path = api.nvim_buf_get_name(buf)
  if path == '' then return end
  local list = bps_for(buf)
  for _, b in ipairs(list) do b.key = nil end
  request(s, 'setBreakpoints', {
    source = { path = path, name = vim.fs.basename(path) },
    breakpoints = #list > 0 and list or vim.json.decode('[]'),
  }, function(e, body)
    if e then return log('breakpoints: ' .. e) end
    for _, b in ipairs(body.breakpoints or {}) do
      if b.verified == false and b.message then log('breakpoint: ' .. b.message) end
    end
  end)
end

function M.toggle_breakpoint(opts)
  local buf = api.nvim_get_current_buf()
  if vim.bo[buf].buftype ~= '' or api.nvim_buf_get_name(buf) == '' then return end
  local row = api.nvim_win_get_cursor(0)[1]
  local removed
  for key, bp in pairs(breakpoints) do
    if bp.buf == buf and bp_line(bp) == row then
      api.nvim_buf_del_extmark(buf, ns_bp, bp.id)
      breakpoints[key] = nil
      removed = true
    end
  end
  if opts or not removed then
    opts = opts or {}
    local sign = opts.log and '◆' or opts.condition and '◐' or '●'
    local id = api.nvim_buf_set_extmark(buf, ns_bp, row - 1, 0,
      { sign_text = sign, sign_hl_group = 'EbugBreakpoint', priority = 40 })
    breakpoints[buf .. ':' .. id] = { buf = buf, id = id, condition = opts.condition, hit = opts.hit, log = opts.log }
  end
  sync_buffer(session, buf)
  M.render()
end

function M.conditional_breakpoint()
  vim.ui.input({ prompt = 'Condition: ' }, function(c)
    if c and c ~= '' then M.toggle_breakpoint({ condition = c }) end
  end)
end

function M.logpoint()
  vim.ui.input({ prompt = 'Log message ({expr} allowed): ' }, function(c)
    if c and c ~= '' then M.toggle_breakpoint({ log = c }) end
  end)
end

function M.clear_breakpoints()
  local bufs = {}
  for _, bp in pairs(breakpoints) do
    bufs[bp.buf] = true
    if api.nvim_buf_is_valid(bp.buf) then api.nvim_buf_del_extmark(bp.buf, ns_bp, bp.id) end
  end
  breakpoints = {}
  for buf in pairs(bufs) do sync_buffer(session, buf) end
  M.render()
end

-- panel -------------------------------------------------------------------
function M.render()
  if not (ui.panel and api.nvim_buf_is_valid(ui.panel)) then return end
  local lines, rows, hls = {}, {}, {}
  local function add(text, row, hl)
    lines[#lines + 1] = (text:gsub('\n', '\\n'))
    if row then rows[#lines] = row end
    if hl then hls[#hls + 1] = { #lines - 1, hl } end
  end
  local s = session
  add(s and (s.stopped and ('⏸ stopped: ' .. (s.reason or '')) or '▶ running') or '■ no session', nil, 'Title')
  add('<leader>dc continue  F10 over  F11 in  S-F11 out')

  local function vars(list, depth, path, parent)
    for _, v in ipairs(list or {}) do
      local key = path .. '/' .. v.name
      local expandable = (v.variablesReference or 0) > 0
      local open = expandable and ui.open[key]
      add(('%s%s %s = %s'):format(string.rep('  ', depth), expandable and (open and '▾' or '▸') or ' ',
        v.name, v.value or v.result or ''), { kind = 'var', key = key, var = v, parent = parent })
      if open then
        if s.vars[v.variablesReference] then
          vars(s.vars[v.variablesReference], depth + 1, key, v.variablesReference)
        else
          add(string.rep('  ', depth + 1) .. '…')
          M._load_vars(v.variablesReference)
        end
      end
    end
  end

  add('')
  add('Watches  (a add, d delete)', nil, 'EbugSection')
  for i, w in ipairs(watches) do
    add(('  %s = %s'):format(w.expr, w.value or '?'), { kind = 'watch', index = i })
  end
  if s and s.stopped then
    add('')
    add('Scopes', nil, 'EbugSection')
    for _, scope in ipairs(s.scopes or {}) do
      local key = 'scope:' .. scope.name
      if ui.open[key] == nil then ui.open[key] = not scope.expensive end
      add((ui.open[key] and '▾ ' or '▸ ') .. scope.name, { kind = 'scope', key = key })
      if ui.open[key] then
        if s.vars[scope.variablesReference] then
          vars(s.vars[scope.variablesReference], 1, key, scope.variablesReference)
        else
          M._load_vars(scope.variablesReference)
        end
      end
    end
    add('')
    add('Call stack', nil, 'EbugSection')
    for _, f in ipairs(s.frames or {}) do
      add(('%s %s  %s:%d'):format(f.id == s.frame_id and '→' or ' ', f.name,
          f.source and (f.source.name or f.source.path and vim.fs.basename(f.source.path)) or '?', f.line),
        { kind = 'frame', frame = f })
    end
  end
  add('')
  add('Breakpoints', nil, 'EbugSection')
  local seen = {}
  for _, bp in pairs(breakpoints) do seen[bp.buf] = true end
  for buf in pairs(seen) do
    for _, b in ipairs(bps_for(buf)) do
      local extra = b.condition and (' if ' .. b.condition) or b.logMessage and (' log ' .. b.logMessage) or ''
      add(('  %s:%d%s'):format(vim.fs.basename(api.nvim_buf_get_name(buf)), b.line, extra),
        { kind = 'bp', buf = buf, line = b.line })
    end
  end
  ui.rows = rows
  U.set_lines(ui.panel, lines)
  api.nvim_buf_clear_namespace(ui.panel, ns_vt, 0, -1)
  for _, h in ipairs(hls) do
    api.nvim_buf_set_extmark(ui.panel, ns_vt, h[1], 0, { end_col = #lines[h[1] + 1], hl_group = h[2] })
  end
  for i, l in ipairs(lines) do
    local row = rows[i]
    if row and (row.kind == 'var' or row.kind == 'watch') then
      local s, e = l:find(' = ', 1, true)
      if s then
        local first = #l:match('^[%s▸▾]*')
        if first < s - 1 then
          api.nvim_buf_set_extmark(ui.panel, ns_vt, i - 1, first,
            { end_col = s - 1, hl_group = 'EbugName' })
        end
        api.nvim_buf_set_extmark(ui.panel, ns_vt, i - 1, e, { end_col = #l, hl_group = 'EbugValue' })
      end
    end
  end
end

local function inline_values()
  local s = session
  if not (cfg.virtual_text and s and s.stopped and s.pc) then return end
  local scope = s.scopes and s.scopes[1]
  local list = scope and s.vars[scope.variablesReference]
  local buf, row = s.pc.buf, s.pc.row
  if not (list and api.nvim_buf_is_valid(buf)) then return end
  api.nvim_buf_clear_namespace(buf, ns_vt, 0, -1)
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
  local prev = api.nvim_buf_get_lines(buf, math.max(0, row - 2), row - 1, false)[1] or ''
  local parts = {}
  for _, v in ipairs(list) do
    local pat = '%f[%w_]' .. vim.pesc(v.name) .. '%f[^%w_]'
    if v.name:match('^[%a_][%w_]*$') and (line:find(pat) or prev:find(pat)) then
      parts[#parts + 1] = v.name .. '=' .. (v.value or ''):gsub('\n', ' '):sub(1, 40)
    end
  end
  if #parts > 0 then
    api.nvim_buf_set_extmark(buf, ns_vt, row - 1, 0,
      { virt_text = { { '  ' .. table.concat(parts, '  '), 'Comment' } }, virt_text_pos = 'eol' })
  end
end

local loading = {}
function M._load_vars(ref)
  local s = session
  if not s or not s.stopped or loading[ref] then return end
  loading[ref] = true
  local generation = s.generation
  request(s, 'variables', { variablesReference = ref }, function(e, body)
    loading[ref] = nil
    if generation ~= s.generation then return end
    s.vars[ref] = e and {} or body.variables or {}
    M.render()
    inline_values()
  end)
end

local function eval_watches()
  local s = session
  if not s or not s.stopped then return end
  for _, w in ipairs(watches) do
    request(s, 'evaluate', { expression = w.expr, frameId = s.frame_id, context = 'watch' }, function(e, body)
      w.value = e and ('<' .. e .. '>') or body.result
      M.render()
    end)
  end
end

local function clear_pc()
  for _, b in ipairs(api.nvim_list_bufs()) do
    api.nvim_buf_clear_namespace(b, ns_pc, 0, -1)
    api.nvim_buf_clear_namespace(b, ns_vt, 0, -1)
  end
end

local function select_frame(frame)
  local s = session
  if not s then return end
  s.frame_id, s.scopes, s.vars, s.pc = frame.id, {}, {}, nil
  s.generation = s.generation + 1
  loading = {}
  clear_pc()
  local path = frame.source and frame.source.path
  if path and uv.fs_stat(path) then
    local buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    vim.bo[buf].buflisted = true
    local row = math.max(1, math.min(frame.line, api.nvim_buf_line_count(buf)))
    local cur = api.nvim_get_current_win()
    local win = vim.fn.bufwinid(buf)
    if win == -1 then
      win = U.edit_win()
      api.nvim_win_set_buf(win, buf)
    end
    api.nvim_win_set_cursor(win, { row, 0 })
    api.nvim_win_call(win, function() vim.cmd('normal! zvzz') end)
    api.nvim_buf_set_extmark(buf, ns_pc, row - 1, 0,
      { line_hl_group = 'EbugLine', sign_text = '→', sign_hl_group = 'EbugArrow', priority = 50 })
    s.pc = { buf = buf, row = row }
    if api.nvim_win_is_valid(cur) and cur ~= ui.panel_win then api.nvim_set_current_win(cur) end
  end
  local generation = s.generation
  request(s, 'scopes', { frameId = frame.id }, function(e, body)
    if generation ~= s.generation then return end
    s.scopes = e and {} or body.scopes or {}
    M.render()
    if s.scopes[1] then M._load_vars(s.scopes[1].variablesReference) end
  end)
  eval_watches()
  M.render()
end

function M._panel_keys(buf)
  local function row() return ui.rows[api.nvim_win_get_cursor(0)[1]] end
  U.map('n', '<CR>', function()
    local r = row()
    if not r then return end
    if r.kind == 'scope' or (r.kind == 'var' and r.var.variablesReference > 0) then
      ui.open[r.key] = not ui.open[r.key]
      M.render()
    elseif r.kind == 'frame' then
      select_frame(r.frame)
    elseif r.kind == 'bp' then
      api.nvim_set_current_win(U.edit_win())
      api.nvim_win_set_buf(0, r.buf)
      api.nvim_win_set_cursor(0, { r.line, 0 })
    end
  end, { buffer = buf })
  U.map('n', 'a', function() M.add_watch() end, { buffer = buf })
  U.map('n', 's', function()
    local r = row()
    if r and r.kind == 'var' then M.set_variable(r.parent, r.var.name, r.var.value) end
  end, { buffer = buf })
  U.map('n', 'd', function()
    local r = row()
    if r and r.kind == 'watch' then
      table.remove(watches, r.index)
      M.render()
    end
  end, { buffer = buf })
  U.map('n', 'q', function() M.close_ui() end, { buffer = buf })
end

function M.set_variable(ref, name, current, value)
  local s = session
  if not s or not s.stopped then return end
  if not s.capabilities.supportsSetVariable then return notify('this adapter cannot change values') end
  local function apply(v)
    if not v or v == '' then return end
    request(s, 'setVariable', { variablesReference = ref, name = name, value = v }, function(e)
      if e then return notify(e, 3) end
      s.vars = {}
      loading = {}
      M.render()
      eval_watches()
    end)
  end
  if value then apply(value) else vim.ui.input({ prompt = name .. ' = ', default = current }, apply) end
end

-- breakpoints and watches survive restarts, per working directory ------------
local store = {} -- path -> list of { line, condition, hit, log }
local function store_file() return vim.fs.joinpath(vim.fn.stdpath('data'), 'ebug.json') end

local function load_store()
  local fd = io.open(store_file())
  if not fd then return {} end
  local ok, data = pcall(vim.json.decode, fd:read('*a'), { luanil = { object = true } })
  fd:close()
  return ok and type(data) == 'table' and data or {}
end

function M.save()
  if not cfg.persist_breakpoints then return end
  local saved = vim.deepcopy(store) -- files not opened in this session stay as they were
  local bufs = {}
  for _, bp in pairs(breakpoints) do bufs[bp.buf] = true end
  for path in pairs(saved) do
    local b = vim.fn.bufnr('^' .. vim.fn.fnameescape(path) .. '$')
    if b ~= -1 and api.nvim_buf_is_loaded(b) then saved[path] = nil end
  end
  for buf in pairs(bufs) do
    local list = bps_for(buf)
    for _, b in ipairs(list) do b.key = nil end
    if #list > 0 then saved[api.nvim_buf_get_name(buf)] = list end
  end
  local all = load_store()
  all[U.cwd()] = {
    breakpoints = next(saved) and saved or nil,
    watches = #watches > 0 and vim.tbl_map(function(w) return w.expr end, watches) or nil
  }
  if not next(all[U.cwd()]) then all[U.cwd()] = nil end
  vim.fn.mkdir(vim.fn.stdpath('data'), 'p')
  local fd = io.open(store_file(), 'w')
  if fd then
    fd:write(vim.json.encode(next(all) and all or vim.empty_dict()))
    fd:close()
  end
end

local function restore(buf)
  local path = api.nvim_buf_get_name(buf)
  local list = store[path]
  if not list or #bps_for(buf) > 0 then return end
  for _, b in ipairs(list) do
    if b.line <= api.nvim_buf_line_count(buf) then
      local sign = b.logMessage and '◆' or b.condition and '◐' or '●'
      local id = api.nvim_buf_set_extmark(buf, ns_bp, b.line - 1, 0,
        { sign_text = sign, sign_hl_group = 'EbugBreakpoint', priority = 40 })
      breakpoints[buf .. ':' .. id] = {
        buf = buf,
        id = id,
        condition = b.condition,
        hit = b.hitCondition,
        log = b
            .logMessage
      }
    end
  end
  sync_buffer(session, buf)
end

function M.run_last()
  if session then return M.restart() end
  if last_config then return M.start(last_config) end
  M.continue()
end

function M.breakpoints_to_qf()
  local bufs, items = {}, {}
  for _, bp in pairs(breakpoints) do bufs[bp.buf] = true end
  for buf in pairs(bufs) do
    for _, b in ipairs(bps_for(buf)) do
      local text = vim.trim(api.nvim_buf_get_lines(buf, b.line - 1, b.line, false)[1] or '')
      items[#items + 1] = { bufnr = buf, lnum = b.line, text = text .. (b.condition and ('  if ' .. b.condition) or '') }
    end
  end
  vim.fn.setqflist({}, ' ', { title = 'breakpoints', items = items })
  if #items > 0 then vim.cmd('botright copen') else notify('no breakpoints') end
end

function M.add_watch(expr)
  local function add(e)
    if not e or e == '' then return end
    watches[#watches + 1] = { expr = e }
    ensure_bufs()
    eval_watches()
    M.render()
  end
  if expr then add(expr) else vim.ui.input({ prompt = 'Watch: ' }, add) end
end

function M.open_ui()
  ensure_bufs()
  local cur = api.nvim_get_current_win()
  if not (ui.panel_win and api.nvim_win_is_valid(ui.panel_win)) then
    ui.panel_win = api.nvim_open_win(ui.panel, false, { split = 'right', win = -1, width = cfg.panel_width })
    local wo = vim.wo[ui.panel_win][0]
    wo.number, wo.relativenumber, wo.wrap, wo.winfixwidth, wo.signcolumn = false, false, false, true, 'no'
  end
  if not (ui.repl_win and api.nvim_win_is_valid(ui.repl_win)) then
    local base = U.edit_win()
    ui.repl_win = api.nvim_open_win(ui.repl, false, { split = 'below', win = base, height = 10 })
    local wo = vim.wo[ui.repl_win][0]
    wo.number, wo.relativenumber, wo.winfixheight, wo.signcolumn = false, false, true, 'no'
  end
  api.nvim_set_current_win(cur)
  M.render()
end

function M.close_ui()
  for _, k in ipairs({ 'panel_win', 'repl_win' }) do
    if ui[k] and api.nvim_win_is_valid(ui[k]) then pcall(api.nvim_win_close, ui[k], true) end
    ui[k] = nil
  end
end

function M.toggle_ui()
  if ui.panel_win and api.nvim_win_is_valid(ui.panel_win) then M.close_ui() else M.open_ui() end
end

-- session ----------------------------------------------------------------
local function finish(s)
  if s.closed then return end
  s.closed = true
  if s.cleanup then s.cleanup() end
  if session == s then
    session = nil
    clear_pc()
    log('[session ended]')
    M.render()
  end
end

handlers.initialized = function(s)
  s.ready = true
  local seen = {}
  for _, bp in pairs(breakpoints) do seen[bp.buf] = true end
  for buf in pairs(seen) do sync_buffer(s, buf) end
  local filters = {}
  for _, f in ipairs(s.capabilities.exceptionBreakpointFilters or {}) do
    if f.default then filters[#filters + 1] = f.filter end
  end
  if #(s.capabilities.exceptionBreakpointFilters or {}) > 0 then
    request(s, 'setExceptionBreakpoints', { filters = #filters > 0 and filters or vim.json.decode('[]') })
  end
  if s.capabilities.supportsConfigurationDoneRequest then request(s, 'configurationDone') end
  if s.configure_first then s.launch() end
end

handlers.output = function(_, body)
  if body.category ~= 'telemetry' and body.output then log(body.output) end
end

handlers.stopped = function(s, body)
  s.stopped, s.reason = true, body.description or body.reason
  local function stack(thread)
    s.thread_id = thread
    request(s, 'stackTrace', { threadId = thread, startFrame = 0, levels = 30 }, function(e, res)
      if e then return log(e) end
      s.frames = res.stackFrames or {}
      M.open_ui()
      if s.frames[1] then select_frame(s.frames[1]) end
    end)
  end
  if body.threadId then return stack(body.threadId) end
  request(s, 'threads', nil, function(_, res)
    if res.threads and res.threads[1] then stack(res.threads[1].id) end
  end)
end

local function resumed(s)
  s.stopped, s.frames, s.scopes, s.vars, s.pc = false, {}, {}, {}, nil
  s.generation = s.generation + 1
  loading = {}
  clear_pc()
  M.render()
end
handlers.continued = resumed

handlers.terminated = function(s)
  request(s, 'disconnect', { terminateDebuggee = true }, function() finish(s) end)
  vim.defer_fn(function() finish(s) end, 1000)
end
handlers.exited = function(_, body) log('[exit code ' .. tostring(body.exitCode) .. ']') end

local function substitute(value)
  if type(value) == 'function' then value = value() end
  if type(value) == 'table' then
    local out = {}
    for k, v in pairs(value) do out[k] = substitute(v) end
    return out
  end
  if type(value) ~= 'string' then return value end
  local vars = {
    file = api.nvim_buf_get_name(0),
    workspaceFolder = U.cwd(),
    fileDirname = vim.fn.expand('%:p:h'),
    fileBasename = vim.fn.expand('%:t'),
    fileBasenameNoExtension = vim.fn.expand('%:t:r'),
  }
  return (value:gsub('%${(%w+)}', function(k) return vars[k] end))
end

local function transport(s, adapter)
  if adapter.type == 'lua' then
    local server = require('epack.dapserver').create(adapter.backend, function(msg)
      vim.schedule(function() dispatch(s, msg) end)
    end)
    s.direct = server.request
    s.cleanup = server.close
    return s.start()
  end
  local function on_stderr(_, data)
    if data then vim.schedule(function() if not s.closed then log(data) end end) end
  end
  local exe = vim.list_extend({ adapter.command }, vim.deepcopy(adapter.args or {}))
  if adapter.type ~= 'server' then
    local proc = vim.system(exe, {
      stdin = true,
      stdout = function(_, data) if data then feed(s, data) end end,
      stderr = on_stderr,
    }, function() vim.schedule(function() finish(s) end) end)
    s.write = function(d) pcall(proc.write, proc, d) end
    s.cleanup = function()
      pcall(proc.write, proc, nil)
      vim.defer_fn(function() pcall(proc.kill, proc, 15) end, 500)
    end
    return s.start()
  end
  local port = adapter.port
  if not port then
    local probe = assert(uv.new_tcp())
    probe:bind('127.0.0.1', 0)
    port = probe:getsockname().port
    probe:close()
  end
  local proc
  if adapter.command then
    for i, a in ipairs(exe) do exe[i] = a:gsub('%${port}', tostring(port)) end
    proc = vim.system(exe, { stdout = on_stderr, stderr = on_stderr })
  end
  local tries = 0
  local function connect()
    local tcp = assert(uv.new_tcp())
    s.cleanup = function()
      if not tcp:is_closing() then tcp:close() end
      if proc then pcall(proc.kill, proc, 15) end
    end
    tcp:connect(adapter.host or '127.0.0.1', port, function(e)
      if e then
        tcp:close()
        tries = tries + 1
        if tries > 50 then
          return vim.schedule(function()
            notify('cannot connect to adapter: ' .. e, 4)
            finish(s)
          end)
        end
        return vim.defer_fn(connect, 100)
      end
      tcp:read_start(function(re, data)
        if re or not data then return vim.schedule(function() finish(s) end) end
        feed(s, data)
      end)
      s.write = function(d) tcp:write(d) end
      vim.schedule(s.start)
    end)
  end
  connect()
end

function M.start(config)
  if session then return notify('a session is already running') end
  local adapter = cfg.adapters[config.type]
  if type(adapter) == 'function' then adapter = adapter() end
  if not adapter then return notify('no adapter named ' .. tostring(config.type), 4) end
  local program = adapter.command or adapter.requires
  if program and vim.fn.executable(program) == 0 then
    return notify('adapter not installed: ' .. program, 4)
  end
  local resolved = substitute(config)
  if resolved.program == '' then return end
  last_config = config
  local s = {
    seq = 0,
    pending = {},
    buffer = '',
    vars = {},
    frames = {},
    scopes = {},
    generation = 0,
    capabilities = {},
    config = resolved
  }
  s.configure_first = adapter.configure_first
  s.launch = function()
    request(s, resolved.request, resolved, function(le)
      if le then
        notify(le, vim.log.levels.ERROR)
        log(le)
        request(s, 'disconnect', { terminateDebuggee = true }, function() finish(s) end)
      end
    end)
  end
  s.start = function()
    request(s, 'initialize', {
      clientID = 'neovim',
      clientName = 'Ebug',
      adapterID = config.type,
      pathFormat = 'path',
      linesStartAt1 = true,
      columnsStartAt1 = true,
      supportsRunInTerminalRequest = true,
      supportsVariableType = true,
    }, function(e, body)
      if e then
        log(e)
        return finish(s)
      end
      s.capabilities = body
      if not s.configure_first then s.launch() end
    end)
  end
  session = s
  ensure_bufs()
  M.open_ui()
  log('[starting ' .. resolved.name .. ']')
  local ok, e = pcall(transport, s, adapter)
  if not ok then
    finish(s)
    notify(tostring(e), 4)
  end
end

--- Configurations for the current filetype plus .vscode/launch.json.
local function configurations()
  local list = vim.deepcopy(cfg.configurations[vim.bo.filetype] or {})
  local path = U.cwd() .. '/.vscode/launch.json'
  local fd = io.open(path)
  if fd then
    local text = fd:read('*a')
    fd:close()
    local ok, data = pcall(vim.json.decode, text, { skip_comments = true })
    if ok then
      for _, c in ipairs(data.configurations or {}) do
        if c.type == 'debugpy' then c.type = 'python' end
        if cfg.adapters[c.type] then list[#list + 1] = c end
      end
    else
      notify('could not parse launch.json', 3)
    end
  end
  return list
end

local function control(command, extra)
  local s = session
  if not s or not s.stopped then return end
  local args = vim.tbl_extend('force', { threadId = s.thread_id }, extra or {})
  resumed(s)
  request(s, command, args, function(e) if e then log(e) end end)
end

function M.continue()
  if session then return control('continue') end
  local list = configurations()
  if #list == 0 then return notify('no configuration for filetype "' .. vim.bo.filetype .. '"') end
  if #list == 1 then return M.start(list[1]) end
  vim.ui.select(list, { prompt = 'Debug', format_item = function(c) return c.name end },
    function(c) if c then M.start(c) end end)
end

function M.step_over() control('next') end

function M.step_into() control('stepIn') end

function M.step_out() control('stepOut') end

function M.pause()
  local s = session
  if not s then return end
  request(s, 'threads', nil, function(_, body)
    if body.threads and body.threads[1] then request(s, 'pause', { threadId = body.threads[1].id }) end
  end)
end

function M.run_to_cursor()
  local s = session
  if not s or not s.stopped then return end
  local buf, row = api.nvim_get_current_buf(), api.nvim_win_get_cursor(0)[1]
  local list = bps_for(buf)
  for _, b in ipairs(list) do b.key = nil end
  list[#list + 1] = { line = row }
  request(s, 'setBreakpoints', { source = { path = api.nvim_buf_get_name(buf) }, breakpoints = list }, function()
    control('continue')
    -- restore the real breakpoints at the next stop
    s.restore = buf
  end)
end

local on_stopped = handlers.stopped
handlers.stopped = function(s, body)
  if s.restore then
    sync_buffer(s, s.restore)
    s.restore = nil
  end
  on_stopped(s, body)
end

function M.stop()
  local s = session
  if not s then return end
  request(s, 'disconnect', { terminateDebuggee = true }, function() finish(s) end)
  vim.defer_fn(function() finish(s) end, 1000)
end

function M.restart()
  local config = last_config
  if not config then return M.continue() end
  M.stop()
  vim.wait(1500, function() return session == nil end, 20)
  M.start(config)
end

function M.eval(expr)
  local s = session
  if not s then return log('no session') end
  request(s, 'evaluate', { expression = expr, frameId = s.frame_id, context = 'repl' }, function(e, body)
    log(e or body.result or '')
    if s.stopped then
      s.vars = {}
      loading = {}
      M.render()
      eval_watches()
    end
  end)
end

function M.hover()
  local s = session
  if not s or not s.stopped then return end
  local expr = vim.fn.mode():match('^[vV]')
      and table.concat(vim.fn.getregion(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = vim.fn.mode() }), ' ')
      or vim.fn.expand('<cexpr>')
  request(s, 'evaluate', { expression = expr, frameId = s.frame_id, context = 'hover' }, function(e, body)
    U.float(vim.split(e or body.result or '', '\n'), { title = expr, enter = true })
  end)
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  U.links({
    EbugBreakpoint = 'DiagnosticError',
    EbugArrow = 'DiagnosticWarn',
    EbugLine = 'Visual',
    EbugSection = 'EpackSection',
    EbugName = 'Identifier',
    EbugValue = 'String'
  })
  if cfg.keys then
    local maps = {
      { '<F9>',  function() M.toggle_breakpoint() end, 'breakpoint' },
      { '<F10>', M.step_over,                          'step over' }, { '<F11>', M.step_into, 'step into' },
      { '<S-F11>',    M.step_out, 'step out' }, { '<F23>', M.step_out, 'step out' },
      { '<leader>dc', M.continue, 'continue/start' }, { '<leader>db', function() M.toggle_breakpoint() end, 'breakpoint' },
      { '<leader>dB', M.conditional_breakpoint, 'conditional breakpoint' }, { '<leader>dL', M.logpoint, 'logpoint' },
      { '<leader>dX', M.clear_breakpoints,      'clear breakpoints' }, { '<leader>do', M.step_over, 'step over' },
      { '<leader>di', M.step_into, 'step into' }, { '<leader>dO', M.step_out, 'step out' },
      { '<leader>dp', M.pause,     'pause' }, { '<leader>dC', M.run_to_cursor, 'run to cursor' },
      { '<leader>dr', M.restart,   'restart' }, { '<leader>dq', M.stop, 'stop' },
      { '<leader>du', M.toggle_ui, 'toggle UI' }, { '<leader>dl', M.run_last, 'run last' },
      { '<leader>dQ', M.breakpoints_to_qf, 'breakpoints to quickfix' }, { '<leader>dw', function() M.add_watch() end, 'add watch' },
    }
    for _, m in ipairs(maps) do U.map('n', m[1], m[2], { desc = 'Ebug: ' .. m[3] }) end
    U.map({ 'n', 'x' }, '<leader>dk', M.hover, { desc = 'Ebug: evaluate' })
  end
  api.nvim_create_user_command('Ebug', function(a)
    local f = ({ start = M.continue, stop = M.stop, restart = M.restart, ui = M.toggle_ui,
      clear = M.clear_breakpoints, breakpoint = function() M.toggle_breakpoint() end })[a.args]
    ; (f or M.continue)()
  end, { nargs = '?', complete = function() return { 'start', 'stop', 'restart', 'ui', 'clear', 'breakpoint' } end })
  local group = api.nvim_create_augroup('ebug', { clear = true })
  api.nvim_create_autocmd('VimLeavePre', {
    group = group,
    callback = function()
      M.save()
      if session and session.cleanup then session.cleanup() end
    end
  })
  if cfg.persist_breakpoints then
    local saved = load_store()[U.cwd()] or {}
    store = saved.breakpoints or {}
    if #watches == 0 then
      for _, expr in ipairs(saved.watches or {}) do watches[#watches + 1] = { expr = expr } end
    end
    api.nvim_create_autocmd('BufReadPost', { group = group, callback = function(ev) restore(ev.buf) end })
    for _, b in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_is_loaded(b) then restore(b) end
    end
  end
end

M._session = function() return session end
return M
