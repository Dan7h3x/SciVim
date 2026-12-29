-- Ekey: practical everyday mappings. A key you or another plugin already mapped is left alone.
local U = require('epack.util')
local api = vim.api
local M = {}

M.set, M.skipped = {}, {}

local function expr_move(key) return function() return vim.v.count == 0 and ('g' .. key) or key end end
local function toggle(option)
  return function()
    vim.wo[option] = not vim.wo[option]
    vim.notify(option .. (vim.wo[option] and ' on' or ' off'))
  end
end

-- { group, mode, lhs, rhs, description, extra }
local function maps()
  return {
    { 'Move',    { 'n', 'x' }, 'j',              expr_move('j'),                 'down (wrapped lines)',    { expr = true } },
    { 'Move',    { 'n', 'x' }, 'k',              expr_move('k'),                 'up (wrapped lines)',      { expr = true } },
    { 'Move',    'n',          '<C-d>',          '<C-d>zz',                      'half page down, centered' },
    { 'Move',    'n',          '<C-u>',          '<C-u>zz',                      'half page up, centered' },
    { 'Move',    'n',          'n',              "'Nn'[v:searchforward] . 'zv'", 'next match',              { expr = true } },
    { 'Move',    'n',          'N',              "'nN'[v:searchforward] . 'zv'", 'previous match',          { expr = true } },
    { 'Windows', 'n',          '<C-h>',          '<C-w>h',                       'window left' },
    { 'Windows', 'n',          '<C-j>',          '<C-w>j',                       'window down' },
    { 'Windows', 'n',          '<C-k>',          '<C-w>k',                       'window up' },
    { 'Windows', 'n',          '<C-l>',          '<C-w>l',                       'window right' },
    { 'Windows', 'n',          '<C-Up>',         '<cmd>resize +2<cr>',           'taller' },
    { 'Windows', 'n',          '<C-Down>',       '<cmd>resize -2<cr>',           'shorter' },
    { 'Windows', 'n',          '<C-Left>',       '<cmd>vertical resize -4<cr>',  'narrower' },
    { 'Windows', 'n',          '<C-Right>',      '<cmd>vertical resize +4<cr>',  'wider' },
    { 'Windows', 'n',          '<leader>-',      '<cmd>split<cr>',               'split below' },
    { 'Windows', 'n',          '<leader>|',      '<cmd>vsplit<cr>',              'split right' },
    { 'Tabs',    'n',          '<leader><Tab>n', '<cmd>tabnew<cr>',              'new tab' },
    { 'Tabs',    'n',          '<leader><Tab>d', '<cmd>tabclose<cr>',            'close tab' },
    { 'Tabs',    'n',          '<leader><Tab>]', '<cmd>tabnext<cr>',             'next tab' },
    { 'Tabs',    'n',          '<leader><Tab>[', '<cmd>tabprevious<cr>',         'previous tab' },
    { 'Edit', 'n', '<Esc>', function()
      vim.cmd.nohlsearch()
      local ok, popups = pcall(require, 'epack.popups')
      if ok then popups.close() end
    end, 'clear highlight and popups' },
    { 'Edit',      'x',          '<',          '<gv',                                                                 'outdent, keep selection' },
    { 'Edit',      'x',          '>',          '>gv',                                                                 'indent, keep selection' },
    { 'Edit',      'x',          'p',          'P',                                                                   'paste without losing the register' },
    { 'Edit',      'n',          '<leader>V',  'ggVG',                                                                'select everything' },
    { 'Edit',      'n',          '<leader>r',  ':%s/\\<<C-r><C-w>\\>//gI<Left><Left><Left>',                          'replace word under cursor',        { silent = false } },
    { 'Clipboard', { 'n', 'x' }, '<leader>y',  '"+y',                                                                 'yank to system clipboard' },
    { 'Clipboard', 'n',          '<leader>Y',  '"+y$',                                                                'yank line end to system clipboard' },
    { 'Clipboard', { 'n', 'x' }, '<leader>p',  '"+p',                                                                 'paste from system clipboard' },
    { 'File',      { 'n', 'x' }, '<C-s>',      '<cmd>update<cr>',                                                     'save' },
    { 'File',      'n',          '<leader>w',  '<cmd>update<cr>',                                                     'save' },
    { 'File',      'n',          '<leader>X',  '<cmd>confirm qa<cr>',                                                 'quit Neovim' },
    { 'File',      'n',          '<leader>cd', '<cmd>tcd %:p:h<bar>pwd<cr>',                                          'folder of this file' },
    { 'Toggle',    'n',          '<leader>uw', toggle('wrap'),                                                        'wrap' },
    { 'Toggle',    'n',          '<leader>us', toggle('spell'),                                                       'spelling' },
    { 'Toggle',    'n',          '<leader>ul', toggle('relativenumber'),                                              'relative numbers' },
    { 'Toggle',    'n',          '<leader>ud', function() vim.diagnostic.enable(not vim.diagnostic.is_enabled()) end, 'diagnostics' },
  }
end

--- Free means unmapped, or mapped only by Neovim's own default.
local function free(mode, lhs)
  local m = vim.fn.maparg(lhs, mode, false, true)
  return vim.tbl_isempty(m) or m.buffer == 1 or (m.desc or ''):match('^:help ') ~= nil
      or (m.desc or ''):match('^Ekey: ') ~= nil
end

function M.show()
  local lines, group = {}, nil
  for _, m in ipairs(M.set) do
    if m[1] ~= group then
      group = m[1]
      lines[#lines + 1] = (#lines > 0 and '\n' or '') .. group
    end
    lines[#lines + 1] = ('  %-18s %s'):format(m[3], m[5])
  end
  if #M.skipped > 0 then lines[#lines + 1] = '\nAlready mapped, left alone: ' .. table.concat(M.skipped, ' ') end
  U.float(vim.split(table.concat(lines, '\n'), '\n'), { title = 'Keys', height = 32 })
end

--- opts: { disable = { '<C-s>' }, maps = { { mode, lhs, rhs, desc } }, escape = 'jk' }
function M.setup(opts)
  opts = opts or {}
  M.set, M.skipped = {}, {}
  local disabled = {}
  for _, lhs in ipairs(opts.disable or {}) do disabled[lhs] = true end
  local list = maps()
  if opts.escape then
    list[#list + 1] = { 'Edit', 'i', opts.escape, '<Esc>', 'leave insert mode' }
  end
  for _, m in ipairs(list) do
    local group, modes, lhs, rhs, desc, extra = unpack(m, 1, 6)
    if not disabled[lhs] then
      local usable = {}
      for _, mode in ipairs(type(modes) == 'table' and modes or { modes }) do
        if free(mode, lhs) then usable[#usable + 1] = mode end
      end
      if #usable > 0 then
        U.map(usable, lhs, rhs, vim.tbl_extend('force', { desc = 'Ekey: ' .. desc }, extra or {}))
        M.set[#M.set + 1] = { group, modes, lhs, rhs, desc }
      else
        M.skipped[#M.skipped + 1] = lhs
      end
    end
  end
  -- your own additions always win
  for _, m in ipairs(opts.maps or {}) do
    U.map(m[1], m[2], m[3], { desc = m[4] })
    M.set[#M.set + 1] = { 'Yours', m[1], m[2], m[3], m[4] or '' }
  end
  api.nvim_create_user_command('Ekey', M.show, {})
  U.map('n', '<leader>?', M.show, { desc = 'Ekey: cheat sheet' })
end

return M
