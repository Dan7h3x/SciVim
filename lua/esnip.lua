-- Esnip: snippet library, trigger expansion, wrapping and quick authoring on top of vim.snippet.
local U = require('epack.util')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local defaults = {
  dir = nil,          -- your snippets (default: <config>/snippets): <ft>.snippets or <ft>.json
  builtin = true,     -- the bundled library
  tab_expand = false, -- <Tab> after a trigger expands it
  extends = {},       -- filetype = { other filetypes to include }
  keys = { new = '<leader>na', edit = '<leader>ne', insert = '<leader>ni', wrap = '<leader>nw' },
}
local cfg = defaults
local cache, added = {}, {}
local builtin_dir = fs.joinpath(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h'), 'snippets')

function M.dir() return cfg.dir or fs.joinpath(vim.fn.stdpath('config'), 'snippets') end

local function notify(msg, level) U.notify(msg, level, 'Esnip') end

local function read(path)
  local fd = io.open(path, 'rb')
  if not fd then return end
  local text = fd:read('*a'):gsub('\r\n', '\n')
  fd:close()
  return text
end

-- file format ---------------------------------------------------------------
--   # comment
--   extends javascript
--   snippet trigger Optional description
--   <Tab>body, indented with one tab
function M.parse(text)
  local list, extends, current = {}, {}, nil
  local function close()
    if not current then return end
    while current.lines[#current.lines] == '' do table.remove(current.lines) end
    list[#list + 1] = { trigger = current.trigger, desc = current.desc, body = table.concat(current.lines, '\n') }
    current = nil
  end
  for _, line in ipairs(vim.split(text, '\n', { plain = true })) do
    local trigger, desc = line:match('^snippet%s+(%S+)%s*(.-)%s*$')
    if trigger then
      close()
      current = { trigger = trigger, desc = desc, lines = {} }
    elseif current and line:sub(1, 1) == '\t' then
      current.lines[#current.lines + 1] = line:sub(2)
    elseif current and line == '' then
      current.lines[#current.lines + 1] = ''
    else
      close()
      local more = line:match('^extends%s+(.+)$')
      if more then
        for ft in more:gmatch('[^%s,]+') do extends[#extends + 1] = ft end
      end
    end
  end
  close()
  return list, extends
end

local function parse_json(path, text)
  local ok, data = pcall(vim.json.decode, text, { skip_comments = true })
  if not ok or type(data) ~= 'table' then
    notify('cannot parse ' .. path, 3)
    return {}
  end
  local list = {}
  for name, s in pairs(data) do
    local body = type(s.body) == 'table' and table.concat(s.body, '\n') or s.body
    for _, prefix in ipairs(type(s.prefix) == 'table' and s.prefix or { s.prefix }) do
      if type(body) == 'string' and type(prefix) == 'string' then
        list[#list + 1] = {
          trigger = prefix,
          desc = type(s.description) == 'string' and s.description or name,
          body =
              body
        }
      end
    end
  end
  return list
end

--- Add snippets from Lua: add('lua', { trig = 'body' or { body = ..., desc = ... } })
function M.add(ft, snippets)
  added[ft] = added[ft] or {}
  for trigger, v in pairs(snippets) do
    added[ft][trigger] = type(v) == 'table' and { trigger = trigger, body = v.body, desc = v.desc or '' }
        or { trigger = trigger, body = v, desc = '' }
  end
  cache = {}
end

function M.reload() cache = {} end

--- All snippets for a filetype, keyed by trigger. Later sources win: builtin < add() < your files.
function M.get(ft)
  ft = ft or vim.bo.filetype
  if cache[ft] then return cache[ft] end
  local out, seen = {}, {}
  local function load(name)
    if name == '' or seen[name] then return end
    seen[name] = true
    local parents = vim.list_extend({}, cfg.extends[name] or {})
    local own, mine = {}, {}
    if cfg.builtin then
      local text = read(fs.joinpath(builtin_dir, name .. '.snippets'))
      if text then
        local list, extends = M.parse(text)
        own = list
        vim.list_extend(parents, extends)
      end
    end
    local text = read(fs.joinpath(M.dir(), name .. '.snippets'))
    if text then
      local list, extends = M.parse(text)
      mine = list
      vim.list_extend(parents, extends)
    end
    local path = fs.joinpath(M.dir(), name .. '.json')
    local json = read(path)
    if json then mine = vim.list_extend(parse_json(path, json), mine) end
    for _, p in ipairs(parents) do load(p) end -- parents first so children override
    for _, s in ipairs(own) do out[s.trigger] = s end
    for trigger, s in pairs(added[name] or {}) do out[trigger] = s end
    for _, s in ipairs(mine) do out[s.trigger] = s end
  end
  load('all')
  for _, part in ipairs(vim.split(ft, '.', { plain = true })) do load(part) end
  cache[ft] = out
  return out
end

-- variables ------------------------------------------------------------------
local function escape(text) return (text:gsub('[\\$}]', '\\%0')) end

local function class_name()
  local out = vim.fn.expand('%:t:r'):gsub('[_%-%.](%w)', string.upper):gsub('^%l', string.upper)
  return out ~= '' and out or 'Name'
end

M.variables = {
  CURRENT_YEAR = function() return os.date('%Y') end,
  CURRENT_MONTH = function() return os.date('%m') end,
  CURRENT_DATE = function() return os.date('%d') end,
  CURRENT_HOUR = function() return os.date('%H') end,
  CURRENT_MINUTE = function() return os.date('%M') end,
  CURRENT_SECOND = function() return os.date('%S') end,
  CLIPBOARD = function()
    local ok, v = pcall(vim.fn.getreg, '+')
    return vim.trim(ok and v ~= '' and v or vim.fn.getreg('"'))
  end,
  CLASS_NAME = class_name,
  USER_NAME = function() return vim.env.USER or vim.env.USERNAME or 'me' end,
  LINE_COMMENT = function()
    return vim.trim((vim.bo.commentstring ~= '' and vim.bo.commentstring or '# %s'):match(
      '^(.-)%%s') or '#')
  end,
  UUID = function()
    return (('xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'):gsub('[xy]', function(c)
      return ('%x'):format(c == 'x' and vim.fn.rand() % 16 or 8 + vim.fn.rand() % 4)
    end))
  end,
}

--- Substitute variables vim.snippet does not know, plus the wrapped selection.
function M.resolve(body, selection)
  local function value(name, default, indent)
    if name == 'TM_SELECTED_TEXT' then
      if not selection then return default end
      return (escape(selection):gsub('\n', '\n' .. indent))
    end
    local fn = M.variables[name]
    if fn then return escape(tostring(fn())) end
  end
  local lines = vim.split(body, '\n', { plain = true })
  for i, line in ipairs(lines) do
    local indent = line:match('^%s*')
    local function replace(whole, slashes, name, default)
      if #slashes % 2 == 1 then return whole end -- escaped dollar
      local v = value(name, default, indent)
      return v and (slashes .. v) or whole
    end
    line = line:gsub('((\\*)%${([%u_]+)})', function(w, s, n) return replace(w, s, n, '') end)
    line = line:gsub('((\\*)%${([%u_]+):([^{}]*)})', replace)
    line = line:gsub('((\\*)%$([%u_]+))', function(w, s, n) return replace(w, s, n, '') end)
    lines[i] = line
  end
  return table.concat(lines, '\n')
end

-- expansion ------------------------------------------------------------------
--- Trigger ending at the cursor: returns the snippet and the trigger's length.
function M.expandable()
  local col = api.nvim_win_get_cursor(0)[2]
  local before = api.nvim_get_current_line():sub(1, col)
  local best
  for trigger, s in pairs(M.get()) do
    if before:sub(- #trigger) == trigger and (not best or #trigger > #best.trigger) then
      local prev = before:sub(- #trigger - 1, - #trigger - 1)
      if not (trigger:match('^[%w_]') and prev:match('[%w_%.$\128-\255]')) then best = s end
    end
  end
  return best, best and #best.trigger or 0
end

local function expand_body(body, selection)
  local ok, e = pcall(vim.snippet.expand, M.resolve(body, selection))
  if not ok then notify('bad snippet: ' .. tostring(e):gsub('^.-:%d+: ', ''), 4) end
  return ok
end

function M.expand()
  local s, len = M.expandable()
  if not s then return false end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  api.nvim_buf_set_text(0, row - 1, col - len, row - 1, col, {})
  api.nvim_win_set_cursor(0, { row, col - len })
  return expand_body(s.body)
end

local function sorted(filter)
  local list = {}
  for _, s in pairs(M.get()) do if not filter or filter(s) then list[#list + 1] = s end end
  table.sort(list, function(a, b) return a.trigger < b.trigger end)
  return list
end

local function choose(list, prompt, fn)
  if #list == 0 then return notify('no snippets for this filetype') end
  vim.ui.select(list, {
    prompt = prompt,
    format_item = function(s)
      return ('%-14s %s'):format(s.trigger, s.desc)
    end
  }, function(s) if s then fn(s) end end)
end

--- Turn an empty (indent only) line into the expansion.
local function expand_on_line(row, indent, body, selection)
  api.nvim_buf_set_lines(0, row - 1, row, false, { indent })
  api.nvim_win_set_cursor(0, { row, #indent })
  local function run() expand_body(body, selection) end
  if api.nvim_get_mode().mode:match('^i') then return run() end
  -- expand only once insert mode is really active, or the cursor lands one column short
  api.nvim_create_autocmd('InsertEnter', { once = true, callback = vim.schedule_wrap(run) })
  vim.cmd('startinsert!')
end

function M.insert(trigger)
  local function run(s)
    local row = api.nvim_win_get_cursor(0)[1]
    local line = api.nvim_get_current_line()
    if line:match('^%s*$') then return expand_on_line(row, line, s.body) end
    api.nvim_buf_set_lines(0, row, row, false, { '' })
    expand_on_line(row + 1, line:match('^%s*'), s.body)
  end
  if trigger then
    local s = M.get()[trigger]
    return s and run(s)
  end
  choose(sorted(), 'Insert snippet', run)
end

local function visual_lines()
  local a, b = vim.fn.line('v'), vim.fn.line('.')
  if a > b then a, b = b, a end
  api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  return a, b
end

--- Remove the common indentation, then express the rest with tabs.
local function normalize(lines)
  local common
  for _, l in ipairs(lines) do
    if l:match('%S') then
      local ind = l:match('^%s*')
      if not common or #ind < #common then common = ind end
    end
  end
  common = common or ''
  local sw = vim.fn.shiftwidth()
  local out = vim.tbl_map(function(l)
    l = l:sub(#common + 1)
    local spaces = l:match('^ *')
    return string.rep('\t', math.floor(#spaces / sw)) .. string.rep(' ', #spaces % sw) .. l:sub(#spaces + 1)
  end, lines)
  return out, common
end

--- Wrap the selected lines in a snippet that uses $TM_SELECTED_TEXT.
function M.wrap(trigger)
  local a, b = visual_lines()
  local lines, indent = normalize(api.nvim_buf_get_lines(0, a - 1, b, false))
  local buf = api.nvim_get_current_buf()
  local function run(s)
    if api.nvim_get_current_buf() ~= buf then return end
    api.nvim_buf_set_lines(0, a - 1, b, false, { indent })
    expand_on_line(a, indent, s.body, table.concat(lines, '\n'))
  end
  if trigger then
    local s = M.get()[trigger]
    return s and run(s)
  end
  choose(sorted(function(s) return s.body:find('TM_SELECTED_TEXT') ~= nil end), 'Wrap with', run)
end

-- authoring -------------------------------------------------------------------
local function target_file(ft) return fs.joinpath(M.dir(), ft .. '.snippets') end

local function blocks(ft, entries)
  local out = {}
  for _, s in ipairs(entries) do
    out[#out + 1] = 'snippet ' .. s.trigger .. (s.desc ~= '' and (' ' .. s.desc) or '')
    for _, l in ipairs(vim.split(s.body, '\n', { plain = true })) do out[#out + 1] = '\t' .. l end
  end
  return out
end

--- Write snippets into the user file, replacing blocks with the same trigger.
function M.save(ft, entries)
  local file = target_file(ft)
  local names = {}
  for _, s in ipairs(entries) do
    local ok, e = pcall(vim.lsp._snippet_grammar.parse, M.resolve(s.body, 'x'))
    if not ok then return false, s.trigger .. ': ' .. tostring(e):sub(1, 120) end
    names[s.trigger] = true
  end
  local kept, skipping = {}, false
  local old = read(file)
  if old then
    for _, line in ipairs(vim.split((old:gsub('\n$', '')), '\n', { plain = true })) do
      local trigger = line:match('^snippet%s+(%S+)')
      if trigger then
        skipping = names[trigger] == true
      elseif line ~= '' and line:sub(1, 1) ~= '\t' then
        skipping = false
      end
      if not skipping then kept[#kept + 1] = line end
    end
  end
  vim.list_extend(kept, blocks(ft, entries))
  vim.fn.mkdir(M.dir(), 'p')
  local fd, e = io.open(file, 'w')
  if not fd then return false, e end
  fd:write(table.concat(kept, '\n') .. '\n')
  fd:close()
  cache = {}
  return true
end

--- Replace the selection with the next free ${n:text}.
local function make_placeholder()
  local a, b = vim.fn.getpos('v'), vim.fn.getpos('.')
  local region = vim.fn.getregionpos(a, b, { type = 'v' })
  api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  if #region ~= 1 then return notify('select within one line', 3) end
  local row, sc = region[1][1][2] - 1, region[1][1][3] - 1
  local line = api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  local ec = math.min(region[1][2][3], #line)
  local text = line:sub(sc + 1, ec)
  local max, same = 0, nil
  for _, l in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    for n, t in l:gmatch('%${(%d+):([^}]*)}') do
      max = math.max(max, tonumber(n))
      if t == text then same = n end
    end
  end
  -- repeating a text mirrors the existing placeholder
  local new = same and ('$' .. same) or ('${%d:%s}'):format(max + 1, text)
  api.nvim_buf_set_text(0, row, sc, row, ec, { new })
end

--- Open an editor pre-filled with `lines` (usually the selection). :w saves.
function M.new(lines, ft)
  ft = ft or (vim.bo.filetype ~= '' and vim.bo.filetype or 'all')
  local body = { '' }
  if lines and #lines > 0 then
    body = vim.tbl_map(function(l) return (l:gsub('[\\$]', '\\%0')) end, (normalize(lines)))
  end
  local content = { '# ' .. ft .. ': name it, then :w. Select text and press <CR> to make it a placeholder.',
    'snippet trigger Description' }
  for _, l in ipairs(body) do content[#content + 1] = '\t' .. l end
  vim.cmd('botright new')
  local buf = api.nvim_get_current_buf()
  api.nvim_buf_set_name(buf, 'esnip://new/' .. ft .. '/' .. buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = 'acwrite', 'wipe', false
  vim.bo[buf].expandtab, vim.bo[buf].tabstop, vim.bo[buf].shiftwidth = false, 4, 4
  api.nvim_buf_set_lines(buf, 0, -1, false, content)
  vim.bo[buf].filetype = 'snippets'
  vim.bo[buf].modified = false
  api.nvim_win_set_cursor(0, { 2, 8 })
  U.map('x', '<CR>', make_placeholder, { buffer = buf, desc = 'Esnip: placeholder' })
  U.map('n', 'q', '<cmd>bwipeout!<cr>', { buffer = buf, nowait = true })
  api.nvim_create_autocmd('BufWriteCmd', {
    buffer = buf,
    callback = function()
      local entries = M.parse(table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), '\n'))
      if #entries == 0 then return notify('no "snippet <trigger>" block with a tab-indented body', 3) end
      for _, s in ipairs(entries) do
        if s.trigger == 'trigger' then return notify('replace "trigger" with your own word', 3) end
        if s.body == '' then return notify('empty body: indent it with a Tab', 3) end
      end
      local ok, e = M.save(ft, entries)
      if not ok then return notify(e, 4) end
      vim.bo[buf].modified = false
      notify('saved to ' .. vim.fn.fnamemodify(target_file(ft), ':~'))
      vim.schedule(function() if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end end)
    end
  })
  return buf
end

function M.edit(ft)
  ft = ft or (vim.bo.filetype ~= '' and vim.bo.filetype or 'all')
  vim.fn.mkdir(M.dir(), 'p')
  vim.cmd.split(vim.fn.fnameescape(target_file(ft)))
  vim.bo.expandtab = false
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  cache = {}
  local group = api.nvim_create_augroup('esnip', { clear = true })
  api.nvim_create_autocmd('BufWritePost', { group = group, pattern = { '*.snippets', '*.json' }, callback = M.reload })
  -- leaving insert for normal mode ends the snippet session
  api.nvim_create_autocmd('InsertLeave', {
    group = group,
    callback = function()
      vim.defer_fn(function()
        if api.nvim_get_mode().mode == 'n' and vim.snippet.active() then vim.snippet.stop() end
      end, 50)
    end
  })
  -- Ecomp, when enabled, takes over <Tab> and calls expandable()
  U.map('i', '<Tab>', function()
    if vim.fn.pumvisible() == 1 then return '<C-n>' end
    if vim.snippet.active({ direction = 1 }) then return '<Cmd>lua vim.snippet.jump(1)<CR>' end
    if cfg.tab_expand and M.expandable() then return '<Cmd>lua require("esnip").expand()<CR>' end
    return '<Tab>'
  end, { expr = true, desc = 'Esnip: expand or jump' })
  local k = cfg.keys
  U.map('n', k.new, function() M.new() end, { desc = 'Esnip: new snippet' })
  U.map('x', k.new, function()
    local a, b = visual_lines()
    M.new(api.nvim_buf_get_lines(0, a - 1, b, false))
  end, { desc = 'Esnip: snippet from selection' })
  U.map('n', k.edit, function() M.edit() end, { desc = 'Esnip: edit my snippets' })
  U.map('n', k.insert, function() M.insert() end, { desc = 'Esnip: insert' })
  U.map('x', k.wrap, function() M.wrap() end, { desc = 'Esnip: wrap selection' })
  api.nvim_create_user_command('Esnip', function(a)
    local sub, arg = a.fargs[1], a.fargs[2]
    if sub == 'add' then
      M.new(a.range > 0 and api.nvim_buf_get_lines(0, a.line1 - 1, a.line2, false) or nil, arg)
    elseif sub == 'edit' then
      M.edit(arg)
    elseif sub == 'reload' then
      M.reload()
    else
      M.insert()
    end
  end, { nargs = '*', range = true, complete = function() return { 'add', 'edit', 'insert', 'reload' } end })
end

M.tab_expand = function() return cfg.tab_expand end
return M
