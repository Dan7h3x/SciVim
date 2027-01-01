-- Epick: smart fuzzy picker with preview, frecency ranking and prefix modes.
local U = require('epack.util')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}
local ns = api.nvim_create_namespace('epick')

local defaults = {
  backend = 'auto',             -- 'auto' | 'skim' | 'builtin'
  skim = { bin = 'sk', typos = false, header = nil, args = {} },
  image = { backend = 'auto' }, -- 'auto' | 'kitty' | 'ueberzug' | false
  preview = true,
  layout = 'auto',              -- 'auto' | 'side' | 'stack' | 'full'
  hidden = true,                -- include dotfiles
  history = 50,                 -- remembered queries per picker
  max_results = 200,
  ignore = U.ignore,            -- never listed or searched
  ui_select = true,             -- use the picker for vim.ui.select
  keys = {
    smart = '<leader><leader>',
    files = '<leader>ff',
    grep = '<leader>fg',
    word = '<leader>fw',
    buffers = '<leader>fb',
    recent = '<leader>fr',
    symbols = '<leader>fs',
    workspace_symbols = '<leader>fS',
    diagnostics = '<leader>fd',
    help = '<leader>fh',
    keymaps = '<leader>fk',
    commands = '<leader>fc',
    todo = '<leader>ft',
    lines = '<leader>fl',
    git_status = '<leader>fG',
    pickers = '<leader>fp',
    resume = '<leader>f.',
    spell = 'z=',
  },
}
local cfg = defaults

local function notify(msg, level) U.notify(msg, level, 'Epick') end

-- frecency ---------------------------------------------------------------------
local frecency
local function data_file() return fs.joinpath(vim.fn.stdpath('data'), 'epick.json') end

local function load_frecency()
  if frecency then return frecency end
  frecency = {}
  local fd = io.open(data_file())
  if fd then
    local ok, data = pcall(vim.json.decode, fd:read('*a'))
    fd:close()
    if ok and type(data) == 'table' then frecency = data end
  end
  return frecency
end

function M.visit(path)
  local f = load_frecency()
  local e = f[path] or { n = 0 }
  e.n, e.t = e.n + 1, os.time()
  f[path] = e
end

