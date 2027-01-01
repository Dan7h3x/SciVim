-- Egit: change signs, hunk staging, blame, diff, status, commit, log, branches.
local U = require('epack.util')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}
local ns = api.nvim_create_namespace('egit')
local ns_blame = api.nvim_create_namespace('egit_blame')

local defaults = {
  signs = { add = '┃', change = '┃', delete = '▁' },
  blame_line = false,
  keys = true,
}
local cfg
local files = {} -- [buf] = { top, rel, base, hunks }

local function notify(msg, level) U.notify(msg, level, 'Egit') end

local function git(args, opts)
  local cmd = { 'git', '-c', 'core.quotepath=false' }
  vim.list_extend(cmd, args)
  return U.run(cmd, opts)
end

local function repo()
  local name = api.nvim_buf_get_name(0)
  local f = files[api.nvim_get_current_buf()]
  if f then return f.top end
  if vim.b.egit_top then return vim.b.egit_top end
  local dir = (vim.bo.buftype == '' and name ~= '') and fs.dirname(name) or U.cwd()
  local ok, out = git({ 'rev-parse', '--show-toplevel' }, { cwd = dir })
  if ok then return vim.trim(out) end
  notify('not a git repository', 3)
end

-- hunks ---------------------------------------------------------------------
local function split(text)
  if text == '' then return {}, true end
  local eol = text:sub(-1) == '\n'
  return vim.split(eol and text:sub(1, -2) or text, '\n', { plain = true }), eol
end

local function buffer_text(buf, base)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local nl = (vim.bo[buf].fileformat == 'dos' and base:find('\r\n', 1, true)) and '\r\n' or '\n'
  if #lines == 1 and lines[1] == '' and base == '' then return '' end
  return table.concat(lines, nl) .. (vim.bo[buf].eol and nl or '')
end

local function compute(buf)
  local f = files[buf]
  if not f or not api.nvim_buf_is_valid(buf) then return end
  f.current = buffer_text(buf, f.base)
  f.hunks = vim.text.diff(f.base, f.current, { result_type = 'indices', algorithm = 'histogram' })
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local total = api.nvim_buf_line_count(buf)
  local function sign(lnum, kind)
    if lnum < 1 or lnum > total then return end
    api.nvim_buf_set_extmark(buf, ns, lnum - 1, 0, { sign_text = cfg.signs[kind],
      sign_hl_group = 'Egit' .. kind:sub(1, 1):upper() .. kind:sub(2), priority = 6 })
  end
  local add, change, del = 0, 0, 0
  for _, h in ipairs(f.hunks) do
    local ac, bs, bc = h[2], h[3], h[4]
    if bc == 0 then
      del = del + ac
      sign(math.max(bs, 1), 'delete')
    else
      local kind = ac == 0 and 'add' or 'change'
      if ac == 0 then add = add + bc else change = change + bc end
      for l = bs, bs + bc - 1 do sign(l, kind) end
    end
  end
  vim.b[buf].egit_status = ('+%d ~%d -%d'):format(add, change, del)
end

local attaching = {} -- [buf] = generation, so that late answers are dropped

local function attach(buf, run)
  if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= '' or vim.fn.executable('git') == 0 then return end
  local name = api.nvim_buf_get_name(buf)
  if name == '' or not uv.fs_stat(name) then return end
  name = uv.fs_realpath(name) or name
  local dir = fs.dirname(name)
  attaching[buf] = (attaching[buf] or 0) + 1
  local generation = attaching[buf]
  local function stale() return generation ~= attaching[buf] or not api.nvim_buf_is_valid(buf) end
  local function detach()
    files[buf] = nil
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
  local top = run({ 'git', 'rev-parse', '--show-toplevel' }, dir)
  if stale() then return end
  if top.code ~= 0 then return detach() end
  local tracked = run({ 'git', '-c', 'core.quotepath=false', 'ls-files', '--full-name', '--error-unmatch', '--', name }, dir)
  if stale() then return end
  if tracked.code ~= 0 then return detach() end
  local root, rel = vim.trim(top.stdout), vim.trim(tracked.stdout)
  -- no text=true: keep CRLF exactly as stored
  local show = run({ 'git', 'show', ':' .. rel }, root, true)
  if stale() then return end
  if show.code ~= 0 or (show.stdout or ''):find('\0') then return detach() end
  files[buf] = { top = root, rel = rel, base = show.stdout or '', hunks = {} }
  compute(buf)
