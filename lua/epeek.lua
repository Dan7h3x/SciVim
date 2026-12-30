-- Epeek: jump anywhere on screen with search labels, treesitter and remote modes.
local U = require('epack.util')
local api = vim.api
local M = {}
local ns = api.nvim_create_namespace('epeek')

local defaults = {
  labels = 'asdfghjklqwertyuiopzxcvbnm',
  multi_window = true,
  backdrop = true,
  char = false, -- true: f F t T search across lines (dot repeat asks for the character again)
  keys = { jump = 's', treesitter = 'S', remote = 'r', treesitter_search = 'R', search = '<C-s>' },
}
local cfg = defaults

local function windows(single)
  local cur = api.nvim_get_current_win()
  if single or not cfg.multi_window then return { cur } end
  local out = { cur }
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    local c = api.nvim_win_get_config(w)
    if w ~= cur and c.focusable ~= false and not c.hide then out[#out + 1] = w end
  end
  return out
end

local function visible(win)
  local info = vim.fn.getwininfo(win)[1]
  return info.topline, info.botline
end

local function clear(wins)
  for _, w in ipairs(wins) do
    if api.nvim_win_is_valid(w) then api.nvim_buf_clear_namespace(api.nvim_win_get_buf(w), ns, 0, -1) end
  end
end

local function backdrop(wins)
  if not cfg.backdrop then return end
  for _, w in ipairs(wins) do
    local buf = api.nvim_win_get_buf(w)
    local top, bot = visible(w)
    if bot >= top then
      api.nvim_buf_set_extmark(buf, ns, top - 1, 0, {
        end_row = math.min(bot, api.nvim_buf_line_count(buf)),
        end_col = 0,
        hl_group = 'EpeekBackdrop',
        hl_eol = true,
        priority = 5000,
        strict = false
      })
    end
  end
end

local function folded(win, lnum)
  return api.nvim_win_call(win, function() return vim.fn.foldclosed(lnum) ~= -1 end)
end

--- Visible literal matches, nearest to the cursor first. Smartcase.
function M.matches(pattern, wins)
  local out, seen = {}, {}
  local exact = pattern:lower() ~= pattern
  local needle = exact and pattern or pattern:lower()
  local cur = api.nvim_get_current_win()
  for _, w in ipairs(wins) do
    local buf = api.nvim_win_get_buf(w)
    local top, bot = visible(w)
    local cursor = api.nvim_win_get_cursor(w)
    local found = {}
    for lnum = top, math.min(bot, api.nvim_buf_line_count(buf)) do
      if not folded(w, lnum) then
        local line = api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1]
        local hay = exact and line or line:lower()
        local from = 1
        while true do
          local s, e = hay:find(needle, from, true)
          if not s then break end
          local key = buf .. ':' .. lnum .. ':' .. s
          local here = w == cur and lnum == cursor[1] and s - 1 == cursor[2]
          if not here and not seen[key] then
            seen[key] = true
            found[#found + 1] = {
              win = w,
              buf = buf,
              row = lnum,
              col = s - 1,
              ecol = e,
              next = line:sub(e + 1):match('^[%z\1-\127\194-\244][\128-\191]*') or '',
              dist = math.abs(lnum - cursor[1]) * 1000 + math.abs(s - 1 - cursor[2])
            }
          end
          from = e + 1
        end
      end
    end
    table.sort(found, function(a, b) return a.dist < b.dist end)
    vim.list_extend(out, found)
  end
  return out
end

