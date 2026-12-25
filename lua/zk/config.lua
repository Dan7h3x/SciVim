--- Options. Everything else reads them from here.
local M = {}

M.options = {
  vaults = {}, -- list of directories; each subdirectory of a vault is a category
  daily_category = 'notes',
  backlink_hint = true, -- show the backlink count at the top of notes
  python = 'python3', -- only used by the site commands
  url = 'http://localhost:8000',
}

function M.setup(opts)
  opts = opts or {}
  -- settings written for the earlier version used `root` (the site folder)
  if opts.root and not opts.vaults then opts.vaults = { vim.fs.joinpath(opts.root, 'content') } end
  M.options = vim.tbl_extend('force', M.options, opts)
  -- normalize expands "~" and removes trailing slashes, so paths compare reliably
  M.options.vaults = vim.tbl_map(function(dir)
    return vim.fs.normalize(vim.fs.abspath(vim.fs.normalize(dir)))
  end, M.options.vaults)
end

return M
