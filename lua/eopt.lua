-- Eopt: sensible vim.opt defaults. Anything you have already set is left alone.
local M = {}

M.defaults = {
  -- view
  number = true,
  relativenumber = false,
  signcolumn = 'yes',
  cursorline = true,
  termguicolors = true,
  scrolloff = 6,
  sidescrolloff = 8,
  smoothscroll = true,
  wrap = false,
  linebreak = true,
  breakindent = true,
  list = true,
  listchars = 'tab:» ,trail:·,nbsp:␣,extends:›,precedes:‹',
  fillchars = 'eob: ,fold: ,diff:╱',
  showmatch = false,
  showmode = false,
  title = false,
  -- editing
  expandtab = true,
  shiftwidth = 2,
  tabstop = 2,
  softtabstop = -1,
  shiftround = true,
  virtualedit = 'block',
  undofile = true,
  confirm = true,
  mouse = 'a',
  jumpoptions = 'stack,view',
  -- search
  ignorecase = true,
  smartcase = true,
  inccommand = 'split',
  wildignorecase = true,
  -- windows and timing
  splitright = true,
  splitbelow = true,
  splitkeep = 'screen',
  updatetime = 250,
  timeoutlen = 400,
  -- folds stay open until you close them
  foldlevel = 99,
  foldlevelstart = 99,
}

M.applied, M.kept = {}, {}

--- opts: { leader = ' ', options = { name = value }, force = false }
function M.setup(opts)
  opts = opts or {}
  M.applied, M.kept = {}, {}
  if opts.leader ~= false and vim.g.mapleader == nil then
    vim.g.mapleader = opts.leader or ' '
    vim.g.maplocalleader = vim.g.maplocalleader or ','
  end
  local wanted = vim.tbl_extend('force', {}, M.defaults)
  if vim.fn.executable('rg') == 1 then
    wanted.grepprg = 'rg --vimgrep --smart-case'
    wanted.grepformat = '%f:%l:%c:%m'
  end
  local explicit = opts.options or {}
  for name, value in pairs(vim.tbl_extend('force', wanted, explicit)) do
    local ok, info = pcall(vim.api.nvim_get_option_info2, name, {})
    if ok and (opts.force or explicit[name] ~= nil or not info.was_set) then
      local good, err = pcall(function() vim.o[name] = value end)
      if good then
        M.applied[#M.applied + 1] = name
      else
        vim.notify(('[Eopt] %s: %s'):format(name, err), vim.log.levels.WARN)
      end
    elseif ok then
      M.kept[#M.kept + 1] = name
    end
  end
  table.sort(M.applied)
  table.sort(M.kept)
  vim.api.nvim_create_user_command('Eopt', function()
    local lines = { 'Set by Eopt:' }
    for _, n in ipairs(M.applied) do lines[#lines + 1] = ('  %-16s %s'):format(n, tostring(vim.o[n])) end
    lines[#lines + 1] = ''
    lines[#lines + 1] = 'Kept yours: ' .. (#M.kept > 0 and table.concat(M.kept, ', ') or 'none')
    require('epack.util').float(lines, { title = 'Options', height = 30 })
  end, {})
end

return M
