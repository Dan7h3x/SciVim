local M = {}
M.version = '1.3.0'
M.options = {}
M.result = {} -- module -> true (on), false (off) or an error message

local general = { icons = true, border = true, loader = true, popups = true, ui2 = true }

--- Point out misspelled options instead of ignoring them silently.
local function check(opts)
  local known = vim.tbl_extend('force', {}, general)
  for _, name in ipairs(M.modules) do known[name] = true end
  local unknown = {}
  for key in pairs(opts) do
    if not known[key] then
      local close = vim.fn.matchfuzzy(vim.tbl_keys(known), tostring(key))[1]
      if not close then
        for name in pairs(known) do if name:lower() == tostring(key):lower() then close = name end end
      end
      unknown[#unknown + 1] = "'" .. tostring(key) .. "'" .. (close and (" (did you mean '" .. close .. "'?)") or '')
    end
  end
  table.sort(unknown)
  return unknown
end
M.check = check
M.modules = { 'eopt', 'eauto', 'etheme', 'eui', 'epeek', 'eedit', 'esnip', 'ecomp', 'eqf', 'eformat', 'esitter', 'eterm', 'etree', 'elsp', 'ebug', 'emd', 'enote', 'egit', 'edash', 'emarks', 'etask', 'epick', 'ekey', 'ekeys' }

--- require('epack').setup({ eterm = {...}, ebug = false, icons = true })
function M.setup(opts)
  opts = vim.tbl_extend('force', {}, opts or {})
  M.options, M.result = vim.deepcopy(opts), {}
  local unknown = check(opts)
  if vim.fn.has('nvim-0.13') == 0 then
    vim.notify('[epack] Neovim 0.13+ is required', vim.log.levels.ERROR)
    return
  end
  -- cached bytecode roughly halves startup; `loader = false` opts out
  if opts.loader ~= false then vim.loader.enable() end
  if opts.icons == false then require('epack.util').nerd = false end
  require('epack.util').border = opts.border or 'rounded'
  require('epack.util').palette()
  -- hover, signature and diagnostic popups use the same border
  if vim.o.winborder == '' then vim.o.winborder = require('epack.util').border end
  -- with ui2 on, notifications go through Neovim's own message window
  if opts.ui2 then
    local good = require('epack.ui2').setup(type(opts.ui2) == 'table' and opts.ui2 or {})
    if good and opts.eui ~= false then
      opts.eui = vim.tbl_extend('force', { notify = false }, type(opts.eui) == 'table' and opts.eui or {})
    end
  end
  for _, name in ipairs(M.modules) do
    M.result[name] = opts[name] ~= false
    -- popups go in once Ecomp has claimed the insert-mode keys
    if name == 'eqf' and opts.popups ~= false then
      require('epack.popups').setup(type(opts.popups) == 'table' and opts.popups or {})
    end
    if opts[name] ~= false then
      local ok, err = pcall(function()
        require(name).setup(type(opts[name]) == 'table' and opts[name] or {})
      end)
      if not ok then
        M.result[name] = tostring(err)
        vim.notify(('[epack] %s failed: %s'):format(name, err), vim.log.levels.ERROR)
      end
    end
  end
  local hub = require('epack.hub')
  vim.api.nvim_create_user_command('Epack', function(a) hub.command(a.args) end,
    { nargs = '?', complete = function(lead) return hub.complete(lead) end })
  if #unknown > 0 then
    vim.notify('[epack] unknown option ' .. table.concat(unknown, ', '), vim.log.levels.WARN)
  end
end

return M
