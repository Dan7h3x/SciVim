-- Elsp: opinionated setup on top of vim.lsp.config / vim.lsp.enable.
local U = require('epack.util')
local api = vim.api
local M = {}

local js = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact' }
local presets = {
  lua_ls = {
    cmd = { 'lua-language-server' },
    filetypes = { 'lua' },
    root_markers = { { '.luarc.json', '.luarc.jsonc', '.stylua.toml' }, '.git' },
    settings = {
      Lua = {
        runtime = { version = 'Lua 5.1' },
        workspace = { checkThirdParty = false, library = { vim.env.VIMRUNTIME, "${3rd}/luv/library" } },
        hint = { enable = true },
        codeLens = { enable = true },
        completion = {
          autoRequire = false,
          callSnippet = "Replace",
          displayContext = 5,
          keywordSnippet = "both"
        },
        telemetry = { enable = false },
        hover = {
          enumsLimit = 3,
        },
        diagnostics = {
          globals = { "vim", "require", "it" }
        }
      }
    }
  },

  clice = {
    cmd = { "clice", "serve" },
    filetypes = { "c", "cpp", "opencl", },
    root_markers = { "clice.toml", ".git", vim.uv.cwd() },
    settings = {}
  },
  sextant = {
    cmd = { "sextant" },
    root_markers = { ".git", "*.asd", "*.asdf", vim.uv.cwd() },
    filetypes = { "lisp" },
    settings = {}
  },

  ruff = {
    cmd = { 'ruff', 'server' },
    filetypes = { 'python' },
    root_markers = { 'pyproject.toml', 'ruff.toml', '.git', vim.uv.cwd() }
  },
  ts_ls = {
    cmd = { 'typescript-language-server', '--stdio' },
    filetypes = js,
    root_markers = { 'tsconfig.json', 'jsconfig.json', 'package.json', '.git' },
    init_options = { hostInfo = 'neovim' }
  },
  rust_analyzer = {
    cmd = { 'rust-analyzer' },
    filetypes = { 'rust' },
    root_markers = { 'Cargo.toml', '.git' },
    settings = { ['rust-analyzer'] = { check = { command = 'clippy' } } }
  },
  gopls = {
    cmd = { 'gopls' },
    filetypes = { 'go', 'gomod', 'gowork', 'gotmpl' },
    root_markers = { 'go.work', 'go.mod', '.git' },
    settings = {
      gopls = {
        staticcheck = true,
        usePlaceholders = true,
        hints = { parameterNames = true, assignVariableTypes = true }
      }
    }
  },
  bashls = { cmd = { 'bash-language-server', 'start' }, filetypes = { 'sh', 'bash' }, root_markers = { '.git' } },
  jsonls = {
    cmd = { 'vscode-json-language-server', '--stdio' },
    filetypes = { 'json', 'jsonc' },
    root_markers = { '.git' },
    init_options = { provideFormatter = true }
  },
  html = {
    cmd = { 'vscode-html-language-server', '--stdio' },
    filetypes = { 'html' },
    root_markers = { 'package.json', '.git' },
    init_options = { provideFormatter = true }
  },
  cssls = {
    cmd = { 'vscode-css-language-server', '--stdio' },
    filetypes = { 'css', 'scss', 'less' },
    root_markers = { 'package.json', '.git' },
    init_options = { provideFormatter = true }
  },
  yamlls = { cmd = { 'yaml-language-server', '--stdio' }, filetypes = { 'yaml' }, root_markers = { '.git' } },
  marksman = { cmd = { 'marksman', 'server' }, filetypes = { 'markdown' }, root_markers = { '.marksman.toml', '.git' } },
  zls = { cmd = { 'zls' }, filetypes = { 'zig' }, root_markers = { 'build.zig', '.git' } },

  vitex = {
    cmd = { "vitex", "--stdio" },
    filetypes = { "tex", "plaintex", "bib" },
    root_markers = { ".latexmkrc", "latexmkrc", ".git", "main.tex" },
    settings = {
      vitex = {
        diagnostics   = { delayMs = 300, references = true },
        completion    = { snippets = true },
        build         = {
          executable = "latexmk",
          args = { "-pdf", "-interaction=nonstopmode", "-synctex=1", "%f" },
          onSave = false
        },
        codeLens      = { build = true, labels = true },
        spell         = { enabled = true, language = "en_US" },
        formatting    = { indentEnvironments = true, indentWidth = 2 },
        -- Zathura example. Placeholders: %p pdf, %l line (1-based), %F tex file
        forwardSearch = {
          executable = "oxucu",
          args = { "--synctex-forward", "%l:1:%F", "%p" }
        },
      },
    },
  },

  ty = {
    filetypes = { "python" },
    cmd = { "ty", "server" },
    root_markers = { "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", ".git", },
    settings = {
      ty = {
        diagnosticMode = "workspace",
        inlayHints = {
          variableTypes = true,
          callArgumentNames = true,
        },
        completions = {
          autoImport = false,
          completeFunctionParentheses = true,
        }
      }

    }
  }
}

