-- nvim --headless -u NONE -i NONE -c 'luafile tests/run.lua'
vim.env.XDG_DATA_HOME = vim.fn.tempname()
local here = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(here)
local api = vim.api
local fails, passes = {}, 0
local function check(name, cond, extra)
  if cond then passes = passes + 1 else fails[#fails + 1] = name .. (extra and (' :: ' .. vim.inspect(extra)) or '') end
end
local function test(name, fn)
  local ok, e = xpcall(fn, debug.traceback)
  if not ok then fails[#fails + 1] = name .. ' crashed: ' .. e end
  pcall(vim.cmd, 'silent! tabonly | silent! only | enew!')
end
local function write(p, s) vim.fn.mkdir(vim.fs.dirname(p), 'p') local f = assert(io.open(p, 'wb')) f:write(s) f:close() end
local function read(p) local f = io.open(p, 'rb') if not f then return end local s = f:read('*a') f:close() return s end
local function sh(cmd, cwd) local r = vim.system(cmd, { cwd = cwd, text = true }):wait() return r.stdout, r.code, r.stderr end
local tmp = vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ':h')) .. '/epack-test'
vim.fn.delete(tmp, 'rf')
vim.fn.mkdir(tmp, 'p')
vim.cmd.cd(tmp)
vim.o.swapfile, vim.o.columns, vim.o.lines, vim.o.hidden = false, 160, 45, true
vim.g.mapleader = ' '
vim.cmd('filetype plugin on | syntax on')