end

local function wait_run(cmd, cwd, raw)
  local ok, proc = pcall(vim.system, cmd, { cwd = cwd, text = not raw })
  return ok and proc:wait(5000) or { code = 1, stdout = '' }
end

local function yield_run(cmd, cwd, raw)
  local co = coroutine.running()
  local ok = pcall(vim.system, cmd, { cwd = cwd, text = not raw, timeout = 10000 },
    vim.schedule_wrap(function(res)
      local good, err = coroutine.resume(co, res)
      if not good then notify(err, 4) end
    end))
  if not ok then return { code = 1, stdout = '' } end
  return coroutine.yield()
end

local function resolve_buf(buf) return (buf and buf ~= 0) and buf or api.nvim_get_current_buf() end

--- Read the index version now; used where the next step depends on it.
function M.attach(buf) attach(resolve_buf(buf), wait_run) end

--- The same without blocking; used by autocommands.
function M.attach_async(buf)
  buf = resolve_buf(buf)
  local ok, err = coroutine.resume(coroutine.create(function() attach(buf, yield_run) end))
  if not ok then notify(err, 4) end
end

local function refresh_all()
  for buf in pairs(files) do
    if api.nvim_buf_is_valid(buf) then M.attach_async(buf) else files[buf] = nil end
  end
  vim.cmd('silent! checktime')
end

local function hunk_at(buf, row)
  for _, h in ipairs(files[buf] and files[buf].hunks or {}) do
    local bs, bc = h[3], h[4]
    if (bc == 0 and row == math.max(bs, 1)) or (bc > 0 and row >= bs and row < bs + bc) then return h end
  end
end

local function current_hunk()
  local buf = api.nvim_get_current_buf()
  if not files[buf] then M.attach(buf) end
  if not files[buf] then return notify('file is not tracked') end
  compute(buf)
  local h = hunk_at(buf, api.nvim_win_get_cursor(0)[1])
  if not h then return notify('no hunk under cursor') end
  return h, buf, files[buf]
end

