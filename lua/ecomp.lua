-- Ecomp: completion on top of vim.lsp.completion with kind icons, snippets, paths and words.
local U = require('epack.util')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local defaults = {
  auto = true, -- show the menu while typing
  min_chars = 2,
  delay = 80,
  icons = true,
  max_width = 40,
  buffer_words = true, -- true = also offer buffer words when a language server is attached
  signature = true,    -- signature help after ( and ,
  cmdline = true,      -- completion while typing : / ?
  snippets = {},       -- filetype = { trigger = 'body with ${1:placeholders}' }
}
local cfg

local kind_icons = {
  Text = '\u{ea93}',
  Method = '\u{ea8c}',
  Function = '\u{ea8c}',
  Constructor = '\u{ea8c}',
  Field = '\u{eb5f}',
  Variable = '\u{ea88}',
  Class = '\u{eb5b}',
  Interface = '\u{eb61}',
  Module = '\u{ea8b}',
  Property = '\u{eb65}',
  Unit = '\u{ea96}',
  Value = '\u{ea95}',
  Enum = '\u{ea95}',
  Keyword = '\u{eb62}',
  Snippet = '\u{eb66}',
  Color = '\u{eb5c}',
  File = '\u{ea7b}',
  Reference = '\u{ea94}',
  Folder = '\u{ea83}',
  EnumMember = '\u{eb5e}',
  Constant = '\u{eb5d}',
  Struct = '\u{ea91}',
  Event = '\u{ea86}',
  Operator = '\u{eb64}',
  TypeParameter = '\u{ea92}',
}
local kind_links = {
  Method = 'Function',
  Function = 'Function',
  Constructor = 'Function',
  Field = 'Identifier',
  Variable = 'Identifier',
  Property = 'Identifier',
  Class = 'Type',
  Interface = 'Type',
  Struct = 'Type',
  Enum = 'Type',
  EnumMember = 'Constant',
  Constant = 'Constant',
  Module = 'Include',
  Keyword = 'Keyword',
  Snippet = 'Special',
  File = 'Directory',
  Folder = 'Directory',
  Text = 'Comment',
  Value = 'Number',
}

M.snippets = {
  lua = {
    fn = 'local function ${1:name}(${2})\n\t$0\nend',
    req = "local ${1:mod} = require('${2:$1}')",
    ['for'] = 'for ${1:_}, ${2:v} in ipairs(${3:list}) do\n\t$0\nend',
    ['if'] = 'if ${1:cond} then\n\t$0\nend'
  },
  python = {
    def = 'def ${1:name}(${2}):\n\t$0',
    class = 'class ${1:Name}:\n\tdef __init__(self${2}):\n\t\t$0',
    main = 'if __name__ == "__main__":\n\t$0',
    ['for'] = 'for ${1:item} in ${2:items}:\n\t$0'
  },
  javascript = {
    fn = 'function ${1:name}(${2}) {\n\t$0\n}',
    af = 'const ${1:name} = (${2}) => {\n\t$0\n}',
    log = 'console.log($0)',
    ['for'] = 'for (const ${1:item} of ${2:items}) {\n\t$0\n}'
  },
  c = {
    main = 'int main(int argc, char **argv) {\n\t$0\n\treturn 0;\n}',
    inc = '#include <${1:stdio.h}>',
    ['for'] = 'for (int ${1:i} = 0; $1 < ${2:n}; $1++) {\n\t$0\n}'
  },
  rust = { fn = 'fn ${1:name}(${2}) {\n\t$0\n}', impl = 'impl ${1:Type} {\n\t$0\n}', test = '#[test]\nfn ${1:name}() {\n\t$0\n}' },
  go = { fn = 'func ${1:name}(${2}) {\n\t$0\n}', iferr = 'if err != nil {\n\treturn ${1:err}\n}' },
  markdown = { code = '```${1:lang}\n$0\n```', link = '[${1:text}](${2:url})', task = '- [ ] $0' },
}
M.snippets.typescript = M.snippets.javascript
M.snippets.cpp = M.snippets.c

local K = vim.lsp.protocol.CompletionItemKind

-- in-process source -------------------------------------------------------
local function path_items(before)
  local token = before:match('[%w%._%-~%$/]*/[%w%._%-]*$')
  if not token or token:match('^//') then return end
  local dir = token:match('^(.*/)')
  local base = vim.fn.expand('%:p:h')
  local full = dir
  if dir:sub(1, 1) == '~' then
    full = uv.os_homedir() .. dir:sub(2)
  elseif dir:sub(1, 1) ~= '/' then
    full = fs.joinpath(base ~= '' and base or uv.cwd(), dir)
  end
  local handle = uv.fs_scandir(full)
  if not handle then return end
  local items = {}
  while #items < 300 do
    local name, type = uv.fs_scandir_next(handle)
    if not name then break end
    items[#items + 1] = {
      label = name,
      kind = type == 'directory' and K.Folder or K.File,
      sortText = '0' .. name,
      labelDetails = { description = '[path]' }
    }
  end
  return items
end

local function word_items(buf, prefix, seen)
  local items = {}
  local bufs = { buf }
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    local b = api.nvim_win_get_buf(w)
    if b ~= buf and vim.bo[b].buftype == '' then bufs[#bufs + 1] = b end
  end
  local first = prefix:sub(1, 1):lower()
  for _, b in ipairs(bufs) do
    local total = api.nvim_buf_line_count(b)
    for _, line in ipairs(api.nvim_buf_get_lines(b, 0, math.min(total, 5000), false)) do
      for word in line:gmatch('[%a_\128-\255][%w_\128-\255]+') do
        if #word > 2 and not seen[word] and word ~= prefix and word:sub(1, 1):lower() == first then
          seen[word] = true
          items[#items + 1] = { label = word, kind = K.Text, sortText = 'z' .. word, labelDetails = { description = '[buf]' } }
          if #items >= 200 then return items end
        end
      end
    end
  end
  return items
end

local function items_for(params)
  local buf = vim.uri_to_bufnr(params.textDocument.uri)
  if not api.nvim_buf_is_loaded(buf) then return {} end
  local line = api.nvim_buf_get_lines(buf, params.position.line, params.position.line + 1, false)[1] or ''
  local col = vim.str_byteindex(line, 'utf-16', params.position.character, false)
  local before = line:sub(1, col)
  local paths = path_items(before)
  if paths then return paths end
  local prefix = before:match('[%w_\128-\255]*$')
  if prefix == '' then return {} end
  local items, seen = {}, {}
  local ft = vim.bo[buf].filetype
  local snippets = vim.tbl_extend('force', M.snippets[ft] or {}, cfg.snippets[ft] or {})
  for trigger, body in pairs(snippets) do
    items[#items + 1] = {
      label = trigger,
      kind = K.Snippet,
      insertText = body,
      insertTextFormat = 2,
      sortText = '1' .. trigger,
      labelDetails = { description = '[snip]' },
      documentation = { kind = 'markdown', value = '```' .. ft .. '\n' .. body .. '\n```' }
    }
    seen[trigger] = true
  end
  local has_server = #vim.tbl_filter(function(c) return c.name ~= 'ecomp' end,
    vim.lsp.get_clients({ bufnr = buf, method = 'textDocument/completion' })) > 0
  if cfg.buffer_words or not has_server then vim.list_extend(items, word_items(buf, prefix, seen)) end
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
      if method == 'exit' then
        closing = true
        dispatchers.on_exit(0, 0)
      end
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
  if client:supports_method('textDocument/completion', buf) then
    vim.lsp.completion.enable(true, client.id, buf, { autotrigger = cfg.auto, convert = M.convert })
  end
end

local function start_source(buf)
  if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= '' or not vim.bo[buf].buflisted then return end
  vim.lsp.start({ name = 'ecomp', cmd = server, root_dir = uv.cwd() },
    { bufnr = buf, silent = true, reuse_client = function(c) return c.name == 'ecomp' end })
end

local function selected() return vim.fn.complete_info({ 'selected' }).selected ~= -1 end

local function mappings()
  local function map(mode, lhs, fn, desc)
    U.map(mode, lhs, fn, { expr = true, desc = 'Ecomp: ' .. desc })
  end
  map({ 'i', 's' }, '<Tab>', function()
    if vim.fn.pumvisible() == 1 then return '<C-n>' end
    if vim.snippet.active({ direction = 1 }) then return '<Cmd>lua vim.snippet.jump(1)<CR>' end
    return '<Tab>'
  end, 'next item / placeholder')
  map({ 'i', 's' }, '<S-Tab>', function()
    if vim.fn.pumvisible() == 1 then return '<C-p>' end
    if vim.snippet.active({ direction = -1 }) then return '<Cmd>lua vim.snippet.jump(-1)<CR>' end
    return '<S-Tab>'
  end, 'previous item / placeholder')
  map('i', '<CR>', function()
    if vim.fn.pumvisible() == 0 then return '<CR>' end
    return selected() and '<C-y>' or '<C-e><CR>'
  end, 'accept selected')
  U.map('i', '<C-Space>', function() vim.lsp.completion.get() end, { desc = 'Ecomp: complete' })
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  vim.g.epack_ecomp = true
  local links = {}
  for name in pairs(kind_icons) do links['EcompKind' .. name] = kind_links[name] or 'Special' end
  U.links(links)
  vim.opt.completeopt = { 'menuone', 'noselect', 'popup', 'fuzzy' }
  vim.opt.shortmess:append('c')
  vim.o.pumheight = 12
  if vim.o.pumborder == '' then vim.o.pumborder = 'rounded' end
  mappings()

  local group = api.nvim_create_augroup('ecomp', { clear = true })
  api.nvim_create_autocmd('LspAttach', {
    group = group,
    callback = function(ev)
      local client = vim.lsp.get_client_by_id(ev.data.client_id)
      if client then enable_client(client, ev.buf) end
    end
  })
  api.nvim_create_autocmd({ 'BufEnter', 'InsertEnter' }, {
    group = group,
    callback = function(ev) start_source(ev.buf) end
  })

  local timer = assert(uv.new_timer())
  api.nvim_create_autocmd('InsertCharPre', {
    group = group,
    callback = function(ev)
      local char, buf = vim.v.char, ev.buf
      if vim.bo[buf].buftype ~= '' then return end
      if cfg.signature and (char == '(' or char == ',')
          and #vim.lsp.get_clients({ bufnr = buf, method = 'textDocument/signatureHelp' }) > 0 then
        vim.schedule(function() vim.lsp.buf.signature_help({ focus = false, focusable = false, silent = true }) end)
      end
      if not cfg.auto or vim.fn.pumvisible() == 1 or not char:match('[%w_/]') then return end
      timer:stop()
      timer:start(cfg.delay, 0, vim.schedule_wrap(function()
        if not api.nvim_get_mode().mode:match('^i') or api.nvim_get_current_buf() ~= buf
            or vim.fn.pumvisible() == 1 or vim.fn.reg_executing() ~= '' then
          return
        end
        local before = api.nvim_get_current_line():sub(1, api.nvim_win_get_cursor(0)[2])
        if #before:match('[%w_]*$') >= cfg.min_chars or before:match('/$') then vim.lsp.completion.get() end
      end))
    end
  })
  api.nvim_create_autocmd('InsertLeave', { group = group, callback = function() timer:stop() end })

  if cfg.cmdline then
    vim.opt.wildmode = 'noselect:lastused,full'
    vim.opt.wildoptions = 'pum,fuzzy'
    api.nvim_create_autocmd('CmdlineChanged', {
      group = group,
      pattern = { ':', '/', '\\?' },
      callback = function() vim.fn.wildtrigger() end
    })
  end
  for _, c in ipairs(vim.lsp.get_clients()) do
    for buf in pairs(c.attached_buffers) do enable_client(c, buf) end
  end
  start_source(api.nvim_get_current_buf())
end

M._items = items_for
return M