test('setup', function()
  require('epack').setup({ edash = { session = true }, epick = { backend = 'builtin' } })
  local errors = vim.tbl_filter(function(h) return h.level >= vim.log.levels.ERROR end, require('eui').history)
  check('setup has no errors', #errors == 0, errors)
end)

test('eterm', function()
  local t = require('eterm')
  t.new({ name = 'one' })
  t.new({ name = 'two' })
  check('two terminals', #t._state.terms == 2)
  check('float', api.nvim_win_get_config(t._state.win).relative == 'editor')
  local h = api.nvim_win_get_height(t._state.win)
  t.resize(4, 'height')
  check('resize grows', api.nvim_win_get_height(t._state.win) > h)
  for _, l in ipairs({ 'bottom', 'right', 'float' }) do t.set_layout(l) end
  t.maximize() t.maximize()
  t.cycle(1) t.go(1) t.focus() t.toggle() t.toggle()
  t.send('echo hello > sent.txt')
  check('send runs', vim.wait(4000, function() return read(tmp .. '/sent.txt') == 'hello\n' end))
  t.close_all()
  check('all closed', #t._state.terms == 0)
end)

test('etree', function()
  write(tmp .. '/tree/dir/a.txt', 'a')
  write(tmp .. '/tree/b.lua', 'return 1')
  local t = require('etree')
  t.open(tmp .. '/tree')
  local lines = api.nvim_buf_get_lines(t._state.buf, 0, -1, false)
  check('tree lists', #lines == 3 and lines[2]:find('dir/') and lines[3]:find('b.lua'), lines)
  t.create('x/y/z.md', tmp .. '/tree')
  check('create nested', read(tmp .. '/tree/x/y/z.md') == '')
  check('copy dir', t._copy(tmp .. '/tree/dir', tmp .. '/tree/dir2') and read(tmp .. '/tree/dir2/a.txt') == 'a')
  check('no copy into self', not t._copy(tmp .. '/tree/dir', tmp .. '/tree/dir/sub'))
  vim.cmd.wincmd('p')
  vim.cmd.edit(tmp .. '/tree/dir/a.txt')
  local buf = api.nvim_get_current_buf()
  check('rename', t._rename(tmp .. '/tree/dir', tmp .. '/tree/moved'))
  check('buffer follows', api.nvim_buf_get_name(buf) == tmp .. '/tree/moved/a.txt', api.nvim_buf_get_name(buf))
  check('no clobber', not t._rename(tmp .. '/tree/b.lua', tmp .. '/tree/moved/a.txt'))
  api.nvim_set_current_win(t._state.win)
  api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal l') vim.cmd('normal h') vim.cmd('normal m') vim.cmd('normal H') vim.cmd('normal R')
  t._state.marks = {}
  for i, l in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    if l:find('b.lua') then api.nvim_win_set_cursor(0, { i, 0 }) end
  end
  vim.cmd('normal m') vim.cmd('normal E')
  api.nvim_buf_set_lines(0, 0, -1, false, { 'renamed.lua' })
  vim.cmd('write')
  check('bulk rename', read(tmp .. '/tree/renamed.lua') == 'return 1')
  t.close()
end)

test('emd', function()
  local e = require('emd')
  write(tmp .. '/n.md', '# Title\n\n- [ ] task\n\n| a | long header |\n|---|:-:|\n| 1 | 2 |\n\n```lua\nlocal x\n```\n> [!NOTE]\n')
  vim.cmd.edit(tmp .. '/n.md')
  vim.wait(200)
  e.render()
  local ns = api.nvim_get_namespaces().emd
  check('renders', #api.nvim_buf_get_extmarks(0, ns, 0, -1, {}) > 8)
  api.nvim_win_set_cursor(0, { 3, 0 })
  e.toggle_checkbox()
  check('checkbox', api.nvim_get_current_line() == '- [x] task')
  api.nvim_win_set_cursor(0, { 5, 0 })
  e.format_table()
  local l = api.nvim_buf_get_lines(0, 4, 7, false)
  check('table aligned', #l[1] == #l[2] and #l[2] == #l[3] and l[2]:find(':%-+:'), l)
  api.nvim_win_set_cursor(0, { 3, 0 })
  api.nvim_feedkeys(vim.keycode('A<CR>next<Esc>'), 'xt', false)
  check('list continues', api.nvim_buf_get_lines(0, 3, 4, false)[1] == '- [ ] next', api.nvim_buf_get_lines(0, 2, 5, false))
  api.nvim_win_set_cursor(0, { 1, 0 })
  e.heading(1)
  check('heading', api.nvim_get_current_line() == '## Title')
  e.toggle_reading() e.toggle_reading() e.toc() vim.cmd('lclose')
  vim.bo.modified = false
end)

local repo = tmp .. '/repo'
test('egit', function()
  vim.fn.mkdir(repo, 'p')
  sh({ 'git', 'init', '-q', '-b', 'main' }, repo)
  sh({ 'git', 'config', 'user.email', 't@t' }, repo)
  sh({ 'git', 'config', 'user.name', 't' }, repo)
  local g = require('egit')
  local base = 'one\ntwo\nthree\nfour\nfive\nsix\nseven\n'
  local function case(name, new, row, expected_index, original)
    original = original or base
    write(repo .. '/f.txt', original)
    sh({ 'git', 'add', 'f.txt' }, repo)
    sh({ 'git', 'commit', '-qm', name, '--allow-empty' }, repo)
    write(repo .. '/f.txt', new)
    vim.cmd('edit! ' .. repo .. '/f.txt')
    g.attach(0)
    api.nvim_win_set_cursor(0, { row, 0 })
    g.stage_hunk()
    local idx = sh({ 'git', 'show', ':f.txt' }, repo)
    check('stage ' .. name, idx == (expected_index or new), idx)
    g.attach(0)
    local h = g._files[api.nvim_get_current_buf()].hunks
    if not expected_index then check('clean after ' .. name, #h == 0, h) end
  end
  case('change', (base:gsub('three', 'THREE')), 3)
  case('insert', (base:gsub('three\n', 'three\nnew\n')), 4)
  case('insert-top', 'zero\n' .. base, 1)
  case('delete', (base:gsub('three\n', '')), 2)
  case('delete-top', (base:gsub('one\n', '')), 1)
  case('append', base .. 'eight\n', 8)
  case('no-eol-add', base .. 'eight', 8)
  case('no-eol-orig', 'a\nB', 2, nil, 'a\nb')
  case('second-only', (base:gsub('two', 'TWO'):gsub('six', 'SIX\nextra')), 6, (base:gsub('six', 'SIX\nextra')))
  sh({ 'git', 'reset', '-q', '--hard' }, repo)
  write(repo .. '/f.txt', base)
  sh({ 'git', 'commit', '-qam', 'base' }, repo)
  for _, new in ipairs({ (base:gsub('three\n', '')), (base:gsub('one\n', '')), 'zero\n' .. base, (base:gsub('two', 'x\ny')) }) do
    vim.cmd('edit! ' .. repo .. '/f.txt')
    g.attach(0)
    local lines = vim.split(new, '\n') table.remove(lines)
    api.nvim_buf_set_lines(0, 0, -1, false, lines)
    g._compute(api.nvim_get_current_buf())
    local h = g._files[api.nvim_get_current_buf()].hunks[1]
    api.nvim_win_set_cursor(0, { math.max(h[3], 1), 0 })
    g.reset_hunk()
    local got = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n') .. '\n'
    check('reset hunk', got == base, got)
    vim.bo.modified = false
  end
  write(repo .. '/f.txt', base .. 'more\n')
  write(repo .. '/new file.txt', 'n')
  vim.cmd('edit! ' .. repo .. '/f.txt')
  g.attach(0)
  g.diff() vim.cmd('wincmd p | only')
  g.blame() vim.cmd('wincmd p | only')
  g.toggle_blame() g.toggle_blame()
  g.status()
  local function row_of(pat)
    for i, l in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do if l:find(pat, 1, true) then return i end end
  end
  api.nvim_win_set_cursor(0, { row_of('new file.txt'), 0 }) vim.cmd('normal s')
  api.nvim_win_set_cursor(0, { row_of('f.txt'), 0 })
  check('status stage', sh({ 'git', 'diff', '--cached', '--name-only' }, repo):find('new file.txt'))
  g.commit(false)
  api.nvim_buf_set_lines(0, 0, 1, false, { 'from egit' })
  vim.cmd('write')
  vim.wait(300)
  check('commit', sh({ 'git', 'log', '-1', '--pretty=%s' }, repo) == 'from egit\n')
  g.log() g.show('HEAD')
  vim.cmd('silent! tabonly | only | enew!')
  api.nvim_buf_set_lines(0, 0, -1, false, { '<<<<<<< a', 'ours', '=======', 'theirs', '>>>>>>> b' })
  api.nvim_win_set_cursor(0, { 2, 0 })
  g.resolve('both')
  check('conflict', vim.deep_equal(api.nvim_buf_get_lines(0, 0, -1, false), { 'ours', 'theirs' }))
  vim.bo.modified = false
end)

test('edash', function()
  vim.v.oldfiles = { repo .. '/f.txt' }
  local d = require('edash')
  d.open()
  local text = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  check('dashboard', vim.bo.filetype == 'edash' and text:find('Recent files') and text:find('Projects'), text)
  vim.cmd('normal j') vim.cmd('normal k')
  vim.cmd.cd(repo)
  check('findfunc', d.findfunc('ftx')[1] == 'f.txt', d.findfunc('ftx'))
  vim.cmd.edit(repo .. '/f.txt') d.save_session() vim.cmd('%bwipe!') d.restore_session()
  check('session', api.nvim_buf_get_name(0):find('f.txt'))
  vim.cmd.cd(tmp)
end)

test('elsp', function()
  -- in-process fake server
  require('elsp').setup({ auto_detect = false, format_on_save = true, servers = {
    fake = { filetypes = { 'fake' }, cmd = function()
      local closing = false
      return {
        request = function(method, _, cb)
          local res = method == 'initialize' and { capabilities = { definitionProvider = true,
            documentFormattingProvider = true, completionProvider = {}, documentHighlightProvider = true,
            foldingRangeProvider = true, inlayHintProvider = true } } or vim.NIL
          if res == vim.NIL then res = nil end
          vim.schedule(function() cb(nil, res) end)
          return true, 1
        end,
        notify = function() return true end,
        is_closing = function() return closing end,
        terminate = function() closing = true end,
      }
    end },
  } })
  vim.cmd.edit(tmp .. '/x.fake')
  vim.bo.filetype = 'fake'
  check('attaches', vim.wait(2000, function() return #vim.lsp.get_clients({ bufnr = 0, name = 'fake' }) == 1 end))
  vim.wait(200)
  check('keymap', vim.fn.maparg('gd', 'n') ~= '')
  vim.cmd('silent write')
  require('elsp').info() vim.cmd('close')
end)

test('ebug', function()
  if sh({ 'python3', '-c', 'import debugpy' }) == nil or select(2, sh({ 'python3', '-c', 'import debugpy' })) ~= 0 then
    print('skipping debugpy test') return
  end
  local d = require('ebug')
  write(tmp .. '/p.py', 'def add(a, b):\n    total = a + b\n    return total\n\nprint(add(2, 3))\nprint("end")\n')
  vim.cmd.edit(tmp .. '/p.py')
  local win = api.nvim_get_current_win()
  api.nvim_win_set_cursor(0, { 2, 0 })
  d.toggle_breakpoint()
  d.add_watch('a * 10')
  d.continue()
  local function panel()
    for _, b in ipairs(api.nvim_list_bufs()) do
      if vim.bo[b].filetype == 'ebug' then return table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n') end
    end
    return ''
  end
  local function repl()
    for _, b in ipairs(api.nvim_list_bufs()) do
      if vim.bo[b].filetype == 'ebug-repl' then return table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n') end
    end
    return ''
  end
  check('stops at breakpoint', vim.wait(20000, function()
    local p = panel() return p:find('total') == nil and p:find('a = 2') ~= nil and p:find('a * 10 = 20', 1, true) ~= nil
  end, 50), panel() .. repl())
  d.eval('a + b')
  check('evaluate', vim.wait(5000, function() return repl():find('\n5\n') ~= nil or repl():find('^5\n') ~= nil end), repl())
  d.step_over()
  check('step', vim.wait(5000, function() return panel():find('total = 5') ~= nil end), panel())
  d.continue()
  check('terminates', vim.wait(10000, function() return d._session() == nil end), repl())
  check('output', repl():find('end') ~= nil, repl())
  d.close_ui()
end)

test('esitter', function()
  local s = require('esitter')
  local src = { 'local function add(first, second)', '  local total = first + second -- total here', '  print("total", total)', '  return total', 'end', '', 'local function other()', '  for i = 1, 3 do', '    if i then print(i) end', '  end', 'end' }
  write(tmp .. '/s.lua', table.concat(src, '\n') .. '\n')
  vim.cmd.edit(tmp .. '/s.lua')
  local function line(n) return api.nvim_buf_get_lines(0, n - 1, n, false)[1] end
  local function reset() api.nvim_buf_set_lines(0, 0, -1, false, src) end
  api.nvim_win_set_cursor(0, { 1, 0 })
  s.goto_node('function', true)
  check('next function', api.nvim_win_get_cursor(0)[1] == 7)
  s.goto_node('function', false)
  check('prev function', api.nvim_win_get_cursor(0)[1] == 1)
  api.nvim_win_set_cursor(0, { 2, 4 })
  api.nvim_feedkeys('dif', 'xt', false)
  check('delete inner function', api.nvim_buf_line_count(0) <= 9 and line(1):find('add'), api.nvim_buf_get_lines(0, 0, -1, false))
  reset()
  api.nvim_win_set_cursor(0, { 8, 4 })
  api.nvim_feedkeys('dal', 'xt', false)
  check('delete loop', api.nvim_buf_line_count(0) == 8, api.nvim_buf_get_lines(0, 0, -1, false))
  reset()
  api.nvim_win_set_cursor(0, { 1, 19 })
  s.swap(1)
  check('swap next', line(1) == 'local function add(second, first)', line(1))
  check('cursor follows', api.nvim_get_current_line():sub(api.nvim_win_get_cursor(0)[2] + 1):match('^first'))
  s.swap(-1)
  check('swap back', line(1) == src[1], line(1))
  api.nvim_feedkeys('daa', 'xt', false)
  check('delete argument', line(1) == 'local function add(second)', line(1))
  reset()
  api.nvim_win_set_cursor(0, { 2, 8 })
  s.rename('sum')
  check('rename in scope', line(2) == '  local sum = first + second -- total here' and line(3) == '  print("total", sum)' and line(4) == '  return sum', api.nvim_buf_get_lines(0, 0, 5, false))
  for where, n in pairs({ all = 5, code = 3, strings = 1, comments = 1, identifier = 3 }) do
    reset()
    local m = s.collect({ pattern = 'total', replacement = 'x', where = where })
    check('collect ' .. where, #m == n, { #m, n })
  end
  reset()
  s.review(s.collect({ pattern = 'total', replacement = 'x', where = 'code' }))
  api.nvim_buf_set_lines(0, 1, 2, false, {})
  vim.cmd('write')
  vim.wait(100)
  check('review apply respects removed lines', line(2):find('local total') and line(3) == '  print("total", x)', api.nvim_buf_get_lines(0, 0, 5, false))
  reset()
  s.apply(s.collect({ query = '(function_call name: (identifier) @target (#eq? @target "print"))', template = 'vim.@target' }))
  check('structural replace', line(3):find('vim.print%(') and line(9):find('vim.print%('), api.nvim_buf_get_lines(0, 0, -1, false))
  reset()
  api.nvim_win_set_cursor(0, { 3, 4 })
  check('breadcrumbs', s.breadcrumbs() == 'add', s.breadcrumbs())
  s.outline() check('outline', api.nvim_buf_line_count(0) == 2) vim.cmd('close')
  s.manager() vim.cmd('close')
  vim.bo.modified = false
  -- real parser install (needs network)
  if vim.env.EPACK_NET then
    for _, lang in ipairs({ 'python', 'typescript', 'tsx', 'rust', 'go', 'bash', 'json', 'javascript', 'cpp', 'html', 'css', 'yaml', 'toml' }) do
      local result
      s.install(lang, function(ok) result = ok end)
      vim.wait(90000, function() return result ~= nil end, 100)
      check('install ' .. lang, result == true)
      if result then
        local ok, q = pcall(vim.treesitter.query.get, lang, 'highlights')
        check('highlights ' .. lang, ok and q ~= nil, q)
      end
    end
  end
end)

test('ecomp', function()
  local c = require('ecomp')
  write(tmp .. '/c.lua', 'local alphabet = 1\n\n')
  vim.cmd.edit(tmp .. '/c.lua')
  check('source attaches', vim.wait(2000, function() return #vim.lsp.get_clients({ bufnr = 0, name = 'ecomp' }) == 1 end))
  vim.wait(100)
  local chan = vim.fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE' }, { rpc = true })
  local function child(code) return vim.rpcrequest(chan, 'nvim_exec_lua', code, {}) end
  child(('vim.opt.rtp:prepend(%q); vim.o.swapfile = false; vim.cmd("filetype on"); require("ecomp").setup({}); vim.cmd("edit %s/c2.lua")')
    :format(here, tmp))
  vim.wait(500)
  vim.rpcrequest(chan, 'nvim_input', 'ilocal alphabet = 1<CR>')
  vim.wait(200)
  vim.rpcrequest(chan, 'nvim_input', 'alp')
  local seen
  vim.wait(3000, function()
    local info = child('return vim.fn.complete_info({ "items" })')
    if #info.items > 0 then seen = info.items end
    return seen ~= nil
  end, 50)
  check('menu appears while typing', seen and seen[1].word == 'alphabet', seen)
  check('kind icon', seen and seen[1].kind:find('Text') and c.convert({ label = 'x', kind = 1 }).kind_hlgroup == 'EcompKindText', seen)
  vim.rpcrequest(chan, 'nvim_input', '<Tab><CR>')
  vim.wait(300)
  local line = child('return vim.api.nvim_get_current_line()')
  check('Tab then Enter accepts', line == 'alphabet', line)
  vim.fn.jobstop(chan)
  local function items(row, col)
    return c._items({ textDocument = { uri = vim.uri.from_fname(api.nvim_buf_get_name(0)) }, position = { line = row, character = col } })
  end
  vim.wait(100)
  api.nvim_buf_set_lines(0, 0, -1, false, { 'fn', './' })
  check('snippet item', vim.iter(items(0, 2)):any(function(i) return i.label == 'fn' and i.insertTextFormat == 2 end))
  check('path items', vim.iter(items(1, 2)):any(function(i) return i.label == 's.lua' end))
  vim.bo.modified = false
end)

test('eui', function()
  local u = require('eui')
  vim.cmd('silent! %bwipe!')
  write(tmp .. '/u1.txt', '1') write(tmp .. '/u2.txt', '2') write(tmp .. '/u3.txt', '3')
  for i = 1, 3 do vim.cmd.edit(tmp .. '/u' .. i .. '.txt') end
  check('three buffers', #u.buffers() == 3, u.buffers())
  u.go(1) u.cycle(1)
  check('cycle', api.nvim_buf_get_name(0):find('u2'))
  u.pin()
  check('pinned first', api.nvim_buf_get_name(u.buffers()[1]):find('u2'))
  u.pin() u.move(1)
  local t = api.nvim_eval_statusline(u.tabline(), { use_tabline = true, maxwidth = 160 }).str
  check('tabline', t:find('u1.txt') and t:find('u3.txt'), t)
  local st = api.nvim_eval_statusline(u.statusline(), { maxwidth = 160 }).str
  check('statusline', st:find('NORMAL') and st:find('.txt'), st)
  vim.cmd('vsplit')
  local wins = #api.nvim_list_wins()
  u.close()
  check('close keeps layout', #api.nvim_list_wins() >= wins and #u.buffers() == 2, { #api.nvim_list_wins(), wins, #u.buffers() })
  u.close_many('others')
  check('close others', #u.buffers() == 1, u.buffers())
  local got = {}
  vim.ui.select({ 'apple', 'banana' }, {}, function(x, i) got.sel = { x, i } end)
  api.nvim_feedkeys(vim.keycode('ban<CR>'), 'xt', false)
  vim.wait(500, function() return got.sel end)
  check('select', got.sel and got.sel[1] == 'banana' and got.sel[2] == 2, got)
  vim.ui.input({ default = 'ab' }, function(x) got.input = x end)
  api.nvim_feedkeys(vim.keycode('<CR>'), 'xt', false)
  vim.wait(500, function() return got.input end)
  check('input', got.input == 'ab', got)
  vim.notify('hello')
  check('notify history', u.history[#u.history].msg == 'hello')
  u.messages() vim.cmd('close')
  u.zen() u.zen()
end)

local function child_nvim(setup)
  local chan = vim.fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE' }, { rpc = true })
  local c = {}
  function c.lua(code) return vim.rpcrequest(chan, 'nvim_exec_lua', code, {}) end
  function c.input(keys) vim.rpcrequest(chan, 'nvim_input', keys) vim.wait(250) end
  function c.stop() vim.fn.jobstop(chan) end
  c.lua(('vim.opt.rtp:prepend(%q) vim.o.swapfile = false vim.g.mapleader = " " vim.o.columns, vim.o.lines = 120, 40\n'):format(here) .. setup)
  return c
end

test('eedit', function()
  local c = child_nvim('require("eedit").setup({}) require("ecomp").setup({ auto = false }) vim.cmd("filetype on")')
  c.lua(('vim.cmd("edit %s/e.lua") vim.bo.shiftwidth = 2 vim.bo.expandtab = true'):format(tmp))
  local function lines() return c.lua('return vim.api.nvim_buf_get_lines(0, 0, -1, false)') end
  local function set(l) c.input('<Esc>') c.lua(('vim.api.nvim_buf_set_lines(0, 0, -1, false, %s) vim.api.nvim_win_set_cursor(0, {1, 0})'):format(vim.inspect(l))) end
  c.input('if<BS><BS>f("a)b")<Esc>')
  check('pairs and skip over', lines()[1] == 'f("a)b")', lines())
  set({ '' }) c.input('ix = {<CR>1<Esc>')
  check('enter inside braces', #lines() == 3 and lines()[1] == 'x = {' and vim.trim(lines()[2]) == '1' and lines()[3] == '}', lines())
  set({ '' }) c.input('i(<BS><Esc>')
  check('backspace deletes pair', lines()[1] == '', lines())
  set({ "don" }) c.input("A't<Esc>")
  check('apostrophe not paired', lines()[1] == "don't", lines())
  set({ 'hello world' }) c.input('gsaiw)')
  check('surround add', lines()[1] == '(hello) world', lines())
  c.input('gsr)"')
  check('surround replace', lines()[1] == '"hello" world', lines())
  c.input('gsd"')
  check('surround delete', lines()[1] == 'hello world', lines())
  c.input('gsaiw]') c.input('fw') c.input('.')
  check('surround dot repeat', lines()[1] == '[hello] [world]', lines())
  set({ 'a(b(c)d)e' }) c.input('fcgsd(')
  check('nested brackets', lines()[1] == 'a(bcd)e', lines())
  set({ '<p>hi</p>' }) c.input('fhgsdt')
  check('tag delete', lines()[1] == 'hi', lines())
  set({ 'one', 'two', 'three' }) c.input('<M-j>')
  check('move down', vim.deep_equal(lines(), { 'two', 'one', 'three' }), lines())
  c.input('<M-k>')
  check('move up', vim.deep_equal(lines(), { 'one', 'two', 'three' }), lines())
  c.input('Vj<M-J><Esc>')
  check('duplicate selection', vim.deep_equal(lines(), { 'one', 'two', 'one', 'two', 'three' }), lines())
  c.stop()
end)

test('ekeys', function()
  local c = child_nvim('require("ekeys").setup({ delay = 20 })')
  c.lua([[_G.hit = {}
    vim.keymap.set('n', '<leader>xa', function() table.insert(_G.hit, 'xa') end, { desc = 'first' })
    vim.keymap.set('n', '<leader>xb', function() table.insert(_G.hit, 'xb' .. vim.v.count) end, { desc = 'second' })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'l1', 'l2', 'l3', 'l4' })]])
  vim.wait(100)
  local function popup()
    return c.lua([[for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(w).zindex == 250 then
        return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false), '\n') end end return '']])
  end
  -- while waiting for a key only "fast" requests are answered, so read the screen state after each step
  c.input(' xa')
  check('leader mapping runs', vim.deep_equal(c.lua('return _G.hit'), { 'xa' }), c.lua('return _G.hit'))
  c.input('3 xb')
  check('count is kept', c.lua('return _G.hit')[2] == 'xb3', c.lua('return _G.hit'))
  c.input('G') c.input('gg')
  check('builtin gg', c.lua('return vim.api.nvim_win_get_cursor(0)[1]') == 1)
  c.input('3gg')
  check('builtin with count', c.lua('return vim.api.nvim_win_get_cursor(0)[1]') == 3)
  c.input('gg') c.input('"ayy') c.input('G') c.input('"a]p')
  check('register is kept', c.lua('return vim.api.nvim_buf_line_count(0)') == 5)
  c.input(' ') c.input('<Esc>')
  c.input('gg')
  check('usable after cancel', c.lua('return vim.api.nvim_win_get_cursor(0)[1]') == 1)
  local found = c.lua([[local e = require('ekeys').entries(' x', 'n') return vim.tbl_map(function(i) return i.label .. '=' .. i.desc end, e)]])
  check('entries', vim.deep_equal(found, { 'a=first', 'b=second' }), found)
  local top = c.lua([[local e = require('ekeys').entries(' ', 'n') return vim.tbl_map(function(i) return i.label .. '=' .. i.desc end, e)]])
  check('groups', vim.list_contains(top, 'x=+more'), top)
  c.stop()
end)

test('ekeys with other plugins', function()
  local c = child_nvim('require("eedit").setup({}) require("ekeys").setup({ delay = 20 })')
  local function line() return c.lua('return vim.api.nvim_get_current_line()') end
  c.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'hello world' })")
  vim.wait(100)
  -- typed in one burst: the keys after the prefix must stay in order
  c.input('gsaiw)')
  check('surround through popup', line() == '(hello) world', line())
  c.input('0fwgUiw')
  check('operator through popup', line() == '(hello) WORLD', line())
  c.input('0qa') c.input('gUU') c.input('q') 
  c.lua("vim.api.nvim_set_current_line('abc')")
  c.input('@a')
  check('macro replay', line() == 'ABC', line())
  c.stop()
end)

test('eqf', function()
  local q = require('eqf')
  write(tmp .. '/q/a.txt', 'alpha one\nbeta\n') write(tmp .. '/q/b.txt', 'alpha two\n')
  vim.fn.setqflist({}, ' ', { title = 't', items = {
    { filename = tmp .. '/q/a.txt', lnum = 1, text = 'alpha one' }, { filename = tmp .. '/q/a.txt', lnum = 2, text = 'beta' },
    { filename = tmp .. '/q/b.txt', lnum = 1, text = 'alpha two' } } })
  q.toggle(false)
  check('formatted', api.nvim_buf_get_lines(0, 0, 1, false)[1]:find('a.txt:1 │ alpha one', 1, true), api.nvim_buf_get_lines(0, 0, -1, false))
  q.preview()
  q.filter('alpha', true)
  check('filter keeps', #vim.fn.getqflist() == 2)
  vim.cmd('normal dd')
  check('remove entry', #vim.fn.getqflist() == 1)
  vim.cmd('normal <')
  check('older list', #vim.fn.getqflist() == 2)
  q.edit()
  api.nvim_buf_set_lines(0, 0, -1, false, vim.tbl_map(function(l) return (l:gsub('│alpha', '│omega')) end, api.nvim_buf_get_lines(0, 0, -1, false)))
  vim.cmd('write')
  check('edit writes files', read(tmp .. '/q/a.txt') == 'omega one\nbeta\n' and read(tmp .. '/q/b.txt') == 'omega two\n', { read(tmp .. '/q/a.txt'), read(tmp .. '/q/b.txt') })
  vim.cmd('bwipe!') vim.cmd('cclose')
end)

test('eformat', function()
  local f = require('eformat')
  f.setup({ by_ft = { text = { 'upper' }, conf = { 'broken' }, python = { 'ruff_format' } },
    formatters = { upper = { cmd = { 'tr', 'a-z', 'A-Z' } }, broken = { cmd = { 'sh', '-c', 'echo bad >&2; exit 1' } } } })
  write(tmp .. '/f.txt', 'ab\ncd\n')
  vim.cmd.edit(tmp .. '/f.txt') vim.bo.filetype = 'text'
  api.nvim_win_set_cursor(0, { 2, 1 })
  vim.cmd('silent write')
  check('format on save', read(tmp .. '/f.txt') == 'AB\nCD\n', read(tmp .. '/f.txt'))
  check('cursor kept', api.nvim_win_get_cursor(0)[1] == 2, api.nvim_win_get_cursor(0))
  write(tmp .. '/f.conf', 'keep\n')
  vim.cmd.edit(tmp .. '/f.conf') vim.bo.filetype = 'conf'
  check('failure leaves buffer', f.format() == false and api.nvim_get_current_line() == 'keep')
  if vim.fn.executable('ruff') == 1 then
    write(tmp .. '/fmt.py', 'import os\nx=[1,2 ,3]\n')
    vim.cmd.edit(tmp .. '/fmt.py') vim.bo.filetype = 'python'
    f.format()
    check('ruff format', api.nvim_buf_get_lines(0, 1, -1, false)[#api.nvim_buf_get_lines(0, 1, -1, false)] == 'x = [1, 2, 3]', api.nvim_buf_get_lines(0, 0, -1, false))
    for _, c in ipairs(vim.lsp.get_clients({ bufnr = 0, name = 'ruff' })) do vim.lsp.buf_detach_client(0, c.id) end
    f.lint()
    check('ruff lint', vim.wait(5000, function()
      return vim.iter(vim.diagnostic.get(0)):any(function(d) return d.source == 'ruff' and d.code == 'F401' end) end, 50),
      vim.diagnostic.get(0))
    vim.cmd('silent write')
  end
  f.info() vim.cmd('close')
end)

local function marks(buf, name) return api.nvim_buf_get_extmarks(buf, api.nvim_get_namespaces()[name], 0, -1, { details = true }) end

test('etheme', function()
  local t = require('etheme')
  local function lum(hex)
    local function c(i) local v = tonumber(hex:sub(i, i + 1), 16) / 255 return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
    return 0.2126 * c(2) + 0.7152 * c(4) + 0.0722 * c(6)
  end
  local function ratio(a, b) local x, y = lum(a), lum(b) if x < y then x, y = y, x end return (x + 0.05) / (y + 0.05) end
  local low = {}
  for variant, p in pairs(t.palettes) do
    for _, n in ipairs({ 'fg', 'fg_dim', 'red', 'orange', 'yellow', 'green', 'teal', 'sky', 'blue', 'lavender', 'mauve', 'pink', 'comment' }) do
      local need = n == 'comment' and 3.6 or n == 'fg' and 7 or 4.5
      local r = ratio(p[n], p.bg)
      if r < need then low[#low + 1] = ('%s %s %.2f'):format(variant, n, r) end
    end
  end
  check('palette contrast', #low == 0, low)
  t.setup({})
  local function hl(n) return api.nvim_get_hl(0, { name = n, link = false }) end
  local function hex(n) return ('#%06x'):format(n) end
  vim.o.background = 'dark' vim.cmd.colorscheme('etheme')
  check('dark', hex(hl('Normal').bg) == t.palettes.dark.bg and vim.g.colors_name == 'etheme')
  vim.o.background = 'light'
  check('follows background', hex(hl('Normal').bg) == t.palettes.light.bg, hl('Normal'))
  check('plugin groups kept', hl('EpeekLabel').bg ~= nil and hex(hl('EuiModeNORMAL').bg) == t.palettes.light.blue, hl('EuiModeNORMAL'))
  vim.o.background = 'dark'
end)

test('bars per filetype', function()
  require('eui').setup({})
  vim.cmd('enew') require('eui').update_bars()
  check('bars shown', vim.o.laststatus == 3 and vim.o.showtabline == 2, { vim.o.laststatus, vim.o.showtabline })
  vim.cmd('help help') vim.wait(100)
  check('hidden in help', vim.o.laststatus == 0 and vim.o.showtabline == 0, { vim.o.laststatus, vim.o.showtabline })
  vim.cmd('wincmd p') vim.wait(100)
  check('restored', vim.o.laststatus == 3 and vim.o.showtabline == 2, { vim.o.laststatus, vim.o.showtabline })
  vim.cmd('helpclose') vim.cmd('enew')
  require('edash').open() vim.wait(100)
  check('hidden on dashboard', vim.o.laststatus == 0 and vim.o.showtabline == 0)
  vim.cmd('enew!') vim.wait(100)
  check('back after dashboard', vim.o.laststatus == 3)
end)

test('epeek', function()
  local e = require('epeek')
  local c = child_nvim('require("epeek").setup({})')
  local function cur() return c.lua('return vim.api.nvim_win_get_cursor(0)') end
  local function line() return c.lua('return vim.api.nvim_get_current_line()') end
  c.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'alpha beta', 'gamma beta delta' })")
  c.input('sbe') 
  c.input('<CR>')
  check('jump nearest', vim.deep_equal(cur(), { 1, 6 }), cur())
  c.input('gg0') c.input('sde') c.input('a')
  check('jump by label', vim.deep_equal(cur(), { 2, 11 }), cur())
  c.input('gg0') c.input('dsbe') c.input('<CR>')
  check('operator includes target', line() == 'eta', line())
  c.input('u')
  c.input('gg0') c.input('yr') c.input('ga') c.input('<CR>') c.input('iw')
  check('remote yank', c.lua('return vim.fn.getreg(\'"\')') == 'gamma' and vim.deep_equal(cur(), { 1, 0 }), { c.lua('return vim.fn.getreg(\'"\')'), cur() })
  c.stop()
  api.nvim_buf_set_lines(0, 0, -1, false, { 'te tea ten' })
  api.nvim_win_set_cursor(0, { 1, 0 })
  local m = e.assign(e.matches('te', { api.nvim_get_current_win() }))
  check('labels avoid next chars', #m == 2 and not vim.iter(m):any(function(x) return x.label == 'a' or x.label == 'n' end), m)
  vim.bo.modified = false
end)

test('ecomp ranking and extras', function()
  local c = require('ecomp')
  local function entry(label, tag, kind, score)
    return { word = label, _fuzzy_score = score, user_data = { nvim = { lsp = { completion_item = { label = label, kind = kind,
      labelDetails = tag and { description = tag } or nil } } } } }
  end
  local list = { entry('xprint', '[buf]', 1, 500), entry('print', '[buf]', 1, 90), entry('printf', nil, 3, 50), entry('pri', '[snip]', 15, 10) }
  table.sort(list, function(a, b) return c.compare(a, b, 'pri') end)
  check('ranking', vim.deep_equal(vim.tbl_map(function(i) return i.word end, list), { 'pri', 'printf', 'print', 'xprint' }),
    vim.tbl_map(function(i) return i.word end, list))
  vim.cmd('enew!') vim.bo.filetype = 'lua'
  api.nvim_buf_set_lines(0, 0, -1, false, { 'call' })
  vim.cmd('startinsert!')
  api.nvim_win_set_cursor(0, { 1, 3 })
  api.nvim_set_option_value('virtualedit', 'all', {})
  api.nvim_win_set_cursor(0, { 1, 4 })
  c.add_brackets({ kind = 3 })
  check('auto brackets', api.nvim_get_current_line() == 'call()', api.nvim_get_current_line())
  vim.o.virtualedit = ''
  vim.cmd('stopinsert')
  vim.bo.modified = false

  local child = child_nvim(('vim.cmd("filetype on") require("esnip").setup({ dir = %q }) require("ecomp").setup({})'):format(tmp .. '/snips'))
  write(tmp .. '/snips/lua.json', '{ // comment\n "M": { "prefix": "modx", "body": ["local M = {}", "return M"] } }')
  child.lua(('vim.cmd("edit %s/g.lua")'):format(tmp))
  vim.wait(500)
  child.input('ialphabet<CR>') child.input('mod') vim.wait(500)
  local items = child.lua('return vim.tbl_map(function(i) return i.word end, vim.fn.complete_info({ "items" }).items)')
  check('snippet file', vim.list_contains(items, 'modx'), items)
  child.input('<C-e><CR>alp') vim.wait(500)
  local ghost = child.lua([[local ns = vim.api.nvim_get_namespaces().ecomp_ghost
    return vim.tbl_map(function(m) return m[4].virt_text[1][1] end, vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true }))]])
  check('ghost text', ghost[1] == 'habet', ghost)
  child.stop()
end)

test('lisp', function()
  local queries = require('epack.lisp')
  check('queries defined', queries.scheme and queries.commonlisp and queries.janet_simple and true)
  vim.cmd('enew!') vim.bo.filetype = 'janet'
  api.nvim_set_current_line("") api.nvim_feedkeys(vim.keycode("A'(x `y<Esc>"), 'xt', false)
  check('no quote pairing in lisp', api.nvim_get_current_line() == "'(x `y)", api.nvim_get_current_line())
  vim.bo.modified = false
end)

test('esnip library', function()
  local s = require('esnip')
  s.setup({ dir = tmp .. '/mine' })
  local known = { TM_SELECTED_TEXT = true, TM_CURRENT_LINE = true, TM_CURRENT_WORD = true, TM_LINE_INDEX = true,
    TM_LINE_NUMBER = true, TM_FILENAME = true, TM_FILENAME_BASE = true, TM_DIRECTORY = true, TM_FILEPATH = true }
  local G = vim.lsp._snippet_grammar
  local total, bad, fts = 0, {}, {}
  for name in vim.fs.dir(here .. '/snippets') do fts[#fts + 1] = name:match('^(.*)%.snippets$') end
  table.sort(fts)
  vim.cmd('enew!')
  vim.bo.expandtab, vim.bo.shiftwidth = true, 2
  for _, ft in ipairs(fts) do
    local list = s.parse(read(here .. '/snippets/' .. ft .. '.snippets'))
    local seen = {}
    for _, sn in ipairs(list) do
      total = total + 1
      local where = ft .. ':' .. sn.trigger
      if seen[sn.trigger] then bad[#bad + 1] = where .. ' duplicate' end
      seen[sn.trigger] = true
      if sn.body == '' or sn.desc == '' then bad[#bad + 1] = where .. ' empty' end
      local body = s.resolve(sn.body)
      local ok, tree = pcall(G.parse, body)
      if not ok then
        bad[#bad + 1] = where .. ' parse'
      else
        for _, child in ipairs(tree.data.children) do
          if child.type == G.NodeType.Variable and not known[child.data.name] then bad[#bad + 1] = where .. ' variable ' .. child.data.name end
        end
        api.nvim_buf_set_lines(0, 0, -1, false, { '' })
        local good, e = pcall(vim.snippet.expand, body)
        if not good then bad[#bad + 1] = where .. ' expand ' .. tostring(e):sub(-80) end
        vim.snippet.stop()
        vim.cmd('stopinsert')
      end
    end
  end
  print(('\n%d builtin snippets in %d filetypes'):format(total, #fts))
  check('every builtin snippet is valid', #bad == 0, bad)
  check('library size', total > 600, total)
  local ts = s.get('typescriptreact')
  check('inheritance', ts.int and ts.log and ts.rfc and ts.tsrfc and ts.date and true)
  check('child overrides parent', s.get('cpp').main.body:find('char%*%*') ~= nil)
  check('variables', s.resolve('$CURRENT_YEAR \\$CURRENT_YEAR ${CLASS_NAME} ${1:$CURRENT_MONTH}'):find('^%d%d%d%d \\%$CURRENT_YEAR ') ~= nil)
  check('selection indented', s.resolve('a {\n\t${0:$TM_SELECTED_TEXT}\n}', 'x = $y\nz') == 'a {\n\t${0:x = \\$y\n\tz}\n}', s.resolve('a {\n\t${0:$TM_SELECTED_TEXT}\n}', 'x = $y\nz'))
  local ok = s.save('lua', { { trigger = 'mine', desc = 'My one', body = 'hello ${1:you}' } })
  check('save and reload', ok and s.get('lua').mine.body == 'hello ${1:you}')
  s.save('lua', { { trigger = 'other', desc = '', body = 'x' } })
  s.save('lua', { { trigger = 'mine', desc = 'New', body = 'bye' } })
  local text = read(tmp .. '/mine/lua.snippets')
  check('replaces same trigger', select(2, text:gsub('snippet mine', '')) == 1 and s.get('lua').mine.body == 'bye' and s.get('lua').other ~= nil, text)
  check('rejects broken', not s.save('lua', { { trigger = 'bad', desc = '', body = '${1:' } }) or s.get('lua').bad ~= nil)
  vim.bo.modified = false
end)

test('esnip in the editor', function()
  local c = child_nvim(('vim.cmd("filetype plugin on") require("esnip").setup({ dir = %q }) require("ecomp").setup({})'):format(tmp .. '/mine2'))
  c.lua(('vim.cmd("edit %s/h.lua") vim.bo.shiftwidth = 2 vim.bo.expandtab = true'):format(tmp))
  local function lines() return c.lua('return vim.api.nvim_buf_get_lines(0, 0, -1, false)') end
  local function reset(l) c.input('<Esc>') c.lua(('vim.snippet.stop() vim.api.nvim_buf_set_lines(0, 0, -1, false, %s) vim.api.nvim_win_set_cursor(0, {1, 0})'):format(vim.inspect(l))) end
  c.input('ifn') c.input('<Tab>')
  check('tab expands trigger', vim.deep_equal(lines(), { 'local function name()', '  ', 'end' }), lines())
  c.input('add') c.input('<Tab>') c.input('a, b') c.input('<Tab>') c.input('return a + b')
  check('placeholders jump', vim.deep_equal(lines(), { 'local function add(a, b)', '  return a + b', 'end' }), lines())
  reset({ '' }) c.input('ilocal x') c.input('<Tab>')
  check('tab stays tab otherwise', vim.trim(lines()[1]) == 'local x', lines())
  reset({ '  print(1)', '  print(2)' }) c.input('Vj') c.lua('require("esnip").wrap("if")') vim.wait(300)
  check('wrap selection', vim.deep_equal(lines(), { '  if condition then', '    print(1)', '    print(2)', '  end' }), lines())
  -- create from a selection, name it, add a placeholder, save, use
  reset({ '    local path = "$HOME"', '    print(path)' }) c.input('Vj') c.lua('vim.cmd("normal! \\27") vim.cmd("1,2Esnip add")')
  check('editor opens', lines()[2] == 'snippet trigger Description' and lines()[3] == '\tlocal path = "\\$HOME"', lines())
  c.lua('vim.api.nvim_buf_set_lines(0, 1, 2, false, { "snippet hp Home path" })')
  c.lua('vim.api.nvim_win_set_cursor(0, { 3, 7 })') c.input('ve<CR>')
  c.lua('vim.api.nvim_win_set_cursor(0, { 4, 7 })') c.input('ve<CR>')
  check('placeholder and mirror', lines()[3] == '\tlocal ${1:path} = "\\$HOME"' and lines()[4] == '\tprint($1)', lines())
  c.input(':w<CR>') vim.wait(300)
  reset({ '' }) c.input('ihp') c.input('<Tab>')
  check('new snippet works', vim.deep_equal(lines(), { 'local path = "$HOME"', 'print(path)' }), lines())
  c.stop()
end)

test('epick', function()
  local p = require('epick')
  p.setup({ backend = 'builtin' })
  write(tmp .. '/pick/src/alpha_main.lua', 'local alpha = 1\n-- TODO: fix this\nreturn alpha\n')
  write(tmp .. '/pick/beta.txt', 'needle here\n')
  write(tmp .. '/pick/docs/malpha.md', 'x\n')
  vim.cmd.cd(tmp .. '/pick')
  vim.cmd('enew!')
  local function shown() local st = p.state() return st and vim.tbl_map(function(e) return e.item.text end, st.shown) or {} end
  local function open(name, q)
    p.open(name, { query = q })
    vim.wait(4000, function() local st = p.state() return st and not st.loading and #st.shown > 0 end, 20)
  end
  open('files', 'alpha')
  check('file ranking', shown()[1] == 'src/alpha_main.lua' or shown()[1] == 'docs/malpha.md', shown())
  p.close()
  local ranked = p.rank({ { text = 'docs/malpha.md', file = '/x/docs/malpha.md' }, { text = 'src/alpha_main.lua', file = '/x/src/alpha_main.lua' } }, 'alpha')
  check('basename start wins', ranked[1].item.text == 'src/alpha_main.lua', shown())
  local boosted = p.rank({ { text = 'aa.lua' }, { text = 'ab.lua', boost = 500 } }, 'a')
  check('boost ranks first', boosted[1].item.text == 'ab.lua')
  p.visit('/x/often') p.visit('/x/often')
  check('frecency', p.frecency('/x/often') > p.frecency('/x/never'))
  open('grep', 'needle')
  check('grep', shown()[1] and shown()[1]:find('beta.txt:1'), shown())
  p.close()
  open('todo')
  check('todo', shown()[1] and shown()[1]:find('TODO: fix this'), shown())
  p.close()
  open('smart', '#needle') vim.wait(2000, function() return (shown()[1] or ''):find('needle') ~= nil end)
  check('grep prefix', (shown()[1] or ''):find('needle'), shown())
  p.close()
  open('smart', '>Epic') vim.wait(2000, function() return (shown()[1] or '') == 'Epick' end)
  check('command prefix', shown()[1] == 'Epick', shown())
  p.close()
  check('closed cleanly', p.state() == nil and #vim.tbl_filter(function(w) return api.nvim_win_get_config(w).relative ~= '' and api.nvim_win_get_config(w).zindex == 60 end, api.nvim_list_wins()) == 0)
  local c = child_nvim('require("epick").setup({ backend = "builtin" }) vim.cmd("filetype on")')
  c.lua(('vim.cmd.cd(%q)'):format(tmp .. '/pick'))
  c.input('  ') vim.wait(600) c.input('beta') vim.wait(300) c.input('<CR>')
  check('smart open', c.lua('return vim.api.nvim_buf_get_name(0)'):find('beta.txt'), c.lua('return vim.api.nvim_buf_get_name(0)'))
  c.input('<Esc>') c.input(' fl') c.input('needle') c.input('<CR>')
  check('lines picker', c.lua('return vim.api.nvim_get_current_line()') == 'needle here')
  c.lua([[_G.r = {} vim.ui.select({ 'one', 'two' }, {}, function(x, i) _G.r = { x, i } end)]])
  vim.wait(200) c.input('tw') c.input('<CR>')
  check('ui.select', vim.deep_equal(c.lua('return _G.r'), { 'two', 2 }), c.lua('return _G.r'))
  c.lua([[_G.r = 'unset' vim.ui.select({ 'one' }, {}, function(x) _G.r = x == nil and 'cancel' or x end)]])
  vim.wait(200) c.input('<Esc>')
  check('ui.select cancel', c.lua('return _G.r') == 'cancel', c.lua('return _G.r'))
  c.stop()
  vim.cmd.cd(tmp)
end)

test('ecomp score offsets', function()
  local c = require('ecomp')
  local function entry(label, tag, kind)
    return { word = label, user_data = { nvim = { lsp = { completion_item = { label = label, kind = kind,
      labelDetails = tag and { description = tag } or nil } } } } }
  end
  local lsp, buf = entry('value_a', nil, 6), entry('value_b', '[buf]', 1)
  c.setup({ score_offset = { buffer = 500 } })
  check('offset changes order', c.compare(buf, lsp, 'val'))
  c.setup({ score = function(item) return item.label == 'value_b' and 1000 or 0 end })
  check('score function', c.compare(buf, lsp, 'val'))
  c.setup({})
  check('default order', c.compare(lsp, buf, 'val'))
  c.status() vim.cmd('close')
end)

test('health and palette', function()
  local ok = pcall(vim.cmd, 'checkhealth epack')
  vim.wait(8000, function() return api.nvim_buf_line_count(0) > 3 end) -- asynchronous since 0.13
  local text = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  check('checkhealth', ok and text:find('built in'), text:sub(1, 300))
  vim.cmd('silent! tabonly | silent! only | enew!')
  require('etheme').setup({})
  local function hl(n) return api.nvim_get_hl(0, { name = n, link = false }) end
  check('modules share roles', hl('EdashKey').fg == hl('EkeysKey').fg and hl('EgitSection').fg == hl('EbugSection').fg
    and hl('EtermTabActive').bg == hl('EuiBufActive').bg)
end)

local function debugger_scenarios()
local d = require('ebug') d.setup({ persist_breakpoints = false })
local function text(ft) for _, b in ipairs(api.nvim_list_bufs()) do if vim.bo[b].filetype == ft then return table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n') end end return '' end
local function wait(label, fn) check(vim.env.WHICH .. ': ' .. label, vim.wait(20000, fn, 50), text('ebug') .. text('ebug-repl')) end
local function go(name, content, line, ftype, expect)
  local path = tmp .. '/dbg/' .. name
  vim.fn.mkdir(tmp .. '/dbg', 'p') vim.fn.writefile(content, path)
  vim.cmd('silent! only') vim.cmd('edit! ' .. path)
  d.clear_breakpoints()
  api.nvim_win_set_cursor(0, { line, 0 })
  d.toggle_breakpoint()
  for _, b in ipairs(api.nvim_list_bufs()) do if vim.bo[b].filetype == 'ebug-repl' then api.nvim_buf_set_lines(b, 0, -2, false, {}) end end
  d.start({ name = name, type = ftype, request = 'launch', program = path, cwd = tmp .. '/dbg' })
end
if vim.env.WHICH == 'lua' then
  go('n.lua', { 'local M = {}', 'local base = 10', 'function M.add(a, b)', '  local t = { a, b }', '  local total = a + b + base', '  return total', 'end', 'local r = M.add(2, 3)', 'print("result", r)', 'vim.schedule(function() print("later") end)' }, 5, 'nlua')
  wait('stops with locals', function() local p = text('ebug') return p:find('a = 2') and p:find('t = table %(2 items%)') end)
  wait('stack', function() return text('ebug'):find('main chunk') ~= nil end)
  local out
  d.eval('a * 100 + base') wait('eval', function() return text('ebug-repl'):find('210') end)
  local ref
  d.step_over() wait('step over', function() return text('ebug'):find('total = 15') end)
  d.step_out() wait('step out', function() return text('ebug'):find('stopped: step') and text('ebug'):find('n.lua:9') end)
  d.continue() wait('finishes', function() return d._session() == nil end)
  wait('output', function() local r = text('ebug-repl') return r:find('result\t15') and r:find('later') end)
  go('e.lua', { 'local x = { name = "n" }', 'local y = x.missing.field' }, 1, 'nlua')
  wait('bp line 1', function() return text('ebug'):find('stopped: breakpoint') end)
  d.continue() wait('exception stops', function() return text('ebug'):find('stopped: ') and text('ebug'):find('attempt to index') end)
  d.continue() wait('ends after error', function() return d._session() == nil end)
  go('s.lua', { 'local n = 1', 'local m = n + 1', 'print(m)' }, 2, 'nlua')
  wait('stop', function() return text('ebug'):find('n = 1') end)
  d.set_variable(11, 'n', '1', '41')
  wait('set variable', function() return text('ebug'):find('n = 41') end)
  d.continue() wait('new value used', function() return text('ebug-repl'):find('42') and d._session() == nil end)
else
  go('c.lisp', { '(defun add (a b)', '  (let ((total (+ a b))', '        (items (list a b)))', '    (format t "adding~%")', '    (values total items)))', '', '(defun main ()', '  (let ((r (add 2 3)))', '    (format t "result ~a~%" r)', '    r))', '', '(main)' }, 4, 'sbcl')
  wait('stops with locals', function() local p = text('ebug') return p:find('a = 2') and p:find('total = 5') and p:find('items = %(2 3%)') end)
  wait('stack', function() return text('ebug'):find('add') and text('ebug'):find('main') end)
  d.eval('(* total 100)') wait('eval', function() return text('ebug-repl'):find('500') end)
  d.step_over() wait('step over', function() return text('ebug'):find('stopped: step') and text('ebug'):find('c.lisp:5') end)
  d.step_out() wait('step out', function() return text('ebug'):find('r = 5') and text('ebug'):find('c.lisp:9') end)
  d.continue() wait('finishes', function() return d._session() == nil end)
  wait('output', function() local r = text('ebug-repl') return r:find('adding') and r:find('result 5') end)
  go('e.lisp', { '(defun boom (x)', '  (car x))', '(boom 5)' }, 2, 'sbcl')
  wait('bp', function() return text('ebug'):find('x = 5') end)
  d.continue() wait('error stops', function() return text('ebug'):find('not of type') or text('ebug'):find('LIST') end)
  d.continue() wait('ends', function() return d._session() == nil end)
end
end

test('debug neovim lua', function() vim.env.WHICH = 'lua' debugger_scenarios() require('ebug').close_ui() end)
if vim.fn.executable('sbcl') == 1 then
  test('debug common lisp', function() vim.env.WHICH = 'lisp' debugger_scenarios() require('ebug').close_ui() end)
else
  print('skipping Common Lisp debugger test')
end

test('lisp instrumentation', function()
  local cl = require('epack.cl')
  local out, points = cl.instrument([[
(defun f (x) ; comment )
  "doc ( "
  (declare (ignorable x))
  (let ((c #\)) (q '(a b)))
    (cond ((> x 0) (print c))
          (t (print q)))))
]])
  check('statement lines', vim.deep_equal(points, { 4, 5, 5, 6 }), { points, out })
  check('quoted data untouched', out:find("'(a b)", 1, true) and select(2, out:gsub('ebug%-rt:at', '')) == 4, out)
  check('unbalanced is reported', not pcall(cl.instrument, '(defun x ('))
end)

test('saved breakpoints', function()
  local d = require('ebug')
  write(tmp .. '/bp.lua', 'local a = 1\nlocal b = 2\n')
  d.setup({ persist_breakpoints = true })
  d.clear_breakpoints()
  vim.cmd.edit(tmp .. '/bp.lua') api.nvim_win_set_cursor(0, { 2, 0 })
  d.toggle_breakpoint() d.save()
  vim.cmd('bwipe!')
  package.loaded.ebug = nil
  d = require('ebug') d.setup({ persist_breakpoints = true })
  vim.cmd.edit(tmp .. '/bp.lua')
  d.breakpoints_to_qf()
  local q = vim.fn.getqflist()
  check('restored', #q == 1 and q[1].lnum == 2, q)
  vim.cmd('cclose')
  d.clear_breakpoints() d.save()
end)

test('epick advanced', function()
  local p = require('epick')
  p.setup({ backend = 'builtin' })
  local names = { { text = 'src/app.lua', file = '/x/src/app.lua' }, { text = 'src/app_test.lua', file = '/x/src/app_test.lua' },
    { text = 'docs/app.md', file = '/x/docs/app.md' } }
  local function texts(q) return vim.tbl_map(function(e) return e.item.text end, p.rank(names, q)) end
  check('negate', #texts('app !test') == 2, texts('app !test'))
  check('suffix', vim.deep_equal(texts('.md$'), { 'docs/app.md' }), texts('.md$'))
  check('literal', vim.deep_equal(texts("'_test"), { 'src/app_test.lua' }))
  check('prefix', #texts('^src') == 2)
  check('items keep identity', p.rank(names, 'md')[1].item == names[3])

  local root = tmp .. '/adv'
  write(root .. '/one.lua', 'local a = 1\nlocal b = 2\nlocal needle = 3\n')
  write(root .. '/two.txt', 'needle text\n')
  write(root .. '/.hidden', 'x\n')
  sh({ 'git', 'init', '-q' }, root)
  sh({ 'git', 'config', 'user.email', 't@t' }, root) sh({ 'git', 'config', 'user.name', 't' }, root)
  sh({ 'git', 'add', 'one.lua' }, root) sh({ 'git', 'commit', '-qm', 'first commit' }, root)
  write(root .. '/one.lua', 'local a = 1\nlocal b = 2\nlocal needle = 30\n')

  local c = child_nvim('vim.o.columns, vim.o.lines = 80, 30 vim.cmd("filetype on") require("epick").setup({ backend = "builtin" })')
  c.lua(('vim.cmd.cd(%q)'):format(root))
  local function state() return c.lua([[local s = require('epick').state()
    if not s then return { open = false } end
    local preview = s.preview_win and vim.api.nvim_win_is_valid(s.preview_win)
    return { open = true, preview = preview and true or false, sel = s.sel,
      lines = preview and vim.api.nvim_buf_get_lines(s.preview_buf, 0, -1, false) or {},
      row = preview and vim.api.nvim_win_get_cursor(s.preview_win)[1] or 0,
      shown = vim.tbl_map(function(e) return e.item.text end, s.shown) }]]) end
  local function open(name) c.lua(('require("epick").open(%q)'):format(name)) vim.wait(500) end
  open('files')
  check('preview on a narrow screen', state().preview == true, state())
  c.input('<M-p>') check('preview off', state().preview == false)
  c.input('<M-p>') check('preview on', state().preview == true)
  c.input('<C-l>') c.input('<C-l>') c.input('<C-l>') check('layouts cycle', state().open and state().preview)
  check('hidden listed', vim.list_contains(state().shown, '.hidden'), state().shown)
  c.input('<M-h>') vim.wait(300) check('hidden toggled', not vim.list_contains(state().shown, '.hidden'), state().shown)
  c.input('one:3') check('file:line preview', state().row == 3 and state().shown[1] == 'one.lua', state())
  c.input('<CR>')
  check('opens at line', c.lua('return vim.api.nvim_win_get_cursor(0)[1]') == 3)
  open('files') c.input('<C-Up>')
  check('query history', c.lua('return vim.api.nvim_get_current_line()') == 'one:3', c.lua('return vim.api.nvim_get_current_line()'))
  c.input('<Esc>')
  open('grep') c.input('needle -- *.txt') vim.wait(600)
  check('grep glob', #state().shown == 1 and state().shown[1]:find('two.txt'), state().shown)
  c.input('<Esc>')
  open('grep') c.input('needle') vim.wait(600)
  c.input('<C-g>') c.input('txt')
  check('refine', #state().shown == 1 and state().shown[1]:find('two.txt'), state().shown)
  c.input('<Esc>')
  open('git_status')
  c.input('one')
  check('diff preview', table.concat(state().lines, '\n'):find('+local needle = 30', 1, true), state().lines)
  c.input('<M-s>') vim.wait(500)
  check('stage from picker', sh({ 'git', 'diff', '--cached', '--name-only' }, root) == 'one.lua\n')
  c.input('<Esc>')
  open('git_log')
  check('commit preview', table.concat(state().lines, '\n'):find('first commit'), state())
  c.input('<Esc>')
  open('files') c.input('new/made.txt') c.input('<C-e>') vim.wait(300)
  check('create from query', c.lua('return vim.api.nvim_buf_get_name(0)'):find('new/made.txt'))
  c.input('<Esc>')
  open('files') c.input('<C-a>') c.input('<CR>') vim.wait(300)
  check('open all marked', c.lua('return #vim.fn.getbufinfo({ buflisted = 1 })') >= 3)
  open('help') c.input('^options$') vim.wait(300)
  check('help preview', #state().lines > 20, #state().lines)
  c.input('<Esc>')
  c.lua('vim.cmd.colorscheme("default")')
  open('colorschemes') c.input('blue') vim.wait(300)
  local during = c.lua('return vim.g.colors_name')
  c.input('<Esc>')
  check('colorscheme live preview', during == 'blue' and c.lua('return vim.g.colors_name') == 'default', during)
  c.lua([[_G.v = { fn = print } vim.ui.select({ _G.v }, { format_item = function() return 'pick me' end }, function(x) _G.same = x == _G.v end)]])
  vim.wait(300) c.input('pick') c.input('<CR>')
  check('select returns the original value', c.lua('return _G.same') == true)
  c.stop()
  for _, name in ipairs({ 'quickfix', 'jumps', 'command_history', 'search_history', 'directories', 'git_branches',
    'keymaps', 'commands', 'registers', 'marks', 'diagnostics', 'buffers', 'recent', 'symbols', 'lines', 'todo', 'pickers' }) do
    local ok, e = pcall(p.open, name)
    vim.wait(150)
    check('source ' .. name, ok, e)
    p.close()
  end
end)

test('picker never fails on directories', function()
  local p = require('epick')
  p.setup({ backend = 'builtin' })
  vim.cmd.cd(tmp)
  check('no path means cwd', p.resolve_dir(nil) == tmp and p.resolve_dir('') == tmp and p.resolve_dir('   ') == tmp)
  check('missing path means cwd', p.resolve_dir('/no/such/place') == tmp)
  write(tmp .. '/rd/f.txt', 'x')
  check('file means its folder', p.resolve_dir(tmp .. '/rd/f.txt') == tmp .. '/rd')
  check('trailing slash', p.resolve_dir(tmp .. '/rd/') == tmp .. '/rd')
  for _, cmd in ipairs({ 'Epick files', 'Epick files /no/such/place', 'Epick files ' .. tmp .. '/rd', 'Epick ' .. tmp .. '/rd', 'Epick grep' }) do
    local ok, e = pcall(vim.cmd, cmd)
    vim.wait(200)
    check(cmd, ok and p.state() ~= nil, e)
    p.close()
  end
  vim.fn.mkdir(tmp .. '/gone', 'p') vim.cmd.cd(tmp .. '/gone') vim.fn.delete(tmp .. '/gone', 'd')
  local ok, e = pcall(p.open, 'files')
  vim.wait(200)
  check('deleted cwd', ok, e)
  p.close()
  vim.cmd.cd(tmp)
end)

test('images', function()
  local image = require('epack.image')
  local function be(n) return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256) end
  local png = tmp .. '/img/pic.png'
  write(png, '\137PNG\r\n\26\n' .. be(13) .. 'IHDR' .. be(200) .. be(100) .. '\8\2\0\0\0' .. be(0))
  check('png size', vim.deep_equal({ image.size(png) }, { 200, 100 }), { image.size(png) })
  check('aspect kept', vim.deep_equal({ image.fit(200, 100, 40, 40) }, { 40, 10 }), { image.fit(200, 100, 40, 40) })
  check('is image', image.is_image('a.JPG') and not image.is_image('a.lua'))
  local sent = {}
  image.config = { backend = 'kitty', cell_ratio = 2, write = function(b) sent[#sent + 1] = b end }
  local buf = api.nvim_create_buf(false, true)
  local win = api.nvim_open_win(buf, false, { relative = 'editor', row = 1, col = 1, width = 40, height = 20 })
  image.preview(png, buf, win)
  local all = table.concat(sent)
  check('kitty places the image', all:find('\27_Ga=T,f=100,t=f', 1, true) and all:find(vim.base64.encode(png), 1, true) and all:find('c=40,r=10', 1, true), all)
  image.clear()
  check('kitty removes it', sent[#sent]:find('a=d', 1, true))
  -- a stand-in ueberzugpp records the commands it is sent
  write(tmp .. '/bin/ueberzugpp', '#!/bin/sh\nexec cat >> ' .. tmp .. '/ueberzug.log\n')
  vim.uv.fs_chmod(tmp .. '/bin/ueberzugpp', 493)
  local path = vim.env.PATH
  vim.env.PATH = tmp .. '/bin:' .. path
  image.config = { backend = 'ueberzug', cell_ratio = 2 }
  image.preview(png, buf, win) image.clear()
  vim.wait(1000, function() return (read(tmp .. '/ueberzug.log') or ''):find('remove') ~= nil end)
  local log = read(tmp .. '/ueberzug.log') or ''
  check('ueberzug add and remove', log:find('"add"') and log:find('pic.png') and log:find('max_width') and log:find('"remove"'), log)
  vim.env.PATH = path
  image.config = { backend = false, cell_ratio = 2 }
  image.preview(png, buf, win)
  check('no backend explains', table.concat(api.nvim_buf_get_lines(buf, 0, -1, false)):find('200×100'))
  api.nvim_win_close(win, true)
  image.config = { backend = 'auto', cell_ratio = 2 }
end)

test('epick with skim', function()
  if vim.fn.executable('sk') == 0 then print('skipping skim tests') return end
  local root = tmp .. '/skim'
  write(root .. '/alpha.lua', 'local a = 1\nlocal needle = 2\nreturn a\n')
  write(root .. '/beta.txt', 'needle in text\n')
  write(root .. '/gamma.md', '# g\n')
  local c = child_nvim('vim.o.columns, vim.o.lines = 120, 36 vim.cmd("filetype on") require("epick").setup({ backend = "skim" })')
  c.lua(('vim.cmd.cd(%q)'):format(root))
  local function state() return c.lua([[local s = require('epack.skim').state()
    if not s or not vim.api.nvim_buf_is_valid(s.buf) then return { open = false } end
    local preview = s.preview_win and vim.api.nvim_win_is_valid(s.preview_win)
    return { open = true, preview = preview and true or false, focus = s.focus,
      lines = preview and vim.api.nvim_buf_get_lines(s.preview_buf, 0, -1, false) or {},
      term = vim.api.nvim_buf_get_lines(s.buf, 0, -1, false) }]]) end
  local function open(args)
    c.lua(('require("epick").open(%s)'):format(args))
    vim.wait(5000, function() return state().open and state().focus ~= '' end, 50)
    vim.wait(150)
  end
  local function name() return c.lua('return vim.api.nvim_buf_get_name(0)') end
  local function closed() return vim.wait(4000, function() return not state().open end, 50) end
  local function typed(keys) c.input(keys) vim.wait(350) end

  open('"files"')
  check('skim runs', table.concat(state().term, '\n'):find('alpha.lua'), state())
  typed('beta')
  check('preview follows focus', state().lines[1] == 'needle in text', state())
  typed('<CR>') closed()
  check('skim opens the file', name() == root .. '/beta.txt', name())
  open('"files"') typed('alpha:2')
  typed('<M-p>') check('skim preview off', state().preview == false)
  typed('<M-p>') check('skim preview on', state().preview == true)
  typed('<Esc>') closed()
  check('skim cancel', not state().open and name() == root .. '/beta.txt')
  open('"files"') typed('gamma') typed('<C-v>') closed()
  check('skim vsplit', c.lua('return #vim.api.nvim_list_wins()') == 2 and name():find('gamma.md'), name())
  c.lua('vim.cmd("only")')
  open('"files"') typed('<C-a>') typed('<C-q>') closed()
  vim.wait(300)
  check('skim quickfix', c.lua('return #vim.fn.getqflist()') == 3, c.lua('return #vim.fn.getqflist()'))
  c.lua('vim.cmd("cclose")')
  open('"files"') typed('new/thing.lua') typed('<C-e>') closed() vim.wait(300)
  check('skim create', name() == root .. '/new/thing.lua', name())
  c.lua('vim.cmd("enew!")')
  open('"grep", { query = "needle" }')
  vim.wait(3000, function() return state().focus:find('needle') ~= nil end, 50)
  check('skim live grep', table.concat(state().term, '\n'):find('beta.txt:1'), state())
  typed('<C-g>') typed('alpha') typed('<CR>') closed() vim.wait(200)
  check('grep then filter', name() == root .. '/alpha.lua' and c.lua('return vim.api.nvim_win_get_cursor(0)[1]') == 2, name())
  open('"grep", { query = "needle -- *.txt" }')
  vim.wait(3000, function() return state().focus:find('beta') ~= nil end, 50)
  check('skim grep glob', not table.concat(state().term, '\n'):find('alpha.lua'), state().term)
  typed('<Esc>') closed()
  c.lua([[_G.v = { fn = print } vim.ui.select({ 'first', _G.v }, { format_item = function(x) return type(x) == 'string' and x or 'pick me' end }, function(x, i) _G.got = { same = x == _G.v, i = i } end)]])
  vim.wait(3000, function() return state().open and state().focus ~= '' end, 50)
  typed('pick') typed('<CR>') closed() vim.wait(300)
  check('skim ui.select', c.lua('return _G.got and _G.got.same and _G.got.i') == 2, c.lua('return _G.got'))
  c.lua([[_G.cancel = false vim.ui.select({ 'x' }, {}, function(x) _G.cancel = x == nil end)]])
  vim.wait(3000, function() return state().open and state().focus ~= '' end, 50)
  typed('<Esc>') closed() vim.wait(300)
  check('skim ui.select cancel', c.lua('return _G.cancel'))
  open('"files", { cwd = "/no/such/dir" }')
  check('skim bad directory', state().open and table.concat(state().term, '\n'):find('alpha.lua'), state())
  typed('<Esc>') closed()
  c.lua(('vim.cmd("only | edit! %s/alpha.lua")'):format(root))
  open('"smart"') typed(':3') typed('<CR>') closed() vim.wait(300)
  check('skim goto line', c.lua('return vim.api.nvim_win_get_cursor(0)[1]') == 3 and name():find('alpha.lua'), name())
  open('"smart"') typed('#') vim.wait(500) typed('needle') vim.wait(500)
  check('skim grep prefix', table.concat(state().term, '\n'):find('alpha.lua:2'), state().term)
  typed('<Esc>') closed()
  c.stop()
end)

test('popups', function()
  local p = require('epack.popups')
  p.setup({ max_width = 60, max_height = 8, min_width = 30 })
  vim.o.columns, vim.o.lines = 120, 40
  vim.cmd('enew!')
  local long = {}
  for i = 1, 30 do long[i] = 'line ' .. i .. ' ' .. string.rep('word ', 30) end
  local _, win = vim.lsp.util.open_floating_preview(long, 'plaintext', { focus_id = 'textDocument/hover' })
  local c = api.nvim_win_get_config(win)
  check('size limited', c.width == 60 and c.height == 8, { c.width, c.height })
  check('titled with border', c.title and c.title[1][1]:find('Hover') and c.border ~= nil, c.title)
  local top = vim.fn.getwininfo(win)[1].topline
  check('scroll', p.scroll(true))
  vim.wait(200)
  check('scrolled without focus', api.nvim_get_current_win() ~= win and vim.fn.getwininfo(win)[1].topline > top)
  p.close()
  check('closed', not api.nvim_win_is_valid(win) and p.scroll(true) == false)
  local _, small = vim.lsp.util.open_floating_preview({ 'x' }, 'plaintext', { focus_id = 'textDocument/signatureHelp' })
  check('minimum width', api.nvim_win_get_width(small) == 30, api.nvim_win_get_width(small))
  p.close()
  p.setup({ max_width = 0.5 })
  check('share of the screen', (p.limits()) == 58, { p.limits() })
  p.setup({})

  local child = child_nvim('vim.cmd("filetype on") require("ecomp").setup({}) require("epack.popups").setup({ doc_width = 30, doc_height = 3 })')
  child.lua(('vim.cmd("edit %s/pp.lua")'):format(tmp))
  vim.wait(400)
  child.input('ifori') vim.wait(500) child.input('<C-n>') vim.wait(600)
  local size = child.lua([[local w = vim.fn.complete_info({ 'selected' }).preview_winid
    if not w or not vim.api.nvim_win_is_valid(w) then return {} end
    return { vim.api.nvim_win_get_width(w), vim.api.nvim_win_get_height(w) }]])
  check('completion doc limited', size[1] and size[1] <= 30 and size[2] <= 3, size)
  child.stop()
end)

test('eopt', function()
  local c = child_nvim('vim.g.mapleader = nil vim.o.shiftwidth = 8 require("eopt").setup({ options = { scrolloff = 3 } })')
  check('your value kept', c.lua('return vim.o.shiftwidth') == 8)
  check('defaults applied', c.lua('return vim.o.ignorecase and vim.o.undofile and vim.o.number'))
  check('explicit override', c.lua('return vim.o.scrolloff') == 3)
  check('leader set when missing', c.lua('return vim.g.mapleader') == ' ')
  check('report', c.lua('vim.cmd("Eopt") return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\\n")'):find('shiftwidth'))
  c.stop()
end)

test('eauto', function()
  local c = child_nvim('vim.cmd("filetype plugin on") require("eauto").setup({ large_file = 100, autosave = true })')
  c.lua(('vim.cmd("edit %s/deep/er/s.sh") vim.api.nvim_buf_set_lines(0, 0, -1, false, { "#!/bin/sh", "true" }) vim.cmd("write")'):format(tmp))
  local st = vim.uv.fs_stat(tmp .. '/deep/er/s.sh')
  check('parents made and executable', st and st.mode % 128 >= 64, st and st.mode)
  c.lua('vim.api.nvim_buf_set_lines(0, -1, -1, false, { "# x" }) vim.cmd("enew")') vim.wait(100)
  check('autosave', read(tmp .. '/deep/er/s.sh'):find('# x'))
  write(tmp .. '/big.txt', string.rep('abc\n', 100))
  c.lua(('vim.cmd("edit %s/big.txt")'):format(tmp))
  check('large file flagged', c.lua('return vim.b.large_file == true and not vim.bo.swapfile'))
  c.lua('vim.cmd("help help")')
  check('q closes help', c.lua('return vim.fn.maparg("q", "n", false, true).buffer') == 1)
  c.input('q') check('help closed', c.lua('return vim.bo.filetype') ~= 'help')
  write(tmp .. '/prose.md', '# a\n')
  c.lua(('vim.cmd("edit %s/prose.md")'):format(tmp))
  check('prose wraps and spells', c.lua('return vim.wo.wrap and vim.wo.spell'))
  c.stop()
end)

test('ekey', function()
  local c = child_nvim([[vim.keymap.set('n', '<leader>w', '<cmd>let g:mine = 1<cr>', { desc = 'mine' })
    require('ekey').setup({ disable = { '<C-d>' }, escape = 'jk' })]])
  check('yours kept', c.lua('return vim.fn.maparg("<leader>w", "n", false, true).desc') == 'mine')
  check('disabled', c.lua('return vim.fn.maparg("<C-d>", "n")') == '')
  check('default replaced', c.lua('return vim.fn.maparg("<C-l>", "n", false, true).desc') == 'Ekey: window right')
  c.lua('vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two" })')
  c.input('ijk') check('jk leaves insert', c.lua('return vim.api.nvim_get_mode().mode') == 'n')
  c.input('Vp') c.input('<leader>V')
  c.lua('vim.cmd("normal! \\27") vim.cmd("Ekey")')
  local text = c.lua('return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\\n")')
  check('cheat sheet', text:find('Windows') and text:find('left alone: <leader>w', 1, true), text)
  c.stop()
end)

test('clutter is left out', function()
  local p = require('epick')
  p.setup({ backend = 'builtin' })
  local root = tmp .. '/clutter'
  write(root .. '/keep.lua', 'x')
  for _, d in ipairs({ '.npm', '.cargo', '.cache', 'node_modules', 'target', '.venv' }) do write(root .. '/' .. d .. '/a/junk.js', 'x') end
  p.open('files', { cwd = root })
  vim.wait(4000, function() return p.state() and not p.state().loading end, 20)
  local shown = vim.tbl_map(function(e) return e.item.text end, p.state().shown)
  check('only real files', vim.deep_equal(shown, { 'keep.lua' }), shown)
  p.close()
  check('shared list', vim.list_contains(require('epack.util').ignore, '.cargo'))
end)

test('smart pairs', function()
  local c = child_nvim('vim.cmd("filetype plugin on") require("eedit").setup({})')
  local function run(ft, start, col, keys)
    c.input('<Esc>')
    c.lua(('vim.cmd("enew!") vim.bo.filetype = %q vim.api.nvim_set_current_line(%q)'):format(ft, start))
    if col >= #start then c.input('A') else c.lua(('vim.api.nvim_win_set_cursor(0, {1, %d})'):format(col)) c.input('i') end
    c.input(keys)
    return c.lua('return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\\n")')
  end
  local function expect(name, got, want) check('pairs: ' .. name, got == want, got) end
  expect('closer already there', run('lua', 'x)', 0, '('), '(x)')
  expect('unbalanced keeps typing', run('lua', 'f(g(x)', 5, ')'), 'f(g(x))')
  expect('skip when balanced', run('lua', 'f(x)', 3, ')y'), 'f(x)y')
  expect('padding', run('lua', '', 0, '{<Space>'), '{  }')
  expect('padding deleted', run('lua', '', 0, '{<Space><BS>'), '{}')
  expect('closing quote', run('lua', 'say "hi', 99, '"'), 'say "hi"')
  expect('python prefix', run('python', 'x = f', 99, '"'), 'x = f""')
  expect('html tag', run('html', '', 0, '<lt>div>a'), '<div>a</div>')
  expect('void tag', run('html', '', 0, '<lt>br>'), '<br>')
  expect('tags only in markup', run('lua', 'a <b', 99, '>'), 'a <b>')
  expect('fast wrap', run('lua', '()foo(1) bar', 1, '<M-e>'), '(foo(1)) bar')
  run('lua', '', 0, '') c.input('<Esc>') c.input('qqAf(x<Esc>q') c.input('o<Esc>') c.input('@q')
  check('pairs: macro replay', c.lua('return vim.api.nvim_get_current_line()') == 'f(x)', c.lua('return vim.api.nvim_buf_get_lines(0, 0, -1, false)'))
  c.stop()
end)

test('popups yield to the menu', function()
  local c = child_nvim('require("epack.popups").setup({})')
  c.lua([[_G.open = function() local _, w = vim.lsp.util.open_floating_preview({ 'doc' }, 'plaintext', { focus_id = 'textDocument/signatureHelp' }) _G.win = w return '' end
    vim.keymap.set('i', '<F2>', '<Cmd>lua vim.fn.complete(1, { "aa", "ab" })<CR>')]])
  c.input('i') c.lua('open()') vim.wait(100)
  check('popup shown normally', c.lua('return vim.api.nvim_win_is_valid(_G.win)'))
  c.input('<F2>') vim.wait(200)
  check('closed when the menu opens', c.lua('return vim.api.nvim_win_is_valid(_G.win)') == false)
  c.lua('vim.schedule(_G.open)') vim.wait(300)
  check('not opened over the menu', c.lua('return vim.fn.pumvisible() == 1 and not vim.api.nvim_win_is_valid(_G.win)'))
  c.stop()
end)

test('skim streaming', function()
  if vim.fn.executable('sk') == 0 then return end
  local root = tmp .. '/stream'
  write(root .. '/sub dir/it\'s here.lua', 'one\ntwo\nthree\n')
  write(root .. '/node_modules/x/junk.lua', 'x')
  write(root .. '/plain.txt', 'p\n')
  local c = child_nvim('vim.o.columns, vim.o.lines = 120, 36 vim.cmd("filetype on") require("epick").setup({ backend = "skim" })')
  local function term() return c.lua([[local s = require('epack.skim').state()
    if not s or not vim.api.nvim_buf_is_valid(s.buf) then return '' end
    return table.concat(vim.api.nvim_buf_get_lines(s.buf, 0, -1, false), '\n')]]) end
  local function open(name)
    c.lua(('require("epick").open(%q, { cwd = %q })'):format(name, root))
    vim.wait(5000, function() return term():find('plain.txt') ~= nil end, 20) vim.wait(150)
  end
  local function closed() vim.wait(4000, function() return c.lua('return require("epack.skim").state() == nil') end, 20) vim.wait(200) end
  open('files')
  check('streamed list', term():find("it's here", 1, true) and not term():find('junk'), term())
  c.input('here') vim.wait(300) c.input('<CR>') closed()
  check('odd names open', c.lua('return vim.api.nvim_buf_get_name(0)') == root .. "/sub dir/it's here.lua", c.lua('return vim.api.nvim_buf_get_name(0)'))
  c.lua('vim.cmd("enew!")')
  open('files') c.input('here:3') vim.wait(400) c.input('<CR>') closed() vim.wait(300)
  check('name:line', c.lua('return vim.api.nvim_win_get_cursor(0)[1]') == 3, c.lua('return { vim.api.nvim_buf_get_name(0), vim.api.nvim_win_get_cursor(0) }'))
  c.lua('vim.cmd("enew!")')
  open('smart')
  local _, n = term():gsub("it's here", '')
  check('smart has no duplicates', n == 1, term())
  c.input('<Esc>') closed()
  c.stop()
end)

test('light theme contrast', function()
  local p = require('etheme').palettes.light
  local function lum(hex)
    local function c(i) local v = tonumber(hex:sub(i, i + 1), 16) / 255 return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
    return 0.2126 * c(2) + 0.7152 * c(4) + 0.0722 * c(6)
  end
  local function ratio(a, b) local x, y = lum(a), lum(b) if x < y then x, y = y, x end return (x + 0.05) / (y + 0.05) end
  local low = {}
  for n, need in pairs({ fg = 10, fg_dim = 7, comment = 5, red = 6.5, orange = 6.5, yellow = 6.5, green = 6.5, teal = 6.5,
    sky = 6.5, blue = 6.5, lavender = 6.5, mauve = 6.5, pink = 6.5 }) do
    local r = ratio(p[n], p.bg)
    if r < need then low[#low + 1] = ('%s %.2f'):format(n, r) end
    if ratio(p[n], p.overlay) < 3.5 then low[#low + 1] = n .. ' on selection' end
  end
  check('readable on paper', #low == 0, low)
end)

test('grammar registry', function()
  local s = require('esitter')
  for _, lang in ipairs({ 'latex', 'typst', 'matlab', 'julia', 'kotlin', 'elixir', 'sql', 'vue', 'dockerfile' }) do
    check('registry ' .. lang, s.registry[lang] ~= nil)
  end
  check('aliases', s.aliases.tex == 'latex' and s.aliases.tf == 'terraform')
  local text, dropped = s.salvage('lua', '(identifier) @variable\n(no_such_node) @error\n"local" @keyword\n[(string) (number)] @constant ; (x\n')
  check('bad query patterns dropped', dropped == 1 and text:find('@variable') and text:find('@keyword') and text:find('@constant')
    and pcall(vim.treesitter.query.parse, 'lua', text), { text, dropped })
end)

test('server presets', function()
  local e = require('elsp')
  local bin = tmp .. '/fakebin'
  for _, n in ipairs({ 'ty', 'pyrefly', 'basedpyright-langserver', 'sextant', 'texlab' }) do
    write(bin .. '/' .. n, '#!/bin/sh\nexit 0\n') vim.uv.fs_chmod(bin .. '/' .. n, 493)
  end
  local path = vim.env.PATH
  vim.env.PATH = bin .. ':' .. path
  local function enabled(opts)
    e.setup(opts)
    local set = {}
    for _, n in ipairs(e.enabled) do set[n] = true end
    for _, n in ipairs(e.enabled) do vim.lsp.enable(n, false) end
    return set
  end
  local d = enabled({})
  check('one python checker', d.basedpyright and not d.ty and not d.pyrefly and d.sextant and d.texlab, e.enabled)
  d = enabled({ prefer = { python = 'ty' } })
  check('preference', d.ty and not d.basedpyright and not d.pyrefly, e.enabled)
  d = enabled({ servers = { pyrefly = {} } })
  check('listed wins', d.pyrefly and not d.basedpyright and not d.ty, e.enabled)
  d = enabled({ servers = { basedpyright = false } })
  check('disabled falls through', d.ty and not d.basedpyright, e.enabled)
  e.setup({ auto_detect = false, servers = { ty = { settings = { ty = { diagnosticMode = 'workspace' } } } } })
  vim.lsp.enable('ty', false)
  local c = vim.lsp.config.ty
  check('settings merged', c.settings.ty.diagnosticMode == 'workspace' and c.settings.ty.inlayHints.variableTypes == true, c.settings)
  check('private keys removed', c.group == nil and c.rank == nil)
  local lines = e.show('rust_analyzer')
  check('settings viewer', table.concat(lines, '\n'):find('clippy'))
  vim.cmd('close')
  local bad = {}
  for name, p in pairs(e.presets) do
    if type(p.cmd) ~= 'table' or type(p.filetypes) ~= 'table' or not p.root_markers or (p.group and not p.rank) then bad[#bad + 1] = name end
  end
  check('presets well formed', #bad == 0 and vim.tbl_count(e.presets) > 80, { bad, vim.tbl_count(e.presets) })
  vim.env.PATH = path
end)

test('preselect', function()
  local c = require('ecomp')
  c.setup({})
  local function entry(label, pre)
    return { word = label, user_data = { nvim = { lsp = { completion_item = { label = label, kind = 6, preselect = pre } } } } }
  end
  check('preselected first', c.compare(entry('vb', true), entry('va'), 'v'))
  check('advertised', vim.lsp.config['*'].capabilities.textDocument.completion.completionItem.preselectSupport == true)
end)

test('emarks', function()
  local m = require('emarks')
  m.setup({})
  write(tmp .. '/mk/.git/HEAD', 'ref: refs/heads/main\n')
  write(tmp .. '/mk/a.txt', '1\n2\n3\n') write(tmp .. '/mk/b.txt', 'b\n')
  vim.cmd.edit(tmp .. '/mk/a.txt') api.nvim_win_set_cursor(0, { 3, 0 }) m.add()
  vim.cmd.edit(tmp .. '/mk/b.txt') m.add() m.add()
  check('two marks, no duplicates', #m.list() == 2, m.list())
  m.jump(1)
  check('jump restores position', api.nvim_buf_get_name(0):find('a.txt') and api.nvim_win_get_cursor(0)[1] == 3)
  m.menu()
  api.nvim_buf_set_lines(0, 0, -1, false, { 'b.txt', 'a.txt' })
  vim.cmd('write') vim.cmd('close')
  check('reordered', m.list()[1].path:find('b.txt') and m.list()[2].row == 3, m.list())
end)

test('etask', function()
  local t = require('etask')
  t.setup({})
  local root = tmp .. '/tk'
  write(root .. '/Makefile', 'ok:\n\t@echo fine\nbad:\n\t@echo "src.c:3:5: broken here"; exit 2\n')
  write(root .. '/package.json', '{"scripts":{"lint":"x"}}')
  write(root .. '/pnpm-lock.yaml', '') write(root .. '/src.c', '1\n2\n3\n')
  local names = vim.tbl_map(function(x) return x.name end, t.detect(root))
  check('detects', vim.list_contains(names, 'make ok') and vim.list_contains(names, 'make bad') and vim.list_contains(names, 'pnpm run lint'), names)
  if vim.fn.executable('make') == 1 then
    local code
    t.run({ name = 'make bad', cmd = { 'make', 'bad' }, cwd = root }, function(c) code = c end)
    vim.wait(5000, function() return code ~= nil end, 20)
    local item = vim.iter(vim.fn.getqflist()):find(function(i) return i.valid == 1 end)
    check('errors in quickfix', code ~= 0 and item and item.lnum == 3 and api.nvim_buf_get_name(item.bufnr) == root .. '/src.c', { code, vim.fn.getqflist() })
    vim.cmd('cclose')
  end
end)

test('todo highlight', function()
  require('eui').setup({})
  vim.cmd('enew!')
  vim.w.epack_todo = nil
  api.nvim_exec_autocmds('WinEnter', {})
  local groups = vim.tbl_map(function(m) return m.group end, vim.fn.getmatches())
  check('markers', vim.list_contains(groups, 'EpackTodo') and vim.list_contains(groups, 'EpackFixme'), groups)
end)

test('spell picker', function()
  local p = require('epick')
  p.setup({ backend = 'builtin' })
  vim.cmd('enew!')
  vim.bo.buftype = ''
  api.nvim_buf_set_lines(0, 0, -1, false, { "say 'helo' wrold now" })
  api.nvim_win_set_cursor(0, { 1, 12 })
  p.open('spell')
  vim.wait(2000, function() return p.state() and #p.state().shown > 0 end, 20)
  local shown = vim.tbl_map(function(e) return e.item.text end, p.state().shown)
  check('suggestions listed', vim.list_contains(shown, 'world') or #shown > 3, shown)
  check('dictionary action', vim.iter(shown):any(function(t) return t:find('add "wrold"', 1, true) end), shown)
  p.close()
  local c = child_nvim('require("epick").setup({ backend = "builtin" })')
  c.lua('vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a quick brwn fox" }) vim.api.nvim_win_set_cursor(0, { 1, 9 })')
  c.input('z=') vim.wait(600) c.input('brown') c.input('<CR>') vim.wait(300)
  check('word replaced', c.lua('return vim.api.nvim_get_current_line()') == 'a quick brown fox', c.lua('return vim.api.nvim_get_current_line()'))
  check('spell option untouched', c.lua('return vim.wo.spell') == false)
  c.stop()
  vim.bo.modified = false
end)

test('register popup', function()
  local c = child_nvim('require("ekeys").setup({ delay = 20 })')
  local function line() return c.lua('return vim.api.nvim_get_current_line()') end
  c.lua([[vim.fn.setreg('a', 'from-a') vim.fn.setreg('b', 'x\ny')]])
  local list = c.lua([[return vim.tbl_map(function(e) return e.label .. '=' .. e.desc end, require('ekeys').registers())]])
  check('contents listed', vim.list_contains(list, 'a=from-a') and vim.list_contains(list, 'b=x⏎y'), list)
  c.input('i') c.input('<C-r>') c.input('a') c.input('<Esc>')
  check('insert mode', line() == 'from-a', line())
  c.input('.')
  check('dot repeats', line() == 'from-from-aa', line())
  c.lua('vim.api.nvim_set_current_line("")')
  c.input('i') c.input('<C-r>') c.input('<Esc>') c.input('z') c.input('<Esc>')
  check('cancel stays in insert', line() == 'z', line())
  c.input(':let g:r = "') c.input('<C-r>') c.input('a') c.input('"<CR>')
  check('command line', c.lua('return vim.g.r') == 'from-a', c.lua('return vim.g.r'))
  c.lua('vim.api.nvim_set_current_line("")')
  c.input('"') c.input('a') c.input('p')
  check('normal mode quote', line() == 'from-a', line())
  c.lua('vim.api.nvim_set_current_line("")')
  c.input('qq') c.input('i') c.input('<C-r>') c.input('a') c.input('<Esc>') c.input('q')
  c.lua('vim.api.nvim_set_current_line("")') c.input('@q')
  check('macro', line() == 'from-a', line())
  c.stop()
  if vim.fn.executable('sk') == 0 then return end
  local s = child_nvim('require("ekeys").setup({ delay = 20 }) require("epick").setup({ backend = "skim" }) vim.o.columns, vim.o.lines = 120, 36')
  write(tmp .. '/regs/needle.txt', 'n') write(tmp .. '/regs/other.txt', 'o')
  s.lua(('vim.fn.setreg("a", "needle") require("epick").open("files", { cwd = %q })'):format(tmp .. '/regs'))
  local function term() return s.lua([[local st = require('epack.skim').state()
    return st and table.concat(vim.api.nvim_buf_get_lines(st.buf, 0, -1, false), '\n') or '']]) end
  vim.wait(5000, function() return term():find('other.txt') ~= nil end, 20) vim.wait(200)
  s.input('<C-r>') s.input('a') vim.wait(600)
  check('register into skim', term():find('needle') and not term():find('other.txt'), term())
  s.input('<Esc>') s.stop()
end)

test('one entry point', function()
  local epack = require('epack')
  local bad = epack.check({ etre = {}, Eui = {}, popups = true })
  check('typos reported', #bad == 2 and table.concat(bad):find("did you mean 'etree'") and table.concat(bad):find("did you mean 'eui'"), bad)
  epack.setup({ epick = { backend = 'builtin' }, etask = false })
  check('status recorded', epack.result.eterm == true and epack.result.etask == false, epack.result)
  local hub = require('epack.hub')
  local keys = hub.keys()
  check('keys collected', #keys > 80 and vim.iter(keys):any(function(k) return k.desc == 'Epick: files' end), #keys)
  check('completion', vim.list_contains(hub.complete('e'), 'etree') and vim.list_contains(hub.complete('h'), 'health'))
  for _, m in ipairs(hub.modules) do
    check('hub knows ' .. m[1], vim.list_contains(epack.modules, m[1]))
  end
  check('hub lists every module', #hub.modules == #epack.modules, { #hub.modules, #epack.modules })
  for _, sub in ipairs({ 'status', 'config' }) do
    check(':Epack ' .. sub, pcall(vim.cmd, 'Epack ' .. sub))
    vim.cmd('close')
  end
  vim.opt.rtp:prepend(here)
  check(':help epack', pcall(vim.cmd, 'help epack') and vim.bo.filetype == 'help')
  vim.cmd('helpclose')
end)

test('ui2', function()
  local ui2 = require('epack.ui2')
  check('available', pcall(require, 'vim._core.ui2'))
  check('waits for a UI', ui2.setup({}) == true and ui2.active == false)
  local mod = require('vim._core.ui2')
  local real, seen = mod.enable, nil
  mod.enable = function(o) seen = o end
  local uis = api.nvim_list_uis
  api.nvim_list_uis = function() return { {} } end
  local height = vim.o.cmdheight
  ui2.setup({ targets = { emsg = 'cmd' } })
  api.nvim_list_uis, mod.enable = uis, real
  check('routes merged', seen and seen.msg.target == 'msg' and seen.msg.targets.emsg == 'cmd' and seen.msg.targets.lua_error == 'pager', seen)
  check('command line hidden', vim.o.cmdheight == 0 and ui2.active)
  vim.o.cmdheight = height
end)

test('enote', function()
  local root = tmp .. '/vault'
  write(root .. '/work/Plan.md', '---\naliases: [roadmap]\ntags: [proj/alpha, "urgent"]\n---\n# Plan\n\nSee [[Idea]] and [[Idea#Details|more]]. Also [md](../ideas/Idea.md).\n`[[not a link]]` #proj\n```\n[[nor this]] #nope\n```\n- [ ] ship due:2020-01-01\n- [x] done\n')
  write(root .. '/ideas/Idea.md', '# Idea\n\n## Details\n\nLinks back to [[roadmap]].\n')
  write(root .. '/loose.md', 'I mention the Plan here. [[Ghost]] ![[pic.png]]\n')
  write(root .. '/assets/pic.png', 'x')
  write(root .. '/templates/work.md', '# {{title}} in {{category}} on {{date}}\n{{cursor}}\n')
  local e = require('enote')
  e.setup({ vaults = { root } })
  local v = e.vaults[1]
  local plan, idea = v.path .. '/work/Plan.md', v.path .. '/ideas/Idea.md'
  v:refresh(true)
  check('templates not indexed', #v:list() == 3)
  local n = v:get(plan)
  check('links parsed, code skipped', #n.links == 3, n.links)
  local tags = v:tags()
  check('tags', tags['proj/alpha'] and tags.urgent and tags.proj and not tags.nope, vim.tbl_keys(tags))
  check('backlinks', #v:backlinks(idea) == 3 and #v:backlinks(plan) == 1, v:backlinks(idea))
  check('broken', #v:broken() == 1 and v:broken()[1].link.target == 'Ghost', v:broken())
  check('mentions', #v:mentions(plan) == 1, v:mentions(plan))
  check('categories', v:categories().work == 1 and v:categories().ideas == 1, v:categories())

  vim.cmd.edit(plan)
  local buf = api.nvim_get_current_buf()
  check('attaches', vim.wait(3000, function() return #vim.lsp.get_clients({ bufnr = buf, name = 'enote' }) == 1 end))
  check('follow key is ours', vim.fn.maparg('<CR>', 'n', false, true).desc == 'Enote: follow link / toggle task')
  local function request(method, row, col, extra)
    local c = vim.lsp.get_clients({ bufnr = buf, name = 'enote' })[1]
    local params = vim.tbl_extend('force', { textDocument = { uri = vim.uri.from_fname(plan) },
      position = { line = row, character = col } }, extra or {})
    return c:request_sync(method, params, 2000, buf).result
  end
  check('definition with anchor', request('textDocument/definition', 6, 20).range.start.line == 2)
  check('references', #request('textDocument/references', 6, 7) == 3)
  check('outline', request('textDocument/documentSymbol', 0, 0)[1].name == 'Plan')
  check('hover', request('textDocument/hover', 6, 7).contents.value:find('Details'))

  api.nvim_win_set_cursor(0, { 7, 7 })
  e.follow()
  check('follow opens', api.nvim_buf_get_name(0) == idea)
  e.backlinks()
  vim.wait(200)
  local side = require('enote.ui').side
  local text = table.concat(api.nvim_buf_get_lines(side.buf, 0, -1, false), '\n')
  check('sidebar', text:find('Backlinks %(3%)') and text:find('work/Plan'), text)
  e.backlinks()

  -- rename keeps every link working, including aliases and markdown paths
  vim.cmd.edit(idea)
  e.rename('Spark')
  local s = read(plan)
  check('rename rewrites links', s:find('[[Spark]] and [[Spark#Details|more]]', 1, true) and s:find('(../ideas/Spark.md)', 1, true)
    and s:find('`[[not a link]]`', 1, true), s)
  check('alias link untouched', read(v.path .. '/ideas/Spark.md'):find('[[roadmap]]', 1, true))
  vim.cmd.edit(plan)
  e.move('archive/2026')
  local moved = v.path .. '/archive/2026/Plan.md'
  check('move between categories', read(moved) and not read(plan))
  check('own relative link fixed', read(moved):find('(../../ideas/Spark.md)', 1, true), read(moved))
  check('nothing broken after moves', #v:broken() == 1, v:broken())

  -- a category renamed in the explorer carries its links along
  vim.cmd.edit(moved)
  vim.wait(500)
  check('etree rename', require('etree')._rename(v.path .. '/ideas', v.path .. '/seeds'))
  vim.wait(500)
  check('etree updates links', read(moved):find('(../../seeds/Spark.md)', 1, true), read(moved))

  require('enote.edit').rename_tag(v, 'proj', 'project')
  check('tag rename', read(moved):find('tags: [project/alpha, "urgent"]', 1, true) and read(moved):find('#project', 1, true), read(moved))

  e.new('work/Fresh')
  check('category template', api.nvim_get_current_line() == '' and read(v.path .. '/work/Fresh.md'):find('# Fresh in work on %d%d%d%d'))
  e.daily('2027-03-05')
  check('daily', read(v.path .. '/daily/2027-03-05.md'):find('[[2027-03-04]] · [[2027-03-06]]', 1, true))
  e.capture('remember this')
  check('capture', read(v.path .. '/daily/' .. os.date('%Y-%m-%d') .. '.md'):find('remember this', 1, true))
  e.tasks()
  check('tasks, overdue first', vim.fn.getqflist()[1].text:find('^OVERDUE ship'), vim.fn.getqflist())
  vim.cmd('cclose')
  check('stays inside vault', require('enote.edit').clean('../../etc/x') == nil)
  vim.cmd.edit(v.path .. '/work/Fresh.md')
  api.nvim_buf_set_lines(0, -1, -1, false, { 'keep {{date}}' })
  local last = api.nvim_buf_line_count(0)
  e.extract(last, last, 'Piece')
  check('extract', api.nvim_buf_get_lines(0, -2, -1, false)[1] == '[[Piece]]' and read(v.path .. '/work/Piece.md'):find('{{date}}', 1, true))
  vim.cmd('silent write')
  write(tmp .. '/outside.md', '# no\n')
  vim.cmd.edit(tmp .. '/outside.md')
  vim.wait(200)
  check('ignores other files', not vim.b.enote and #vim.lsp.get_clients({ bufnr = 0, name = 'enote' }) == 0)
end)

test('enote typing', function()
  local root = tmp .. '/vault2'
  write(root .. '/ideas/Big Idea.md', '# Big Idea\n## Why\n#garden\n')
  write(root .. '/home.md', '\n')
  local c = child_nvim(('vim.cmd("filetype plugin on") require("epack").setup({ edash = false, ui2 = false, enote = { vaults = { %q } } })'):format(root))
  c.lua(('vim.cmd("edit %s/home.md")'):format(root))
  vim.wait(800)
  local function line() return c.lua('return vim.api.nvim_get_current_line()') end
  local function reset() c.input('<Esc>') c.lua('vim.api.nvim_set_current_line("")') vim.wait(100) end
  c.input('i[[') vim.wait(700) c.input('Big') vim.wait(700) c.input('<Tab>') vim.wait(200) c.input('<CR>') vim.wait(300)
  check('completes a note name', line() == '[[Big Idea]]', line())
  reset()
  c.input('i[[Big Idea#') vim.wait(700) c.input('Wh') vim.wait(700) c.input('<Tab>') vim.wait(200) c.input('<CR>') vim.wait(300)
  check('completes a heading', line() == '[[Big Idea#Why]]', line())
  reset()
  c.input('isee #gar') vim.wait(900) c.input('<Tab>') vim.wait(200) c.input('<CR>') vim.wait(300)
  check('completes a tag', line() == 'see #garden', line())
  reset()
  c.lua('vim.api.nvim_set_current_line("[[New Thing]]") vim.api.nvim_win_set_cursor(0, {1, 3})')
  c.input('<CR>') vim.wait(500)
  check('enter creates a missing note', read(root .. '/New Thing.md'), c.lua('return vim.api.nvim_buf_get_name(0)'))
  local dep = c.lua('vim.cmd("checkhealth vim.deprecated") vim.wait(6000, function() return vim.api.nvim_buf_line_count(0) > 3 end) return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\\n")')
  check('no deprecated calls', dep:find('No deprecated functions', 1, true), dep)
end)

test('etree trash', function()
  local t = require('etree')
  write(tmp .. '/trash/keep/a.txt', 'A')
  t.setup({ trash = true })
  t.open(tmp .. '/trash')
  api.nvim_set_current_win(t._state.win)
  api.nvim_win_set_cursor(0, { 2, 0 })
  local confirm = vim.fn.confirm
  vim.fn.confirm = function() return 1 end
  vim.cmd('normal d')
  check('moved to trash', not vim.uv.fs_stat(tmp .. '/trash/keep') and #t._trashed == 1)
  vim.cmd('normal u')
  check('u restores', read(tmp .. '/trash/keep/a.txt') == 'A' and #t._trashed == 0)
  t.setup({})
  api.nvim_win_set_cursor(0, { 2, 0 })
  vim.cmd('normal d')
  check('default stays permanent', not vim.uv.fs_stat(tmp .. '/trash/keep') and #t._trashed == 0)
  vim.fn.confirm = confirm
  t.close()
end)

test('eformat changed lines', function()
  local dir = tmp .. '/fmt'
  write(dir .. '/f.up', 'one ;\ntwo\nthree\n')
  sh({ 'git', 'init', '-q' }, dir) sh({ 'git', 'add', '-A' }, dir)
  sh({ 'git', '-c', 'user.email=a@b', '-c', 'user.name=a', 'commit', '-qm', 'x' }, dir)
  local f = require('eformat')
  f.setup({ format_on_save = false, formatters = { up = { cmd = { 'sed', 's/ *;$//' } } }, by_ft = { up = { 'up' } } })
  vim.cmd.edit(dir .. '/f.up')
  vim.bo.filetype = 'up'
  api.nvim_buf_set_lines(0, 2, 3, false, { 'changed ;' })
  f.format(0, { changed = true })
  check('only the changed line', vim.deep_equal(api.nvim_buf_get_lines(0, 0, -1, false), { 'one ;', 'two', 'changed' }), api.nvim_buf_get_lines(0, 0, -1, false))
  f.format()
  check('default formats all', api.nvim_buf_get_lines(0, 0, 1, false)[1] == 'one')
  vim.bo.modified = false
end)

test('etask watch', function()
  local dir = tmp .. '/watch'
  write(dir .. '/f.txt', 'a')
  local t = require('etask')
  t.watch({ name = 'count', cmd = { 'sh', '-c', 'echo x >> runs' }, cwd = dir })
  vim.cmd.edit(dir .. '/f.txt')
  vim.cmd('silent write')
  check('runs on save', vim.wait(4000, function() return read(dir .. '/runs') == 'x\n' end))
  vim.wait(300)
  t.watch()
  vim.cmd('silent write')
  vim.wait(600)
  check('stops watching', read(dir .. '/runs') == 'x\n')
end)

test('egit worktrees and emarks per branch', function()
  local dir = tmp .. '/wt'
  write(dir .. '/a.txt', 'a\n')
  sh({ 'git', 'init', '-q', '-b', 'main' }, dir) sh({ 'git', 'add', '-A' }, dir)
  sh({ 'git', '-c', 'user.email=a@b', '-c', 'user.name=a', 'commit', '-qm', 'x' }, dir)
  local g = require('egit')
  local path = g.worktree_add(dir, 'feature/x')
  check('worktree added', path and read(path .. '/a.txt') == 'a\n' and #g.worktree_list(dir) == 2, g.worktree_list(dir))
  vim.cmd.edit(dir .. '/a.txt')
  g.worktree_switch(dir, path)
  check('switch opens the same file', api.nvim_buf_get_name(0) == path .. '/a.txt', api.nvim_buf_get_name(0))
  vim.cmd.tcd(tmp)
  local m = require('emarks')
  vim.cmd.edit(dir .. '/a.txt')
  m.add()
  m.setup({ per_branch = true })
  check('branch inherits shared marks', #m.list() == 1)
  sh({ 'git', 'checkout', '-qb', 'other' }, dir)
  write(dir .. '/b.txt', 'b')
  vim.cmd.edit(dir .. '/b.txt')
  m.add()
  check('branch has its own', #m.list() == 2)
  sh({ 'git', 'checkout', '-q', 'main' }, dir)
  check('other branch unaffected', #m.list() == 1)
  m.setup({ per_branch = false })
end)

test('eterm restore', function()
  local t = require('eterm')
  t.close_all()
  t.new({ name = 'keepme' })
  t.new({ name = 'cmd', cmd = { 'sleep', '30' } })
  t.hide()
  t.save_layout()
  t.close_all()
  check('restores shells only', t.restore_layout() == 1 and #t._state.terms == 1 and t._state.terms[1].name == 'keepme')
  check('stays hidden', not (t._state.win and api.nvim_win_is_valid(t._state.win)))
  t.close_all()
end)

test('multicursor and status', function()
  local c = child_nvim('require("epack").setup({ edash = false, ui2 = false })')
  c.lua('vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo bar foo", "foobar foo" }) vim.api.nvim_win_set_cursor(0, {1, 9})')
  c.input(' cw') vim.wait(400)
  check('cursor count in statusline', c.lua('return require("eui").statusline()'):find('3 cursors'), c.lua('return require("eui").statusline()'))
  c.input('ciwbaz<Esc>') vim.wait(600)
  local got = c.lua('return vim.api.nvim_buf_get_lines(0, 0, -1, false)')
  check('edit reaches every cursor', vim.deep_equal(got, { 'baz bar baz', 'foobar baz' }), got)
end)

test('ebug inline option and elsp status', function()
  local root = tmp .. '/status'
  write(root .. '/n.md', '# n\n')
  local e = require('enote')
  e.setup({ vaults = { root } })
  vim.cmd.edit(e.vaults[1].path .. '/n.md')
  local buf = api.nvim_get_current_buf()
  check('server up', vim.wait(3000, function() return #vim.lsp.get_clients({ bufnr = buf, name = 'enote' }) == 1 end))
  require('elsp').status()
  local text = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  check('status lists server', text:find('enote') and not text:find('ecomp'), text)
  local old = vim.lsp.get_clients({ bufnr = buf, name = 'enote' })[1].id
  for i, l in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    if l:find('^enote') and l:find('status') then api.nvim_win_set_cursor(0, { i, 0 }) end
  end
  vim.cmd('normal r')
  check('restart from status', vim.wait(3000, function()
    local now = vim.lsp.get_clients({ bufnr = buf, name = 'enote' })[1]
    return now ~= nil and now.id ~= old
  end))
end)

test('enote graph and paste', function()
  local root = tmp .. '/graph'
  write(root .. '/a.md', '[[b]]\n')
  write(root .. '/cat/b.md', '[[c]]\n')
  write(root .. '/c.md', '[[d]]\n')
  write(root .. '/d.md', '</script>\n')
  local e = require('enote')
  e.setup({ vaults = { root } })
  local v = e.vaults[1]
  local x = require('enote.extra')
  local g = x.graph(v)
  check('full graph', #g.nodes == 4 and #g.links == 3)
  check('local graph', #x.graph(v, v.path .. '/a.md', 2).nodes == 3)
  g.nodes[1].name = '</script>'
  local html = x.html(g)
  check('names cannot break out', select(2, html:gsub('</script>', '')) == 1)
  local bin = tmp .. '/bin'
  write(bin .. '/png', '\137PNG\r\n\26\n\0data')
  write(bin .. '/xclip', '#!/bin/sh\ncat ' .. bin .. '/png\n')
  vim.fn.setfperm(bin .. '/xclip', 'rwxr-xr-x')
  local path, wayland = vim.env.PATH, vim.env.WAYLAND_DISPLAY
  vim.env.PATH, vim.env.WAYLAND_DISPLAY = bin .. ':' .. path, nil
  vim.cmd.edit(v.path .. '/a.md')
  api.nvim_win_set_cursor(0, { 1, 4 })
  local first, second = e.paste('shot'), e.paste('shot')
  vim.env.PATH, vim.env.WAYLAND_DISPLAY = path, wayland
  check('image saved, never overwritten', first and second and first ~= second and read(first) == read(bin .. '/png'), { first, second })
  check('image embedded', api.nvim_get_current_line():find('![[shot.png]]', 1, true), api.nvim_get_current_line())
  vim.bo.modified = false
end)

test('autopairs typed', function()
  local c = child_nvim('vim.cmd("filetype plugin indent on") vim.o.expandtab = true vim.o.shiftwidth = 2 require("epack").setup({ edash = false, ui2 = false, ecomp = { auto = false, ghost_text = false } })')
  local function typed(ft, keys, start)
    c.input('<Esc>')
    c.lua(('vim.cmd("enew!") vim.bo.filetype = %q vim.bo.expandtab = true vim.bo.shiftwidth = 2 vim.api.nvim_buf_set_lines(0, 0, -1, false, %s)'):format(ft, vim.inspect(start or { '' }, { newline = ' ', indent = '' })))
    c.input('A' .. keys)
    vim.wait(250)
    return c.lua('return vim.api.nvim_buf_get_lines(0, 0, -1, false)')
  end
  local function is(name, ft, keys, want, start)
    local got = typed(ft, keys, start)
    check(name, vim.deep_equal(got, want), got)
  end
  is('quotes and brackets', 'lua', 'x = f("a", {[1] = \'b\'})', { 'x = f("a", {[1] = \'b\'})' })
  is('bracket inside a string is ignored', 'lua', '<Home>(', { '() .. ")"' }, { ' .. ")"' })
  is('python rb prefix', 'python', 'a = rb"x', { 'a = rb"x"' })
  is('python single triple', 'python', "d = '''x", { "d = '''x'''" })
  is('generic', 'rust', 'let v: Vec<lt>u8> = x', { 'let v: Vec<u8> = x' })
  is('less than is not a pair', 'rust', 'if a <lt> b', { 'if a < b' })
  is('arrow inside generic', 'rust', 'Box<lt>dyn Fn() -> u8>', { 'Box<dyn Fn() -> u8>' })
  is('block comment', 'c', '/* hi', { '/* hi */' })
  is('html comment', 'markdown', '<lt>!-- hi', { '<!-- hi -->' })
  is('tex math', 'tex', '$x$ y', { '$x$ y' })
  is('lua if', 'lua', 'if x then<CR>y()', { 'if x then', '  y()', 'end' })
  is('lua callback', 'lua', 'on(function()<CR>y()', { 'on(function()', '  y()', 'end)' })
  is('elseif adds nothing', 'lua', '<CR>y()', { '  elseif b then', '    y()' }, { '  elseif b then' })
  is('existing end is respected', 'lua', '<CR>y()', { 'if x then', '  y()', 'end' }, { 'if x then', 'end' }) 
  is('shell loop', 'sh', 'for i in 1; do<CR>echo', { 'for i in 1; do', '  echo', 'done' })
  is('markdown fence', 'markdown', '```lua<CR>x = 1', { '```lua', 'x = 1', '```' })
  is('enter between brackets in markdown', 'markdown', 'x {<CR>y', { 'x {', 'y', '}' })
  is('tab out', 'lua', 'f(a<Tab>.b', { 'f(a).b' })
end)

test('completion improvements', function()
  local e = require('ecomp')
  e.setup({})
  local dir = tmp .. '/comp'
  write(dir .. '/sub/x', '') write(dir .. '/.secret', '') write(dir .. '/plain', '')
  vim.cmd.edit(dir .. '/f.txt')
  api.nvim_buf_set_lines(0, 0, -1, false, { 'valueFar', '', '', 'valueNear', 'val', './', './.' })
  local function items(row, col)
    return vim.tbl_map(function(i) return i.label end, e._items({ textDocument = { uri = vim.uri.from_fname(api.nvim_buf_get_name(0)) }, position = { line = row, character = col } }))
  end
  local words = items(4, 3)
  local near, far
  for i, w in ipairs(words) do if w == 'valueNear' then near = i elseif w == 'valueFar' then far = i end end
  check('near words first', near and far and near < far, words)
  local shown, hidden = items(5, 2), items(6, 3)
  check('folders get a slash, dot files wait', vim.tbl_contains(shown, 'sub/') and not vim.tbl_contains(shown, '.secret'), shown)
  check('dot files after a dot', vim.tbl_contains(hidden, '.secret'), hidden)
  vim.bo.modified = false
end)

test('picker improvements', function()
  local p = require('epick')
  local function names(query, list)
    return vim.tbl_map(function(x) return x.item.text end, p.rank(list, query))
  end
  local items = { { text = 'src/Main.lua' }, { text = 'src/main.go' }, { text = 'test/run.rb' }, { text = 'README.md' } }
  check('smart case', vim.deep_equal(names('Main', items), { 'src/Main.lua' }), names('Main', items))
  check('lower case matches both', #names('main', items) == 2)
  check('alternatives', #names('.go$|.rb$', items) == 2, names('.go$|.rb$', items))
  check('alternatives with another term', vim.deep_equal(names('src .go$|.rb$', items), { 'src/main.go' }))
  local state = { items = items }
  p.narrow(state, 's')
  check('narrowing equals a full search', #p.narrow(state, 'src') == #p.rank(items, 'src'))
  check('deleting widens again', #p.narrow(state, 's') == #p.rank(items, 's'))
  items[#items + 1] = { text = 'src/new.lua' }
  check('new items are not missed', #p.narrow(state, 's') == #p.rank(items, 's'))
end)

print(('\n%d passed, %d failed'):format(passes, #fails))
for _, f in ipairs(fails) do print('FAIL ' .. f) end
vim.cmd(#fails == 0 and 'qa!' or 'cq')
