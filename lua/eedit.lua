-- Eedit: auto pairs, surround, move/duplicate lines, trim whitespace.
local U = require('epack.util')
local api = vim.api
local M = {}

local defaults = {
  pairs = true, surround = true, move = true,
  trim_on_save = false,
  disabled_filetypes = { 'etree', 'egit' },
  no_single_quote = { 'rust', 'lisp', 'scheme', 'racket', 'clojure', 'fennel', 'janet', 'text', 'markdown', 'tex' },
  no_backtick = { 'lisp', 'scheme', 'racket', 'clojure', 'janet' }, -- quasiquote, not a pair
  keys = { add = 'gsa', delete = 'gsd', replace = 'gsr' },
}
local cfg

-- pairs ----------------------------------------------------------------------
local open = { ['('] = ')', ['['] = ']', ['{'] = '}' }
local close = { [')'] = true, [']'] = true, ['}'] = true }
local LEFT, RIGHT = '<C-g>U<Left>', '<C-g>U<Right>'

local function active()
  return vim.bo.buftype == '' and not vim.b.eedit_disable
    and not vim.list_contains(cfg.disabled_filetypes, vim.bo.filetype)
end

local function around()
  local line = api.nvim_get_current_line()
  local col = api.nvim_win_get_cursor(0)[2]
  return line:sub(1, col), line:sub(col + 1)
end

function M.on_open(char)
  if not active() then return char end
  local before, after = around()
  if before:sub(-1) == '\\' or after:match('^[%w_\128-\255]') then return char end
  return char .. open[char] .. LEFT
end

function M.on_close(char)
  if not active() then return char end
  local _, after = around()
  return after:sub(1, 1) == char and RIGHT or char
end

function M.on_quote(q)
  if not active() or (q == "'" and vim.list_contains(cfg.no_single_quote, vim.bo.filetype))
    or (q == '`' and vim.list_contains(cfg.no_backtick, vim.bo.filetype)) then
    return q
  end
  local before, after = around()
  if before:sub(-2) == q .. q and after:sub(1, 1) ~= q then
    -- triple quotes: close them for python, leave markdown fences alone
    if q == '"' and vim.bo.filetype == 'python' then return q .. q:rep(3) .. LEFT:rep(3) end
    return q
  end
  if after:sub(1, 1) == q then return RIGHT end
  if before:match('[%w_\\\128-\255]$') or before:sub(-1) == q or after:match('^[%w_\128-\255]') then return q end
  return q .. q .. LEFT
end

local function between_pair()
  local before, after = around()
  local a, b = before:sub(-1), after:sub(1, 1)
  return (open[a] and open[a] == b) or ((a == '"' or a == "'" or a == '`') and a == b)
end

function M.bs()
  if active() and between_pair() then return '<BS><Del>' end
  return '<BS>'
end

--- Keys for Enter: opens an indented line between a bracket pair.
function M.cr()
  if cfg and cfg.pairs and active() then
    local before, after = around()
    local a = before:sub(-1)
    if open[a] and open[a] == after:sub(1, 1) then return '<CR><C-o>O' end
  end
  return '<CR>'
end

-- surround -------------------------------------------------------------------
local aliases = { b = ')', B = '}', r = ']', q = '"', a = '>' }
local brackets = { ['('] = ')', ['['] = ']', ['{'] = '}', ['<'] = '>' }
local openers = { [')'] = '(', [']'] = '[', ['}'] = '{', ['>'] = '<' }

local function getchar()
  local ok, c = pcall(vim.fn.getcharstr)
  if not ok or c == '\27' then return end
  return c
end

local function prompt(text)
  local ok, value = pcall(vim.fn.input, text)
  return ok and value ~= '' and value or nil
end

--- The text to put left and right for a surround character.
local function sides(char)
  if char == 't' then
    local tag = prompt('Tag: ')
    if not tag then return end
    return '<' .. tag .. '>', '</' .. tag:match('^[^%s]+') .. '>'
  end
  if char == 'f' then
    local name = prompt('Function: ')
    if not name then return end
    return name .. '(', ')'
  end
  char = aliases[char] or char
  if brackets[char] then return char .. ' ', ' ' .. brackets[char] end -- opening form adds spaces
  if openers[char] then return openers[char], char end
  return char, char
end