--- Give each match a label that cannot be mistaken for the next search character.
function M.assign(matches)
  local taken = {}
  for _, m in ipairs(matches) do taken[m.next:lower()] = true end
  local free = {}
  for c in cfg.labels:gmatch('.') do if not taken[c] then free[#free + 1] = c end end
  for i, m in ipairs(matches) do m.label = free[i] end
  return matches
end

local function draw(matches, wins, prompt)
  clear(wins)
  backdrop(wins)
  for i, m in ipairs(matches) do
    local len = api.nvim_buf_get_lines(m.buf, m.row - 1, m.row, false)[1]:len()
    api.nvim_buf_set_extmark(m.buf, ns, m.row - 1, m.col,
      { end_col = math.min(m.ecol, len), hl_group = i == 1 and 'EpeekCurrent' or 'EpeekMatch', priority = 5001 })
    if m.label then
      api.nvim_buf_set_extmark(m.buf, ns, m.row - 1, math.min(m.ecol, len),
        { virt_text = { { m.label, 'EpeekLabel' } }, virt_text_pos = 'overlay', priority = 5002 })
    end
  end
  api.nvim_echo({ { 'Epeek: ', 'Question' }, { prompt } }, false, {})
  vim.cmd('redraw')
end

local function getchar()
  local ok, c = pcall(vim.fn.getcharstr)
  if not ok or c == '\27' or c == '\3' then return end
  return c
end

local function go(m)
  local mode = api.nvim_get_mode().mode
  local from_win, from = api.nvim_get_current_win(), api.nvim_win_get_cursor(0)
  if m.win ~= from_win then api.nvim_set_current_win(m.win) end
  -- operator pending: a forward jump includes the target
  if mode:match('^no') and (m.row > from[1] or (m.row == from[1] and m.col > from[2])) then vim.cmd('normal! v') end
  if not mode:match('^[vV\22no]') then vim.cmd("normal! m'") end
  api.nvim_win_set_cursor(m.win, { m.row, m.col })
end

--- Interactive jump. opts: { initial = string, on_jump = function(match) }
function M.jump(opts)
  opts = opts or {}
  local mode = api.nvim_get_mode().mode
  local wins = windows(mode ~= 'n')
  local pattern, matches = opts.initial or '', {}
  if pattern ~= '' then matches = M.assign(M.matches(pattern, wins)) end
  local target
  while true do
    draw(matches, wins, pattern)
    local c = getchar()
    if not c then break end
    if c == '\r' then
      target = matches[1]
      break
    elseif c == vim.keycode('<BS>') then
      if pattern == '' then break end
      pattern = vim.fn.strcharpart(pattern, 0, vim.fn.strchars(pattern) - 1)
    else
      for _, m in ipairs(matches) do if m.label == c then target = m end end
      if target then break end
      pattern = pattern .. c
    end
    matches = pattern ~= '' and M.assign(M.matches(pattern, wins)) or {}
    if pattern ~= '' and #matches == 0 then break end
  end
  clear(wins)
  api.nvim_echo({ { '' } }, false, {})
  if target then
    if opts.on_jump then opts.on_jump(target) else go(target) end
  end
  return target
end

local function select_range(sr, sc, er, ec)
  local line = api.nvim_buf_get_lines(0, er, er + 1, false)[1]
  if ec == 0 and er > sr then
    er = er - 1
    line = api.nvim_buf_get_lines(0, er, er + 1, false)[1]
    ec = #line
  end
  if vim.fn.mode():match('^[vV\22]') then vim.cmd('normal! \27') end
  api.nvim_win_set_cursor(0, { sr + 1, sc })
  vim.cmd('normal! v')
  local last = math.max(ec - 1, 0)
  if line and last > 0 and last < #line then last = last + vim.str_utf_start(line, last + 1) end
  api.nvim_win_set_cursor(0, { er + 1, last })
end

local function node_ranges(node)
  local out, seen = {}, {}
  while node do
    local sr, sc, er, ec = node:range()
    local key = table.concat({ sr, sc, er, ec }, ',')
    if node:parent() and not seen[key] then
      seen[key] = true
      out[#out + 1] = { sr, sc, er, ec }
    end
    node = node:parent()
  end
  return out
end

local function parse()
  local ok, parser = pcall(vim.treesitter.get_parser, 0)
  if not ok or not parser then
    U.notify('no treesitter parser for this buffer', 3, 'Epeek')
    return false
  end
  parser:parse(true)
  return true
end

--- Label the treesitter nodes around the cursor and select one.
function M.treesitter()
  if not parse() then return end
  local win = api.nvim_get_current_win()
  local ranges = node_ranges(vim.treesitter.get_node())
  if #ranges == 0 then return end
  local labels = vim.split(cfg.labels, '')
  clear({ win })
  backdrop({ win })
  for i, r in ipairs(ranges) do
    if not labels[i] then break end
    local mark = { virt_text = { { labels[i], 'EpeekLabel' } }, virt_text_pos = 'overlay', priority = 5002, strict = false }
    api.nvim_buf_set_extmark(0, ns, r[1], r[2], mark)
    local row, col = r[3], math.max(r[4] - 1, 0)
    if r[4] == 0 and row > 0 then
      row = row - 1
      col = #api.nvim_buf_get_lines(0, row, row + 1, false)[1]
    end
    api.nvim_buf_set_extmark(0, ns, row, col, mark)
  end
  vim.cmd('redraw')
  local c = getchar()
  clear({ win })
  if not c then return end
  for i, r in ipairs(ranges) do
    if labels[i] == c or (c == '\r' and i == 1) then return select_range(r[1], r[2], r[3], r[4]) end
  end
end

--- Search, then select the node around the chosen match.
function M.treesitter_search()
  if not parse() then return end
  M.jump({
    on_jump = function(m)
      if m.win ~= api.nvim_get_current_win() then return end
      api.nvim_win_set_cursor(0, { m.row, m.col })
      local node = vim.treesitter.get_node()
      while node and node:named_child_count() == 0 and node:parent() do node = node:parent() end
      if node then select_range(node:range()) end
    end
  })
end

--- Run a pending operator somewhere else, then come back.
function M.remote_start(operator, register)
  local win, view = api.nvim_get_current_win(), vim.fn.winsaveview()
  local target = M.jump()
  if not target then return end
  local group = api.nvim_create_augroup('epeek_remote', { clear = true })
  api.nvim_create_autocmd('SafeState', {
    group = group,
    callback = function()
      if api.nvim_get_mode().mode ~= 'n' then return end
      api.nvim_del_augroup_by_id(group)
      if api.nvim_win_is_valid(win) then
        api.nvim_set_current_win(win)
        vim.fn.winrestview(view)
      end
    end
  })
  api.nvim_feedkeys('"' .. register .. operator, 'mi', false)
end

local function remote()
  if not api.nvim_get_mode().mode:match('^no') then return end
  local op, reg = vim.v.operator, vim.v.register
  return ('<Esc><Cmd>lua require("epeek").remote_start(%q, %q)<CR>'):format(op, reg)
end

local last_char
local function char_motion(kind, again)
  local c = again and last_char and last_char.c or getchar()
  if not c then return end
  if not again then last_char = { c = c, kind = kind } end
  local back = kind == 'F' or kind == 'T'
  local pat = '\\C\\V' .. vim.fn.escape(c, '\\')
  if kind == 't' then pat = '\\_.\\ze' .. pat end
  if kind == 'T' then pat = pat .. '\\zs\\_.' end
  local from = api.nvim_win_get_cursor(0)
  for _ = 1, vim.v.count1 do
    if vim.fn.search(pat, back and 'bW' or 'W') == 0 then return api.nvim_win_set_cursor(0, from) end
  end
  if api.nvim_get_mode().mode:match('^no') and not back then
    local to = api.nvim_win_get_cursor(0)
    api.nvim_win_set_cursor(0, from)
    vim.cmd('normal! v')
    api.nvim_win_set_cursor(0, to)
  end
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  U.links({ EpeekBackdrop = 'Comment', EpeekMatch = 'Search', EpeekCurrent = 'IncSearch', EpeekLabel = 'Todo' })
  local k = cfg.keys
  U.map({ 'n', 'x', 'o' }, k.jump, function() M.jump() end, { desc = 'Epeek: jump' })
  U.map({ 'n', 'x', 'o' }, k.treesitter, M.treesitter, { desc = 'Epeek: select node' })
  U.map('o', k.remote, remote, { expr = true, desc = 'Epeek: remote operator' })
  U.map({ 'o', 'x' }, k.treesitter_search, M.treesitter_search, { desc = 'Epeek: treesitter search' })
  U.map('c', k.search, function()
    local kind = vim.fn.getcmdtype()
    if kind ~= '/' and kind ~= '?' then return end
    local pattern = vim.fn.getcmdline()
    api.nvim_feedkeys(vim.keycode('<C-c>'), 'n', false)
    vim.schedule(function() M.jump({ initial = pattern }) end)
  end, { desc = 'Epeek: label search', silent = false })
  if cfg.char then
    for _, kind in ipairs({ 'f', 'F', 't', 'T' }) do
      U.map({ 'n', 'x', 'o' }, kind, function() char_motion(kind) end, { desc = 'Epeek: ' .. kind })
    end
    U.map({ 'n', 'x', 'o' }, ';', function() if last_char then char_motion(last_char.kind, true) end end)
    U.map({ 'n', 'x', 'o' }, ',', function()
      if not last_char then return end
      local flip = { f = 'F', F = 'f', t = 'T', T = 't' }
      char_motion(flip[last_char.kind], true)
    end)
  end
end

return M