function M.nav(step)
  if vim.wo.diff then return vim.cmd('normal! ' .. (step > 0 and ']c' or '[c')) end
  local buf = api.nvim_get_current_buf()
  local f = files[buf]
  if not f or #f.hunks == 0 then return notify('no changes') end
  local row = api.nvim_win_get_cursor(0)[1]
  local starts = vim.tbl_map(function(h) return math.max(h[3], 1) end, f.hunks)
  local target = step > 0 and starts[1] or starts[#starts]
  if step > 0 then
    for _, s in ipairs(starts) do if s > row then target = s break end end
  else
    for i = #starts, 1, -1 do if starts[i] < row then target = starts[i] break end end
  end
  api.nvim_win_set_cursor(0, { math.min(target, api.nvim_buf_line_count(buf)), 0 })
end

local function patch_for(f, h)
  local a, a_eol = split(f.base)
  local b, b_eol = split(f.current)
  local as, ac, bs, bc = h[1], h[2], h[3], h[4]
  local new_start = ac == 0 and as + 1 or bc == 0 and as - 1 or as
  local out = { 'diff --git a/' .. f.rel .. ' b/' .. f.rel, '--- a/' .. f.rel, '+++ b/' .. f.rel,
    ('@@ -%d,%d +%d,%d @@'):format(as, ac, new_start, bc) }
  for i = as, as + ac - 1 do
    out[#out + 1] = '-' .. a[i]
    if i == #a and not a_eol then out[#out + 1] = '\\ No newline at end of file' end
  end
  for i = bs, bs + bc - 1 do
    out[#out + 1] = '+' .. b[i]
    if i == #b and not b_eol then out[#out + 1] = '\\ No newline at end of file' end
  end
  return table.concat(out, '\n') .. '\n'
end

function M.stage_hunk()
  local buf0 = api.nvim_get_current_buf()
  M.attach(buf0) -- the index may have changed outside Neovim
  local h, buf, f = current_hunk()
  if not h then return end
  local ok, _, e = git({ 'apply', '--cached', '--unidiff-zero', '--whitespace=nowarn', '-' },
    { cwd = f.top, stdin = patch_for(f, h) })
  if not ok then return notify('stage failed: ' .. e, 4) end
  M.attach(buf)
end

function M.reset_hunk()
  local h, buf, f = current_hunk()
  if not h then return end
  local base = split(f.base)
  local as, ac, bs, bc = h[1], h[2], h[3], h[4]
  local old = {}
  for i = as, as + ac - 1 do old[#old + 1] = (base[i]:gsub('\r$', '')) end
  local first = bc == 0 and bs or bs - 1
  api.nvim_buf_set_lines(buf, first, first + bc, false, old)
  compute(buf)
end

function M.preview_hunk()
  local h, _, f = current_hunk()
  if not h then return end
  local patch = vim.split(patch_for(f, h), '\n', { trimempty = true })
  U.float(vim.list_slice(patch, 4), { title = 'hunk', ft = 'diff' })
end

-- blame ----------------------------------------------------------------------
local blame_on = false
local function show_blame()
  api.nvim_buf_clear_namespace(0, ns_blame, 0, -1)
  local buf = api.nvim_get_current_buf()
  local f = files[buf]
  if not (blame_on and f) then return end
  local row = api.nvim_win_get_cursor(0)[1]
  local ok, out = git({ 'blame', '--porcelain', '-L', row .. ',' .. row, '--contents', '-', '--', f.rel },
    { cwd = f.top, stdin = buffer_text(buf, f.base), timeout = 3000 })
  if not ok then return end
  local author = out:match('\nauthor ([^\n]*)') or '?'
  local time = tonumber(out:match('\nauthor%-time (%d+)'))
  local summary = out:match('\nsummary ([^\n]*)') or ''
  local text = out:match('^0+ ') and 'Not committed yet'
    or ('%s, %s · %s'):format(author, time and os.date('%Y-%m-%d', time) or '', summary)
  api.nvim_buf_set_extmark(buf, ns_blame, row - 1, 0,
    { virt_text = { { '    ' .. text, 'Comment' } }, virt_text_pos = 'eol' })
end

function M.toggle_blame()
  blame_on = not blame_on
  show_blame()
end

function M.blame()
  local top = repo()
  local name = api.nvim_buf_get_name(0)
  if not top or name == '' then return end
  local ok, out, e = git({ 'blame', '--date=short', '--contents', '-', '--', name },
    { cwd = top, stdin = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n') .. '\n' })
  if not ok then return notify(e, 4) end
  local lines = {}
  for _, l in ipairs(vim.split(out, '\n', { trimempty = true })) do
    lines[#lines + 1] = l:match('^(%^?%x+.-%d%d%d%d%-%d%d%-%d%d)%s+%d+%)') or l:sub(1, 30)
    lines[#lines] = lines[#lines]:gsub('%(', '', 1)
  end
  local src, row = api.nvim_get_current_win(), api.nvim_win_get_cursor(0)[1]
  local wrap = vim.wo[src].wrap
  local buf = U.scratch(lines, 'egitblame')
  vim.bo[buf].modifiable = false
  vim.b[buf].egit_top = top
  local win = api.nvim_open_win(buf, true, { split = 'left', win = src, width = 42 })
  local wo = vim.wo[win][0]
  wo.number, wo.signcolumn, wo.wrap, wo.winfixwidth = false, 'no', false, true
  for _, w in ipairs({ src, win }) do
    vim.wo[w][0].scrollbind, vim.wo[w][0].cursorbind, vim.wo[w][0].wrap = true, true, false
  end
  api.nvim_win_set_cursor(win, { math.min(row, #lines), 0 })
  vim.cmd('syncbind')
  U.map('n', 'q', '<cmd>close<cr>', { buffer = buf })
  U.map('n', '<CR>', function()
    local hash = api.nvim_get_current_line():match('^%^?(%x+)')
    if hash and not hash:match('^0+$') then M.show(hash, top) end
  end, { buffer = buf })
  api.nvim_create_autocmd('BufWipeout', { buf = buf, once = true, callback = function()
    if api.nvim_win_is_valid(src) then
      vim.wo[src][0].scrollbind, vim.wo[src][0].cursorbind, vim.wo[src][0].wrap = false, false, wrap
    end
  end })
end

-- views ----------------------------------------------------------------------
local function view(lines, ft, top, cmd)
  vim.cmd(cmd or 'botright new')
  local buf = api.nvim_get_current_buf()
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = 'nofile', 'wipe', false
  U.set_lines(buf, lines)
  vim.bo[buf].filetype = ft
  vim.b[buf].egit_top = top
  U.map('n', 'q', '<cmd>close<cr>', { buffer = buf, nowait = true })
  return buf
end

function M.show(rev, top)
  top = top or repo()
  if not top then return end
  local ok, out, e = git({ 'show', '--stat', '--patch', rev }, { cwd = top })
  if not ok then return notify(e, 4) end
  view(vim.split(out, '\n'), 'git', top)
end

function M.diff(rev)
  M.attach(0)
  local f = files[api.nvim_get_current_buf()]
  if not f then return notify('file is not tracked') end
  local spec = (rev or '') .. ':' .. f.rel
  local ok, out, e = git({ 'show', spec }, { cwd = f.top })
  if not ok then return notify(e, 4) end
  local src, ft = api.nvim_get_current_win(), vim.bo.filetype
  vim.cmd('diffthis')
  local lines = split(out)
  local buf = U.scratch(vim.tbl_map(function(l) return (l:gsub('\r$', '')) end, lines), ft)
  vim.bo[buf].modifiable = false
  vim.b[buf].egit_top = f.top
  local win = api.nvim_open_win(buf, true, { split = 'left', win = src })
  vim.cmd('diffthis')
  U.map('n', 'q', '<cmd>close<cr>', { buffer = buf })
  api.nvim_create_autocmd('BufWipeout', { buf = buf, once = true, callback = function()
    if api.nvim_win_is_valid(src) then api.nvim_win_call(src, function() vim.cmd('diffoff') end) end
  end })
  return win
end

function M.log(file)
  local top = repo()
  if not top then return end
  local args = { 'log', '--graph', '--pretty=format:%h %ad %an%d  %s', '--date=short', '-n', '300' }
  if file then vim.list_extend(args, { '--follow', '--', api.nvim_buf_get_name(0) }) end
  local ok, out, e = git(args, { cwd = top })
  if not ok then return notify(e, 4) end
  local buf = view(vim.split(out, '\n'), 'egitlog', top, 'tabnew')
  vim.cmd([[syntax match Identifier /^[*|\/\\ ]*\zs\x\{7,}/]])
  vim.cmd([[syntax match Comment /\d\{4}-\d\d-\d\d/]])
  U.map('n', '<CR>', function()
    local hash = api.nvim_get_current_line():match('^[%*|/\\_ ]*(%x%x%x%x%x%x%x+)')
    if hash then M.show(hash, top) end
  end, { buffer = buf })
end

-- remote ----------------------------------------------------------------------
local function background(args, top, done)
  notify(args[1] .. '…')
  local cmd = { 'git' }
  vim.list_extend(cmd, args)
  vim.system(cmd, { cwd = top, text = true, env = { GIT_TERMINAL_PROMPT = '0' } }, function(res)
    vim.schedule(function()
      local msg = vim.trim((res.stdout or '') .. (res.stderr or ''))
      notify(msg ~= '' and msg or (args[1] .. ' done'), res.code == 0 and 2 or 4)
      refresh_all()
      if done then done() end
    end)
  end)
end

-- commit ----------------------------------------------------------------------
function M.commit(amend, done)
  local top = repo()
  if not top then return end
  local lines = { '' }
  if amend then
    local ok, out = git({ 'log', '-1', '--pretty=%B' }, { cwd = top })
    if ok then lines = vim.split(vim.trim(out), '\n') end
  end
  local _, status = git({ 'diff', '--cached', '--stat' }, { cwd = top })
  if vim.trim(status) == '' and not amend then return notify('nothing staged', 3) end
  vim.list_extend(lines, { '', '# :w commits, :q! aborts.' .. (amend and ' (amend)' or '') })
  for _, l in ipairs(vim.split(status, '\n', { trimempty = true })) do lines[#lines + 1] = '# ' .. l end
  vim.cmd('botright new')
  local buf = api.nvim_get_current_buf()
  api.nvim_buf_set_name(buf, 'egit://commit/' .. buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = 'acwrite', 'wipe', false
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = 'gitcommit'
  vim.bo[buf].modified = false
  api.nvim_create_autocmd('BufWriteCmd', { buf = buf, callback = function()
    local msg = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n'
    local args = { 'commit', '--cleanup=strip', '-F', '-' }
    if amend then args[#args + 1] = '--amend' end
    local ok, out, e = git(args, { cwd = top, stdin = msg, timeout = 120000 })
    if not ok then return notify(vim.trim(e .. out), 4) end
    vim.bo[buf].modified = false
    notify(vim.trim(vim.split(out, '\n')[1]))
    vim.schedule(function()
      if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
      refresh_all()
      if done then done() end
    end)
  end })
end

-- status ----------------------------------------------------------------------
local function parse_status(top)
  local ok, out = git({ 'status', '--porcelain', '-z', '-b', '--untracked-files=all' }, { cwd = top })
  local res = { branch = '?', staged = {}, unstaged = {}, untracked = {}, conflicts = {} }
  if not ok then return res end
  local parts, i = vim.split(out, '\0', { plain = true }), 1
  while i <= #parts do
    local p = parts[i]
    if p:sub(1, 3) == '## ' then
      res.branch = p:sub(4)
    elseif #p > 3 then
      local x, y, path = p:sub(1, 1), p:sub(2, 2), p:sub(4)
      local orig
      if x == 'R' or x == 'C' or y == 'R' or y == 'C' then i = i + 1 orig = parts[i] end
      if x == '?' then
        table.insert(res.untracked, { path = path, code = '?' })
      elseif x == 'U' or y == 'U' or (x == y and (x == 'A' or x == 'D')) then
        table.insert(res.conflicts, { path = path, code = x .. y })
      else
        if x ~= ' ' then table.insert(res.staged, { path = path, code = x, orig = orig }) end
        if y ~= ' ' then table.insert(res.unstaged, { path = path, code = y }) end
      end
    end
    i = i + 1
  end
  return res
end

local status = { buf = nil, rows = {} }

function M.refresh_status()
  local buf = status.buf
  if not (buf and api.nvim_buf_is_valid(buf)) then return end
  local top = vim.b[buf].egit_top
  local st = parse_status(top)
  local lines, rows = { 'Head: ' .. st.branch, 'Help: ?' }, {}
  local function section(title, kind, list)
    if #list == 0 then return end
    lines[#lines + 1] = ''
    lines[#lines + 1] = ('%s (%d)'):format(title, #list)
    for _, e in ipairs(list) do
      lines[#lines + 1] = ('  %s %s%s'):format(e.code, e.orig and (e.orig .. ' → ') or '', e.path)
      rows[#lines] = { kind = kind, path = e.path, orig = e.orig }
    end
  end
  section('Conflicts', 'conflict', st.conflicts)
  section('Staged', 'staged', st.staged)
  section('Unstaged', 'unstaged', st.unstaged)
  section('Untracked', 'untracked', st.untracked)
  local ok, log = git({ 'log', '-n', '8', '--pretty=%h %s' }, { cwd = top })
  if ok then
    lines[#lines + 1] = ''
    lines[#lines + 1] = 'Recent commits'
    for _, l in ipairs(vim.split(log, '\n', { trimempty = true })) do
      lines[#lines + 1] = '  ' .. l
      rows[#lines] = { kind = 'commit', hash = l:match('^%x+') }
    end
  end
  status.rows = rows
  U.set_lines(buf, lines)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, l in ipairs(lines) do
    if l:match('^Head: ') then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = 5, hl_group = 'EgitSection' })
      api.nvim_buf_set_extmark(buf, ns, i - 1, 6, { end_col = #l, hl_group = 'EgitBranch' })
    elseif l:match('^%u') then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = #l, hl_group = 'EgitSection' })
    end
    local hash = l:match('^  (%x%x%x%x%x%x%x+) ')
    if hash then api.nvim_buf_set_extmark(buf, ns, i - 1, 2, { end_col = 2 + #hash, hl_group = 'EgitHash' }) end
    local r = rows[i]
    if r and r.kind ~= 'commit' then
      api.nvim_buf_set_extmark(buf, ns, i - 1, 2, { end_col = 3,
        hl_group = r.kind == 'staged' and 'EgitAdd' or r.kind == 'conflict' and 'EgitDelete' or 'EgitChange' })
    end
  end
end

local function selected()
  local a, b = vim.fn.line('.'), vim.fn.line('.')
  if vim.fn.mode():match('^[vV]') then
    a = vim.fn.line('v')
    if a > b then a, b = b, a end
    api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  end
  local out = {}
  for i = a, b do if status.rows[i] then out[#out + 1] = status.rows[i] end end
  return out
end

local function act(action)
  local top = vim.b.egit_top
  for _, r in ipairs(selected()) do
    local ok, e, args = true, '', nil
    if action == 'toggle' then action = r.kind == 'staged' and 'unstage' or 'stage' end
    if action == 'stage' and r.kind ~= 'staged' and r.kind ~= 'commit' then
      args = { 'add', '-A', '--', r.path }
    elseif action == 'unstage' and r.kind == 'staged' then
      local has_head = git({ 'rev-parse', '--verify', '-q', 'HEAD' }, { cwd = top })
      args = has_head and { 'reset', '-q', 'HEAD', '--', r.path } or { 'rm', '-q', '--cached', '--', r.path }
      if r.orig then args[#args + 1] = r.orig end
    elseif action == 'discard' and (r.kind == 'unstaged' or r.kind == 'untracked') then
      if vim.fn.confirm('Discard changes to ' .. r.path .. '?', '&Yes\n&No', 2) == 1 then
        args = r.kind == 'untracked' and { 'clean', '-fdq', '--', r.path } or { 'checkout', '-q', '--', r.path }
      end
    end
    if args then ok, _, e = git(args, { cwd = top }) end
    if not ok then notify(e, 4) end
  end
  refresh_all()
  M.refresh_status()
end

local help = {
  's stage   u unstage   - toggle   S stage all   U unstage all',
  'X discard   <CR> open   d diff   c commit   C amend',
  'P push   gp pull   F fetch   l log   b branches',
  'z stash   Z stash pop   R refresh   q close',
}

function M.status()
  local top = repo()
  if not top then return end
  local existing = status.buf and api.nvim_buf_is_valid(status.buf) and vim.fn.bufwinid(status.buf)
  if existing and existing ~= -1 then
    api.nvim_set_current_win(existing)
    vim.b.egit_top = top
    return M.refresh_status()
  end
  local buf = view({}, 'egit', top, 'botright ' .. math.min(20, math.floor(vim.o.lines / 2)) .. 'new')
  status.buf = buf
  local function map(lhs, fn, mode) U.map(mode or 'n', lhs, fn, { buffer = buf, nowait = lhs ~= 'g' }) end
  map('s', function() act('stage') end, { 'n', 'x' })
  map('u', function() act('unstage') end, { 'n', 'x' })
  map('-', function() act('toggle') end, { 'n', 'x' })
  map('X', function() act('discard') end, { 'n', 'x' })
  map('S', function() git({ 'add', '-A' }, { cwd = top }) refresh_all() M.refresh_status() end)
  map('U', function() git({ 'reset', '-q' }, { cwd = top }) refresh_all() M.refresh_status() end)
  map('<CR>', function()
    local r = status.rows[vim.fn.line('.')]
    if not r then return end
    if r.kind == 'commit' then return M.show(r.hash, top) end
    api.nvim_set_current_win(U.edit_win())
    vim.cmd.edit(vim.fn.fnameescape(fs.joinpath(top, r.path)))
  end)
  map('d', function()
    local r = status.rows[vim.fn.line('.')]
    if not r then return end
    if r.kind == 'commit' then return M.show(r.hash, top) end
    local args = { 'diff', '--', r.path }
    if r.kind == 'staged' then table.insert(args, 2, '--cached') end
    if r.kind == 'untracked' then args = { 'diff', '--no-index', '--', '/dev/null', r.path } end
    local _, out = git(args, { cwd = top })
    view(vim.split(out, '\n'), 'diff', top, 'vertical new')
  end)
  map('c', function() M.commit(false, M.refresh_status) end)
  map('C', function() M.commit(true, M.refresh_status) end)
  map('P', function()
    local ok = git({ 'rev-parse', '--abbrev-ref', '@{upstream}' }, { cwd = top })
    background(ok and { 'push' } or { 'push', '-u', 'origin', 'HEAD' }, top, M.refresh_status)
  end)
  map('gp', function() background({ 'pull', '--ff-only' }, top, M.refresh_status) end)
  map('F', function() background({ 'fetch', '--all', '--prune' }, top, M.refresh_status) end)
  map('l', function() M.log() end)
  map('b', function() M.branches() end)
  map('z', function() background({ 'stash', 'push', '--include-untracked' }, top, M.refresh_status) end)
  map('Z', function() background({ 'stash', 'pop' }, top, M.refresh_status) end)
  map('R', M.refresh_status)
  map('?', function() U.float(help, { title = 'Egit keys' }) end)
  M.refresh_status()
end

function M.branches()
  local top = repo()
  if not top then return end
  local ok, out, e = git({ 'branch', '--all', '--format=%(refname:short)' }, { cwd = top })
  if not ok then return notify(e, 4) end
  local list = vim.tbl_filter(function(b) return not b:match('HEAD') and b ~= 'origin' end,
    vim.split(out, '\n', { trimempty = true }))
  table.insert(list, '+ new branch')
  local function run(args)
    local good, o, err = git(args, { cwd = top })
    notify(vim.trim(good and (err .. o) or err), good and 2 or 4)
    refresh_all()
    M.refresh_status()
  end
  vim.ui.select(list, { prompt = 'Branch' }, function(choice)
    if not choice then return end
    if choice == '+ new branch' then
      return vim.ui.input({ prompt = 'New branch: ' }, function(n)
        if n and n ~= '' then run({ 'switch', '-c', n }) end
      end)
    end
    vim.ui.select({ 'switch', 'merge into current', 'delete' }, { prompt = choice }, function(what)
      if what == 'switch' then
        local remote = git({ 'show-ref', '--verify', '-q', 'refs/remotes/' .. choice }, { cwd = top })
        run(remote and { 'switch', '--track', choice } or { 'switch', choice })
      elseif what == 'merge into current' then
        run({ 'merge', '--no-edit', choice })
      elseif what == 'delete' then
        run({ 'branch', '-d', choice })
      end
    end)
  end)
end

--- Resolve the conflict around the cursor: 'ours' | 'theirs' | 'both'
function M.resolve(which)
  local lines = api.nvim_buf_get_lines(0, 0, -1, false)
  local row = api.nvim_win_get_cursor(0)[1]
  local s, base, mid, e
  for i = row, 1, -1 do
    if lines[i]:match('^<<<<<<<') then s = i break end
    if i < row and lines[i]:match('^>>>>>>>') then break end
  end
  if not s then return notify('no conflict here') end
  for i = s + 1, #lines do
    if lines[i]:match('^|||||||') then base = i
    elseif lines[i]:match('^=======') and not mid then mid = i
    elseif lines[i]:match('^>>>>>>>') then e = i break end
  end
  if not (mid and e) or row > e then return notify('no conflict here') end
  local out = {}
  if which ~= 'theirs' then vim.list_extend(out, lines, s + 1, (base or mid) - 1) end
  if which ~= 'ours' then vim.list_extend(out, lines, mid + 1, e - 1) end
  api.nvim_buf_set_lines(0, s - 1, e, false, out)
end

--- { path, branch, head } for every worktree of the repository.
function M.worktree_list(top)
  local ok, out = U.run({ 'git', 'worktree', 'list', '--porcelain' }, { cwd = top })
  local list = {}
  if not ok then return list end
  for line in out:gmatch('[^\n]+') do
    local key, value = line:match('^(%S+)%s*(.*)$')
    if key == 'worktree' then list[#list + 1] = { path = value }
    elseif key == 'HEAD' then list[#list].head = value:sub(1, 8)
    elseif key == 'branch' then list[#list].branch = value:gsub('^refs/heads/', '') end
  end
  return list
end

--- Work in another worktree: change this tab's directory and reopen the same file there.
function M.worktree_switch(top, path)
  local file = api.nvim_buf_get_name(0)
  vim.cmd.tcd(vim.fn.fnameescape(path))
  if vim.startswith(file, top .. '/') then
    local same = path .. file:sub(#top + 1)
    if uv.fs_stat(same) then vim.cmd.edit(vim.fn.fnameescape(same)) end
  end
  notify('worktree: ' .. path)
end

--- Check `branch` out in a folder next to the repository, creating the branch if needed.
function M.worktree_add(top, branch)
  local main = M.worktree_list(top)[1]
  if not main then return end
  local path = main.path .. '-' .. branch:gsub('[/\\]', '-')
  local exists = U.run({ 'git', 'rev-parse', '--verify', '--quiet', 'refs/heads/' .. branch }, { cwd = top })
  local cmd = exists and { 'git', 'worktree', 'add', path, branch } or { 'git', 'worktree', 'add', '-b', branch, path }
  local ok, _, err = U.run(cmd, { cwd = top, timeout = 60000 })
  if not ok then return notify(vim.trim(err), 4) end
  return path
end

function M.worktrees()
  local top = repo()
  if not top then return end
  local list = M.worktree_list(top)
  list[#list + 1] = { new = true }
  vim.ui.select(list, { prompt = 'Worktrees', format_item = function(w)
    if w.new then return '+ new worktree…' end
    return ('%s %-24s %s'):format(w.path == top and '●' or '○', w.branch or w.head or '?', vim.fn.fnamemodify(w.path, ':~'))
  end }, function(w)
    if not w then return end
    if w.new then
      return vim.schedule(function()
        vim.ui.input({ prompt = 'Branch: ' }, function(branch)
          if not branch or vim.trim(branch) == '' then return end
          local path = M.worktree_add(top, vim.trim(branch))
          if path then M.worktree_switch(top, path) end
        end)
      end)
    end
    if w.path ~= top then M.worktree_switch(top, w.path) end
  end)
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  blame_on = cfg.blame_line
  U.links({ EgitAdd = 'Added', EgitChange = 'Changed', EgitDelete = 'Removed', EgitSection = 'EpackSection',
    EgitBranch = 'Special', EgitHash = 'Constant' })
  local group = api.nvim_create_augroup('egit', { clear = true })
  api.nvim_create_autocmd({ 'BufReadPost', 'BufWritePost', 'FileChangedShellPost' }, { group = group,
    callback = function(ev) vim.schedule(function() M.attach_async(ev.buf) end) end })
  api.nvim_create_autocmd({ 'FocusGained', 'TermClose' }, { group = group,
    callback = function() vim.schedule(refresh_all) end })
  local timer = assert(uv.new_timer())
  api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, { group = group, callback = function(ev)
    if files[ev.buf] then
      timer:stop()
      timer:start(150, 0, vim.schedule_wrap(function() compute(ev.buf) end))
    end
  end })
  api.nvim_create_autocmd('BufWipeout', { group = group, callback = function(ev) files[ev.buf], attaching[ev.buf] = nil, nil end })
  api.nvim_create_autocmd('CursorHold', { group = group, callback = function() if blame_on then show_blame() end end })
  api.nvim_create_autocmd('CursorMoved', { group = group,
    callback = function(ev) api.nvim_buf_clear_namespace(ev.buf, ns_blame, 0, -1) end })

  local subs = {
    status = M.status, commit = function() M.commit(false) end, amend = function() M.commit(true) end,
    log = function() M.log() end, filelog = function() M.log(true) end, blame = M.blame, diff = function() M.diff() end,
    diffhead = function() M.diff('HEAD') end, branches = M.branches, worktrees = M.worktrees,
    ours = function() M.resolve('ours') end, theirs = function() M.resolve('theirs') end,
    both = function() M.resolve('both') end,
  }
  api.nvim_create_user_command('Egit', function(a)
    local f = subs[a.args == '' and 'status' or a.args]
    if f then return f() end
    local top = repo()
    if not top then return end
    background(a.fargs, top, M.refresh_status)
  end, { nargs = '*', complete = function() return vim.tbl_keys(subs) end })

  if cfg.keys then
    local maps = {
      { ']c', function() M.nav(1) end, 'next hunk' }, { '[c', function() M.nav(-1) end, 'previous hunk' },
      { '<leader>gg', M.status, 'status' }, { '<leader>gs', M.stage_hunk, 'stage hunk' },
      { '<leader>gr', M.reset_hunk, 'reset hunk' }, { '<leader>gp', M.preview_hunk, 'preview hunk' },
      { '<leader>gb', M.toggle_blame, 'line blame' }, { '<leader>gB', M.blame, 'file blame' },
      { '<leader>gd', function() M.diff() end, 'diff' }, { '<leader>gl', function() M.log() end, 'log' },
      { '<leader>gL', function() M.log(true) end, 'file log' }, { '<leader>gc', function() M.commit(false) end, 'commit' },
    }
    for _, m in ipairs(maps) do U.map('n', m[1], m[2], { desc = 'Egit: ' .. m[3] }) end
  end
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(buf) then M.attach_async(buf) end
  end
end

M._files, M._compute = files, compute
return M
