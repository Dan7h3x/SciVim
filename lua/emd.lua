-- Emd: in-buffer Markdown rendering and editing helpers.
local U = require('epack.util')
local api = vim.api
local M = {}
local ns = api.nvim_create_namespace('emd')

local defaults = {
  filetypes = { 'markdown' },
  render = true,
  anti_conceal = true, -- show raw text on the cursor line
  wrap = true,
  icons = {
    h = { '◉ ', '○ ', '✸ ', '✿ ', '▸ ', '· ' },
    bullet = { '•', '◦', '▪' },
    unchecked = '☐',
    checked = '☑',
    partial = '◪',
    quote = '▋'
  },
  callouts = {
    NOTE = 'DiagnosticInfo',
    TIP = 'DiagnosticOk',
    IMPORTANT = 'Statement',
    WARNING = 'DiagnosticWarn',
    CAUTION = 'DiagnosticError'
  },
}
local cfg

local function mark(buf, row, col, opts)
  pcall(api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

--- Which lines are inside fenced code blocks. 'open' | 'code' | 'close'
local function fences(lines)
  local out, fence, lang = {}, nil, nil
  for i, line in ipairs(lines) do
    local marks, info = line:match('^%s*(```+)%s*([^`]*)$')
    if not marks then marks, info = line:match('^%s*(~~~+)%s*(.*)$') end
    if not fence then
      if marks then
        fence, lang = marks, info:match('^[%w_+#%-%.]*')
        out[i] = { kind = 'open', lang = lang }
      end
    elseif marks and marks:sub(1, 1) == fence:sub(1, 1) and #marks >= #fence and info == '' then
      out[i] = { kind = 'close' }
      fence = nil
    else
      out[i] = { kind = 'code', lang = lang, first = out[i - 1] and out[i - 1].kind == 'open' }
    end
  end
  return out
end

local function each_pipe(line, fn)
  local i = 1
  while true do
    local p = line:find('|', i, true)
    if not p then return end
    if line:sub(p - 1, p - 1) ~= '\\' then fn(p - 1) end
    i = p + 1
  end
end

local function render_line(buf, row, line, fence, width, raw)
  if fence then
    mark(buf, row, 0, { line_hl_group = 'EmdCode' })
    if fence.first and fence.lang ~= '' then
      mark(buf, row, 0, { virt_text = { { fence.lang .. ' ', 'Comment' } }, virt_text_pos = 'right_align' })
    end
    return
  end
  local hashes = line:match('^(#+)%s')
  if hashes and #hashes <= 6 then
    local n = #hashes
    mark(buf, row, 0, { line_hl_group = 'EmdH' .. n })
    if not raw then
      mark(buf, row, 0, { end_col = n + 1, conceal = '' })
      mark(buf, row, 0, { virt_text = { { cfg.icons.h[n], 'EmdH' .. n } }, virt_text_pos = 'inline' })
    end
    return
  end
  if raw then return end
  if line:match('^%s*[-*_]%s*[-*_]%s*[-*_][-*_%s]*$') and not line:match('[^-*_%s]')
      and (row == 0 or (api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''):match('^%s*$')) then
    mark(buf, row, 0, { virt_text = { { string.rep('─', width), 'Comment' } }, virt_text_pos = 'overlay' })
    return
  end
  local quote = line:match('^%s*[> ]*>')
  if quote and line:match('^%s*>') then
    for pos in quote:gmatch('()>') do
      mark(buf, row, pos - 1, { end_col = pos, conceal = cfg.icons.quote, hl_group = 'Comment' })
    end
    local s, kind, e = line:match('^%s*>%s*()%[!(%u+)%]()')
    if s and cfg.callouts[kind] then
      mark(buf, row, s - 1, { end_col = e - 1, conceal = '' })
      mark(buf, row, s - 1, { virt_text = { { kind, cfg.callouts[kind] } }, virt_text_pos = 'inline' })
      mark(buf, row, 0, { line_hl_group = 'EmdCode' })
    end
    return
  end
  local indent, bullet, after = line:match('^(%s*)([-*+])(%s+)')
  if bullet then
    local col = #indent
    local box_col = col + 1 + #after
    local state = line:sub(box_col + 1):match('^%[([ xX%-])%]%s')
    if state then
      local icon = state == ' ' and cfg.icons.unchecked or state == '-' and cfg.icons.partial or cfg.icons.checked
      local hl = state == ' ' and 'DiagnosticWarn' or 'DiagnosticOk'
      mark(buf, row, col, { end_col = box_col, conceal = '' })
      mark(buf, row, box_col, { end_col = box_col + 3, conceal = icon, hl_group = hl })
      if state:lower() == 'x' then mark(buf, row, box_col + 4, { end_col = #line, hl_group = 'Comment' }) end
    else
      local level = math.floor(col / 2) % #cfg.icons.bullet + 1
      mark(buf, row, col, { end_col = col + 1, conceal = cfg.icons.bullet[level], hl_group = 'EmdBullet' })
    end
    return
  end
  if line:match('^%s*|') then
    if line:match('^[%s|:%-]+$') and line:find('-', 1, true) then
      local first, last = line:find('|'), line:match('.*()|')
      for pos, ch in line:gmatch('()([|:%-])') do
        local joint = pos == first and '├' or pos == last and '┤' or '┼'
        mark(buf, row, pos - 1, { end_col = pos, conceal = ch == '|' and joint or '─', hl_group = 'Comment' })
      end
    else
      each_pipe(line, function(p) mark(buf, row, p, { end_col = p + 1, conceal = '│', hl_group = 'Comment' }) end)
    end
  end
end

function M.render(buf)
  buf = (buf and buf ~= 0) and buf or api.nvim_get_current_buf()
  if not api.nvim_buf_is_valid(buf) then return end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if vim.b[buf].emd_off then return end
  local win = vim.fn.bufwinid(buf)
  if win == -1 then return end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local f = fences(lines)
  local first, last = 1, #lines
  if #lines > 600 then
    local info = vim.fn.getwininfo(win)[1]
    first, last = math.max(1, info.topline - 100), math.min(#lines, info.botline + 100)
  end
  local cursor = api.nvim_win_get_cursor(win)[1]
  local width = math.max(10, api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff)
  for i = first, last do
    local raw = cfg.anti_conceal and not vim.b[buf].emd_reading and i == cursor
    render_line(buf, i - 1, lines[i], f[i], width, raw)
  end
end

-- editing ------------------------------------------------------------------
--- Prefix for the next list item, and whether the current item is empty.
local function list_prefix(line)
  local indent, bullet, sp, rest = line:match('^(%s*)([-*+])(%s+)(.*)$')
  if bullet then
    local box, body = rest:match('^(%[[ xX%-]%])%s*(.*)$')
    if box then return indent .. bullet .. sp .. '[ ] ', body == '' end
    return indent .. bullet .. sp, rest == ''
  end
  local i, num, delim, sp2, r = line:match('^(%s*)(%d+)([.)])(%s+)(.*)$')
  if num then return i .. (tonumber(num) + 1) .. delim .. sp2, r == '' end
  local q, qr = line:match('^(%s*>%s?)(.*)$')
  if q then return q, qr == '' end
end

local function enter()
  local function plain() api.nvim_feedkeys(vim.keycode('<CR>'), 'n', false) end
  if vim.fn.pumvisible() == 1 then
    if vim.fn.complete_info({ 'selected' }).selected ~= -1 then
      return api.nvim_feedkeys(vim.keycode('<C-y>'), 'n', false)
    end
    return plain()
  end
  local line = api.nvim_get_current_line()
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local prefix, empty = list_prefix(line)
  if not prefix or col < #line:match('^%s*%S*') then return plain() end
  if empty then
    api.nvim_set_current_line('')
    return api.nvim_win_set_cursor(0, { row, 0 })
  end
  local before, after = line:sub(1, col), line:sub(col + 1):gsub('^%s+', '')
  api.nvim_buf_set_lines(0, row - 1, row, false, { before, prefix .. after })
  api.nvim_win_set_cursor(0, { row + 1, #prefix })
end

local function open_below()
  local prefix = list_prefix(api.nvim_get_current_line())
  if not prefix then return api.nvim_feedkeys('o', 'n', false) end
  local row = api.nvim_win_get_cursor(0)[1]
  api.nvim_buf_set_lines(0, row, row, false, { prefix })
  api.nvim_win_set_cursor(0, { row + 1, #prefix })
  vim.cmd('startinsert!')
end

function M.toggle_checkbox()
  local line = api.nvim_get_current_line()
  local head, state, tail = line:match('^(%s*[-*+]%s+)%[([ xX%-])%](.*)$')
  if head then
    line = head .. (state == ' ' and '[x]' or '[ ]') .. tail
  else
    local h, t = line:match('^(%s*[-*+]%s+)(.*)$')
    line = h and (h .. '[ ] ' .. t) or line:gsub('^(%s*)', '%1- [ ] ')
  end
  api.nvim_set_current_line(line)
end

function M.heading(delta)
  local line = api.nvim_get_current_line()
  local hashes, text = line:match('^(#*)%s*(.*)$')
  local n = math.max(0, math.min(6, #hashes + delta))
  api.nvim_set_current_line(n == 0 and text or (string.rep('#', n) .. ' ' .. text))
end

--- Wrap the visual selection (single line) in markers, or remove them.
function M.surround(left, right)
  local a, b = vim.fn.getpos('v'), vim.fn.getpos('.')
  local region = vim.fn.getregionpos(a, b, { type = 'v' })
  api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  if #region ~= 1 then return U.notify('select within a single line', nil, 'Emd') end
  local s, e = region[1][1], region[1][2]
  local row, sc, ec = s[2] - 1, s[3] - 1, e[3]
  local line = api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  ec = math.min(ec, #line)
  local text = line:sub(sc + 1, ec)
  if vim.startswith(text, left) and vim.endswith(text, right) and #text >= #left + #right then
    text = text:sub(#left + 1, - #right - 1)
  else
    text = left .. text .. right
  end
  api.nvim_buf_set_text(0, row, sc, row, ec, { text })
end

local function split_cells(line)
  line = vim.trim(line):gsub('\\|', '\1')
  line = line:gsub('^|', ''):gsub('|$', '')
  return vim.tbl_map(function(c) return (vim.trim(c):gsub('\1', '\\|')) end, vim.split(line, '|', { plain = true }))
end

function M.format_table()
  local row = api.nvim_win_get_cursor(0)[1]
  local function is_row(i)
    local l = api.nvim_buf_get_lines(0, i - 1, i, false)[1]
    return l ~= nil and l:match('^%s*|') ~= nil
  end
  if not is_row(row) then return U.notify('cursor is not in a table', nil, 'Emd') end
  local a, b = row, row
  while a > 1 and is_row(a - 1) do a = a - 1 end
  while is_row(b + 1) do b = b + 1 end
  local lines = api.nvim_buf_get_lines(0, a - 1, b, false)
  local indent = lines[1]:match('^%s*')
  local rows, widths, align, sep = {}, {}, {}, {}
  for i, l in ipairs(lines) do
    rows[i] = split_cells(l)
    sep[i] = i == 2 and l:match('^[%s|:%-]+$') ~= nil
    for j, c in ipairs(rows[i]) do
      if sep[i] then
        align[j] = (c:sub(1, 1) == ':' and 'l' or '') .. (c:sub(-1) == ':' and 'r' or '')
      else
        widths[j] = math.max(widths[j] or 3, api.nvim_strwidth(c))
      end
    end
  end
  local out = {}
  for i, cells in ipairs(rows) do
    local parts = {}
    for j = 1, #widths do
      local c, w, al = cells[j] or '', widths[j], align[j] or ''
      if sep[i] then
        local l, r = al:find('l') and ':' or '-', al:find('r') and ':' or '-'
        parts[j] = l .. string.rep('-', w) .. r
      else
        local pad = w - api.nvim_strwidth(c)
        local left = al == 'r' and pad or al == 'lr' and math.floor(pad / 2) or 0
        parts[j] = ' ' .. string.rep(' ', left) .. c .. string.rep(' ', pad - left) .. ' '
      end
    end
    out[i] = indent .. '|' .. table.concat(parts, '|') .. '|'
  end
  api.nvim_buf_set_lines(0, a - 1, b, false, out)
end

function M.toc()
  local lines = api.nvim_buf_get_lines(0, 0, -1, false)
  local f, items = fences(lines), {}
  for i, l in ipairs(lines) do
    local h, t = l:match('^(#+)%s+(.*)$')
    if h and #h <= 6 and not f[i] then
      items[#items + 1] = { bufnr = api.nvim_get_current_buf(), lnum = i, text = string.rep('  ', #h - 1) .. t }
    end
  end
  vim.fn.setloclist(0, {}, ' ', {
    title = 'Contents',
    items = items,
    quickfixtextfunc = function(info)
      local list = vim.fn.getloclist(info.winid, { id = info.id, items = 1 }).items
      local out = {}
      for i = info.start_idx, info.end_idx do out[#out + 1] = list[i].text end
      return out
    end
  })
  vim.cmd.lopen()
end

local function slug(s) return (s:lower():gsub('[^%w%s_%-\128-\255]', ''):gsub('%s', '-')) end

function M.follow()
  local line = api.nvim_get_current_line()
  local col = api.nvim_win_get_cursor(0)[2] + 1
  local target
  for s, url, e in line:gmatch('()%[[^%]]*%]%(([^)]*)%)()') do
    if col >= s and col < e then target = url end
  end
  if not target then
    for s, url, e in line:gmatch('()(https?://[^%s)>%]]+)()') do
      if col >= s and col < e then target = url end
    end
  end
  if not target then return false end
  target = target:match('^<(.*)>$') or target:match('^(%S+)')
  if not target then return false end
  if target:match('^%a[%w+.-]+:') then
    vim.ui.open(target)
    return true
  end
  local path, anchor = target:match('^([^#]*)#?(.*)$')
  if path ~= '' then
    vim.cmd("normal! m'")
    vim.cmd.edit(vim.fn.fnameescape(vim.fs.normalize(vim.fn.expand('%:p:h') .. '/' .. vim.uri_decode(path))))
  end
  if anchor ~= '' then
    for i, l in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
      local t = l:match('^#+%s+(.*)$')
      if t and slug(t) == anchor:lower() then
        api.nvim_win_set_cursor(0, { i, 0 })
        break
      end
    end
  end
  return true
end

local function win_options(buf, win)
  local wo = vim.wo[win][0]
  local off, reading = vim.b[buf].emd_off, vim.b[buf].emd_reading
  wo.conceallevel = off and 0 or 2
  wo.concealcursor = reading and 'nvc' or ''
  if cfg.wrap then wo.wrap, wo.linebreak, wo.breakindent = true, true, true end
end

local function refresh_window(buf)
  local win = vim.fn.bufwinid(buf)
  if win ~= -1 then win_options(buf, win) end
  M.render(buf)
end

function M.toggle_render(buf)
  buf = buf or api.nvim_get_current_buf()
  vim.b[buf].emd_off = not vim.b[buf].emd_off
  refresh_window(buf)
end

function M.toggle_reading(buf)
  buf = buf or api.nvim_get_current_buf()
  local on = not vim.b[buf].emd_reading
  vim.b[buf].emd_reading = on
  if on then vim.b[buf].emd_off = false end
  vim.bo[buf].modifiable = not on
  refresh_window(buf)
end

local function attach(buf)
  if vim.b[buf].emd_attached or vim.bo[buf].buftype ~= '' then return end
  vim.b[buf].emd_attached = true
  vim.b[buf].emd_off = not cfg.render
  pcall(vim.treesitter.start, buf, 'markdown')
  local function map(mode, lhs, rhs, desc, extra)
    U.map(mode, lhs, rhs, vim.tbl_extend('force', { buffer = buf, desc = 'Emd: ' .. desc }, extra or {}))
  end
  map('i', '<CR>', enter, 'continue list')
  map('n', 'o', open_below, 'open list item')
  map('n', '<CR>', function() if not M.follow() then vim.cmd('normal! j') end end, 'follow link')
  map('n', '<leader>mx', M.toggle_checkbox, 'toggle checkbox')
  map('n', '<leader>m>', function() M.heading(1) end, 'heading deeper')
  map('n', '<leader>m<', function() M.heading(-1) end, 'heading shallower')
  map('x', '<leader>mb', function() M.surround('**', '**') end, 'bold')
  map('x', '<leader>mi', function() M.surround('*', '*') end, 'italic')
  map('x', '<leader>mc', function() M.surround('`', '`') end, 'code')
  map('x', '<leader>ms', function() M.surround('~~', '~~') end, 'strikethrough')
  map('x', '<leader>ml', function() M.surround('[', ']()') end, 'link')
  map('n', '<leader>mf', M.format_table, 'format table')
  map('n', '<leader>mt', M.toc, 'contents')
  map('n', '<leader>mr', function() M.toggle_render(buf) end, 'toggle rendering')
  map('n', '<leader>mp', function() M.toggle_reading(buf) end, 'reading mode')

  local group = api.nvim_create_augroup('emd_' .. buf, { clear = true })
  local last_row
  api.nvim_create_autocmd(
  { 'TextChanged', 'TextChangedI', 'InsertLeave', 'WinScrolled', 'BufWinEnter', 'CursorMoved', 'CursorMovedI' }, {
    group = group,
    buffer = buf,
    callback = function(ev)
      if ev.event:match('^CursorMoved') then
        local row = api.nvim_win_get_cursor(0)[1]
        if row == last_row then return end
        last_row = row
      end
      if ev.event == 'BufWinEnter' then return refresh_window(buf) end
      M.render(buf)
    end,
  })
  vim.schedule(function() if api.nvim_buf_is_valid(buf) then refresh_window(buf) end end)
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  local groups = { EmdCode = 'CursorLine', EmdBullet = 'Special' }
  for i, target in ipairs({ 'DiffText', 'DiffAdd', 'DiffChange', 'CursorLine', 'CursorLine', 'CursorLine' }) do
    groups['EmdH' .. i] = target
  end
  U.links(groups)
  local group = api.nvim_create_augroup('emd', { clear = true })
  api.nvim_create_autocmd('FileType', {
    group = group,
    pattern = cfg.filetypes,
    callback = function(ev) attach(ev.buf) end
  })
  api.nvim_create_user_command('Emd', function(a)
    local f = ({ toggle = M.toggle_render, read = M.toggle_reading, toc = M.toc, table = M.format_table })[a.args]
    ; (f or M.toggle_render)()
  end, { nargs = '?', complete = function() return { 'toggle', 'read', 'toc', 'table' } end })
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if vim.tbl_contains(cfg.filetypes, vim.bo[buf].filetype) then attach(buf) end
  end
end

M._list_prefix, M._fences = list_prefix, fences
return M
