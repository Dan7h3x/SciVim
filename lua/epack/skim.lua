-- skim (`sk`) as the Epick engine: sk draws the list in a terminal float, Neovim draws the preview.
local U = require('epack.util')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local S -- the running session
M.last_query = {}

local version
function M.available(bin)
  if vim.fn.has('win32') == 1 or vim.fn.executable(bin) == 0 then return false end
  if version == nil then
    local ok, out = U.run({ bin, '--version' }, { timeout = 2000 })
    version = ok and tonumber(out:match('(%d+)%.')) or false
  end
  return version and version >= 5
end

local function quote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function ansi(hex_or_group, text)
  local hl = api.nvim_get_hl(0, { name = hex_or_group, link = false })
  if not hl.fg then return text end
  return ('\27[38;2;%d;%d;%dm%s\27[0m'):format(math.floor(hl.fg / 65536), math.floor(hl.fg / 256) % 256, hl.fg % 256,
    text)
end

--- Theme skim with the colorscheme.
local function colors()
  local function get(group, key)
    local v = api.nvim_get_hl(0, { name = group, link = false })[key or 'fg']
    return v and ('#%06x'):format(v)
  end
  local out = { vim.o.background == 'light' and 'light' or 'dark' }
  for name, value in pairs({
    fg = get('NormalFloat'), bg = get('NormalFloat', 'bg'), hl = get('EpackMatch'), ['fg+'] = get('NormalFloat'),
    ['bg+'] = get('EpackSelection', 'bg'), ['hl+'] = get('EpackMatch'), prompt = get('EpackAccent'),
    info = get('EpackMuted'), header = get('EpackMuted'), border = get('FloatBorder'), cursor = get('EpackKey'),
    selected = get('EpackKey'), spinner = get('EpackAccent'),
  }) do
    out[#out + 1] = name .. ':' .. value
  end
  table.sort(out, function(a, b)
    if a:find(':') and b:find(':') then return a < b end
    return not a:find(':')
  end)
  return table.concat(out, ',')
end

local function clean(text) return (text:gsub('[\t\r\n]', ' '):gsub('\27', '')) end

local function item_line(i, it)
  local icon = it.icon and (ansi(it.icon_hl or 'EpackMuted', it.icon) .. ' ') or ''
  local note = it.note and ('  ' .. ansi('EpackMuted', clean(it.note))) or ''
  return i .. '\t' .. icon .. clean(it.text) .. note
end

--- Shell command for live grep: skim passes the typed text as $1.
local function write_script(command, path)
  local lines = { 'q=$1', '[ ${#q} -ge 2 ] || exit 0', 'pat=$q', 'globs=', 'case "$q" in',
    '  *" -- "*) pat=${q%% -- *}; globs=${q#* -- } ;;', 'esac', 'set -f',
    'set -- ' .. table.concat(vim.tbl_map(quote, command.argv), ' '),
    'for g in $globs; do set -- "$@" ' .. (command.glob == '-g' and '-g "$g"' or '--include="$g"') .. '; done',
    'exec "$@" -- "$pat"' .. (command.tail and (' ' .. command.tail) or '') }
  vim.fn.writefile(lines, path)
end

local function box_for(layout)
  local height = layout.list.row + layout.list.height - layout.input.row
  return {
    relative = 'editor',
    row = layout.input.row,
    col = layout.input.col,
    width = layout.input.width,
    height = math.max(5, height),
    border = U.border,
    style = 'minimal',
    zindex = 60
  }
end

local function preview_box(box)
  return {
    relative = 'editor',
    row = box.row,
    col = box.col,
    width = box.width,
    height = box.height,
    border = U.border,
    style = 'minimal',
    zindex = 60,
    focusable = false
  }
end

local function valid(w) return w and api.nvim_win_is_valid(w) end

local function focused_item()
  local s = S
  if not s or not s.focus or s.focus == '' then return end
  if s.live then return s.host.grep_items(s.focus, s.ctx.cwd)[1] end
  local id = tonumber(s.focus:match('^(%d+)\t'))
  return id and s.items[id]
end

local function draw_preview()
  local s = S
  if not s or not valid(s.preview_win) then return end
  s.host.render_preview({
    buf = s.preview_buf,
    win = s.preview_win,
    item = focused_item(),
    source = s.source,
    source_name = s.name,
    ctx = s.ctx,
    line = s.line,
    help = s.help,
    help_lines = s.help_lines
  })
end

local function relayout()
  local s = S
  if not s or not valid(s.win) then return end
  require('epack.image').clear()
  local layout = s.host.layout(not s.no_preview, s.layout)
  api.nvim_win_set_config(s.win, box_for(layout))
  if not layout.preview then
    if valid(s.preview_win) then api.nvim_win_close(s.preview_win, true) end
    s.preview_win = nil
    return
  end
  if valid(s.preview_win) then
    api.nvim_win_set_config(s.preview_win, preview_box(layout.preview))
  else
    s.preview_buf = api.nvim_create_buf(false, true)
    vim.bo[s.preview_buf].bufhidden = 'wipe'
    s.preview_win = api.nvim_open_win(s.preview_buf, false, preview_box(layout.preview))
    vim.wo[s.preview_win].number, vim.wo[s.preview_win].wrap = true, false
  end
  draw_preview()
end
M._relayout = relayout

local function teardown()
  local s = S
  if not s then return end
  S = nil
  require('epack.image').clear()
  s.timer:stop()
  s.timer:close()
  if s.job then pcall(vim.fn.jobstop, s.job) end
  for _, w in ipairs({ s.win, s.preview_win }) do
    if valid(w) then pcall(api.nvim_win_close, w, true) end
  end
  if api.nvim_buf_is_valid(s.buf) then pcall(api.nvim_buf_delete, s.buf, { force = true }) end
  if valid(s.ctx.win) then pcall(api.nvim_set_current_win, s.ctx.win) end
  return s
end

local function read(path)
  local fd = io.open(path, 'rb')
  if not fd then return '' end
  local data = fd:read('*a') or ''
  fd:close()
  return data
end

function M.close()
  local s = teardown()
  if not s then return end
  vim.fn.delete(s.dir, 'rf')
  if s.source.restore then s.source.restore(s.ctx) end
  if s.on_cancel then vim.schedule(s.on_cancel) end
end

--- Handle what skim printed: query, action name, then the chosen lines.
local function finish(code)
  local s = S
  if not s then return end
  local output = vim.split(read(s.dir .. '/out'), '\n', { plain = true })
  local query = read(s.dir .. '/query')
  if output[#output] == '' then table.remove(output) end
  -- interactive mode prints the filter text, then the search text; "no match" exits with 1
  local first = s.live and 3 or 2
  if code > 1 or #output < first then
    M.last_query[s.name] = query
    if code > 1 and code ~= 130 then U.notify('skim exited with code ' .. code, 4, 'Epick') end
    return M.close()
  end
  local typed, action = output[first - 1], output[first]
  local chosen = {}
  for i = first + 1, #output do
    if s.live then
      vim.list_extend(chosen, s.host.grep_items(output[i], s.ctx.cwd))
    else
      local id = tonumber(output[i]:match('^(%d+)\t'))
      if id and s.items[id] then chosen[#chosen + 1] = s.items[id] end
    end
  end
  M.last_query[s.name] = typed
  teardown()
  vim.fn.delete(s.dir, 'rf')
  vim.schedule(function()
    local ok, e = pcall(s.host.act, action, chosen, {
      source = s.source,
      name = s.name,
      ctx = s.ctx,
      query = typed,
      line = s.line,
      on_cancel = s.on_cancel,
      opts = s.opts
    })
    if not ok then U.notify(tostring(e), 4, 'Epick') end
  end)
end

local function start(s)
  local cfg = s.host.config()
  local dir = s.dir
  local layout = s.host.layout(not s.no_preview, s.layout)
  local record = function(what, placeholder) return ("%s:execute-silent(printf '%%s' %s > %s)"):format(what, placeholder,
      quote(dir .. '/' .. what)) end
  local binds = {
    record('focus', '{}'), ("change:execute-silent(printf '%%s' {q} > %s)"):format(quote(dir .. '/query')),
    'enter:accept(edit)', 'ctrl-x:accept(split)', 'ctrl-v:accept(vsplit)', 'ctrl-t:accept(tab)', 'ctrl-q:accept(qf)',
    'ctrl-y:accept(yank)', 'ctrl-e:accept(create)', 'alt-h:accept(hidden)', 'alt-i:accept(ignored)',
    'alt-d:accept(delete)', 'alt-s:accept(stage)', 'double-click:accept(edit)',
    'tab:toggle+down', 'btab:toggle+up', 'ctrl-a:toggle-all', 'ctrl-n:down', 'ctrl-p:up', 'ctrl-r:rotate-mode',
    'ctrl-up:previous-history', 'ctrl-down:next-history',
  }
  if s.live then binds[#binds + 1] = 'ctrl-g:toggle-interactive' end
  local args = { quote(cfg.skim.bin), '--ansi', '--multi', '--cycle', '--layout', 'reverse', '--print-query',
    '--info', 'inline', '--color', quote(colors()), '--prompt', quote(s.title .. ' > '),
    '--bind', quote(table.concat(binds, ',')), '--history', quote(fs.joinpath(vim.fn.stdpath('data'),
    'epick_sk_' .. s.name)),
    '--history-size', tostring(cfg.history) }
  -- --history rebinds ctrl-n and ctrl-p, so set movement again after it
  vim.list_extend(args, { '--bind', quote('ctrl-n:down,ctrl-p:up') })
  if cfg.skim.typos then args[#args + 1] = '--typos' end
  if cfg.skim.header then vim.list_extend(args, { '--header', quote(cfg.skim.header) }) end
  for _, a in ipairs(cfg.skim.args) do args[#args + 1] = quote(a) end
  local shell
  if s.live then
    write_script(s.command, dir .. '/search.sh')
    vim.list_extend(args, { '--interactive', '--cmd', quote('sh ' .. quote(dir .. '/search.sh') .. ' {q}'),
      '--cmd-query', quote(s.query), '--print-cmd', '--delimiter', ':', '--nth', '1,4..' })
    shell = table.concat(args, ' ')
  else
    vim.list_extend(args, { '--delimiter', quote('\t'), '--with-nth', '2..', '--tiebreak', 'score,index',
      '--query', quote(s.query) })
    shell = table.concat(args, ' ') .. ' < ' .. quote(dir .. '/in')
  end
  shell = shell .. ' > ' .. quote(dir .. '/out')

  s.buf = api.nvim_create_buf(false, true)
  vim.bo[s.buf].bufhidden = 'wipe'
  s.win = api.nvim_open_win(s.buf, true, box_for(layout))
  vim.wo[s.win].winhighlight = 'NormalFloat:NormalFloat'
  s.job = vim.fn.jobstart({ 'sh', '-c', shell }, {
    term = true,
    cwd = s.ctx.cwd,
    env = { SKIM_DEFAULT_OPTIONS = '', SKIM_DEFAULT_COMMAND = 'true' },
    on_exit = function(_, code) vim.schedule(function() if S == s then finish(code) end end) end
  })
  if s.job <= 0 then
    U.notify('could not start skim', 4, 'Epick')
    return M.close()
  end
  vim.b[s.buf].epick_title = s.title
  vim.bo[s.buf].filetype = 'epick'
  relayout()

  local function map(lhs, fn) U.map('t', lhs, fn, { buffer = s.buf, nowait = true }) end
  map('<M-p>', function()
    s.no_preview = not s.no_preview
    relayout()
  end)
  map('<C-l>', function()
    local all = { 'auto', 'side', 'stack', 'full' }
    local i = 1
    for n, l in ipairs(all) do if l == s.layout then i = n end end
    s.layout = all[i % #all + 1]
    relayout()
  end)
  for lhs, key in pairs({ ['<C-d>'] = '<C-d>', ['<C-u>'] = '<C-u>' }) do
    map(lhs, function()
      if valid(s.preview_win) then
        api.nvim_win_call(s.preview_win, function() vim.cmd('normal! ' .. vim.keycode(key)) end)
      end
    end)
  end
  local function help()
    s.help = not s.help
    draw_preview()
  end
  map('<C-/>', help)
  map('<C-_>', help)
  api.nvim_create_autocmd('BufLeave', {
    buffer = s.buf,
    once = true,
    callback = function()
      vim.schedule(function() if S == s then M.close() end end)
    end
  })
  api.nvim_create_autocmd({ 'TermEnter', 'BufEnter' },
    { buffer = s.buf, callback = function() vim.cmd.startinsert() end })
  vim.cmd.startinsert()

  -- skim writes the highlighted line to a file; follow it for the preview
  s.timer:start(30, 40, vim.schedule_wrap(function()
    if S ~= s then return end
    local focus = read(dir .. '/focus')
    local query = read(dir .. '/query')
    -- smart mode: a leading symbol switches to another source
    local mode = s.source.smart and
    ({ ['>'] = 'commands', ['@'] = 'symbols', ['#'] = 'grep', ['?'] = 'help' })[query:sub(1, 1)]
    if mode then
      local host, cwd = s.host, s.ctx.cwd
      teardown()
      vim.fn.delete(dir, 'rf')
      return vim.schedule(function() host.open(mode, { cwd = cwd, query = query:sub(2) }) end)
    end
    local line = not s.live and tonumber(query:match(':(%d+)$')) or nil
    if focus ~= s.focus or line ~= s.line then
      s.focus, s.line = focus, line
      draw_preview()
    end
  end))
end

--- Run a source. spec: { host, source, name, ctx, opts, query, command }
function M.open(spec)
  M.close()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local s = vim.tbl_extend('force', spec, {
    dir = dir,
    items = {},
    focus = '',
    timer = assert(uv.new_timer()),
    live = spec.command ~= nil,
    query = spec.query or '',
    buf = -1
  })
  local cfg = s.host.config()
  s.layout, s.no_preview = cfg.layout, not cfg.preview or spec.source.no_preview
  s.title = s.opts.title or (s.source.smart and 'Smart') or s.source.title or 'Select'
  s.help_lines = {
    'skim: words all match · \'exact · ^start · end$ · !not · a | b',
    '<CR> open   <C-x> split   <C-v> vsplit   <C-t> tab   <C-q> quickfix',
    '<Tab> mark  <C-a> toggle all   <C-r> fuzzy / exact / regex',
    '<C-n> <C-p> move   <C-Up> <C-Down> history   <C-d> <C-u> scroll preview',
    '<C-y> yank   <C-e> create file from query   <M-p> preview   <C-l> layout',
    '<M-h> hidden   <M-i> ignored   <M-d> close buffer   <M-s> stage/unstage',
    s.live and '<C-g> switch between searching and filtering · pattern -- *.lua' or '',
  }
  S = s
  if s.live then return start(s) end
  -- collect the items first, then hand them to skim on stdin
  local ok, e = pcall(s.source.get, s.ctx, function(items)
    if S ~= s then return end
    local order = {}
    for i, it in ipairs(items) do order[i] = { it, i } end
    table.sort(order, function(a, b)
      local x, y = a[1].boost or 0, b[1].boost or 0
      if x ~= y then return x > y end
      return a[2] < b[2]
    end)
    local lines = {}
    for i, o in ipairs(order) do
      s.items[i] = o[1]
      lines[i] = item_line(i, o[1])
    end
    if #lines == 0 then
      S = nil
      s.timer:close()
      vim.fn.delete(dir, 'rf')
      U.notify('nothing to show in ' .. s.title, nil, 'Epick')
      if s.on_cancel then s.on_cancel() end
      return
    end
    vim.fn.writefile(lines, dir .. '/in')
    start(s)
  end)
  if not ok then
    U.notify(tostring(e), 4, 'Epick')
    M.close()
  end
end

M.state = function() return S end
return M
