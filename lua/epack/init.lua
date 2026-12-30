local M = {}
M.modules = { 'eopt', 'eauto', 'etheme', 'eui', 'epeek', 'eedit', 'esnip', 'ecomp', 'eqf', 'eformat', 'esitter', 'eterm',
  'etree', 'elsp', 'ebug', 'emd', 'egit', 'edash', 'emarks', 'etask', 'epick', 'ekey', 'ekeys' }

--- require('epack').setup({ eterm = {...}, ebug = false, icons = true })
function M.setup(opts)
  opts = opts or {}
  if vim.fn.has('nvim-0.12') == 0 then
    vim.notify('[epack] Neovim 0.12+ is required', vim.log.levels.ERROR)
    return
  end
  -- cached bytecode roughly halves startup; `loader = false` opts out
  if opts.loader ~= false then vim.loader.enable() end
  if opts.icons == false then require('epack.util').nerd = false end
  require('epack.util').border = opts.border or 'rounded'
  require('epack.util').palette()
  -- hover, signature and diagnostic popups use the same border
  if vim.o.winborder == '' then vim.o.winborder = require('epack.util').border end
  for _, name in ipairs(M.modules) do
    -- popups go in once Ecomp has claimed the insert-mode keys
    if name == 'eqf' and opts.popups ~= false then
      require('epack.popups').setup(type(opts.popups) == 'table' and opts.popups or {})
    end
    if opts[name] ~= false then
      local ok, err = pcall(function()
        require(name).setup(type(opts[name]) == 'table' and opts[name] or {})
      end)
      if not ok then vim.notify(('[epack] %s failed: %s'):format(name, err), vim.log.levels.ERROR) end
    end
  end
end

return M
