local M = {}
M.modules = { 'eui', 'ecomp', 'esitter', 'eterm', 'etree', 'elsp', 'ebug', 'emd', 'egit', 'edash' }

--- require('epack').setup({ eterm = {...}, ebug = false, icons = true })
function M.setup(opts)
  opts = opts or {}
  if vim.fn.has('nvim-0.12') == 0 then
    vim.notify('[epack] Neovim 0.12+ is required', vim.log.levels.ERROR)
    return
  end
  if opts.icons == false then require('epack.util').nerd = false end
  for _, name in ipairs(M.modules) do
    if opts[name] ~= false then
      local ok, err = pcall(function()
        require(name).setup(type(opts[name]) == 'table' and opts[name] or {})
      end)
      if not ok then vim.notify(('[epack] %s failed: %s'):format(name, err), vim.log.levels.ERROR) end
    end
  end
end

return M