local defaults = {
  servers = {},       -- name = {} to override/add, name = false to disable
  auto_detect = true, -- enable every preset whose executable is on $PATH
  completion = true,  -- builtin LSP completion with autotrigger
  inlay_hints = true,
  codelens = false,
  document_highlight = true,
  folding = true,
  inline_completion = true,
  linked_editing = true,
  on_type_formatting = true,
  format_on_save = false, -- true, or a list of filetypes
  progress = true,
  diagnostics = {
    severity_sort = true,
    update_in_insert = false,
    underline = true,
    virtual_text = { spacing = 2, source = 'if_many' },
    float = { source = true }, -- border follows 'winborder'
    signs = {},
    jump = {
      on_jump = function(d, bufnr)
        if d then vim.diagnostic.open_float({ bufnr = bufnr, scope = 'cursor', focus = false }) end
      end
    },
  },
  capabilities = {},
  on_attach = nil,
}

local cfg
M.enabled, M.missing = {}, {}
local autoformat = true

local function feature(name)
  return vim.lsp[name]
end

local function want_format(buf)
  if vim.g.epack_eformat then return false end -- Eformat handles saving
  if not autoformat or vim.b[buf].elsp_noformat then return false end
  local f = cfg.format_on_save
  if type(f) == 'table' then return vim.tbl_contains(f, vim.bo[buf].filetype) end
  return f == true
end

local function keymaps(client, buf)
  local function map(method, lhs, rhs, desc, mode)
    if method and not client:supports_method(method, buf) then return end
    U.map(mode or 'n', lhs, rhs, { buffer = buf, desc = 'LSP: ' .. desc })
  end
  local b = vim.lsp.buf
  -- Neovim already provides: K, grn, gra, grr, gri, grt, gO, <C-s>, [d, ]d, <C-w>d
  map('textDocument/definition', 'gd', b.definition, 'definition')
  map('textDocument/declaration', 'gD', b.declaration, 'declaration')
  map('textDocument/typeDefinition', '<leader>lt', b.type_definition, 'type definition')
  map('textDocument/implementation', '<leader>li', b.implementation, 'implementations')
  map('textDocument/references', '<leader>lr', b.references, 'references')
  map('textDocument/rename', '<leader>ln', b.rename, 'rename')
  map('textDocument/codeAction', '<leader>la', b.code_action, 'code action', { 'n', 'x' })
  map('textDocument/formatting', '<leader>lf', function() b.format({ bufnr = buf, async = true }) end, 'format',
    { 'n', 'x' })
  map('textDocument/signatureHelp', '<leader>lk', b.signature_help, 'signature help')
  map('workspace/symbol', '<leader>ls', b.workspace_symbol, 'workspace symbols')
  map('textDocument/documentSymbol', '<leader>lo', b.document_symbol, 'document symbols')
  map('callHierarchy/incomingCalls', '<leader>lc', b.incoming_calls, 'incoming calls')
  map('callHierarchy/outgoingCalls', '<leader>lC', b.outgoing_calls, 'outgoing calls')
  map('typeHierarchy/subtypes', '<leader>lh', function() b.typehierarchy('subtypes') end, 'subtypes')
  map('typeHierarchy/supertypes', '<leader>lH', function() b.typehierarchy('supertypes') end, 'supertypes')
  map('textDocument/codeLens', '<leader>lL', vim.lsp.codelens.run, 'run code lens')
  map(nil, '<leader>ld', vim.diagnostic.open_float, 'line diagnostics')
  map(nil, '<leader>lq', vim.diagnostic.setqflist, 'all diagnostics')
  map(nil, '<leader>lQ', vim.diagnostic.setloclist, 'buffer diagnostics')
  map(nil, '<leader>lv', function()
    local c = vim.diagnostic.config()
    vim.diagnostic.config({
      virtual_lines = not c.virtual_lines,
      virtual_text = c.virtual_lines and cfg.diagnostics.virtual_text or false
    })
  end, 'toggle virtual lines')
  map('textDocument/inlayHint', '<leader>lI', function()
    vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = buf }), { bufnr = buf })
  end, 'toggle inlay hints')
  map(nil, '<leader>lF', function()
    autoformat = not autoformat
    U.notify('format on save ' .. (autoformat and 'on' or 'off'), nil, 'Elsp')
  end, 'toggle format on save')
