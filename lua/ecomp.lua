-- Ecomp: completion on top of vim.lsp.completion with kind icons, snippets, paths and words.
local U = require('epack.util')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local defaults = {
  auto = true,          -- show the menu while typing
  min_chars = 2,
  delay = 80,
  icons = true,
  max_width = 40,
  buffer_words = false, -- true = also offer buffer words when a language server is attached
  signature = true,     -- signature help after ( and ,
  documentation = true, -- the documentation window beside the menu
  cmdline = true,       -- completion while typing : / ?
  ghost_text = true,    -- preview the top match inline before you select it
  auto_brackets = true, -- add () after accepting a function or method
  tabout = true,        -- <Tab> steps over a closing bracket or quote
  remember = true,      -- keep "recently accepted" across restarts
  disabled_filetypes = {},
  -- higher scores rank first; every part is added together
  score_offset = {
    lsp = 40, snippets = 20, path = 30, buffer = -40,   -- per source
    kinds = { Text = -10, Keyword = -5 },              -- per LSP kind name
    exact = 200, prefix = 100, recent = 15,            -- typed word matches, accepted lately
    preselect = 60,                                    -- the server's suggestion
  },
  score = nil,          -- function(item, ctx) return extra_points end  (ctx: typed, source, kind)
  sources = { lsp = true, snippets = true, path = true, buffer = true },
  max_items = { snippets = 50, buffer = 40 },
  min_keyword = { snippets = 1, buffer = 3 },
}
local cfg

local kind_icons = {
  Text = '\u{ea93}', Method = '\u{ea8c}', Function = '\u{ea8c}', Constructor = '\u{ea8c}', Field = '\u{eb5f}',
  Variable = '\u{ea88}', Class = '\u{eb5b}', Interface = '\u{eb61}', Module = '\u{ea8b}', Property = '\u{eb65}',
  Unit = '\u{ea96}', Value = '\u{ea95}', Enum = '\u{ea95}', Keyword = '\u{eb62}', Snippet = '\u{eb66}',
  Color = '\u{eb5c}', File = '\u{ea7b}', Reference = '\u{ea94}', Folder = '\u{ea83}', EnumMember = '\u{eb5e}',
  Constant = '\u{eb5d}', Struct = '\u{ea91}', Event = '\u{ea86}', Operator = '\u{eb64}', TypeParameter = '\u{ea92}',
}
local kind_links = {
  Method = 'Function', Function = 'Function', Constructor = 'Function', Field = 'Identifier',
  Variable = 'Identifier', Property = 'Identifier', Class = 'Type', Interface = 'Type', Struct = 'Type',
  Enum = 'Type', EnumMember = 'Constant', Constant = 'Constant', Module = 'Include', Keyword = 'Keyword',
  Snippet = 'Special', File = 'Directory', Folder = 'Directory', Text = 'Comment', Value = 'Number',
}

local K = vim.lsp.protocol.CompletionItemKind

-- ranking -------------------------------------------------------------------
local used, clock = {}, 0

local function history_file() return fs.joinpath(vim.fn.stdpath('data'), 'ecomp.json') end

local function load_history()
  local fd = io.open(history_file())
  if not fd then return end
  local ok, data = pcall(vim.json.decode, fd:read('*a'))
  fd:close()
  if ok and type(data) == 'table' and type(data.used) == 'table' then used, clock = data.used, tonumber(data.clock) or 0 end
end

local function save_history()
  if clock == 0 then return end
  local labels = vim.tbl_keys(used)
  table.sort(labels, function(a, b) return used[a] > used[b] end)
  local keep = {}
  for i = 1, math.min(#labels, 300) do keep[labels[i]] = used[labels[i]] end
  vim.fn.mkdir(vim.fn.stdpath('data'), 'p')
  local fd = io.open(history_file(), 'w')
  if fd then fd:write(vim.json.encode({ used = keep, clock = clock })) fd:close() end
end
M._save_history, M._load_history = save_history, load_history

local function lsp_item(entry) return vim.tbl_get(entry, 'user_data', 'nvim', 'lsp', 'completion_item') or {} end

local function source_of(item)
  local tag = item.labelDetails and item.labelDetails.description
  return tag and tag:find('^%[snip%]') and 'snippets' or tag == '[buf]' and 'buffer' or tag == '[path]' and 'path' or 'lsp'
end

--- Total score of a completion entry for the word typed so far.
function M.score(entry, typed)
  local item = lsp_item(entry)
  local offset = cfg.score_offset
  local source = source_of(item)
  local kind = K[item.kind] or 'Text'
  local text = vim.trim(item.filterText or item.label or entry.word or '')
  local total = (offset[source] or 0) + (offset.kinds[kind] or 0)
  if typed ~= '' then
    if text == typed then total = total + offset.exact end
    if text:sub(1, #typed):lower() == typed:lower() then total = total + offset.prefix end
  end
  local last_used = used[item.label]
  if last_used then total = total + offset.recent * math.max(1, 5 - (clock - last_used)) end
  if item.preselect then total = total + (offset.preselect or 60) end
  -- fuzzy quality matters, but cannot outweigh the parts above on its own
  total = total + math.min(50, (entry._fuzzy_score or 0) / 10)
  if cfg.score then
    local ok, extra = pcall(cfg.score, item, { typed = typed, source = source, kind = kind })
    if ok and type(extra) == 'number' then total = total + extra end
  end
  return total
end

function M.compare(a, b, typed)
  if not typed then
    typed = api.nvim_get_current_line():sub(1, api.nvim_win_get_cursor(0)[2]):match('[%w_\128-\255]*$')
  end
  local x, y = M.score(a, typed), M.score(b, typed)
  if x ~= y then return x > y end
  local ia, ib = lsp_item(a), lsp_item(b)
  return (ia.sortText or ia.label or a.word or '') < (ib.sortText or ib.label or b.word or '')
end

-- ghost text and brackets -----------------------------------------------------
local ghost_ns = api.nvim_create_namespace('ecomp_ghost')

local function clear_ghost(buf)
  if api.nvim_buf_is_valid(buf) then api.nvim_buf_clear_namespace(buf, ghost_ns, 0, -1) end
end

local function draw_ghost(buf)
  clear_ghost(buf)
  if vim.fn.pumvisible() == 0 or api.nvim_get_current_buf() ~= buf then return end
  local info = vim.fn.complete_info({ 'selected', 'items' })
  local first = info.items[1]
  if info.selected ~= -1 or not first then return end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local line = api.nvim_get_current_line()
  if col < #line then return end
  local typed = line:sub(1, col):match('[%w_\128-\255]*$')
  local word = first.word
  if typed == '' or #word <= #typed or word:sub(1, #typed):lower() ~= typed:lower() then return end
  api.nvim_buf_set_extmark(buf, ghost_ns, row - 1, col,
    { virt_text = { { (word:sub(#typed + 1):match('^[^\n]*')), 'EcompGhost' } }, virt_text_pos = 'inline' })
end

local no_brackets = { lisp = true, scheme = true, racket = true, clojure = true, fennel = true, janet = true,
  haskell = true, sh = true, bash = true, markdown = true, text = true, html = true, css = true }

function M.add_brackets(item)
  if not cfg.auto_brackets or no_brackets[vim.bo.filetype] or item.insertTextFormat == 2 then return end
  if not (item.kind == K.Function or item.kind == K.Method or item.kind == K.Constructor) then return end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local line = api.nvim_get_current_line()
  local before, after = line:sub(1, col), line:sub(col + 1)
  if after:match('^%s*%(') or before:sub(-1) == ')' then return end
  if before:match('^%s*import[%s]') or before:match('^%s*from[%s]') or before:match('^%s*use[%s]') then return end
  api.nvim_buf_set_text(0, row - 1, col, row - 1, col, { '()' })
  api.nvim_win_set_cursor(0, { row, col + 1 })
end

-- in-process source -------------------------------------------------------
local function path_items(before)
  local token = before:match('[%w%._%-~%$/]*/[%w%._%-]*$')
  if not token or token:match('^//') then return end
  local dir = token:match('^(.*/)')
  local typed = token:sub(#dir + 1)
  local base = vim.fn.expand('%:p:h')
  local full = dir
  if dir:sub(1, 1) == '~' then full = uv.os_homedir() .. dir:sub(2)
  elseif dir:match('^%$[%w_]+/') then full = dir:gsub('^%$([%w_]+)', function(v) return os.getenv(v) end)
  elseif dir:sub(1, 1) ~= '/' then full = fs.joinpath(base ~= '' and base or U.cwd(), dir) end
  local handle = uv.fs_scandir(full)
  if not handle then return end
  local items = {}
  while #items < 300 do
    local name, type = uv.fs_scandir_next(handle)
    if not name then break end
    -- hidden files only once a dot has been typed
    if name:sub(1, 1) ~= '.' or typed:sub(1, 1) == '.' then
      local folder = type == 'directory'
      items[#items + 1] = { label = folder and name .. '/' or name, kind = folder and K.Folder or K.File,
        sortText = (folder and '0' or '1') .. name, labelDetails = { description = '[path]' } }
    end
  end
  return items
end

--- Words near the cursor come first; then the other buffers you have open.
local function word_items(buf, prefix, seen, row)
  local items = {}
  local limit = cfg.max_items.buffer or 200
  local first = prefix:sub(1, 1):lower()
  local function take(line)
    for word in line:gmatch('[%a_\128-\255][%w_\128-\255]+') do
      if #items < limit and #word > 2 and not seen[word] and word ~= prefix and word:sub(1, 1):lower() == first then
        seen[word] = true
        items[#items + 1] = { label = word, kind = K.Text, sortText = ('z%05d'):format(#items), labelDetails = { description = '[buf]' } }
      end
    end
  end
  local start = math.max(0, row - 2000)
  local lines = api.nvim_buf_get_lines(buf, start, row + 2000, false)
  local here = row - start + 1
  for offset = 0, #lines do
    if #items >= limit then return items end
    if lines[here - offset] then take(lines[here - offset]) end
    if offset > 0 and lines[here + offset] then take(lines[here + offset]) end
  end
  for _, b in ipairs(api.nvim_list_bufs()) do
    if #items >= limit then break end
    if b ~= buf and api.nvim_buf_is_loaded(b) and vim.bo[b].buflisted and vim.bo[b].buftype == '' then
      for _, line in ipairs(api.nvim_buf_get_lines(b, 0, 2000, false)) do take(line) end
    end
  end
  return items
end

local function items_for(params)
  local buf = vim.uri.to_buf(params.textDocument.uri)
  if not api.nvim_buf_is_loaded(buf) then return {} end
  local line = api.nvim_buf_get_lines(buf, params.position.line, params.position.line + 1, false)[1] or ''
  local col = vim.str_byteindex(line, 'utf-16', params.position.character, false)
  local before = line:sub(1, col)
  local paths = cfg.sources.path and path_items(before)
  if paths then return paths end
  local prefix = before:match('[%w_\128-\255]*$')
  if prefix == '' then return {} end
  local items, seen = {}, {}
  local ft = vim.bo[buf].filetype
  local esnip = require('esnip')
  local ok, snippets = pcall(esnip.get, ft)
  if not cfg.sources.snippets or #prefix < (cfg.min_keyword.snippets or 1) then ok = false end
  local added = 0
  local triggers = vim.tbl_keys(ok and snippets or {})
  table.sort(triggers)
  local first = prefix:sub(1, 1):lower()
  for _, trigger in ipairs(triggers) do
    local s = snippets[trigger]
    if added >= (cfg.max_items.snippets or 50) then break end
    -- fuzzy matching needs the first letter anyway, so skip the rest early
    if trigger:lower():find(first, 1, true) then
    added = added + 1
    local body = api.nvim_buf_call(buf, function() return esnip.resolve(s.body) end)
    items[#items + 1] = { label = trigger, kind = K.Snippet, insertText = body, insertTextFormat = 2,
      sortText = '1' .. trigger, labelDetails = { description = '[snip] ' .. s.desc },
      documentation = { kind = 'markdown', value = '```' .. ft .. '\n' .. body .. '\n```' } }
    seen[trigger] = true
    end
  end
  local has_server = #vim.tbl_filter(function(c) return c.name ~= 'ecomp' and c.name ~= 'enote' end,
    vim.lsp.get_clients({ bufnr = buf, method = 'textDocument/completion' })) > 0
  local linking = vim.b[buf].enote and (api.nvim_buf_get_lines(buf, params.position.line, params.position.line + 1, false)[1] or '')
    :sub(1, params.position.character):match('%[%[[^%]]*$')
  if not linking and cfg.sources.buffer and #prefix >= (cfg.min_keyword.buffer or 1) and (cfg.buffer_words or not has_server) then
    vim.list_extend(items, word_items(buf, prefix, seen, params.position.line))
  end
  return items
end

local function server(dispatchers)
  local closing, id = false, 0
  return {
    request = function(method, params, callback)
      id = id + 1
      vim.schedule(function()
        if method == 'initialize' then
          callback(nil, { capabilities = { completionProvider = { triggerCharacters = { '/' } } } })
        elseif method == 'textDocument/completion' then
          local ok, items = pcall(items_for, params)
          callback(nil, { isIncomplete = false, items = ok and items or {} })
        else
          callback(nil, nil)
        end
      end)
      return true, id
    end,
    notify = function(method)
      if method == 'exit' then closing = true dispatchers.on_exit(0, 0) end
      return true
    end,
    is_closing = function() return closing end,
    terminate = function() closing = true end,
  }
end

-- presentation ------------------------------------------------------------
local function truncate(s, max)
  if api.nvim_strwidth(s) <= max then return s end
  return vim.fn.strcharpart(s, 0, max - 1) .. '…'
end

function M.convert(item)
  local name = K[item.kind] or 'Text'
  local source = item.labelDetails and item.labelDetails.description
  local out = {
    abbr = truncate(item.label .. (item.labelDetails and item.labelDetails.detail or ''), cfg.max_width),
    kind = (cfg.icons and U.nerd and (kind_icons[name] .. ' ') or '') .. name,
    menu = truncate((source or item.detail or ''):gsub('\n', ' '), math.floor(cfg.max_width / 2)),
  }
  if name ~= 'Color' then out.kind_hlgroup = 'EcompKind' .. name end
  return out
end

local function enable_client(client, buf)
  if not cfg.sources.lsp and client.name ~= 'ecomp' then return end
  if client:supports_method('textDocument/completion', buf) then
    vim.lsp.completion.enable(true, client.id, buf,
      { autotrigger = cfg.auto, convert = M.convert, cmp = function(a, b) return M.compare(a, b) end })
  end
end

local function start_source(buf)
  if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= '' or not vim.bo[buf].buflisted then return end
  if vim.list_contains(cfg.disabled_filetypes, vim.bo[buf].filetype) then return end
  vim.lsp.start({ name = 'ecomp', cmd = server, root_dir = U.cwd() },
    { bufnr = buf, silent = true, reuse_client = function(c) return c.name == 'ecomp' end })
end

local function selected() return vim.fn.complete_info({ 'selected' }).selected ~= -1 end

local function mappings()
  local function map(mode, lhs, fn, desc)
    U.map(mode, lhs, fn, { expr = true, desc = 'Ecomp: ' .. desc })
  end
  local function expandable()
    local esnip = package.loaded.esnip
    return esnip and esnip.tab_expand() and vim.fn.mode() == 'i' and esnip.expandable() ~= nil
  end
  map({ 'i', 's' }, '<Tab>', function()
    if vim.fn.pumvisible() == 1 then
      -- a fully typed trigger expands instead of opening the menu further
      if not selected() and expandable() then return '<C-e><Cmd>lua require("esnip").expand()<CR>' end
      return '<C-n>'
    end
    if vim.snippet.active({ direction = 1 }) then return '<Cmd>lua vim.snippet.jump(1)<CR>' end
    if expandable() then return '<Cmd>lua require("esnip").expand()<CR>' end
    if cfg.tabout and vim.fn.mode() == 'i' then
      local line, col = api.nvim_get_current_line(), api.nvim_win_get_cursor(0)[2]
      -- only after some text, so indenting is never taken over
      if line:sub(1, col):match('%S') and line:sub(col + 1):match('^[%)%]%}>"\'`]') then return '<C-g>U<Right>' end
    end
    return '<Tab>'
  end, 'next item / placeholder')
  map({ 'i', 's' }, '<S-Tab>', function()
    if vim.fn.pumvisible() == 1 then return '<C-p>' end
    if vim.snippet.active({ direction = -1 }) then return '<Cmd>lua vim.snippet.jump(-1)<CR>' end
    return '<S-Tab>'
  end, 'previous item / placeholder')
  map('i', '<CR>', function()
    local enter = package.loaded.eedit and package.loaded.eedit.cr() or '<CR>'
    if vim.fn.pumvisible() == 0 then return enter end
    if not selected() then return '<C-e>' .. enter end
    M.accepting = true
    return '<C-y>'
  end, 'accept selected')
  map('i', '<C-y>', function()
    if vim.fn.pumvisible() == 0 then return '<C-y>' end
    M.accepting = true
    return selected() and '<C-y>' or '<C-n><C-y>'
  end, 'accept top match')
  -- scroll the documentation popup
  for lhs, key in pairs({ ['<C-f>'] = '<C-d>', ['<C-b>'] = '<C-u>' }) do
    map('i', lhs, function()
      local win = vim.fn.complete_info({ 'selected' }).preview_winid
      if vim.fn.pumvisible() == 0 then
        local popups = package.loaded['epack.popups']
        if popups and popups.scroll(key == '<C-d>') then return '' end
        return lhs
      end
      if not win or not api.nvim_win_is_valid(win) then return lhs end
      vim.schedule(function()
        if api.nvim_win_is_valid(win) then
          api.nvim_win_call(win, function() vim.cmd('normal! ' .. vim.keycode(key)) end)
        end
      end)
      return ''
    end, 'scroll documentation')
  end
  U.map('i', '<C-Space>', function() vim.lsp.completion.get() end, { desc = 'Ecomp: complete' })
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  vim.g.epack_ecomp = true
  -- preselected items are ranked first above, so tell servers we honour the flag
  vim.lsp.config('*', { capabilities = { textDocument = { completion = { completionItem = { preselectSupport = true } } } } })
  -- older options are still honoured and handed to Esnip
  for ft, list in pairs(cfg.snippets or {}) do require('esnip').add(ft, list) end
  local links = {}
  for name in pairs(kind_icons) do links['EcompKind' .. name] = kind_links[name] or 'Special' end
  links.EcompGhost = 'NonText'
  U.links(links)
  vim.opt.completeopt = { 'menuone', 'noselect', 'popup', 'fuzzy' }
  if not cfg.documentation then vim.opt.completeopt:remove('popup') end
  vim.opt.shortmess:append('c')
  vim.o.pumheight = 12
  if vim.o.pumborder == '' then vim.o.pumborder = U.border end
  used, clock = {}, 0
  if cfg.remember then load_history() end
  mappings()
  api.nvim_create_user_command('Ecomp', function(a)
    if a.args == 'toggle' then M.toggle() else M.status() end
  end, { nargs = '?', complete = function() return { 'toggle', 'status' } end })

  local group = api.nvim_create_augroup('ecomp', { clear = true })
  if cfg.remember then api.nvim_create_autocmd('VimLeavePre', { group = group, callback = save_history }) end
  api.nvim_create_autocmd('LspAttach', { group = group, callback = function(ev)
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if client then enable_client(client, ev.buf) end
  end })
  api.nvim_create_autocmd({ 'BufEnter', 'InsertEnter' }, { group = group,
    callback = function(ev) start_source(ev.buf) end })

  api.nvim_create_autocmd('CompleteDone', { group = group, callback = function(ev)
    local accepted, reason = M.accepting, vim.v.event.reason
    M.accepting = false
    clear_ghost(ev.buf)
    local item = vim.tbl_get(vim.v.completed_item or {}, 'user_data', 'nvim', 'lsp', 'completion_item')
    if reason ~= 'accept' or not item then return end
    clock = clock + 1
    used[item.label] = clock
    -- only for explicit accepts, so typing "(" yourself never doubles it
    if accepted then
      vim.schedule(function()
        if api.nvim_get_current_buf() == ev.buf and api.nvim_get_mode().mode:match('^i') then
          local before = api.nvim_get_current_line()
          M.add_brackets(item)
          if cfg.signature and before ~= api.nvim_get_current_line()
            and #vim.lsp.get_clients({ bufnr = ev.buf, method = 'textDocument/signatureHelp' }) > 0 then
            vim.lsp.buf.signature_help({ focus = false, focusable = false, silent = true })
          end
        end
      end)
    end
  end })
  if cfg.ghost_text then
    api.nvim_create_autocmd({ 'CompleteChanged', 'TextChangedP' }, { group = group, callback = function(ev)
      vim.schedule(function() draw_ghost(ev.buf) end)
    end })
    api.nvim_create_autocmd('InsertLeave', { group = group, callback = function(ev) clear_ghost(ev.buf) end })
  end

  local timer = assert(uv.new_timer())
  api.nvim_create_autocmd('InsertCharPre', { group = group, callback = function(ev)
    local char, buf = vim.v.char, ev.buf
    if vim.bo[buf].buftype ~= '' then return end
    if cfg.signature and (char == '(' or char == ',')
      and #vim.lsp.get_clients({ bufnr = buf, method = 'textDocument/signatureHelp' }) > 0 then
      vim.schedule(function()
        if vim.fn.pumvisible() == 1 then return end
        vim.lsp.buf.signature_help({ focus = false, focusable = false, silent = true })
      end)
    end
    if not cfg.auto or vim.fn.pumvisible() == 1 or not char:match('[%w_/]') then return end
    timer:stop()
    timer:start(cfg.delay, 0, vim.schedule_wrap(function()
      if not api.nvim_get_mode().mode:match('^i') or api.nvim_get_current_buf() ~= buf
        or vim.fn.pumvisible() == 1 or vim.fn.reg_executing() ~= '' then return end
      local before = api.nvim_get_current_line():sub(1, api.nvim_win_get_cursor(0)[2])
      if #before:match('[%w_]*$') >= cfg.min_chars or before:match('/$') then vim.lsp.completion.get() end
    end))
  end })
  api.nvim_create_autocmd('InsertLeave', { group = group, callback = function() timer:stop() end })

  if cfg.cmdline then
    vim.opt.wildmode = 'noselect:lastused,full'
    vim.opt.wildoptions = 'pum,fuzzy'
    api.nvim_create_autocmd('CmdlineChanged', { group = group, pattern = { ':', '/', '\\?' },
      callback = function() vim.fn.wildtrigger() end })
  end
  for _, c in ipairs(vim.lsp.get_clients()) do
    for buf in pairs(c.attached_buffers) do enable_client(c, buf) end
  end
  start_source(api.nvim_get_current_buf())
end

--- Turn the automatic menu on or off.
function M.toggle()
  cfg.auto = not cfg.auto
  for _, c in ipairs(vim.lsp.get_clients()) do
    for buf in pairs(c.attached_buffers) do
      if c:supports_method('textDocument/completion', buf) then
        vim.lsp.completion.enable(false, c.id, buf)
        enable_client(c, buf)
      end
    end
  end
  U.notify('automatic completion ' .. (cfg.auto and 'on' or 'off'), nil, 'Ecomp')
  return cfg.auto
end

function M.status()
  local lines = { 'Automatic menu: ' .. (cfg.auto and 'on' or 'off'), '', 'Source      on   offset  max' }
  for _, name in ipairs({ 'lsp', 'snippets', 'path', 'buffer' }) do
    lines[#lines + 1] = ('%-11s %-4s %6d  %s'):format(name, cfg.sources[name] and 'yes' or 'no',
      cfg.score_offset[name] or 0, cfg.max_items[name] or '-')
  end
  U.float(lines, { title = 'Ecomp' })
end

M._items = items_for
return M
