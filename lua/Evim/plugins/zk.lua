--- Custom plugins
require("zk").setup(
  {
    vaults = { "~/Github/MySite/content" }, -- list of directories; each subdirectory of a vault is a category
    daily_category = 'notes',
    backlink_hint = true,                   -- show the backlink count at the top of notes
    python = 'python3',                     -- only used by the site commands
    url = 'http://localhost:8000',
  })

if vim.g.loaded_zk then return end
vim.g.loaded_zk = true

vim.api.nvim_create_user_command('Zk', function(cmd)
  local zk = require('zk')
  local name, arg = cmd.fargs[1] or 'find', cmd.fargs[2]
  if name == 'extract' then return zk.run(name, cmd.line1, cmd.line2) end -- needs the range
  zk.run(name, arg)
end, {
  nargs = '*',
  range = true,
  complete = function(lead, line)
    -- first word: a command; second word: a category of the current vault
    local list = vim.tbl_keys(require('zk').commands)
    if line:match('Zk%s+%S+%s') then
      local vault = require('zk.vault').current()
      list = vault and require('zk.vault').categories(vault) or {}
    end
    table.sort(list)
    return vim.tbl_filter(function(c) return vim.startswith(c, lead) end, list)
  end,
})

-- Buffer keymaps, only for Markdown files inside a vault.
vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile' }, {
  group = vim.api.nvim_create_augroup('zk', { clear = true }),
  pattern = '*.md',
  callback = function(ev)
    if not require('zk.vault').of(ev.match) then return end
    local function map(mode, lhs, rhs) vim.keymap.set(mode, lhs, rhs, { buffer = ev.buf }) end
    vim.bo[ev.buf].omnifunc = "v:lua.require'zk.links'.omnifunc"
    map('n', 'gf', '<cmd>Zk follow<cr>')
    map('n', 'K', '<cmd>Zk hover<cr>')
    map('i', '[[', '[[<C-x><C-o>')
    map('n', '<C-Space>', '<cmd>Zk toggle<cr>')
    -- after the file is shown, and again whenever it is saved
    vim.schedule(function() if vim.api.nvim_buf_is_valid(ev.buf) then require('zk.actions').hint(ev.buf) end end)
    vim.api.nvim_create_autocmd('BufWritePost', {
      buffer = ev.buf,
      group = vim.api.nvim_create_augroup('zk_hint_' .. ev.buf, { clear = true }),
      callback = function() require('zk.actions').hint(ev.buf) end,
    })
  end,
})