end

local function on_attach(ev)
  local client = vim.lsp.get_client_by_id(ev.data.client_id)
  if not client or client.name == 'ecomp' then return end
  local buf = ev.buf
  local function has(m) return client:supports_method(m, buf) end

  keymaps(client, buf)

  if cfg.completion and not vim.g.epack_ecomp and has('textDocument/completion') then
    vim.lsp.completion.enable(true, client.id, buf, { autotrigger = true })
    U.map('i', '<C-Space>', vim.lsp.completion.get, { buffer = buf, desc = 'LSP: complete' })
  end
  if cfg.inlay_hints and has('textDocument/inlayHint') then vim.lsp.inlay_hint.enable(true, { bufnr = buf }) end
  if cfg.codelens and has('textDocument/codeLens') then vim.lsp.codelens.enable(true, { bufnr = buf }) end

  if cfg.inline_completion and has('textDocument/inlineCompletion') and feature('inline_completion') then
    vim.lsp.inline_completion.enable(true, { bufnr = buf })
    U.map('i', '<M-CR>', function()
      if not vim.lsp.inline_completion.get() then return '<M-CR>' end
    end, { buffer = buf, expr = true, desc = 'LSP: accept inline completion' })
  end
  if cfg.linked_editing and has('textDocument/linkedEditingRange') and feature('linked_editing_range') then
    vim.lsp.linked_editing_range.enable(true, { client_id = client.id })
  end
  if cfg.on_type_formatting and has('textDocument/onTypeFormatting') and feature('on_type_formatting') then
    vim.lsp.on_type_formatting.enable(true, { client_id = client.id })
  end

  if cfg.folding and has('textDocument/foldingRange') then
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      vim.wo[win][0].foldmethod = 'expr'
      vim.wo[win][0].foldexpr = 'v:lua.vim.lsp.foldexpr()'
      vim.wo[win][0].foldlevel = 99
    end
  end

  if cfg.document_highlight and has('textDocument/documentHighlight') then
    local group = api.nvim_create_augroup('elsp_highlight_' .. buf, { clear = true })
    api.nvim_create_autocmd({ 'CursorHold', 'CursorHoldI' },
      { group = group, buffer = buf, callback = vim.lsp.buf.document_highlight })
    api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'BufLeave' },
      { group = group, buffer = buf, callback = vim.lsp.buf.clear_references })
  end

  if cfg.on_attach then cfg.on_attach(client, buf) end
end

local function progress(ev)
  local value = ev.data.params.value
  if type(value) ~= 'table' or not value.kind then return end
  local client = vim.lsp.get_client_by_id(ev.data.client_id)
  if not client then return end
  local done = value.kind == 'end'
  pcall(api.nvim_echo, { { value.message or (done and 'done' or value.title or '') } }, false, {
    id = ('elsp.%d.%s'):format(client.id, tostring(ev.data.params.token)),
    kind = 'progress',
    source = 'elsp',
    title = client.name,
    status = done and 'success' or 'running',
    percent = value.percentage,
  })
end