--- Positions of the surrounding pair: { row, col, len } for both ends (0-based).
local function locate(char)
  local key = aliases[char] or char
  if openers[key] then key = openers[key] end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local line = api.nvim_get_current_line()
  if brackets[key] then
    local o, c = '\\V' .. key, '\\V' .. brackets[key]
    local here = line:sub(col + 1, col + 1)
    local from = vim.fn.searchpairpos(o, '', c, here == key and 'bcnW' or 'bnW')
    if from[1] == 0 then return end
    api.nvim_win_set_cursor(0, { from[1], from[2] - 1 })
    local to = vim.fn.searchpairpos(o, '', c, 'nW')
    api.nvim_win_set_cursor(0, { row, col })
    if to[1] == 0 then return end
    return { from[1] - 1, from[2] - 1, 1 }, { to[1] - 1, to[2] - 1, 1 }
  end
  if key == 't' then
    local view = vim.fn.winsaveview()
    vim.cmd('normal! vat\27')
    local s, e = api.nvim_buf_get_mark(0, '<'), api.nvim_buf_get_mark(0, '>')
    vim.fn.winrestview(view)
    if s[1] == e[1] and s[2] == e[2] then return end
    local first = api.nvim_buf_get_lines(0, s[1] - 1, s[1], false)[1]
    local last = api.nvim_buf_get_lines(0, e[1] - 1, e[1], false)[1]
    local open_tag = first:sub(s[2] + 1):match('^<[^>]*>')
    local close_tag = last:sub(1, e[2] + 1):match('</[^<>]*>$')
    if not (open_tag and close_tag) then return end
    return { s[1] - 1, s[2], #open_tag }, { e[1] - 1, e[2] + 1 - #close_tag, #close_tag }
  end
  -- quotes and other single characters pair up left to right on the current line
  local found, i = {}, 1
  while true do
    local p = line:find(key, i, true)
    if not p then break end
    if line:sub(p - 1, p - 1) ~= '\\' then found[#found + 1] = p - 1 end
    i = p + #key
  end
  for n = 1, #found - 1, 2 do
    if col <= found[n + 1] then return { row - 1, found[n], #key }, { row - 1, found[n + 1], #key } end
  end
end

local function change(from, to, left, right)
  api.nvim_buf_set_text(0, to[1], to[2], to[1], to[2] + to[3], { right })
  api.nvim_buf_set_text(0, from[1], from[2], from[1], from[2] + from[3], { left })
  api.nvim_win_set_cursor(0, { from[1] + 1, from[2] })
end

-- characters are remembered so that `.` repeats without asking again
local pending = {}

function M.op_delete()
  pending.old = pending.old or getchar()
  if not pending.old then return end
  local from, to = locate(pending.old)
  if not from then return U.notify('no surrounding ' .. pending.old, nil, 'Eedit') end
  change(from, to, '', '')
end

function M.op_replace()
  pending.old = pending.old or getchar()
  if not pending.old then return end
  local from, to = locate(pending.old)
  if not from then return U.notify('no surrounding ' .. pending.old, nil, 'Eedit') end
  if not pending.left then
    local c = getchar()
    if not c then return end
    pending.left, pending.right = sides(c)
  end
  if pending.left then change(from, to, pending.left, pending.right) end
end

function M.op_add(kind)
  if not pending.left then
    local c = getchar()
    if not c then return end
    pending.left, pending.right = sides(c)
  end
  if not pending.left then return end
  local s, e = api.nvim_buf_get_mark(0, '['), api.nvim_buf_get_mark(0, ']')
  local last = api.nvim_buf_get_lines(0, e[1] - 1, e[1], false)[1]
  local sc, ec = s[2], math.min(e[2], math.max(#last - 1, 0))
  if kind == 'line' then
    local first = api.nvim_buf_get_lines(0, s[1] - 1, s[1], false)[1]
    sc, ec = #first:match('^%s*'), math.max(#last - 1, 0)
  end
  if #last > 0 then ec = ec + vim.str_utf_end(last, ec + 1) + 1 end
  api.nvim_buf_set_text(0, e[1] - 1, ec, e[1] - 1, ec, { pending.right })
  api.nvim_buf_set_text(0, s[1] - 1, sc, s[1] - 1, sc, { pending.left })
  api.nvim_win_set_cursor(0, { s[1], sc })
end

local function operator(name, motion)
  return function()
    pending = {}
    vim.o.operatorfunc = "v:lua.require'eedit'." .. name
    return 'g@' .. (motion or '')
  end
end

-- lines ------------------------------------------------------------------------
local function visual_range()
  local a, b = vim.fn.line('v'), vim.fn.line('.')
  if a > b then a, b = b, a end
  return a, b
end

function M.move(step, visual)
  local a, b = vim.fn.line('.'), vim.fn.line('.')
  if visual then a, b = visual_range() api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false) end
  local count = vim.v.count1
  local dest = step > 0 and math.min(b + count, vim.fn.line('$')) or math.max(a - count - 1, 0)
  if (step > 0 and b == vim.fn.line('$')) or (step < 0 and a == 1) then
    if visual then vim.cmd('normal! gv') end
    return
  end
  local col = vim.fn.col('.')
  vim.cmd(('silent %d,%dmove %d'):format(a, b, dest))
  local first = step > 0 and dest - (b - a) or dest + 1
  local last = first + (b - a)
  vim.cmd(('silent %d,%dnormal! =='):format(first, last))
  if visual then
    vim.cmd(('normal! %dGV%dG'):format(first, last))
  else
    vim.fn.cursor(first, col)
  end
end

function M.duplicate(visual)
  local a, b = vim.fn.line('.'), vim.fn.line('.')
  if visual then a, b = visual_range() api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false) end
  local col = api.nvim_win_get_cursor(0)[2]
  api.nvim_buf_set_lines(0, b, b, false, api.nvim_buf_get_lines(0, a - 1, b, false))
  api.nvim_win_set_cursor(0, { b + 1, col })
end

function M.trim()
  if not vim.bo.modifiable or vim.bo.binary or vim.bo.filetype == 'markdown' or vim.bo.filetype == 'diff' then return end
  local view = vim.fn.winsaveview()
  vim.cmd([[keeppatterns keepjumps silent! %s/\s\+$//e]])
  vim.fn.winrestview(view)
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  if cfg.pairs then
    local function imap(lhs, fn) U.map('i', lhs, fn, { expr = true, desc = 'Eedit: pair' }) end
    for o in pairs(open) do imap(o, function() return M.on_open(o) end) end
    for c in pairs(close) do imap(c, function() return M.on_close(c) end) end
    for _, q in ipairs({ '"', "'", '`' }) do imap(q, function() return M.on_quote(q) end) end
    imap('<BS>', M.bs)
    imap('<CR>', M.cr) -- Ecomp, when enabled, takes over <CR> and calls M.cr()
  end
  if cfg.surround then
    local k = cfg.keys
    U.map('n', k.add, operator('op_add'), { expr = true, desc = 'Eedit: add surround' })
    U.map('x', k.add, operator('op_add'), { expr = true, desc = 'Eedit: surround selection' })
    U.map('n', k.delete, operator('op_delete', 'l'), { expr = true, desc = 'Eedit: delete surround' })
    U.map('n', k.replace, operator('op_replace', 'l'), { expr = true, desc = 'Eedit: replace surround' })
  end
  if cfg.move then
    for key, step in pairs({ ['<M-j>'] = 1, ['<M-k>'] = -1 }) do
      U.map('n', key, function() M.move(step) end, { desc = 'Eedit: move line' })
      U.map('x', key, function() M.move(step, true) end, { desc = 'Eedit: move selection' })
    end
    U.map('n', '<M-h>', '<<', { desc = 'Eedit: outdent' })
    U.map('n', '<M-l>', '>>', { desc = 'Eedit: indent' })
    U.map('x', '<M-h>', '<gv', { desc = 'Eedit: outdent' })
    U.map('x', '<M-l>', '>gv', { desc = 'Eedit: indent' })
    U.map('n', '<M-J>', function() M.duplicate() end, { desc = 'Eedit: duplicate line' })
    U.map('x', '<M-J>', function() M.duplicate(true) end, { desc = 'Eedit: duplicate selection' })
  end
  local group = api.nvim_create_augroup('eedit', { clear = true })
  if cfg.trim_on_save then api.nvim_create_autocmd('BufWritePre', { group = group, callback = M.trim }) end
  api.nvim_create_user_command('Etrim', M.trim, {})
end

return M
