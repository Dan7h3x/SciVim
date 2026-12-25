--- Vaults and categories. A vault is a directory; a category is a subdirectory.
local config = require('zk.config')
local util = require('zk.util')

local M = {}
local active -- the vault used last

--- The vault that contains `path`, if any.
function M.of(path)
  for _, dir in ipairs(config.options.vaults) do
    -- relpath returns nil when `path` is outside `dir`
    if path ~= '' and vim.fs.relpath(dir, path) then return dir end
  end
end

--- Current buffer's vault, else the last one used, else the first configured.
function M.current()
  local dir = M.of(vim.api.nvim_buf_get_name(0)) or active or config.options.vaults[1]
  if not dir then return util.notify('no vaults; set `vaults` in setup()', vim.log.levels.ERROR) end
  active = dir
  return dir
end

function M.select()
  require('zk.picker').choose('Vault', config.options.vaults, function(dir)
    active = dir
    util.notify('vault: ' .. dir)
  end)
end

--- Sorted subdirectory names. Hidden folders (such as .templates) are skipped.
function M.categories(vault)
  local out = {}
  for name, kind in vim.fs.dir(vault) do
    if kind == 'directory' and not name:match('^%.') then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

return M
