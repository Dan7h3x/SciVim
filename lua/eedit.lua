-- Eedit: auto pairs, surround, move/duplicate lines, trim whitespace.
local U = require('epack.util')
local api = vim.api
local M = {}

local defaults = {
  pairs = true, surround = true, move = true,
  trim_on_save = false,
  disabled_filetypes = { 'etree', 'egit' },
  tags = { 'html', 'xml', 'javascriptreact', 'typescriptreact', 'vue', 'svelte', 'php' }, -- close <tag> on >
  endwise = true,       -- Enter after then / do / function() adds end, fi or done
  comments = true,      -- close /* and <!-- , and ``` fences in Markdown
  generics = { 'rust', 'cpp', 'java', 'cs', 'typescript' }, -- pair < > after a CamelCase type name
  fast_wrap = '<M-e>',  -- move the closing character past the next word or group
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

local function count(text, char)
  return select(2, text:gsub(vim.pesc(char), ''))
end

--- before/after with the insides of other strings blanked, so their brackets are not counted.
--- Inside a string the raw text is returned.
local function code_around()
  local before, after = around()
  local line, col = before .. after, #before
  local masked = line:gsub('\\.', '  ')
  local inside = false
  local i = 1
  while i <= #masked do
    local c = masked:sub(i, i)
    -- an apostrophe after a word is not the start of a string
    if c == '"' or c == '`' or (c == "'" and not masked:sub(i - 1, i - 1):match('[%w_]')) then
      local j = masked:find(c, i + 1, true)
      if j then
        if col >= i and col < j then inside = true end
        masked = masked:sub(1, i) .. string.rep(' ', j - i - 1) .. masked:sub(j)
        i = j
      end
    end
    i = i + 1
  end
  if inside then return before, after end
  return masked:sub(1, col), masked:sub(col + 1)
end

--- Is the cursor inside a string or comment according to treesitter?
local function in_text()
  local ok, parser = pcall(vim.treesitter.get_parser, 0)
  if not ok or not parser then return false end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  if col == 0 then return false end
  parser:parse({ row - 1, row })
  local good, node = pcall(vim.treesitter.get_node, { pos = { row - 1, col - 1 } })
  while good and node do
    local t = node:type()
    if t:find('comment') then return true end
    if t:find('string') and not t:find('interpolation') then
      -- right after the closing quote we are outside again
      local _, _, er, ec = node:range()
      return er > row - 1 or ec > col
    end
    if t:find('interpolation') or t:find('substitution') then return false end
    node = node:parent()
  end
  return false
end

function M.on_open(char)
  if not active() then return char end
  local before, after = around()
  if before:sub(-1) == '\\' or after:match('^[%w_\128-\255%$\'"`]') then return char end
  -- there is already a closer waiting for this opener
  local _, rest = code_around()
  if count(rest, open[char]) > count(rest, char) then return char end
  return char .. open[char] .. LEFT
end

function M.on_close(char)
  if not active() then return char end
  local before, after = around()
  if after:sub(1, 1) ~= char then return char end
  local opener = char == ')' and '(' or char == ']' and '[' or '{'
  local a, b = code_around()
  local line = a .. b
  -- with more openers than closers the line still needs this one
  if count(line, opener) > count(line, char) then return char end
  return RIGHT
end

function M.on_quote(q)
  if not active() or (q == "'" and vim.list_contains(cfg.no_single_quote, vim.bo.filetype))
    or (q == '`' and vim.list_contains(cfg.no_backtick, vim.bo.filetype)) then
    return q
  end
  local before, after = around()
  local python = vim.bo.filetype == 'python'
  if before:sub(-2) == q .. q and after:sub(1, 1) ~= q then
    -- triple quotes: close them for python, leave markdown fences alone
    if python and q ~= '`' then return q .. q:rep(3) .. LEFT:rep(3) end
    return q
  end
  if after:sub(1, 1) == q then return RIGHT end
  -- r"", b"", f"", rb"" and friends are string starts, not words
  local word = before:match('[%w_]*$'):lower()
  local prefixed = python and #word > 0 and #word <= 2 and word:match('^[frbu]+$') ~= nil
  if after:match('^[%w_\128-\255]') or before:sub(-1) == q
    or (not prefixed and before:match('[%w_\\\128-\255]$')) then
    return q
  end
  -- an odd number of this quote means we are closing a string
  local unescaped = before:gsub('\\.', '')
  if count(unescaped, q) % 2 == 1 or in_text() then return q end
  return q .. q .. LEFT
end

local function between_pair()
  local before, after = around()
  local a, b = before:sub(-1), after:sub(1, 1)
  if a == '<' and b == '>' then return vim.list_contains(cfg.generics, vim.bo.filetype) end
  if a == '$' and b == '$' then return vim.bo.filetype == 'tex' end
  return (open[a] and open[a] == b) or ((a == '"' or a == "'" or a == '`') and a == b)
end

-- less common pairs -----------------------------------------------------------
--- < pairs only where it almost surely starts a type list: after CamelCase or #include.
function M.on_angle()
  if not active() or not vim.list_contains(cfg.generics, vim.bo.filetype) then return '<' end
  local before, after = around()
  if after:match('^[%w_<>]') then return '<' end
  if before:match('%u[%w_]*%l[%w_]*$') or before:match('%u%l*$') and #before:match('%u%l*$') > 1
    or before:match('^%s*#include%s*$') then
    return '<>' .. LEFT
  end
  return '<'
end

--- > steps over the one waiting, otherwise closes an HTML tag.
function M.on_gt()
  local before, after = around()
  if active() and vim.list_contains(cfg.generics, vim.bo.filetype) and after:sub(1, 1) == '>'
    and not before:match('[-=]$') then
    local line = (before .. after):gsub('[-=]>', '  ')
    if count(line, '<') <= count(line, '>') then return RIGHT end
  end
  return M.on_tag()
end

function M.on_dollar()
  if not active() or vim.bo.filetype ~= 'tex' then return '$' end
  local before, after = around()
  if before:sub(-1) == '\\' then return '$' end
  if after:sub(1, 1) == '$' then return RIGHT end
  if after:match('^%w') then return '$' end
  return '$$' .. LEFT
end

local block_comments = { c = true, cpp = true, java = true, javascript = true, typescript = true, css = true,
  scss = true, go = true, rust = true, php = true, javascriptreact = true, typescriptreact = true }
local markup = { html = true, xml = true, markdown = true, vue = true, svelte = true }

function M.on_star()
  local before, after = around()
  if cfg.comments and active() and block_comments[vim.bo.filetype] and before:match('/$') and after == ''
    and not before:match('//') and not in_text() then
    return '**/' .. LEFT:rep(2)
  end
  return '*'
end

function M.on_dash()
  local before, after = around()
  if cfg.comments and active() and markup[vim.bo.filetype] and before:match('<!%-$') and after == '' then
    return '--->' .. LEFT:rep(3)
  end
  return '-'
end

-- endwise and fences ------------------------------------------------------------
local shell = { { '%f[%w]then%s*$', 'fi', skip = '^%s*elif' }, { '%f[%w]do%s*$', 'done' } }
local blocks = {
  lua = { { '%f[%w]then%s*$', 'end', skip = '^%s*elseif' }, { '%f[%w]do%s*$', 'end' },
    { '%f[%w]function%f[%W][%w_%.:%s]*%([^()]*%)%s*$', 'end' } },
  sh = shell, bash = shell, zsh = shell,
  ruby = { { '^%s*def%s', 'end' }, { '%f[%w]do%s*$', 'end' }, { '%f[%w]do%s*|[^|]*|%s*$', 'end' } },
}

--- The word that closes the block opened on this line, unless it is already there.
local function missing_end(before, after)
  local rules = blocks[vim.bo.filetype]
  if not rules or not after:match('^[%)%}%],;]*$') then return end
  if before:match('^%s*%-%-') or before:match('^%s*#') then return end
  for _, rule in ipairs(rules) do
    if before:match(rule[1]) and not (rule.skip and before:match(rule.skip)) then
      local row = api.nvim_win_get_cursor(0)[1]
      local indent = vim.fn.indent(row)
      local next_row = vim.fn.nextnonblank(row + 1)
      if next_row > 0 then
        local deeper = vim.fn.indent(next_row)
        local word = api.nvim_buf_get_lines(0, next_row - 1, next_row, false)[1]:match('^%s*(%a+)')
        local closing = word == rule[2] or word == 'else' or word == 'elseif' or word == 'elif'
        -- a deeper line is an existing body; a closer at this depth already ends it
        if deeper > indent or (deeper == indent and closing) then return end
      end
      return rule[2]
    end
  end
end

local function unclosed_fence()
  local n = 0
  for _, line in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    if line:match('^%s*```') then n = n + 1 end
  end
  return n % 2 == 1
end

local function padded()
  local before, after = around()
  local a, b = before:sub(-2, -2), after:sub(2, 2)
  return before:sub(-1) == ' ' and after:sub(1, 1) == ' ' and open[a] ~= nil and open[a] == b
end

--- Cursor in an empty comment pair, with `pad` spaces on each side.
local function in_comment_pair(pad)
  local before, after = around()
  local gap = string.rep(' ', pad)
  return (vim.endswith(before, '/*' .. gap) and vim.startswith(after, gap .. '*/'))
    or (vim.endswith(before, '<!--' .. gap) and vim.startswith(after, gap .. '-->'))
end

function M.bs()
  if active() and (between_pair() or padded() or in_comment_pair(1)) then return '<BS><Del>' end
  return '<BS>'
end

--- Space inside an empty pair pads both sides: { | }
function M.space()
  if active() and vim.fn.pumvisible() == 0 then
    local before, after = around()
    local a = before:sub(-1)
    if (open[a] and open[a] == after:sub(1, 1)) or in_comment_pair(0) then return '  ' .. LEFT end
  end
  return ' '
end

local void_tags = { area = true, base = true, br = true, col = true, embed = true, hr = true, img = true, input = true,
  link = true, meta = true, source = true, track = true, wbr = true }

--- Typing > after <div adds </div>.
function M.on_tag()
  if not active() or not vim.list_contains(cfg.tags, vim.bo.filetype) then return '>' end
  local before, after = around()
  local name, attrs = before:match('<([%a][%w%.%-:]*)([^<>]*)$')
  if not name or attrs:sub(-1) == '/' or attrs:sub(-1) == '=' or void_tags[name:lower()]
    or vim.startswith(after, '</' .. name) then
    return '>'
  end
  -- in code, a generic such as <T> is not a tag
  if vim.bo.filetype:match('react$') and attrs == '' and before:match('[%w_%)%]]<' .. vim.pesc(name) .. '$') then return '>' end
  return '></' .. name .. '>' .. LEFT:rep(#name + 3)
end

--- "(|)foo(1) bar" becomes "(|foo(1)) bar".
function M.fast_wrap()
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local line = api.nvim_get_current_line()
  local closer = line:sub(col + 1, col + 1)
  if not (close[closer] or closer == '"' or closer == "'" or closer == '`') then return end
  local rest = line:sub(col + 2)
  local skip = #rest:match('^%s*')
  local body = rest:sub(skip + 1)
  local quoted = body:match('^"[^"]*"') or body:match("^'[^']*'")
  local word = quoted or body:match('^[%w_%.:%->]+') or ''
  local group = body:sub(#word + 1):match('^%b()') or body:sub(#word + 1):match('^%b[]') or body:sub(#word + 1):match('^%b{}')
  local take = skip + #word + (group and #group or 0)
  if take == skip then take = #rest end
  if take == 0 then return end
  api.nvim_set_current_line(line:sub(1, col) .. rest:sub(1, take) .. closer .. rest:sub(take + 1))
  api.nvim_win_set_cursor(0, { row, col })
end

--- Keys for Enter: opens an indented line between a bracket pair.
function M.cr()
  if cfg and cfg.pairs and active() then
    local before, after = around()
    local a = before:sub(-1)
    if open[a] and open[a] == after:sub(1, 1) then return '<CR><C-o>O' end
    if cfg.comments and (before:match('/%*$') and vim.startswith(after, '*/')) then return '<CR><C-o>O' end
    if cfg.comments and vim.bo.filetype == 'markdown' and after == '' and before:match('^%s*```[%w_%+%-]*$')
      and unclosed_fence() then
      return '<CR>```<C-o>O'
    end
    if cfg.endwise then
      local word = missing_end(before, after)
      if word then return '<CR>' .. word .. '<C-o>O' end
    end
    if a == '>' and vim.startswith(after, '</') and vim.list_contains(cfg.tags, vim.bo.filetype) then
      return '<CR><C-o>O'
    end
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

-- multiple cursors: helpers on top of Neovim's own (Q, zq, CTRL-L) -----------
local function cursor_ns() return api.nvim_create_namespace('nvim.multicursor') end

--- positions: { { row, col } }, 0-based. The real cursor already is one, so it is skipped.
local function add_cursors(positions)
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local added = 0
  for _, p in ipairs(positions) do
    if not (p[1] == row - 1 and p[2] == col) then
      api.nvim_buf_set_extmark(0, cursor_ns(), p[1], p[2], {})
      added = added + 1
    end
  end
  U.notify(('%d more cursor(s), CTRL-L clears'):format(added), nil, 'Eedit')
  return added
end

--- A cursor at every whole-word match of the word under the cursor, or of the selection.
function M.cursors_matching()
  local pattern
  if api.nvim_get_mode().mode:match('^[vV\22]') then
    local text = vim.fn.getregion(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = vim.fn.mode() })
    api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
    if #text ~= 1 or text[1] == '' then return U.notify('select within one line', nil, 'Eedit') end
    pattern = [[\V\C]] .. text[1]:gsub('\\', '\\\\')
    local col = vim.fn.getpos("'<")[3]
    api.nvim_win_set_cursor(0, { vim.fn.line("'<"), col - 1 })
  else
    local word = vim.fn.expand('<cword>')
    if word == '' then return end
    pattern = [[\V\C\<]] .. word:gsub('\\', '\\\\') .. [[\>]]
    vim.fn.search(pattern, 'bc', vim.fn.line('.')) -- start of the word under the cursor
  end
  local positions = {}
  for _, m in ipairs(vim.fn.matchbufline(api.nvim_get_current_buf(), pattern, 1, '$')) do
    positions[#positions + 1] = { m.lnum - 1, m.byteidx }
  end
  return add_cursors(positions)
end

--- A cursor at every diagnostic of the buffer.
function M.cursors_diagnostics()
  local positions = {}
  for _, d in ipairs(vim.diagnostic.get(0)) do positions[#positions + 1] = { d.lnum, d.col } end
  if #positions == 0 then return U.notify('no diagnostics here', nil, 'Eedit') end
  return add_cursors(positions)
end

--- A cursor at every quickfix entry that is in this buffer.
function M.cursors_quickfix()
  local positions, buf = {}, api.nvim_get_current_buf()
  local total = api.nvim_buf_line_count(buf)
  for _, item in ipairs(vim.fn.getqflist()) do
    if item.bufnr == buf and item.lnum >= 1 and item.lnum <= total then
      local line = api.nvim_buf_get_lines(buf, item.lnum - 1, item.lnum, false)[1]
      positions[#positions + 1] = { item.lnum - 1, math.max(0, math.min(item.col - 1, #line - 1)) }
    end
  end
  if #positions == 0 then return U.notify('no quickfix entries here', nil, 'Eedit') end
  return add_cursors(positions)
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  if cfg.pairs then
    local function imap(lhs, fn) U.map('i', lhs, fn, { expr = true, desc = 'Eedit: pair' }) end
    for o in pairs(open) do imap(o, function() return M.on_open(o) end) end
    for c in pairs(close) do imap(c, function() return M.on_close(c) end) end
    for _, q in ipairs({ '"', "'", '`' }) do imap(q, function() return M.on_quote(q) end) end
    imap('<BS>', M.bs)
    imap('<C-h>', M.bs)
    imap('<Space>', M.space)
    imap('>', M.on_gt)
    imap('<', M.on_angle)
    imap('$', M.on_dollar)
    imap('*', M.on_star)
    imap('-', M.on_dash)
    if cfg.fast_wrap then U.map('i', cfg.fast_wrap, M.fast_wrap, { desc = 'Eedit: fast wrap' }) end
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
  if cfg.multicursor ~= false then
    U.map({ 'n', 'x' }, '<leader>cw', M.cursors_matching, { desc = 'Eedit: cursors at matches' })
    U.map('n', '<leader>cd', M.cursors_diagnostics, { desc = 'Eedit: cursors at diagnostics' })
    U.map('n', '<leader>cq', M.cursors_quickfix, { desc = 'Eedit: cursors at quickfix' })
  end
  local group = api.nvim_create_augroup('eedit', { clear = true })
  -- Neovim inserts queued characters in one batch, so a mapping in a macro would see a stale line.
  -- Any InsertCharPre handler turns that batching off.
  if cfg.pairs then api.nvim_create_autocmd('InsertCharPre', { group = group, callback = function() end }) end
  if cfg.trim_on_save then api.nvim_create_autocmd('BufWritePre', { group = group, callback = M.trim }) end
  api.nvim_create_user_command('Etrim', M.trim, {})
end

return M
