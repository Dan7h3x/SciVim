local M = {}

function M.check()
  local h = vim.health
  h.start('epack')
  if vim.fn.has('nvim-0.13') == 1 then h.ok('Neovim ' .. tostring(vim.version())) else h.error('Neovim 0.13+ is required') end
  local function tool(names, what, required)
    for _, n in ipairs(names) do
      if vim.fn.executable(n) == 1 then return h.ok(('%s: %s'):format(what, n)) end
    end
    local msg = ('%s: %s not found'):format(what, table.concat(names, ' / '))
    if required then h.warn(msg) else h.info(msg) end
  end
  h.start('epack: core tools')
  tool({ 'git' }, 'Egit, Esitter', true)
  tool({ 'rg' }, 'Epick (faster files and grep)', true)
  tool({ 'sk' }, 'Epick engine (skim 5+; the builtin picker is used without it)', true)
  h.start('epack: note vaults')
  local notes = package.loaded.enote
  if not notes or #(notes.vaults or {}) == 0 then h.info('Enote: no vaults configured') end
  for _, v in ipairs(notes and notes.vaults or {}) do
    if vim.uv.fs_stat(v.path) then h.ok(('%s: %s'):format(v.name, v.path)) else h.warn(v.name .. ': folder not found: ' .. v.path) end
  end
  if notes and #(notes.vaults or {}) > 0 then
    local paste = require('enote.extra').clipboard_command()
    if paste then h.ok('image paste: ' .. paste[1]) else h.info('image paste: needs wl-paste, xclip or pngpaste') end
  end
  h.start('epack: images')
  local backend = require('epack.image').backend()
  if backend then h.ok('image previews: ' .. backend) else h.info('image previews: needs a kitty-compatible terminal or ueberzugpp') end
  tool({ 'cc', 'gcc', 'clang' }, 'Esitter parser builds')
  tool({ 'tree-sitter' }, 'Esitter grammars without a parser.c (latex, swift, perl, sql)')
  h.start('epack: debuggers')
  h.ok('Neovim Lua (nlua): built in')
  tool({ 'sbcl' }, 'Common Lisp')
  tool({ 'gdb' }, 'C, C++, Rust')
  tool({ 'lldb-dap' }, 'LLDB')
  tool({ 'dlv' }, 'Go')
  local py = vim.fn.executable('python3') == 1 and 'python3' or 'python'
  local ok = vim.fn.executable(py) == 1 and vim.system({ py, '-c', 'import debugpy' }):wait().code == 0
  if ok then h.ok('Python: debugpy') else h.info('Python: debugpy not installed for ' .. py) end
  h.start('epack: language tools')
  for what, names in pairs({
    ['Lua'] = { 'lua-language-server', 'stylua' }, ['Python'] = { 'basedpyright-langserver', 'pyright-langserver', 'ruff' },
    ['Web'] = { 'typescript-language-server', 'prettier' }, ['C/C++'] = { 'clangd', 'clang-format' },
    ['Shell'] = { 'bash-language-server', 'shellcheck', 'shfmt' },
  }) do
    local found = vim.tbl_filter(function(n) return vim.fn.executable(n) == 1 end, names)
    h.info(what .. ': ' .. (#found > 0 and table.concat(found, ', ') or 'none installed'))
  end
end

return M
