-- Ekeys: Helix-style key popup in the bottom-right corner.
local U = require('epack.util')
local api = vim.api
local M = {}

local defaults = {
  delay = 150,     -- ms before the popup appears; fast typing never shows it
  registers = true, -- show register contents after <C-r> (insert, command line, picker) and after "
  clipboard_preview = false, -- also read + and * to show their contents
  triggers = { n = { '<leader>', 'g', 'z', '[', ']', '<C-w>' }, x = { '<leader>', 'g', 'z', '[', ']' } },
  helix_goto = false, -- gh line start, gl line end, ge last line (replaces Vim's gh and ge)
  groups = {
    ['<leader>b'] = 'buffers', ['<leader>c'] = 'code', ['<leader>d'] = 'debug', ['<leader>f'] = 'find',
    ['<leader>g'] = 'git', ['<leader>l'] = 'lsp', ['<leader>m'] = 'markdown', ['<leader>v'] = 'notes', ['<leader>n'] = 'snippets', ['<leader>j'] = 'file marks', ['<leader>o'] = 'tasks', ['<leader><Tab>'] = 'tabs', ['<leader>s'] = 'search / syntax',
    ['<leader>t'] = 'terminal', ['<leader>u'] = 'interface', gs = 'surround', gr = 'lsp', gc = 'comment',
  },
}
local cfg

local builtin = {
  g = { g = 'first line', d = 'local declaration', D = 'global declaration', f = 'file under cursor',
    x = 'open with system', i = 'last insert', v = 'last selection', u = 'lowercase', U = 'uppercase',
    q = 'format', w = 'format, keep cursor', c = 'comment', J = 'join without space', ['_'] = 'last non-blank',
    [';'] = 'older change', t = 'next tab', T = 'previous tab', O = 'document symbols' },
  z = { z = 'center line', t = 'line to top', b = 'line to bottom', a = 'toggle fold', o = 'open fold',
    c = 'close fold', R = 'open all folds', M = 'close all folds', g = 'add to dictionary', ['='] = 'spelling' },
  ['['] = { d = 'diagnostic', q = 'quickfix', b = 'buffer', ['('] = 'unclosed (', ['{'] = 'unclosed {', s = 'misspelling' },
  [']'] = { d = 'diagnostic', q = 'quickfix', b = 'buffer', [')'] = 'unclosed )', ['}'] = 'unclosed }', s = 'misspelling' },
  ['<C-w>'] = { s = 'split', v = 'vertical split', q = 'quit window', o = 'only window', h = 'go left',
    j = 'go down', k = 'go up', l = 'go right', w = 'next window', ['='] = 'equal size', T = 'to new tab',
    H = 'move far left', J = 'move to bottom', K = 'move to top', L = 'move far right' },
}

local function raw(keys)
  return api.nvim_replace_termcodes((keys:gsub('<[Ll]eader>', vim.g.mapleader or '\\')), true, true, true)
end

--- Mappings usable in `mode`, keyed by their raw keys. Buffer maps win.
local function mappings(mode)
  local out = {}
  local function add(list)
    for _, m in ipairs(list) do
      local lhs = m.lhsraw or raw(m.lhs)
      if not (m.desc and m.desc:find('^Ekeys trigger')) and not m.lhs:find('^<Plug>') and not m.lhs:find('^<SNR>') then
        out[lhs] = m
      end
    end
  end
  add(api.nvim_get_keymap(mode))
  add(api.nvim_buf_get_keymap(0, mode))
  return out
end

--- Entries that can follow `prefix`: { key, desc, more }
function M.entries(prefix, mode)
  local maps = mappings(mode)
  local out = {}
  for name, list in pairs(builtin) do
    if raw(name) == prefix then
      for key, desc in pairs(list) do out[raw(key)] = { desc = desc } end
    end
  end
  for lhs, m in pairs(maps) do
    if #lhs > #prefix and lhs:sub(1, #prefix) == prefix then
      local rest = lhs:sub(#prefix + 1)
      -- one key may be several bytes (special keys, unicode)
      local first = rest:byte(1) == 128 and rest:sub(1, 3) or vim.fn.strcharpart(rest, 0, 1)
      local e = out[first] or {}
      out[first] = e
      if rest == first then
        local desc = m.desc or m.rhs or ''
        -- keep our short label over the long text of Neovim's default mappings
        local default = desc:find('^vim%.') or desc:find('^Opens ') or desc:find('^Toggle comment')
        if not (e.desc and default) then e.desc = desc end
      else
        e.more = true
      end
    end
  end
  local names = {}
  for k, v in pairs(cfg.groups) do names[raw(k)] = v end
  local list = {}
  for key, e in pairs(out) do
    if e.more and names[prefix .. key] then e.desc = names[prefix .. key] end
    local label = vim.fn.keytrans(key)
    list[#list + 1] = { key = key, label = label, more = e.more,
      desc = (e.more and '+' or '') .. ((e.desc and e.desc ~= '') and e.desc or (e.more and 'more' or '')) }
  end
  table.sort(list, function(a, b)
    local la, lb = a.label:lower(), b.label:lower()
    if la == lb then return a.label > b.label end
    return la < lb
  end)
  return list
end

local ui = { buf = nil, win = nil, top = 1 }

local function hide()
  if ui.win and api.nvim_win_is_valid(ui.win) then pcall(api.nvim_win_close, ui.win, true) end
  ui.win = nil
end

local function show(prefix, list, title_text)
  -- fold runs of numbered entries (buffer 1..9) into one row
  local folded, digits = {}, {}
  for _, e in ipairs(list) do
    if e.label:match('^%d$') and not e.more then digits[#digits + 1] = e else folded[#folded + 1] = e end
  end
  if #digits > 2 and not title_text then
    table.insert(folded, 1, { label = digits[1].label .. '-' .. digits[#digits].label,
      desc = (digits[1].desc:gsub('%s*%d+$', ' 1-9')) })
    list = folded
  end
  local keyw = 1
  for _, e in ipairs(list) do keyw = math.max(keyw, api.nvim_strwidth(e.label)) end
  local lines, width = {}, 24
  for _, e in ipairs(list) do
    local desc = e.desc:gsub('\n', ' ')
    if api.nvim_strwidth(desc) > 40 then desc = vim.fn.strcharpart(desc, 0, 39) .. '…' end
    local line = ' ' .. e.label .. string.rep(' ', keyw - api.nvim_strwidth(e.label)) .. '  ' .. desc .. ' '
    lines[#lines + 1] = line
    width = math.max(width, api.nvim_strwidth(line))
  end
  local max = math.max(3, vim.o.lines - vim.o.cmdheight - 5)
  local height = math.max(1, math.min(#lines, max))
  ui.top = math.max(1, math.min(ui.top, #lines - height + 1))
  if not (ui.buf and api.nvim_buf_is_valid(ui.buf)) then ui.buf = api.nvim_create_buf(false, true) end
  api.nvim_buf_set_lines(ui.buf, 0, -1, false, vim.list_slice(lines, ui.top, ui.top + height - 1))
  local ns = api.nvim_create_namespace('ekeys')
  api.nvim_buf_clear_namespace(ui.buf, ns, 0, -1)
  for i = 1, math.min(height, #lines) do
    local e = list[ui.top + i - 1]
    api.nvim_buf_set_extmark(ui.buf, ns, i - 1, 1, { end_col = 1 + #e.label, hl_group = 'EkeysKey' })
    if e.more then
      api.nvim_buf_set_extmark(ui.buf, ns, i - 1, 3 + #e.label + keyw - api.nvim_strwidth(e.label),
        { end_row = i, end_col = 0, hl_group = 'EkeysGroup', strict = false })
    end
  end
  local title = title_text or vim.fn.keytrans(prefix)
  -- sit above ui2's message window when it is showing
  local bottom = vim.o.lines - vim.o.cmdheight - 1
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    local c = api.nvim_win_get_config(w)
    if c.relative ~= '' and not c.hide and vim.bo[api.nvim_win_get_buf(w)].filetype == 'msg' then
      local above = bottom - api.nvim_win_get_height(w) - 2
      if above > height + 2 then bottom = above end
    end
  end
  local conf = { relative = 'editor', anchor = 'SE', style = 'minimal', border = U.border, focusable = false,
    zindex = 250, width = math.min(width, vim.o.columns - 4), height = height,
    row = bottom, col = vim.o.columns, title = ' ' .. title .. ' ', title_pos = 'left' }
  if ui.win and api.nvim_win_is_valid(ui.win) then
    api.nvim_win_set_config(ui.win, conf)
  else
    ui.win = api.nvim_open_win(ui.buf, false, conf)
  end
  vim.cmd('redraw')
end

-- registers --------------------------------------------------------------------
local order = '"+*0123456789abcdefghijklmnopqrstuvwxyz-.:%#/='

--- Non-empty registers as popup entries.
function M.registers()
  local list = {}
  for name in order:gmatch('.') do
    local text = ''
    if name == '=' then
      text = 'expression…'
    elseif (name == '+' or name == '*') and not cfg.clipboard_preview then
      -- reading these runs an external program, so only offer them
      text = vim.fn.has('clipboard_working') == 1 and 'system clipboard' or ''
    else
      local ok, value = pcall(vim.fn.getreg, name)
      text = ok and value or ''
    end
    if text ~= '' then
      local line = vim.trim((text:sub(1, 200):gsub('\n', '⏎'):gsub('%c', ' ')))
      list[#list + 1] = { label = name, key = name, desc = line }
    end
  end
  return list
end

--- Show the registers and wait for a key. Returns nil when cancelled.
function M.pick_register(prefix)
  ui.top = 1
  local quiet = vim.fn.reg_executing() ~= ''
    or vim.wait(cfg.delay, function() return vim.fn.getchar(1) ~= 0 end, 5)
  while true do
    if not quiet then show(prefix, M.registers(), 'Registers') end
    local ok, key = pcall(vim.fn.getcharstr)
    if ok and key == vim.keycode('<C-d>') then
      ui.top, quiet = ui.top + 5, false
    elseif ok and key == vim.keycode('<C-u>') then
      ui.top, quiet = math.max(1, ui.top - 5), false
    else
      hide()
      if not ok or key == '\27' or key == '\3' then return nil end
      return key
    end
  end
end

local function register_maps()
  local ctrl_r = vim.keycode('<C-r>')
  -- insert and command line: hand the keys back so the builtin insert (and `.`) work
  U.map({ 'i', 'c' }, '<C-r>', function()
    local key = M.pick_register(ctrl_r)
    if not key then return vim.cmd('redraw') end
    local keys = ctrl_r .. key
    -- <C-r><C-r>x, <C-r><C-o>x and <C-r><C-p>x take one key more
    if key == ctrl_r or key == vim.keycode('<C-o>') or key == vim.keycode('<C-p>') then
      local ok, more = pcall(vim.fn.getcharstr)
      if not ok or more == '\27' then return end
      keys = keys .. more
    end
    api.nvim_feedkeys(keys, 'ni', false)
  end, { desc = 'Ekeys: registers', silent = false })
  U.map({ 'n', 'x' }, '"', function()
    local count = vim.v.count
    local key = M.pick_register('"')
    if not key then return vim.cmd('redraw') end
    api.nvim_feedkeys((count > 0 and count or '') .. '"' .. key, 'ni', false)
  end, { desc = 'Ekeys: registers', nowait = true })
end

--- Read keys after `prefix`. Returns the full sequence to run, or nil when cancelled.
local function collect(prefix, mode)
  local seq = prefix
  ui.top = 1
  while true do
    local list = M.entries(seq, mode)
    if #list == 0 then return seq end
    local shown = ui.win ~= nil
    local typed = vim.fn.reg_executing() ~= ''
      or (not shown and vim.wait(cfg.delay, function() return vim.fn.getchar(1) ~= 0 end, 5))
    if not typed then show(seq, list) end
    local ok, key = pcall(vim.fn.getcharstr)
    if not ok or key == '\27' or key == '\3' then return nil end
    if key == vim.keycode('<BS>') then
      if seq == prefix then return nil end
      seq = seq:sub(1, -2)
    elseif key == vim.keycode('<C-d>') and #list > 1 then
      ui.top = ui.top + 5
    elseif key == vim.keycode('<C-u>') and ui.top > 1 then
      ui.top = ui.top - 5
    elseif key == '\r' and mappings(mode)[seq] then
      return seq
    else
      seq, ui.top = seq .. key, 1
      local deeper = false
      for _, e in ipairs(list) do if e.key == key and e.more then deeper = true end end
      if not deeper then return seq end
    end
  end
end

local function trigger_mode() return api.nvim_get_mode().mode:match('^[vV\22]') and 'x' or 'n' end

local attach

local function detach(buf)
  for mode, keys in pairs(cfg.triggers) do
    for _, key in ipairs(keys) do
      local lhs = key:gsub('<leader>', vim.g.mapleader or '\\')
      api.nvim_buf_call(buf, function()
        local m = vim.fn.maparg(lhs, mode, false, true)
        if m.buffer == 1 and (m.desc or ''):find('^Ekeys trigger') then pcall(vim.keymap.del, mode, lhs, { buffer = buf }) end
      end)
    end
  end
end

function M.run(key)
  local mode = trigger_mode()
  local count, reg, buf = vim.v.count, vim.v.register, api.nvim_get_current_buf()
  local prefix = raw(key)
  local ok, seq = pcall(collect, prefix, mode)
  hide()
  if not ok then return U.notify(seq, 4, 'Ekeys') end
  if not seq then return vim.cmd('redraw') end
  local head = ''
  if reg ~= '"' then head = '"' .. reg end
  if count > 0 then head = head .. count end
  -- run without our triggers so the sequence reaches the real mapping or command
  detach(buf)
  local restored = false
  local function restore()
    if restored then return end
    restored = true
    if api.nvim_buf_is_valid(buf) then attach(buf) end
  end
  api.nvim_create_autocmd('SafeState', { once = true, callback = restore })
  vim.defer_fn(restore, 1000)
  api.nvim_feedkeys(head .. seq, 'mi', false)
end

attach = function(buf)
  if not api.nvim_buf_is_valid(buf) then return end
  local bt = vim.bo[buf].buftype
  if bt == 'prompt' or bt == 'terminal' then return end
  api.nvim_buf_call(buf, function()
    for mode, keys in pairs(cfg.triggers) do
      for _, key in ipairs(keys) do
        local lhs = key:gsub('<leader>', vim.g.mapleader or '\\')
        local m = vim.fn.maparg(lhs, mode, false, true)
        -- never replace a buffer mapping that belongs to someone else
        if not (m.buffer == 1) then
          vim.keymap.set(mode, lhs, function() M.run(key) end,
            { buffer = buf, nowait = true, silent = true, desc = 'Ekeys trigger ' .. key })
        end
      end
    end
  end)
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  U.links({ EkeysKey = 'EpackKey', EkeysGroup = 'EpackAccent' })
  if cfg.registers then register_maps() end
  if cfg.helix_goto then
    for lhs, map in pairs({ gh = { '0', 'line start' }, gl = { '$', 'line end' }, ge = { 'G', 'last line' } }) do
      U.map({ 'n', 'x', 'o' }, lhs, map[1], { desc = map[2] })
    end
  end
  local group = api.nvim_create_augroup('ekeys', { clear = true })
  api.nvim_create_autocmd({ 'BufEnter', 'FileType' }, { group = group, callback = function(ev)
    vim.schedule(function() attach(ev.buf) end)
  end })
  attach(api.nvim_get_current_buf())
end

return M