function M.info()
  local lines = { '# Elsp', '', 'Enabled servers: ' .. (next(M.enabled) and table.concat(M.enabled, ', ') or 'none'),
    'Not installed:   ' .. (next(M.missing) and table.concat(M.missing, ', ') or 'none'), '', '## Attached here' }
  local clients = vim.tbl_filter(function(c) return c.name ~= 'ecomp' end, vim.lsp.get_clients({ bufnr = 0 }))
  if #clients == 0 then lines[#lines + 1] = '- none' end
  for _, c in ipairs(clients) do
    lines[#lines + 1] = ('- %s (id %d)  root: %s'):format(c.name, c.id, c.root_dir or '-')
    local caps = {}
    for key, v in pairs(c.server_capabilities or {}) do
      if v then caps[#caps + 1] = key:gsub('Provider$', '') end
    end
    table.sort(caps)
    lines[#lines + 1] = '  ' .. table.concat(caps, ' ')
  end
  lines[#lines + 1] = ''
  lines[#lines + 1] = 'Log: ' .. vim.lsp.log.get_filename()
  U.float(lines, { title = 'LSP', ft = 'markdown', width = 90 })
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  M.enabled, M.missing = {}, {}
  if not cfg.diagnostics.signs.text then
    cfg.diagnostics.signs.text = { U.diag(1), U.diag(2), U.diag(3), U.diag(4) }
  end
  vim.diagnostic.config(cfg.diagnostics)
  vim.lsp.config('*', {
    capabilities = vim.tbl_deep_extend('force', vim.lsp.protocol.make_client_capabilities(), {
      workspace = { fileOperations = { willRename = true, didRename = true } },
    }, cfg.capabilities),
    root_markers = { '.git' },
  })

  local names = {}
  if cfg.auto_detect then for n in pairs(presets) do names[n] = true end end
  for n, v in pairs(cfg.servers) do names[n] = v ~= false or nil end
  -- only one python type checker at a time
  if names.pyright and names.basedpyright and not cfg.servers.pyright
      and vim.fn.executable('basedpyright-langserver') == 1 then
    names.pyright = nil
  end

  for name in pairs(names) do
    local user = type(cfg.servers[name]) == 'table' and cfg.servers[name] or {}
    local conf = vim.tbl_deep_extend('force', vim.deepcopy(presets[name] or {}), user)
    if next(conf) then vim.lsp.config(name, conf) end
    local full = vim.lsp.config[name]
    local cmd = full and full.cmd
    if type(cmd) == 'function' or (cmd and vim.fn.executable(cmd[1]) == 1) then
      M.enabled[#M.enabled + 1] = name
    else
      M.missing[#M.missing + 1] = name
    end
  end
  table.sort(M.enabled)
  table.sort(M.missing)
  if #M.enabled > 0 then vim.lsp.enable(M.enabled) end

  if cfg.completion and not vim.g.epack_ecomp then
    vim.opt.completeopt = { 'menuone', 'noselect', 'popup', 'fuzzy' }
  end

  local group = api.nvim_create_augroup('elsp', { clear = true })
  api.nvim_create_autocmd('LspAttach', { group = group, callback = on_attach })
  api.nvim_create_autocmd('BufWritePre', {
    group = group,
    callback = function(ev)
      if want_format(ev.buf) and #vim.lsp.get_clients({ bufnr = ev.buf, method = 'textDocument/formatting' }) > 0 then
        vim.lsp.buf.format({ bufnr = ev.buf, timeout_ms = 2000 })
      end
    end
  })
  if cfg.progress then api.nvim_create_autocmd('LspProgress', { group = group, callback = progress }) end

  api.nvim_create_user_command('Elsp', function(a)
    if a.args == 'restart' then
      local clients = vim.lsp.get_clients({ bufnr = 0 })
      for _, c in ipairs(clients) do
        if vim.lsp.config[c.name] then
          vim.lsp.enable(c.name, false)
          vim.defer_fn(function() vim.lsp.enable(c.name) end, 500)
        end
      end
    elseif a.args == 'log' then
      vim.cmd.tabedit(vim.fn.fnameescape(vim.lsp.log.get_filename()))
    else
      M.info()
    end
  end, { nargs = '?', complete = function() return { 'info', 'restart', 'log' } end })
end

return M
