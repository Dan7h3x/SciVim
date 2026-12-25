--- Optional commands for vaults that feed the static site (ssg.py beside the vault).
local config = require('zk.config')
local util = require('zk.util')

local M = {}
local server

local function root()
  local vault = require('zk.vault').current()
  if not vault then return end
  local dir = vim.fs.root(vault, 'ssg.py') -- walks up until it finds the file
  if not dir then return util.notify('this vault is not part of a site') end
  return dir, vault
end

--- Run a command; call `after` only if it succeeded.
local function step(cwd, cmd, after)
  vim.system(cmd, { cwd = cwd, text = true }, vim.schedule_wrap(function(res)
    if res.code ~= 0 then return util.notify(vim.trim(res.stdout .. res.stderr), vim.log.levels.ERROR) end
    after(res)
  end))
end

function M.check()
  local dir = root()
  if dir then
    step(dir, { config.options.python, 'ssg.py', 'build', '--strict' }, function(res) util.notify(vim.trim(res.stdout)) end)
  end
end

--- Toggle the `draft: true` line in the front matter.
function M.draft()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  if lines[1] ~= '---' then return util.notify('no front matter') end
  for i = 2, #lines do
    if lines[i]:match('^draft:') then
      vim.api.nvim_buf_set_lines(0, i - 1, i, false, {})
      return util.notify('will be published')
    end
    if lines[i] == '---' then break end
  end
  vim.api.nvim_buf_set_lines(0, 1, 1, false, { 'draft: true' })
  util.notify('marked as draft')
end

--- Strict build, confirm, then commit and push only the vault.
function M.publish()
  local dir, vault = root()
  if not dir then return end
  vim.cmd('silent! wall')
  step(dir, { config.options.python, 'ssg.py', 'build', '--strict' }, function()
    step(dir, { 'git', 'status', '--short', '--', vault }, function(res)
      if res.stdout == '' then return util.notify('nothing to publish') end
      if vim.fn.confirm('Commit and push these?\n' .. res.stdout, '&Yes\n&No', 2) ~= 1 then return end
      step(dir, { 'git', 'add', '--', vault }, function()
        step(dir, { 'git', 'commit', '-m', 'notes: ' .. os.date('%F %R'), '--', vault }, function()
          step(dir, { 'git', 'push' }, function() util.notify('published') end)
        end)
      end)
    end)
  end)
end

function M.preview()
  local dir = root()
  if not dir then return end
  if server then return vim.ui.open(config.options.url) end
  server = vim.fn.jobstart({ config.options.python, 'ssg.py', 'serve' }, { cwd = dir, on_exit = function() server = nil end })
  vim.defer_fn(function() vim.ui.open(config.options.url) end, 1000)
end

function M.stop()
  if server then vim.fn.jobstop(server) end
end

return M