local function save_frecency()
  if not frecency then return end
  local list = {}
  for path, e in pairs(frecency) do
    if uv.fs_stat(path) then list[#list + 1] = { path, e } end
  end
  table.sort(list, function(a, b) return a[2].t > b[2].t end)
  local out = vim.empty_dict()
  for i = 1, math.min(#list, 1000) do out[list[i][1]] = list[i][2] end
  vim.fn.mkdir(vim.fn.stdpath('data'), 'p')
  local fd = io.open(data_file(), 'w')
  if fd then
    fd:write(vim.json.encode(out))
    fd:close()
  end
end

--- Visit count weighted by how long ago the last visit was.
function M.frecency(path)
  local e = load_frecency()[path]
  if not e then return 0 end
  local age = os.time() - e.t
  local weight = age < 3600 and 4 or age < 86400 and 2 or age < 604800 and 1 or 0.5
  return math.min(e.n, 20) * weight
end

-- items --------------------------------------------------------------------
local function file_item(path, cwd, extra)
  local rel = vim.startswith(path, cwd .. '/') and path:sub(#cwd + 2) or vim.fn.fnamemodify(path, ':~')
  local icon, hl = U.icon(fs.basename(path), 'file')
  return vim.tbl_extend('force', { text = rel, file = path, icon = icon, icon_hl = hl }, extra or {})
end

--- Command that prints the files under ctx.cwd: fd, else ripgrep, else git.
function M.file_command(ctx)
  local fd = vim.fn.executable('fd') == 1 and 'fd' or vim.fn.executable('fdfind') == 1 and 'fdfind'
  if fd then
    local cmd = { fd, '--type', 'f', '--type', 'l', '--color', 'never', '--strip-cwd-prefix' }
    if ctx.hidden then cmd[#cmd + 1] = '--hidden' end
    if ctx.ignored then cmd[#cmd + 1] = '--no-ignore' end
    for _, d in ipairs(cfg.ignore) do vim.list_extend(cmd, { '--exclude', d }) end
    return cmd
  end
  if vim.fn.executable('rg') == 1 then
    local cmd = { 'rg', '--files', '--color', 'never' }
    if ctx.hidden then cmd[#cmd + 1] = '--hidden' end
    if ctx.ignored then cmd[#cmd + 1] = '--no-ignore' end
    for _, d in ipairs(cfg.ignore) do vim.list_extend(cmd, { '-g', '!' .. d }) end
    return cmd
  end
  if not ctx.ignored and vim.fn.executable('git') == 1 and fs.root(ctx.cwd, '.git') then
    return { 'git', '-c', 'core.quotepath=false', 'ls-files', '-co', '--exclude-standard' }
  end
end

--- Is the path inside one of the ignored directories (looking below cwd only)?
local function ignored(path, cwd)
  local rel = vim.startswith(path, cwd .. '/') and path:sub(#cwd + 2) or path
  local set = {}
  for _, d in ipairs(cfg.ignore) do set[d] = true end
  for part in rel:gmatch('([^/]+)/') do
    if set[part] then return true end
  end
  return false
end

local function list_files(ctx, done)
  local cwd = ctx.cwd
  local function finish(out)
    local items = {}
    for rel in out:gmatch('[^\n]+') do items[#items + 1] = file_item(fs.normalize(fs.joinpath(cwd, rel)), cwd) end
    done(items)
  end
  local function walk()
    local out = {}
    for name, type in fs.dir(cwd, { depth = 8, skip = function(d) return not vim.list_contains(cfg.ignore, fs.basename(d)) end }) do
      if type == 'file' and (ctx.hidden or not ('/' .. name):find('/%.')) then out[#out + 1] = name end
      if #out >= 30000 then break end
    end
    finish(table.concat(out, '\n'))
  end
  local cmd = M.file_command(ctx)
  if not cmd then return walk() end
  local started = pcall(vim.system, cmd, { cwd = cwd, text = true }, function(res)
    vim.schedule(function()
      if res.code > 1 then return walk() end
      local out = res.stdout or ''
      if not ctx.hidden and cmd[1] == 'git' then
        out = table.concat(vim.tbl_filter(function(l) return not ('/' .. l):find('/%.') end, vim.split(out, '\n')), '\n')
      end
      finish(out)
    end)
  end)
  if not started then walk() end
end

local function buffer_items(cwd)
  local infos = vim.fn.getbufinfo({ buflisted = 1 })
  table.sort(infos, function(a, b) return a.lastused > b.lastused end)
  local items = {}
  for _, b in ipairs(infos) do
    local flag = b.changed == 1 and ' ●' or ''
    if b.name ~= '' then
      items[#items + 1] = file_item(fs.normalize(b.name), cwd, { buf = b.bufnr, lnum = b.lnum, note = 'buffer' .. flag })
    else
      items[#items + 1] = { text = '[No Name] ' .. b.bufnr, buf = b.bufnr, note = 'buffer' .. flag }
    end
  end
  return items
end

local function recent_items(cwd)
  local items, seen = {}, {}
  for _, f in ipairs(vim.v.oldfiles) do
    local path = fs.normalize(f)
    local st = not seen[path] and not path:match('^%a+://') and uv.fs_stat(path)
    if st and st.type == 'file' and not ignored(path, cwd) then
      seen[path] = true
      items[#items + 1] = file_item(path, cwd, { note = 'recent' })
    end
    if #items >= 200 then break end
  end
  return items
end

local function parse_status(top, out)
  local set = {}
  local parts, i = vim.split(out, '\0', { plain = true }), 1
  while i <= #parts do
    local p = parts[i]
    if #p > 3 then
      set[fs.joinpath(top, p:sub(4))] = vim.trim(p:sub(1, 2))
      if p:sub(1, 2):find('[RC]') then i = i + 1 end
    end
    i = i + 1
  end
  return set
end

local status_args = { 'git', 'status', '--porcelain', '-z', '--untracked-files=all' }

local function changed_files(cwd)
  local ok, top = U.run({ 'git', 'rev-parse', '--show-toplevel' }, { cwd = cwd, timeout = 1000 })
  if not ok then return {} end
  top = vim.trim(top)
  local good, out = U.run(status_args, { cwd = top, timeout = 2000 })
  return good and parse_status(top, out) or {}
end

--- The same without blocking.
local function changed_files_async(cwd, done)
  local function run(cmd, dir, cb)
    if not pcall(vim.system, cmd, { cwd = dir, text = true, timeout = 3000 }, vim.schedule_wrap(cb)) then done({}) end
  end
  run({ 'git', 'rev-parse', '--show-toplevel' }, cwd, function(res)
    if res.code ~= 0 then return done({}) end
    local top = vim.trim(res.stdout)
    run(status_args, top, function(st) done(st.code == 0 and parse_status(top, st.stdout) or {}) end)
  end)
end

--- A directory that certainly exists: the given one, else the working directory.
function M.resolve_dir(path)
  local cwd = uv.cwd() -- nil when the directory was deleted
  if not cwd or not uv.fs_stat(cwd) then cwd = uv.os_homedir() or '/' end
  if type(path) ~= 'string' or vim.trim(path) == '' then return fs.normalize(cwd) end
  local ok, full = pcall(function() return fs.normalize(vim.fn.fnamemodify(vim.fn.expand(path), ':p')) end)
  if ok and full ~= '' then
    if #full > 1 then full = full:gsub('/$', '') end
    local st = uv.fs_stat(full)
    if st and st.type == 'directory' then return full end
    if st then return fs.dirname(full) end
  end
  notify('no such directory: ' .. path .. ' (using ' .. vim.fn.fnamemodify(cwd, ':~') .. ')', 3)
  return fs.normalize(cwd)
end

-- sources ----------------------------------------------------------------------
--- A source: { title, get(ctx, done) or live(ctx, query, done), confirm(item, how, ctx), format = 'file' }
M.sources = {}

M.sources.files = { title = 'Files', get = function(ctx, done) list_files(ctx, done) end }
M.sources.buffers = { title = 'Buffers', get = function(ctx, done) done(buffer_items(ctx.cwd)) end }
M.sources.recent = { title = 'Recent files', get = function(ctx, done) done(recent_items(ctx.cwd)) end }

M.sources.smart = {
  title = 'Smart  > @ # ? :',
  smart = true,
  get = function(ctx, done)
    local current = ctx.file
    local first = vim.list_extend(buffer_items(ctx.cwd), recent_items(ctx.cwd))
    changed_files_async(ctx.cwd, function(changed)
      list_files(ctx, function(files)
        local items, seen = {}, {}
        local here = current ~= '' and fs.dirname(current) or ctx.cwd
        for _, it in ipairs(vim.list_extend(first, files)) do
          local key = it.file or it.text
          if not seen[key] and it.file ~= current then
            seen[key] = true
            local boost = 0
            if it.file then
              boost = M.frecency(it.file) * 3 + (it.buf and 30 or 0) + (changed[it.file] and 25 or 0)
                  + (fs.dirname(it.file) == here and 10 or 0)
                  + (vim.startswith(it.file, ctx.cwd .. '/') and 15 or -15)
              if changed[it.file] then it.note = (it.note and it.note .. ' ' or '') .. 'git ' .. changed[it.file] end
            end
            it.boost = boost
            items[#items + 1] = it
          end
        end
        done(items)
      end)
    end)
  end
}

--- "pattern -- *.lua !test/*" searches only matching paths.
local function grep_command(query, ctx)
  local pattern, globs = query:match('^(.-)%s+%-%-%s+(.+)$')
  pattern = pattern or query
  if vim.fn.executable('rg') == 1 then
    local cmd = { 'rg', '--vimgrep', '--smart-case', '--color', 'never', '--max-columns', '300' }
    if ctx.hidden then cmd[#cmd + 1] = '--hidden' end
    if ctx.ignored then cmd[#cmd + 1] = '--no-ignore' end
    for _, g in ipairs(vim.split(globs or '', '%s+', { trimempty = true })) do vim.list_extend(cmd, { '-g', g }) end
    for _, d in ipairs(cfg.ignore) do vim.list_extend(cmd, { '-g', '!' .. d }) end
    return vim.list_extend(cmd, { '--', pattern }), pattern
  end
  local cmd = { 'grep', '-rnIi', '--exclude-dir=.git', '--exclude-dir=node_modules' }
  for _, g in ipairs(vim.split(globs or '', '%s+', { trimempty = true })) do cmd[#cmd + 1] = '--include=' .. g end
  return vim.list_extend(cmd, { '--', pattern, '.' }), pattern
end

local function grep_items(out, cwd)
  local items = {}
  for line in out:gmatch('[^\n]+') do
    local file, lnum, col, text = line:match('^(.-):(%d+):(%d+):(.*)$')
    if not file then file, lnum, text = line:match('^(.-):(%d+):(.*)$') end
    if file then
      file = fs.normalize(fs.joinpath(cwd, (file:gsub('^%./', ''))))
      local item = file_item(file, cwd, { lnum = tonumber(lnum), col = tonumber(col) or 1 })
      item.text = ('%s:%s  %s'):format(item.text, lnum, vim.trim(text))
      items[#items + 1] = item
    end
    if #items >= 2000 then break end
  end
  return items
end

M.sources.grep = {
  title = 'Grep',
  live = function(ctx, query, done)
    if #query < 2 then return done({}) end
    local cmd, pattern = grep_command(query, ctx)
    ctx.pattern = pattern
    return vim.system(cmd, { cwd = ctx.cwd, text = true }, function(res)
      vim.schedule(function() done(grep_items(res.stdout or '', ctx.cwd)) end)
    end)
  end
}

M.sources.todo = {
  title = 'TODO comments',
  get = function(ctx, done)
    local pattern = '(TODO|FIXME|HACK|XXX|BUG)([(:]|\\b)'
    local cmd = vim.fn.executable('rg') == 1 and
        { 'rg', '--vimgrep', '--case-sensitive', '--hidden', '-g', '!.git', '--', pattern }
        or { 'grep', '-rnIE', '--exclude-dir=.git', '(TODO|FIXME|HACK|XXX|BUG)', '.' }
    vim.system(cmd, { cwd = ctx.cwd, text = true }, function(res)
      vim.schedule(function() done(grep_items(res.stdout or '', ctx.cwd)) end)
    end)
  end
}

M.sources.lines = {
  title = 'Lines',
  get = function(ctx, done)
    local items = {}
    for i, l in ipairs(api.nvim_buf_get_lines(ctx.buf, 0, -1, false)) do
      if l:match('%S') then items[#items + 1] = { text = ('%4d  %s'):format(i, l), buf = ctx.buf, lnum = i } end
    end
    done(items)
  end
}

local kinds = vim.lsp.protocol.SymbolKind
local function symbol_item(name, kind, depth, ctx, file, lnum, col)
  return {
    text = string.rep('  ', depth) .. name,
    note = kind,
    file = file,
    buf = not file and ctx.buf or nil,
    lnum = lnum,
    col = col
  }
end

M.sources.symbols = {
  title = 'Symbols',
  get = function(ctx, done)
    local client = vim.lsp.get_clients({ bufnr = ctx.buf, method = 'textDocument/documentSymbol' })[1]
    local function from_treesitter()
      local ok, esitter = pcall(require, 'esitter')
      local items = {}
      if ok then
        for _, kind in ipairs({ 'function', 'class' }) do
          for _, n in ipairs(esitter.nodes(kind, ctx.buf)) do
            local r, c = n:start()
            local line = api.nvim_buf_get_lines(ctx.buf, r, r + 1, false)[1] or ''
            items[#items + 1] = symbol_item(vim.trim(line), kind, 0, ctx, nil, r + 1, c + 1)
          end
        end
      end
      table.sort(items, function(a, b) return a.lnum < b.lnum end)
      done(items)
    end
    if not client then return from_treesitter() end
    local params = { textDocument = vim.lsp.util.make_text_document_params(ctx.buf) }
    client:request('textDocument/documentSymbol', params, function(err, result)
      if err or not result then return from_treesitter() end
      local items = {}
      local function add(list, depth)
        for _, s in ipairs(list) do
          local range = s.selectionRange or (s.location and s.location.range)
          items[#items + 1] = symbol_item(s.name, kinds[s.kind] or '', depth, ctx, nil,
            range.start.line + 1, range.start.character + 1)
          if s.children then add(s.children, depth + 1) end
        end
      end
      add(result, 0)
      done(items)
    end, ctx.buf)
  end
}

M.sources.workspace_symbols = {
  title = 'Workspace symbols',
  live = function(ctx, query, done)
    local client = vim.lsp.get_clients({ bufnr = ctx.buf, method = 'workspace/symbol' })[1]
    if not client then return done({}) end
    local _, id = client:request('workspace/symbol', { query = query }, function(_, result)
      local items = {}
      for _, s in ipairs(result or {}) do
        local loc = s.location
        local file = vim.uri.to_fname(loc.uri)
        local range = loc.range or { start = { line = 0, character = 0 } }
        items[#items + 1] = symbol_item(s.name, (kinds[s.kind] or '') .. '  ' .. vim.fn.fnamemodify(file, ':.'), 0, ctx,
          file, range.start.line + 1, range.start.character + 1)
      end
      done(items)
    end, ctx.buf)
    return { kill = function() if id then client:cancel_request(id) end end }
  end
}

M.sources.diagnostics = {
  title = 'Diagnostics',
  get = function(_, done)
    local list = vim.diagnostic.get(nil)
    table.sort(list, function(a, b) return a.severity < b.severity end)
    done(vim.tbl_map(function(d)
      local name = api.nvim_buf_get_name(d.bufnr)
      return {
        text = ('%s:%d  %s'):format(vim.fn.fnamemodify(name, ':.'), d.lnum + 1, (d.message:gsub('\n', ' '))),
        icon = U.diag(d.severity),
        icon_hl = ({ 'DiagnosticError', 'DiagnosticWarn', 'DiagnosticInfo', 'DiagnosticHint' })[d.severity],
        buf = d.bufnr,
        lnum = d.lnum + 1,
        col = d.col + 1
      }
    end, list))
  end
}

M.sources.git_status = {
  title = 'Git changes',
  get = function(ctx, done)
    local set = changed_files(ctx.cwd)
    local items = {}
    for path, code in pairs(set) do items[#items + 1] = file_item(path, ctx.cwd, { note = code }) end
    table.sort(items, function(a, b) return a.text < b.text end)
    done(items)
  end,
  preview = function(item, ctx)
    local _, out = U.run({ 'git', 'diff', 'HEAD', '--', item.file }, { cwd = ctx.cwd, timeout = 2000 })
    if out ~= '' then return vim.split(out, '\n'), 'diff' end
  end
}

local function git_lines(args, cwd)
  local ok, out, err = U.run(vim.list_extend({ 'git' }, args), { cwd = cwd, timeout = 3000 })
  return vim.split(vim.trim(ok and out or err), '\n', { trimempty = true }), ok
end

M.sources.git_log = {
  title = 'Git commits',
  get = function(ctx, done)
    local lines, ok = git_lines({ 'log', '-n', '500', '--date=short', '--pretty=format:%h %ad %an  %s' }, ctx.cwd)
    done(ok and vim.tbl_map(function(l) return { text = l, hash = l:match('^%x+') } end, lines) or {})
  end,
  preview = function(item, ctx) return git_lines({ 'show', '--stat', '--patch', item.hash }, ctx.cwd), 'git' end,
  confirm = function(item, _, ctx)
    vim.cmd('botright new')
    api.nvim_buf_set_lines(0, 0, -1, false, (git_lines({ 'show', '--stat', '--patch', item.hash }, ctx.cwd)))
    vim.bo.buftype, vim.bo.bufhidden, vim.bo.filetype, vim.bo.modified = 'nofile', 'wipe', 'git', false
  end
}

M.sources.git_branches = {
  title = 'Git branches',
  get = function(ctx, done)
    local lines, ok = git_lines({ 'branch', '--format=%(refname:short)' }, ctx.cwd)
    done(ok and vim.tbl_map(function(l) return { text = l } end, lines) or {})
  end,
  preview = function(item, ctx)
    return git_lines({ 'log', '--graph', '--oneline', '-n', '60', item.text }, ctx.cwd),
        'git'
  end,
  confirm = function(item, _, ctx)
    local lines, ok = git_lines({ 'switch', item.text }, ctx.cwd)
    notify(ok and ('switched to ' .. item.text) or table.concat(lines, ' '), ok and 2 or 4)
    vim.cmd('silent! checktime')
  end
}

M.sources.quickfix = {
  title = 'Quickfix',
  get = function(_, done)
    done(vim.tbl_map(function(e)
      local name = e.bufnr > 0 and api.nvim_buf_get_name(e.bufnr) or ''
      return {
        text = ('%s:%d  %s'):format(vim.fn.fnamemodify(name, ':.'), e.lnum, vim.trim(e.text)),
        file = name ~= '' and name or nil,
        lnum = e.lnum,
        col = e.col
      }
    end, vim.tbl_filter(function(e) return e.valid == 1 end, vim.fn.getqflist())))
  end
}

M.sources.jumps = {
  title = 'Jumps',
  get = function(ctx, done)
    local items, jumps = {}, vim.fn.getjumplist(ctx.win)[1]
    for i = #jumps, 1, -1 do
      local j = jumps[i]
      if api.nvim_buf_is_valid(j.bufnr) and api.nvim_buf_get_name(j.bufnr) ~= '' then
        vim.fn.bufload(j.bufnr)
        items[#items + 1] = {
          text = ('%s:%d  %s'):format(vim.fn.fnamemodify(api.nvim_buf_get_name(j.bufnr), ':.'), j.lnum,
            vim.trim(api.nvim_buf_get_lines(j.bufnr, j.lnum - 1, j.lnum, false)[1] or '')),
          buf = j.bufnr,
          lnum = j.lnum,
          col = j.col + 1
        }
      end
    end
    done(items)
  end
}

local function history_source(title, kind, key)
  return {
    title = title,
    get = function(_, done)
      local items = {}
      for i = vim.fn.histnr(kind), 1, -1 do
        local v = vim.fn.histget(kind, i)
        if v ~= '' then items[#items + 1] = { text = v } end
      end
      done(items)
    end,
    confirm = function(item) api.nvim_feedkeys(key .. item.text, 'n', false) end
  }
end
M.sources.command_history = history_source('Command history', 'cmd', ':')
M.sources.search_history = history_source('Search history', 'search', '/')

M.sources.directories = {
  title = 'Directories',
  get = function(ctx, done)
    local items = {}
    for name, type in fs.dir(ctx.cwd, { depth = 5, skip = function(d)
      return not vim.list_contains(cfg.ignore, fs.basename(d))
    end }) do
      if type == 'directory' and not vim.list_contains(cfg.ignore, fs.basename(name)) then
        items[#items + 1] = { text = name .. '/', dir = fs.joinpath(ctx.cwd, name) }
      end
      if #items >= 5000 then break end
    end
    done(items)
  end,
  confirm = function(item)
    local ok, etree = pcall(require, 'etree')
    if ok and package.loaded.etree then etree.open(item.dir) else vim.cmd.edit(vim.fn.fnameescape(item.dir)) end
  end
}

M.sources.help = {
  title = 'Help',
  get = function(_, done)
    local items, seen = {}, {}
    for _, tags in ipairs(api.nvim_get_runtime_file('doc/tags', true)) do
      for line in io.lines(tags) do
        local tag = line:match('^([^\t]+)')
        if tag and not seen[tag] then
          seen[tag] = true
          items[#items + 1] = { text = tag }
        end
      end
    end
    done(items)
  end,
  confirm = function(item, how) vim.cmd({ cmd = 'help', args = { item.text }, mods = { vertical = how == 'vsplit' } }) end,
  preview = function(item)
    for _, tags in ipairs(api.nvim_get_runtime_file('doc/tags', true)) do
      for line in io.lines(tags) do
        local tag, file = line:match('^([^\t]+)\t([^\t]+)')
        if tag == item.text then
          local path = fs.joinpath(fs.dirname(tags), file)
          local ok, lines = pcall(vim.fn.readfile, path)
          if not ok then return { '(cannot read)' } end
          local target = 1
          for i, l in ipairs(lines) do
            if l:find('*' .. tag .. '*', 1, true) then
              target = i
              break
            end
          end
          return lines, 'help', target, file
        end
      end
    end
    return { item.text }
  end
}

M.sources.commands = {
  title = 'Commands',
  get = function(_, done)
    done(vim.tbl_map(function(c) return { text = c } end, vim.fn.getcompletion('', 'command')))
  end,
  confirm = function(item) api.nvim_feedkeys(':' .. item.text .. ' ', 'n', false) end,
  preview = function(item)
    local c = api.nvim_get_commands({})[item.text] or api.nvim_buf_get_commands(0, {})[item.text]
    if not c then return { ':' .. item.text, '', 'Builtin command. See :help :' .. item.text } end
    return vim.list_extend({ ':' .. item.text, '', 'args: ' .. c.nargs .. (c.bang and '   accepts !' or '')
    .. (c.range and '   accepts a range' or ''), '' }, vim.split(c.definition or '', '\n'))
  end
}

M.sources.keymaps = {
  title = 'Keymaps',
  get = function(ctx, done)
    local items = {}
    for _, mode in ipairs({ 'n', 'x', 'i', 't' }) do
      for _, list in ipairs({ api.nvim_get_keymap(mode), api.nvim_buf_get_keymap(ctx.buf, mode) }) do
        for _, m in ipairs(list) do
          if not m.lhs:find('^<Plug>') and not (m.desc or ''):find('^Ekeys trigger') then
            local lhs = m.lhs:gsub(' ', '<Space>')
            items[#items + 1] = {
              text = ('%s  %-18s %s'):format(mode, lhs, m.desc or m.rhs or ''),
              lhs = m.lhs,
              mode = mode,
              rhs = m.rhs,
              desc = m.desc,
              callback = m.callback
            }
          end
        end
      end
    end
    done(items)
  end,
  confirm = function(item)
    if item.mode == 'n' then api.nvim_feedkeys(vim.keycode((item.lhs:gsub(' ', '<Space>'))), 'm', false) end
  end,
  preview = function(item)
    -- show the Lua code behind the mapping when there is some
    local info = item.callback and debug.getinfo(item.callback, 'S')
    if info and info.source:sub(1, 1) == '@' and uv.fs_stat(info.source:sub(2)) then
      local path = info.source:sub(2)
      return vim.fn.readfile(path), 'lua', info.linedefined, fs.basename(path)
    end
    return { 'mode: ' .. item.mode, 'keys: ' .. item.lhs, 'runs: ' .. (item.rhs or ''), item.desc or '' }
  end
}

M.sources.colorschemes = {
  title = 'Colorschemes',
  get = function(_, done)
    done(vim.tbl_map(function(c) return { text = c } end, vim.fn.getcompletion('', 'color')))
  end,
  confirm = function(item) vim.cmd.colorscheme(item.text) end,
  -- the scheme is applied while you move, and undone if you cancel
  preview = function(item)
    pcall(vim.cmd.colorscheme, item.text)
    return { '-- ' .. item.text, 'local function greet(name)', '  local count = 42', '  if name then',
      '    print("hello " .. name, count, true)', '  end', 'end' }, 'lua'
  end,
  restore = function(ctx)
    if vim.g.colors_name ~= ctx.colorscheme then pcall(vim.cmd.colorscheme, ctx.colorscheme or 'default') end
  end
}

M.sources.registers = {
  title = 'Registers',
  get = function(_, done)
    local items = {}
    for r in ('"+*0123456789abcdefghijklmnopqrstuvwxyz-.:/'):gmatch('.') do
      local ok, v = pcall(vim.fn.getreg, r)
      if ok and v ~= '' then items[#items + 1] = { text = r .. '  ' .. v:gsub('\n', '⏎'):sub(1, 200), reg = r } end
    end
    done(items)
  end,
  confirm = function(item) vim.cmd('normal! "' .. item.reg .. 'p') end,
  preview = function(item) return vim.split(vim.fn.getreg(item.reg), '\n') end
}

M.sources.marks = {
  title = 'Marks',
  get = function(ctx, done)
    local items = {}
    for _, m in ipairs(vim.list_extend(vim.fn.getmarklist(ctx.buf), vim.fn.getmarklist())) do
      local name = m.mark:sub(2)
      if name:match('^%a$') then
        local file = m.file and fs.normalize(vim.fn.fnamemodify(m.file, ':p'))
        items[#items + 1] = {
          text = name .. '  ' .. (file and vim.fn.fnamemodify(file, ':.') or 'this buffer') .. ':' .. m.pos[2],
          file = file,
          buf = not file and ctx.buf or nil,
          lnum = m.pos[2],
          col = m.pos[3]
        }
      end
    end
    done(items)
  end
}

--- The word at the cursor of a buffer and its byte range.
local function word_at(win, buf)
  local row, col = unpack(api.nvim_win_get_cursor(win))
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ''
  local from = 1
  while true do
    local s, e = vim.regex([[\%(\k\|'\)\+]]):match_str(line:sub(from))
    if not s then return end
    s, e = s + from, e + from - 1
    if col < e then
      local word = line:sub(s, e)
      local lead, core = word:match("^('*)(.-)'*$")
      if core == '' then return end
      s = s + #lead
      return { word = core, row = row, s = s - 1, e = s - 1 + #core, line = line }
    end
    from = e + 1
  end
end

M.sources.spell = {
  title = 'Spelling',
  get = function(ctx, done)
    local at = word_at(ctx.win, ctx.buf)
    if not at then
      notify('no word under the cursor')
      return done({})
    end
    ctx.spell = at
    -- suggestions need spell checking to be loaded for the window
    local before = vim.wo[ctx.win].spell
    vim.wo[ctx.win].spell = true
    local ok, list = pcall(api.nvim_win_call, ctx.win, function() return vim.fn.spellsuggest(at.word, 30) end)
    vim.wo[ctx.win].spell = before
    local items = {}
    for _, w in ipairs(ok and list or {}) do items[#items + 1] = { text = w, replace = w } end
    items[#items + 1] = { text = '+ add "' .. at.word .. '" to the dictionary', action = 'zg' }
    items[#items + 1] = { text = '- mark "' .. at.word .. '" as wrong', action = 'zw' }
    done(items)
  end,
  preview = function(item, ctx)
    local at = ctx.spell
    if not at then return { '' } end
    local after = item.replace and (at.line:sub(1, at.s) .. item.replace .. at.line:sub(at.e + 1)) or at.line
    return { at.word .. (item.replace and ('  →  ' .. item.replace) or ''), '', 'now:    ' .. vim.trim(at.line),
      'after:  ' .. vim.trim(after) }, ''
  end,
  confirm = function(item, _, ctx)
    local at = ctx.spell
    if not at or not api.nvim_buf_is_valid(ctx.buf) then return end
    if item.action then
      local ok, err = pcall(api.nvim_win_call, ctx.win, function() vim.cmd('normal! ' .. item.action) end)
      if not ok then notify(tostring(err):gsub('^.-:%s', ''), 4) end
      return
    end
    if api.nvim_buf_get_text(ctx.buf, at.row - 1, at.s, at.row - 1, at.e, {})[1] ~= at.word then
      return notify('the line changed; nothing replaced', 3)
    end
    api.nvim_buf_set_text(ctx.buf, at.row - 1, at.s, at.row - 1, at.e, { item.replace })
    pcall(api.nvim_win_set_cursor, ctx.win, { at.row, at.s })
  end
}

M.sources.pickers = {
  title = 'Pickers',
  get = function(_, done)
    local names = vim.tbl_keys(M.sources)
    table.sort(names)
    done(vim.tbl_map(function(n) return { text = n } end, names))
  end,
  confirm = function(item) vim.schedule(function() M.open(item.text) end) end
}

-- matching --------------------------------------------------------------------
--- Query terms, all of which must match: fuzzy, 'literal, ^prefix, suffix$, !exclude.
local parse_query
function parse_query(query)
  local terms = {}
  for word in query:gmatch('%S+') do
    local t = { kind = 'fuzzy', text = word }
    local alternatives = word:match('^[^|]+|.*[^|]$') and vim.split(word, '|', { plain = true, trimempty = true })
    if alternatives then
      -- a|b|c: any of them, each with the usual ' ^ $ marks
      t.kind, t.any = 'any', {}
      for _, alt in ipairs(alternatives) do
        local one = parse_query(alt)[1]
        if one then
          if one.kind == 'fuzzy' then one.kind = 'literal' end
          t.any[#t.any + 1] = one
        end
      end
    elseif word:sub(1, 1) == '!' then
      t = { kind = 'not', text = word:sub(2) }
    elseif word:sub(1, 1) == "'" then
      t = { kind = 'literal', text = word:sub(2) }
    elseif #word > 2 and word:sub(1, 1) == '^' and word:sub(-1) == '$' then
      t = { kind = 'exact', text = word:sub(2, -2) }
    elseif word:sub(1, 1) == '^' then
      t = { kind = 'prefix', text = word:sub(2) }
    elseif #word > 1 and word:sub(-1) == '$' then
      t = { kind = 'suffix', text = word:sub(1, -2) }
    end
    if t.text ~= '' then terms[#terms + 1] = t end
  end
  return terms
end

local function literal_match(item, t)
  local exact = t.text:lower() ~= t.text
  local function norm(x) return exact and x or x:lower() end
  local text, needle = norm(item.text), norm(t.text)
  local base = item.file and norm(fs.basename(item.file)) or nil
  if t.kind == 'exact' then return text == needle or base == needle end
  if t.kind == 'prefix' then return vim.startswith(text, needle) or (base and vim.startswith(base, needle)) end
  if t.kind == 'suffix' then return vim.endswith(text, needle) end
  local s = text:find(needle, 1, true)
  return s ~= nil, s
end

--- Filter and order items; returns entries { item, positions } best first.
function M.rank(items, query)
  local terms = parse_query(query)
  local entries = {}
  for i, it in ipairs(items) do entries[i] = { item = it, order = i, score = it.boost or 0, positions = {} } end
  local fuzzy = false
  for _, t in ipairs(terms) do
    local kept = {}
    if t.kind == 'fuzzy' then
      -- only plain wrappers go into Vim, so item identity and values survive
      local wrapped = {}
      for i, e in ipairs(entries) do wrapped[i] = { text = e.item.text, i = i } end
      local res = vim.fn.matchfuzzypos(wrapped, t.text, { key = 'text' })
      -- smart case: a capital in the term must match as a capital
      local sensitive = t.text:lower() ~= t.text
          and '\\C' .. table.concat(vim.tbl_map(function(c) return vim.fn.escape(c, '\\.*$^~[]') end,
            vim.split(t.text, '')), '.\\{-}')
      for n, w in ipairs(res[1]) do
        local e = entries[w.i]
        if sensitive and vim.fn.match(e.item.text, sensitive) < 0 then goto continue end
        local base = e.item.file and fs.basename(e.item.file):lower() or ''
        local q = t.text:lower()
        local bonus = base == q and 400 or vim.startswith(base, q) and 150 or base:find(q, 1, true) and 60 or 0
        e.score = e.score + res[3][n] + bonus + (fuzzy and 0 or (e.item.boost or 0))
        vim.list_extend(e.positions, res[2][n])
        kept[#kept + 1] = e
        ::continue::
      end
      fuzzy = true
    else
      for _, e in ipairs(entries) do
        local ok, at
        local used = t
        if t.kind == 'any' then
          for _, alt in ipairs(t.any) do
            ok, at = literal_match(e.item, alt)
            if ok then
              used = alt
              break
            end
          end
        else
          ok, at = literal_match(e.item, t)
        end
        if t.kind == 'not' then
          if not ok then kept[#kept + 1] = e end
        elseif ok then
          if at then
            local first = vim.fn.charidx(e.item.text, at - 1)
            for c = 0, vim.fn.strchars(used.text) - 1 do e.positions[#e.positions + 1] = first + c end
          end
          kept[#kept + 1] = e
        end
      end
    end
    entries = kept
  end
  table.sort(entries, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.order < b.order
  end)
  return entries
end

--- Rank, reusing the previous matches while the query only grows.
--- state keeps { items, text, matches } between keystrokes.
function M.narrow(state, text)
  local prev = state.narrowed
  local pool = state.items
  -- "!", "$" and "|" can widen the result as they are typed, so they start over
  if prev and prev.items == state.items and prev.count == #state.items and vim.startswith(text, prev.text)
      and not text:find('[!$|]') and prev.text ~= '' then
    pool = prev.matches
  end
  local ranked = M.rank(pool, text)
  local keep = {}
  for _, e in ipairs(ranked) do keep[e.item] = true end
  state.narrowed = {
    items = state.items,
    count = #state.items,
    text = text,
    matches = vim.tbl_filter(function(it) return keep[it] end, pool)
  }
  return ranked
end

-- window ------------------------------------------------------------------
local P -- the open picker
local open_preview
local last

local function valid(w) return w and api.nvim_win_is_valid(w) end

local layouts = { 'auto', 'side', 'stack', 'full' }

local function layout(want_preview, mode)
  local columns, lines = vim.o.columns, vim.o.lines - vim.o.cmdheight
  local full = mode == 'full'
  local width = full and columns - 2 or math.min(columns - 2, math.floor(columns * 0.9))
  local height = full and lines - 1 or math.max(8, math.floor(lines * 0.82))
  if mode == 'auto' or full then mode = columns >= 100 and 'side' or 'stack' end
  if not want_preview or (mode == 'stack' and lines < 16) or (mode == 'side' and columns < 50) then mode = 'none' end
  if mode == 'none' then width = math.min(width, 100) end
  local row, col = math.max(0, math.floor((lines - height) / 2)), math.max(0, math.floor((columns - width) / 2))
  local list_w = mode == 'side' and math.floor(width * 0.45) or width
  local inner = math.max(3, height - 5)
  local boxes = {
    input = { row = row, col = col, width = list_w - 2, height = 1 },
    list = { row = row + 3, col = col, width = list_w - 2, height = inner },
  }
  if mode == 'side' then
    boxes.preview = { row = row, col = col + list_w, width = width - list_w - 2, height = height - 2 }
  elseif mode == 'stack' then
    boxes.list.height = math.max(3, math.floor(inner * 0.4))
    local top = boxes.list.row + boxes.list.height + 2
    boxes.preview = { row = top, col = col, width = width - 2, height = math.max(3, row + height - top - 2) }
  end
  return boxes
end

local function open_float(buf, box, enter, title, focusable)
  return api.nvim_open_win(buf, enter, {
    relative = 'editor',
    style = 'minimal',
    border = U.border,
    row = box.row,
    col = box.col,
    width = box.width,
    height = box.height,
    zindex = 60,
    focusable = focusable ~= false,
    title = title and (' ' .. title .. ' ') or nil,
    title_pos = title and 'center' or nil
  })
end

function open_preview(box)
  P.preview_buf = api.nvim_create_buf(false, true)
  vim.bo[P.preview_buf].bufhidden = 'wipe'
  P.preview_win = open_float(P.preview_buf, box, false, 'Preview', false)
  vim.wo[P.preview_win].number, vim.wo[P.preview_win].wrap = true, false
end

local function read_preview(path)
  local st = uv.fs_stat(path)
  if not st then return { '(new file)' } end
  if st.type == 'directory' then
    local out = {}
    for name, type in fs.dir(path) do out[#out + 1] = name .. (type == 'directory' and '/' or '') end
    table.sort(out)
    return out
  end
  local fd = io.open(path, 'rb')
  if not fd then return { '(cannot read)' } end
  local data = fd:read(200 * 1024) or ''
  fd:close()
  if data:find('\0') then return { ('(binary file, %d bytes)'):format(st.size) } end
  -- highlighting a huge file would make moving through the list stutter
  local ft = st.size <= 150 * 1024 and vim.filetype.match({ filename = path }) or ''
  return vim.split(data:gsub('\r\n', '\n'), '\n', { plain = true }), ft
end

--- lines, filetype, line to show, title
local function preview_content(item, source, ctx)
  if source.preview then
    local lines, ft, lnum, title = source.preview(item, ctx)
    if lines then return lines, ft, lnum, title end
  end
  if item.buf and api.nvim_buf_is_valid(item.buf) and api.nvim_buf_is_loaded(item.buf) then
    local total = api.nvim_buf_line_count(item.buf)
    local first = math.max(0, (item.lnum or 1) - 2000)
    return api.nvim_buf_get_lines(item.buf, first, math.min(total, first + 4000), false), vim.bo[item.buf].filetype,
        item.lnum and item.lnum - first
  end
  if item.dir then return read_preview(item.dir) end
  if not item.file then return { item.text or '' }, '' end
  local lines, ft = read_preview(item.file)
  return lines, ft, item.lnum
end

local help_lines = {
  '<CR> open (all marked)   <C-x> split   <C-v> vsplit   <C-t> tab',
  '<C-n> <C-p> move         <Tab> mark    <C-a> mark all <C-q> quickfix',
  '<C-d> <C-u> scroll preview             <M-p> preview  <C-l> layout',
  '<C-Up> <C-Down> earlier queries        <C-g> filter the current results',
  '<C-y> yank path          <C-e> create file from query',
  '<M-h> hidden files       <M-i> ignored files',
  '<M-d> delete buffer      <M-s> stage / unstage (git changes)',
  '',
  "Query: words all match · 'exact · ^start · end$ · !not · a|b · file:42:7",
  'PgUp/PgDn page · Alt-w insert the word under the cursor',
  'Grep:  pattern -- *.lua !tests/*',
}

--- Fill a preview window. r: { buf, win, item, source, source_name, ctx, line, help, help_lines }
function M.render_preview(r)
  local image = require('epack.image')
  image.clear()
  local buf, win, item = r.buf, r.win, r.item
  if not (valid(win) and api.nvim_buf_is_valid(buf)) then return end
  local lines, ft, lnum, title = {}, '', nil, nil
  local picture = not r.help and item and item.file and image.is_image(item.file) and uv.fs_stat(item.file)
  if r.help then
    lines = r.help_lines or help_lines
  elseif item and not picture then
    local ok, a, b, c, d = pcall(preview_content, item, r.source, r.ctx)
    if ok then lines, ft, lnum, title = a, b, c, d else lines = { tostring(a) } end
  end
  lnum = r.line or lnum
  if not title and item then title = item.file and fs.basename(item.file) or nil end
  pcall(vim.treesitter.stop, buf)
  vim.bo[buf].syntax = ''
  lines = vim.tbl_map(function(l) return (tostring(l):gsub('\n', ' ')) end, lines or {})
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  api.nvim_win_set_config(win, { title = ' ' .. (r.help and 'Keys' or title or 'Preview') .. ' ', title_pos = 'center' })
  if picture then return image.preview(item.file, buf, win) end
  if ft and ft ~= '' and #lines < 20000 then
    local lang = vim.treesitter.language.get_lang(ft) or ft
    if not pcall(vim.treesitter.start, buf, lang) then pcall(function() vim.bo[buf].syntax = ft end) end
  end
  local row = lnum and math.max(1, math.min(lnum, #lines)) or 1
  api.nvim_win_set_cursor(win, { math.max(1, math.min(row, api.nvim_buf_line_count(buf))), 0 })
  if lnum and #lines > 0 then
    api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { line_hl_group = 'EpackSelection' })
    local pattern = r.source_name == 'grep' and r.ctx.pattern
    if pattern and pattern ~= '' then
      local exact = pattern:lower() ~= pattern
      for i = math.max(1, row - 60), math.min(#lines, row + 60) do
        local hay = exact and lines[i] or lines[i]:lower()
        local from, at = 1, exact and pattern or pattern:lower()
        while true do
          local a, b = hay:find(at, from, true)
          if not a then break end
          api.nvim_buf_set_extmark(buf, ns, i - 1, a - 1, { end_col = b, hl_group = 'EpackMatch' })
          from = b + 1
        end
      end
    end
  end
  api.nvim_win_call(win, function() vim.cmd('normal! ' .. (lnum and 'zz' or 'zt')) end)
end

local function update_preview()
  if not (P and valid(P.preview_win)) then return end
  local e = P.shown[P.sel]
  M.render_preview({
    buf = P.preview_buf,
    win = P.preview_win,
    item = e and e.item,
    source = P.source,
    source_name = P.source_name,
    ctx = P.ctx,
    line = P.line_override,
    help = P.help
  })
end

local function draw_list()
  if not (P and valid(P.list_win)) then return end
  local lines, marks = {}, {}
  for i, e in ipairs(P.shown) do
    local it = e.item
    local mark = P.marked[it] and '▌' or ' '
    local icon = it.icon and (it.icon .. ' ') or ''
    local text = it.text:gsub('\n', ' ')
    lines[i] = mark .. icon .. text
    marks[i] = {
      prefix = #mark + #icon,
      mark = #mark,
      icon = it.icon_hl,
      positions = e.positions,
      note = it.note,
      text =
          text
    }
  end
  if #lines == 0 then lines = { P.loading and '  …' or '  no results' } end
  local buf = P.list_buf
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, m in ipairs(marks) do
    local row = i - 1
    if lines[i]:sub(1, m.mark) ~= ' ' then
      api.nvim_buf_set_extmark(buf, ns, row, 0,
        { end_col = m.mark, hl_group = 'EpackKey' })
    end
    if m.icon then api.nvim_buf_set_extmark(buf, ns, row, m.mark, { end_col = m.prefix, hl_group = m.icon }) end
    for _, pos in ipairs(m.positions or {}) do
      local s = vim.fn.byteidx(m.text, pos)
      local e = vim.fn.byteidx(m.text, pos + 1)
      if s >= 0 and e > s then
        api.nvim_buf_set_extmark(buf, ns, row, m.prefix + s, { end_col = m.prefix + e, hl_group = 'EpackMatch' })
      end
    end
    if m.note then
      api.nvim_buf_set_extmark(buf, ns, row, 0,
        { virt_text = { { m.note .. ' ', 'EpackMuted' } }, virt_text_pos = 'right_align' })
    end
  end
  P.sel = math.max(1, math.min(P.sel, math.max(1, #P.shown)))
  api.nvim_win_set_cursor(P.list_win, { P.sel, 0 })
  api.nvim_win_set_config(P.input_win, { footer = (' %d/%d '):format(#P.shown, #P.items), footer_pos = 'right' })
  update_preview()
end

local function query() return api.nvim_buf_get_lines(P.input_buf, 0, 1, false)[1] or '' end

local prefixes = { ['>'] = 'commands', ['@'] = 'symbols', ['#'] = 'grep', ['?'] = 'help', [':'] = 'line' }

local filter

local function stop_job()
  if P.job then
    pcall(P.job.kill, P.job, 15)
    P.job = nil
  end
  P.generation = P.generation + 1
end

local function load(name)
  local source = type(name) == 'table' and name or M.sources[name]
  stop_job()
  P.source, P.source_name = source, type(name) == 'string' and name or 'custom'
  P.items, P.shown, P.sel, P.live_query, P.loading = {}, {}, 1, nil, true
  if source.get then
    local mine, generation = P, P.generation
    source.get(P.ctx, function(items)
      if P ~= mine or generation ~= mine.generation then return end
      P.items, P.loading = items, false
      P.filtered = nil
      filter(true)
    end)
  end
end

filter = function(force)
  if not P then return end
  local raw = query()
  local wanted, text = P.root, raw
  if M.sources[P.root] and M.sources[P.root].smart then
    local mode = prefixes[raw:sub(1, 1)]
    if mode then
      text = raw:sub(2)
      wanted = mode
    end
    if wanted == 'line' then
      P.line = tonumber(text)
      stop_job()
      P.source_name, P.items, P.shown, P.filtered = 'line', {}, {}, nil
      if P.line then
        P.items = { {
          text = 'Go to line ' .. P.line,
          buf = P.ctx.buf,
          lnum = math.max(1, math.min(P.line, api.nvim_buf_line_count(P.ctx.buf)))
        } }
        P.shown = { { item = P.items[1] } }
      end
      return draw_list()
    end
    if wanted ~= P.source_name then
      load(wanted)
      -- a live source only searches when filtered, so do that now
      if not (P and P.source.live) then return end
      force = true
    end
  end
  local source = P.source
  P.line_override = nil
  if source.live then
    if P.live_query == text then return draw_list() end
    P.live_query = text
    stop_job()
    local mine, generation = P, P.generation
    P.loading = true
    local function run()
      if P ~= mine or generation ~= mine.generation then return end
      P.job = source.live(P.ctx, text, function(items)
        if P ~= mine or generation ~= mine.generation then return end
        P.items, P.loading, P.sel = items, false, 1
        P.shown = vim.tbl_map(function(it) return { item = it } end, vim.list_slice(items, 1, cfg.max_results))
        draw_list()
      end)
    end
    if force then run() else vim.defer_fn(run, 80) end
    return
  end
  local key = P.source_name .. '\0' .. text
  local path, lnum, col = text:match('^(.-):(%d+):(%d*)$')
  if not path then path, lnum = text:match('^(.-):(%d+)$') end
  P.col_override = nil
  if path and path ~= '' then text, P.line_override, P.col_override = path, tonumber(lnum), tonumber(col) end
  if not force and P.filtered == key then return end
  P.filtered, P.sel = key, 1
  P.shown = vim.list_slice(M.narrow(P, text), 1, cfg.max_results)
  draw_list()
end

local function close(cancelled)
  if not P then return end
  local p = P
  if last then last.sel = p.sel end
  require('epack.image').clear()
  stop_job()
  P = nil
  vim.cmd.stopinsert()
  for _, w in ipairs({ p.input_win, p.list_win, p.preview_win }) do
    if valid(w) then api.nvim_win_close(w, true) end
  end
  if valid(p.ctx.win) then api.nvim_set_current_win(p.ctx.win) end
  if cancelled and p.source and p.source.restore then p.source.restore(p.ctx) end
  if cancelled and p.on_cancel then vim.schedule(p.on_cancel) end
  return p
end
M.close = function() close(true) end

local function open_item(item, how, ctx)
  local image = require('epack.image')
  if how == 'edit' and item.file and image.is_image(item.file) and uv.fs_stat(item.file) then
    M.visit(item.file)
    local _, err = vim.ui.open(item.file)
    if err then notify(err, 4) end
    return
  end
  local win = valid(ctx.win) and U.is_edit_win(ctx.win) and ctx.win or U.edit_win()
  api.nvim_set_current_win(win)
  if how == 'split' then
    vim.cmd('split')
  elseif how == 'vsplit' then
    vim.cmd('vsplit')
  elseif how == 'tab' then
    vim.cmd(
      'tab split')
  end
  vim.cmd("normal! m'")
  if item.buf and api.nvim_buf_is_valid(item.buf) then
    vim.bo[item.buf].buflisted = true
    api.nvim_win_set_buf(0, item.buf)
  elseif item.file then
    local ok, err = pcall(vim.cmd.edit, vim.fn.fnameescape(item.file))
    if not ok then return notify(tostring(err):gsub('^.-:%d+: ', ''), 4) end
  else
    return
  end
  if item.file then M.visit(item.file) end
  if item.lnum then
    pcall(api.nvim_win_set_cursor, 0, { item.lnum, math.max(0, (item.col or 1) - 1) })
    vim.cmd('normal! zvzz')
  end
end

local histories

local function history()
  if histories then return histories end
  histories = {}
  local fd = io.open(fs.joinpath(vim.fn.stdpath('data'), 'epick_history.json'))
  if fd then
    local ok, data = pcall(vim.json.decode, fd:read('*a'))
    fd:close()
    if ok and type(data) == 'table' then histories = data end
  end
  return histories
end

local function remember(name, text)
  if text == '' or type(name) ~= 'string' then return end
  local list = history()[name] or {}
  for i = #list, 1, -1 do if list[i] == text then table.remove(list, i) end end
  list[#list + 1] = text
  while #list > cfg.history do table.remove(list, 1) end
  history()[name] = list
end

local function save_history()
  if not histories or not next(histories) then return end
  vim.fn.mkdir(vim.fn.stdpath('data'), 'p')
  local fd = io.open(fs.joinpath(vim.fn.stdpath('data'), 'epick_history.json'), 'w')
  if fd then
    fd:write(vim.json.encode(histories))
    fd:close()
  end
end

local function marked_items()
  local out = {}
  for _, it in ipairs(P.items) do if P.marked[it] then out[#out + 1] = it end end
  return out
end

local function confirm(how)
  filter()
  if not P then return end
  local e = P.shown[P.sel]
  local marked = marked_items()
  -- a live search may still be running: keep the picker open
  if not e and #marked == 0 then return end
  local query_text, line, col = query(), P.line_override, P.col_override
  last.sel = P.sel
  remember(P.root, query_text)
  local p = close(false)
  last.query = query_text
  local source = p and p.source_name == 'line' and {} or p and p.source
  local item = e and e.item or marked[1]
  if line then item = vim.tbl_extend('force', item, { lnum = line, col = col or item.col }) end
  vim.schedule(function()
    if source.confirm then return source.confirm(item, how, p and p.ctx) end
    if #marked == 0 then return open_item(item, how, p and p.ctx) end
    open_item(marked[1], how, p and p.ctx)
    for i = 2, #marked do
      local m = marked[i]
      if m.file then vim.bo[vim.fn.bufadd(m.file)].buflisted = true end
    end
  end)
end

local function move(step)
  filter()
  if not P or #P.shown == 0 then return end
  P.sel = (P.sel - 1 + step) % #P.shown + 1
  api.nvim_win_set_cursor(P.list_win, { P.sel, 0 })
  update_preview()
end

local function to_quickfix()
  if not P then return end
  local chosen = {}
  for _, e in ipairs(P.shown) do if P.marked[e.item] then chosen[#chosen + 1] = e.item end end
  if #chosen == 0 then chosen = vim.tbl_map(function(e) return e.item end, P.shown) end
  local list = {}
  for _, it in ipairs(chosen) do
    if it.file or it.buf then
      list[#list + 1] = {
        filename = it.file,
        bufnr = not it.file and it.buf or nil,
        lnum = it.lnum or 1,
        col = it.col or 1,
        text = it.text
      }
    end
  end
  close(false)
  if #list == 0 then return notify('nothing here can go to quickfix') end
  vim.fn.setqflist({}, ' ', { title = 'Epick', items = list })
  vim.cmd('botright copen')
end

-- skim backend support -------------------------------------------------------
M.layout, M.grep_items = layout, grep_items
M.config = function() return cfg end

--- Live sources need a shell command for skim's interactive mode.
function M.shell_command(source, ctx)
  if source ~= M.sources.grep then return nil end
  local argv = grep_command('', ctx)
  -- drop the trailing "-- pattern" (and "." for grep): the script adds them
  while argv[#argv] ~= '--' do table.remove(argv) end
  table.remove(argv)
  local rg = argv[1] == 'rg'
  return { argv = argv, glob = rg and '-g' or '--include', tail = not rg and '.' or nil }
end

--- The skim module when it should run this source, else nil (builtin picker).
function M.engine(source)
  if cfg.backend == 'builtin' then return nil end
  local skim = require('epack.skim')
  if not skim.available(cfg.skim.bin) then
    if cfg.backend == 'skim' and not M.warned then
      M.warned = true
      notify('skim 5 or newer not found; using the builtin picker', 3)
    end
    return nil
  end
  -- live searches that are not shell commands stay in the builtin picker
  if source.live and source ~= M.sources.grep then return nil end
  return skim
end

local function quickfix(items)
  local list = {}
  for _, it in ipairs(items) do
    if it.file or it.buf then
      list[#list + 1] = {
        filename = it.file,
        bufnr = not it.file and it.buf or nil,
        lnum = it.lnum or 1,
        col = it.col or 1,
        text = it.text
      }
    end
  end
  if #list == 0 then return notify('nothing here can go to quickfix') end
  vim.fn.setqflist({}, ' ', { title = 'Epick', items = list })
  vim.cmd('botright copen')
end

--- An item for a path printed by the file lister.
function M.path_item(path, cwd)
  local full = fs.normalize(path:sub(1, 1) == '/' and path or fs.joinpath(cwd, path))
  local item = file_item(full, cwd)
  local buf = vim.fn.bufnr('^' .. vim.fn.fnameescape(full) .. '$')
  if buf > 0 and vim.bo[buf].buflisted then item.buf = buf end
  return item
end

--- File lists go straight from the lister into skim, so the first rows show at once.
--- Returns nil when this source cannot be streamed.
function M.stream(source, ctx)
  if source ~= M.sources.files and source ~= M.sources.smart then return nil end
  if vim.fn.executable('awk') == 0 then return nil end
  local command = M.file_command(ctx)
  if not command then return nil end
  local head, seen = {}, {}
  if ctx.file ~= '' and source.smart then seen[ctx.file] = true end
  if source.smart then
    local here = ctx.file ~= '' and fs.dirname(ctx.file) or ctx.cwd
    for _, it in ipairs(vim.list_extend(buffer_items(ctx.cwd), recent_items(ctx.cwd))) do
      if it.file and not seen[it.file] and uv.fs_stat(it.file) then
        seen[it.file] = true
        it.boost = M.frecency(it.file) * 3 + (it.buf and 30 or 0) + (fs.dirname(it.file) == here and 10 or 0)
            + (vim.startswith(it.file, ctx.cwd .. '/') and 15 or -15)
        head[#head + 1] = it
      end
    end
    table.sort(head, function(a, b) return a.boost > b.boost end)
  end
  local skip = {}
  for path in pairs(seen) do
    skip[#skip + 1] = vim.startswith(path, ctx.cwd .. '/') and path:sub(#ctx.cwd + 2) or path
  end
  local git = source.smart and vim.fn.executable('git') == 1 and fs.root(ctx.cwd, '.git') ~= nil
  return { command = command, head = head, skip = skip, git = git }
end

--- Carry out the key skim exited with.
function M.act(action, items, s)
  local ctx, source, item = s.ctx, s.source, items[1]
  local function again(extra)
    M.open(s.name ~= 'select' and s.name or source, vim.tbl_extend('force', s.opts,
      { cwd = ctx.cwd, query = s.query, hidden = ctx.hidden, ignored = ctx.ignored }, extra or {}))
  end
  if action == 'hidden' then
    ctx.hidden = not ctx.hidden
    return again()
  elseif action == 'ignored' then
    ctx.ignored = not ctx.ignored
    return again()
  elseif action == 'create' then
    local name = vim.trim(s.query)
    if name == '' then return again() end
    local path = fs.normalize(fs.joinpath(ctx.cwd, name))
    vim.fn.mkdir(fs.dirname(path), 'p')
    return open_item({ file = path }, 'edit', ctx)
  end
  -- ":42" in smart mode goes to that line of the current buffer
  local goto_line = source.smart and tonumber(s.query:match('^:(%d+)$'))
  if goto_line then
    return open_item({ buf = ctx.buf, lnum = math.max(1, math.min(goto_line, api.nvim_buf_line_count(ctx.buf))) }, 'edit',
      ctx)
  end
  if not item and action == 'edit' and s.best then
    item = s.best
    items = { item }
  end
  if not item then
    if s.on_cancel then s.on_cancel() end
    return
  end
  if s.line then
    item = vim.tbl_extend('force', item, { lnum = s.line })
    items[1] = item
  end
  if action == 'qf' then return quickfix(items) end
  if action == 'yank' then
    local text = table.concat(vim.tbl_map(function(i) return i.file or i.dir or i.hash or i.text end, items), '\n')
    vim.fn.setreg('"', text)
    pcall(vim.fn.setreg, '+', text)
    return notify('yanked ' .. #items .. ' item(s)')
  end
  if action == 'delete' then
    for _, it in ipairs(items) do
      if it.buf and api.nvim_buf_is_valid(it.buf) and not vim.bo[it.buf].modified then
        for _, w in ipairs(vim.fn.win_findbuf(it.buf)) do api.nvim_win_set_buf(w, api.nvim_create_buf(true, false)) end
        pcall(api.nvim_buf_delete, it.buf, {})
      end
    end
    return again()
  end
  if action == 'stage' then
    if s.name ~= 'git_status' then return again() end
    for _, it in ipairs(items) do
      local _, staged = U.run({ 'git', 'diff', '--cached', '--name-only', '--', it.file }, { cwd = ctx.cwd })
      local args = staged ~= '' and { 'git', 'reset', '-q', 'HEAD', '--', it.file } or
          { 'git', 'add', '-A', '--', it.file }
      local ok, _, err = U.run(args, { cwd = ctx.cwd })
      if not ok then notify(err, 4) end
    end
    return again()
  end
  if source.confirm then return source.confirm(item, action, ctx) end
  open_item(item, action, ctx)
  for i = 2, #items do
    if items[i].file then vim.bo[vim.fn.bufadd(items[i].file)].buflisted = true end
  end
end

--- Re-apply the layout after the preview or layout choice changed.
function M._relayout()
  if not P then return end
  local boxes = layout(not P.no_preview, P.layout)
  for win, box in pairs({ [P.input_win] = boxes.input, [P.list_win] = boxes.list }) do
    api.nvim_win_set_config(win,
      { relative = 'editor', row = box.row, col = box.col, width = box.width, height = box.height })
  end
  if not boxes.preview then
    if valid(P.preview_win) then api.nvim_win_close(P.preview_win, true) end
    P.preview_win = nil
  elseif valid(P.preview_win) then
    local box = boxes.preview
    api.nvim_win_set_config(P.preview_win,
      { relative = 'editor', row = box.row, col = box.col, width = box.width, height = box.height })
  else
    open_preview(boxes.preview)
  end
  draw_list()
end

--- Open a picker. name: a key of M.sources or a source table. opts: { cwd, query, title, on_cancel }
function M.open(name, opts)
  opts = opts or {}
  name = name or 'smart'
  local source = type(name) == 'table' and name or M.sources[name]
  if not source then return notify('unknown picker: ' .. tostring(name), 4) end
  if vim.fn.getcmdwintype() ~= '' then return notify('close the command-line window first', 3) end
  if P then close(true) end
  local ctx = { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
  ctx.file = vim.bo[ctx.buf].buftype == '' and fs.normalize(api.nvim_buf_get_name(ctx.buf)) or ''
  if api.nvim_buf_get_name(ctx.buf) == '' then ctx.file = '' end
  ctx.cwd = M.resolve_dir(opts.cwd)
  ctx.hidden, ctx.ignored, ctx.colorscheme = cfg.hidden, false, vim.g.colors_name
  if opts.hidden ~= nil then ctx.hidden = opts.hidden end
  if opts.ignored ~= nil then ctx.ignored = opts.ignored end
  local engine = M.engine(source)
  if engine then
    -- the smart prefixes work on the first character: ">", "@", "#", "?"
    local query = opts.query or ''
    local mode = source.smart and
        ({ ['>'] = 'commands', ['@'] = 'symbols', ['#'] = 'grep', ['?'] = 'help' })[query:sub(1, 1)]
    if mode then return M.open(mode, vim.tbl_extend('force', opts, { query = query:sub(2) })) end
    last = { name = name, opts = opts }
    return engine.open({
      host = M,
      stream = M.stream(source, ctx),
      source = source,
      name = type(name) == 'string' and name or 'select',
      ctx = ctx,
      opts = opts,
      query = opts.query,
      on_cancel = opts.on_cancel,
      command = source.live and M.shell_command(source, ctx)
    })
  end
  local boxes = layout(cfg.preview and not source.no_preview, cfg.layout)
  P = {
    ctx = ctx,
    root = name,
    marked = {},
    items = {},
    shown = {},
    sel = 1,
    generation = 0,
    on_cancel = opts.on_cancel,
    layout = cfg.layout,
    no_preview = not cfg.preview or source.no_preview
  }
  last = { name = name, opts = opts }
  P.input_buf, P.list_buf = api.nvim_create_buf(false, true), api.nvim_create_buf(false, true)
  vim.bo[P.input_buf].bufhidden, vim.bo[P.list_buf].bufhidden = 'wipe', 'wipe'
  vim.b[P.input_buf].completion = false
  api.nvim_buf_set_lines(P.input_buf, 0, -1, false, { opts.query or '' })
  P.list_win = open_float(P.list_buf, boxes.list, false, nil, false)
  P.input_win = open_float(P.input_buf, boxes.input, true, opts.title or source.title)
  vim.wo[P.list_win].cursorline = true
  vim.wo[P.list_win].winhighlight = 'CursorLine:EpackSelection'
  vim.wo[P.list_win].wrap = false
  if boxes.preview then open_preview(boxes.preview) end
  local buf = P.input_buf
  local function map(lhs, fn) U.map({ 'i', 'n' }, lhs, fn, { buffer = buf, nowait = true }) end
  local function set_query(text)
    api.nvim_buf_set_lines(P.input_buf, 0, -1, false, { text })
    api.nvim_win_set_cursor(P.input_win, { 1, #text })
    filter()
  end
  local function current()
    filter()
    return P and P.shown[P.sel] and P.shown[P.sel].item
  end
  local function reload()
    local text = query()
    load(P.source_name ~= 'custom' and P.source_name or P.source)
    P.live_query, P.filtered = nil, nil
    if P.source.live then
      set_query(text)
      filter(true)
    end
  end
  map('<M-p>', function()
    P.no_preview = not P.no_preview
    M._relayout()
  end)
  map('<C-l>', function()
    local i = 1
    for n, l in ipairs(layouts) do if l == P.layout then i = n end end
    P.layout = layouts[i % #layouts + 1]
    M._relayout()
  end)
  local function show_help()
    P.help = not P.help
    update_preview()
  end
  map('<C-/>', show_help)
  map('<C-_>', show_help)
  map('<C-a>', function()
    filter()
    local all = true
    for _, e in ipairs(P.shown) do all = all and P.marked[e.item] == true end
    for _, e in ipairs(P.shown) do P.marked[e.item] = not all or nil end
    draw_list()
  end)
  map('<C-y>', function()
    local it = current()
    if not it then return end
    local text = it.file or it.dir or it.hash or it.text
    vim.fn.setreg('"', text)
    pcall(vim.fn.setreg, '+', text)
    notify('yanked ' .. text)
  end)
  map('<C-e>', function()
    local name = vim.trim(query())
    if name == '' then return end
    local path = fs.normalize(fs.joinpath(ctx.cwd, name))
    close(false)
    vim.schedule(function()
      vim.fn.mkdir(fs.dirname(path), 'p')
      open_item({ file = path }, 'edit', ctx)
    end)
  end)
  map('<M-h>', function()
    ctx.hidden = not ctx.hidden
    notify('hidden files ' .. (ctx.hidden and 'shown' or 'left out'))
    reload()
  end)
  map('<M-i>', function()
    ctx.ignored = not ctx.ignored
    notify('ignored files ' .. (ctx.ignored and 'shown' or 'left out'))
    reload()
  end)
  map('<M-d>', function()
    local it = current()
    if not it or not it.buf or not api.nvim_buf_is_valid(it.buf) then return end
    if vim.bo[it.buf].modified then return notify('buffer has unsaved changes', 3) end
    for _, w in ipairs(vim.fn.win_findbuf(it.buf)) do api.nvim_win_set_buf(w, api.nvim_create_buf(true, false)) end
    pcall(api.nvim_buf_delete, it.buf, {})
    for i, x in ipairs(P.items) do
      if x == it then
        table.remove(P.items, i)
        break
      end
    end
    P.filtered = nil
    filter(true)
  end)
  map('<M-s>', function()
    local it = current()
    if P.source_name ~= 'git_status' or not it then return end
    local _, staged = U.run({ 'git', 'diff', '--cached', '--name-only', '--', it.file }, { cwd = ctx.cwd })
    local args = staged ~= '' and { 'git', 'reset', '-q', 'HEAD', '--', it.file } or
        { 'git', 'add', '-A', '--', it.file }
    local ok, _, err = U.run(args, { cwd = ctx.cwd })
    if not ok then return notify(err, 4) end
    notify((staged ~= '' and 'unstaged ' or 'staged ') .. it.text)
    reload()
  end)
  map('<C-g>', function()
    filter()
    if not (P and P.source.live) or #P.items == 0 then return end
    -- freeze the search results and fuzzy filter them
    local items, ctx_pattern = P.items, ctx.pattern
    local source = {
      title = 'Refine',
      preview = P.source.preview,
      confirm = P.source.confirm,
      get = function(_, done) done(items) end
    }
    P.root = source
    api.nvim_win_set_config(P.input_win, { title = ' Refine: ' .. (ctx_pattern or '') .. ' ', title_pos = 'center' })
    load(source)
    set_query('')
  end)
  local function recall(step)
    local list = type(P.root) == 'string' and history()[P.root] or {}
    if #list == 0 then return end
    P.hindex = math.max(1, math.min(#list + 1, (P.hindex or #list + 1) + step))
    set_query(list[P.hindex] or '')
  end
  map('<C-Up>', function() recall(-1) end)
  map('<C-Down>', function() recall(1) end)
  map('<CR>', function() confirm('edit') end)
  map('<C-x>', function() confirm('split') end)
  map('<C-v>', function() confirm('vsplit') end)
  map('<C-t>', function() confirm('tab') end)
  map('<C-n>', function() move(1) end)
  map('<Down>', function() move(1) end)
  map('<C-p>', function() move(-1) end)
  map('<Up>', function() move(-1) end)
  local function page(direction)
    filter()
    if not P or #P.shown == 0 then return end
    local height = math.max(1, api.nvim_win_get_height(P.list_win) - 1)
    P.sel = math.max(1, math.min(#P.shown, P.sel + direction * height))
    api.nvim_win_set_cursor(P.list_win, { P.sel, 0 })
    update_preview()
  end
  map('<PageDown>', function() page(1) end)
  map('<PageUp>', function() page(-1) end)
  -- the word under the cursor where the picker was opened
  map('<M-w>', function()
    if not api.nvim_win_is_valid(ctx.win) then return end
    local word = api.nvim_win_call(ctx.win, function() return vim.fn.expand('<cword>') end)
    if word ~= '' then set_query(query() .. word) end
  end)
  map('<Tab>', function()
    filter()
    local e = P and P.shown[P.sel]
    if not e then return end
    P.marked[e.item] = not P.marked[e.item] or nil
    draw_list()
    move(1)
  end)
  map('<C-q>', function()
    filter()
    to_quickfix()
  end)
  for lhs, key in pairs({ ['<C-d>'] = '<C-d>', ['<C-u>'] = '<C-u>' }) do
    map(lhs, function()
      if P and valid(P.preview_win) then
        api.nvim_win_call(P.preview_win, function() vim.cmd('normal! ' .. vim.keycode(key)) end)
      end
    end)
  end
  map('<C-c>', function() close(true) end)
  U.map('i', '<Esc>', function() close(true) end, { buffer = buf })
  U.map('n', '<Esc>', function() close(true) end, { buffer = buf })
  U.map('n', 'q', function() close(true) end, { buffer = buf })
  api.nvim_create_autocmd({ 'TextChangedI', 'TextChanged' }, { buf = buf, callback = function() filter() end })
  api.nvim_create_autocmd('BufLeave', {
    buf = buf,
    once = true,
    callback = function()
      vim.schedule(function()
        if P and P.input_buf == buf then close(true) end
      end)
    end
  })
  load(name)
  if source.live or P.loading then filter(true) end
  vim.cmd('startinsert!')
end

function M.resume()
  if not last then return M.open('smart') end
  local query = last.query or (type(last.name) == 'string' and require('epack.skim').last_query[last.name]) or ''
  local sel = last.sel
  M.open(last.name, vim.tbl_extend('force', last.opts, { query = query }))
  -- come back to the entry you were on, once the list is there
  local mine = P
  if mine and sel and sel > 1 then
    local tries = 0
    local function restore()
      if P ~= mine then return end
      if mine.loading and tries < 40 then
        tries = tries + 1
        return vim.defer_fn(restore, 50)
      end
      mine.sel = math.max(1, math.min(sel, #mine.shown))
      if valid(mine.list_win) and #mine.shown > 0 then
        api.nvim_win_set_cursor(mine.list_win, { mine.sel, 0 })
        update_preview()
      end
    end
    vim.schedule(restore)
  end
end

--- vim.ui.select through the picker.
function M.select(list, opts, on_choice)
  opts = opts or {}
  local format = opts.format_item or tostring
  local done = false
  local function finish(item, idx)
    if done then return end
    done = true
    on_choice(item, idx)
  end
  M.open({
    title = vim.trim((opts.prompt or 'Select'):gsub(':%s*$', '')),
    no_preview = true,
    get = function(_, cb)
      local items = {}
      for i, v in ipairs(list) do items[i] = { text = (tostring(format(v)):gsub('\n', ' ')), value = v, idx = i } end
      cb(items)
    end,
    confirm = function(item) finish(item.value, item.idx) end,
  }, { on_cancel = function() finish(nil, nil) end })
end

M.state = function() return P end
M.skim = function() return require('epack.skim') end
M._save_history = save_history

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  frecency = nil
  U.palette()
  local image = require('epack.image')
  image.config = vim.tbl_extend('force', image.config, cfg.image)
  local group = api.nvim_create_augroup('epick', { clear = true })
  api.nvim_create_autocmd('BufReadPost', {
    group = group,
    callback = function(ev)
      local name = api.nvim_buf_get_name(ev.buf)
      if vim.bo[ev.buf].buftype == '' and name ~= '' then M.visit(fs.normalize(name)) end
    end
  })
  api.nvim_create_autocmd('VimLeavePre', {
    group = group,
    callback = function()
      save_frecency()
      M._save_history()
    end
  })
  api.nvim_create_autocmd('VimResized', {
    group = group,
    callback = function()
      M._relayout()
      if package.loaded['epack.skim'] then require('epack.skim')._relayout() end
    end
  })
  for name, lhs in pairs(cfg.keys) do
    local run = name == 'resume' and M.resume
        -- "1z=" still takes the first suggestion, as in plain Vim
        or name == 'spell' and function()
          if vim.v.count > 0 then return vim.cmd('normal! ' .. vim.v.count .. 'z=') end
          M.open('spell')
        end
        or name == 'word' and function() M.open('grep', { query = vim.fn.expand('<cword>') }) end
        or function() M.open(name) end
    U.map('n', lhs, run, { desc = 'Epick: ' .. name:gsub('_', ' ') })
  end
  if cfg.ui_select then vim.ui.select = M.select end
  -- :Epick [source] [directory]   (no directory means the working directory)
  api.nvim_create_user_command('Epick', function(a)
    local name, dir = a.args:match('^(%S*)%s*(.-)$')
    if name == 'resume' then return M.resume() end
    if name ~= '' and not M.sources[name] and uv.fs_stat(vim.fn.expand(name)) then name, dir = 'files', a.args end
    M.open(name ~= '' and name or 'smart', { cwd = dir ~= '' and dir or nil })
  end, {
    nargs = '*',
    complete = function(lead, line)
      if line:match('^%s*%S+%s+%S+%s') then return vim.fn.getcompletion(lead, 'dir') end
      return vim.tbl_filter(function(n) return vim.startswith(n, lead) end, vim.tbl_keys(M.sources))
    end
  })
end

return M
