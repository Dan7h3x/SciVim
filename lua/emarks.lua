-- Emarks: a short, per-project list of the files you are working on.
local U = require('epack.util')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local cfg = { keys = { add = '<leader>ja', menu = '<leader>jj', jump = '<M-%d>' }, slots = 4 }

local function file() return fs.joinpath(vim.fn.stdpath('data'), 'emarks.json') end

local function load_all()
  local fd = io.open(file())
  if not fd then return {} end
  local ok, data = pcall(vim.json.decode, fd:read('*a'))
  fd:close()
  return ok and type(data) == 'table' and data or {}
end

local function project() return fs.normalize(U.root(0,
    { '.git', 'Cargo.toml', 'package.json', 'go.mod', 'pyproject.toml' })) end

--- Marks of the current project: list of { path, row, col }.
function M.list(root) return load_all()[root or project()] or {} end

local function store(list, root)
  local all = load_all()
  all[root or project()] = #list > 0 and list or nil
  vim.fn.mkdir(vim.fn.stdpath('data'), 'p')
  local fd = io.open(file(), 'w')
  if fd then
    fd:write(vim.json.encode(next(all) and all or vim.empty_dict()))
    fd:close()
  end
end

local function current()
  local name = api.nvim_buf_get_name(0)
  if vim.bo.buftype ~= '' or name == '' then return end
  local pos = api.nvim_win_get_cursor(0)
  return { path = fs.normalize(name), row = pos[1], col = pos[2] }
end

function M.add()
  local mark = current()
  if not mark then return U.notify('only files can be marked', 3, 'Emarks') end
  local list = M.list()
  for i, m in ipairs(list) do
    if m.path == mark.path then
      list[i] = mark
      store(list)
      return U.notify(('updated mark %d'):format(i), nil, 'Emarks')
    end
  end
  list[#list + 1] = mark
  store(list)
  U.notify(('marked as %d'):format(#list), nil, 'Emarks')
end

function M.jump(i)
  local m = M.list()[i]
  if not m then return U.notify('no mark ' .. i, nil, 'Emarks') end
  if not uv.fs_stat(m.path) then return U.notify('file is gone: ' .. m.path, 3, 'Emarks') end
  if not U.is_edit_win(api.nvim_get_current_win()) then api.nvim_set_current_win(U.edit_win()) end
  vim.cmd("normal! m'")
  local already = fs.normalize(api.nvim_buf_get_name(0)) == m.path
  if not already then vim.cmd.edit(vim.fn.fnameescape(m.path)) end
  pcall(api.nvim_win_set_cursor, 0, { m.row, m.col })
end

--- Edit the list as text: reorder or delete lines, then :w.
function M.menu()
  local root = project() -- the menu buffer itself belongs to no project
  local list = M.list(root)
  local by_name, lines = {}, {}
  for i, m in ipairs(list) do
    lines[i] = vim.startswith(m.path, root .. '/') and m.path:sub(#root + 2) or m.path
    by_name[lines[i]] = m
  end
  local buf, win = U.float(lines, { title = 'Marks  (<CR> open, :w save)', width = 60, height = math.max(6, #lines) })
  vim.bo[buf].modifiable = true
  vim.bo[buf].buftype = 'acwrite'
  api.nvim_buf_set_name(buf, 'emarks://menu/' .. buf)
  vim.bo[buf].modified = false
  local function save()
    local out = {}
    for _, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
      local name = vim.trim(line)
      if name ~= '' then
        out[#out + 1] = by_name[name]
            or { path = fs.normalize(name:sub(1, 1) == '/' and name or fs.joinpath(root, name)), row = 1, col = 0 }
      end
    end
    store(out, root)
    vim.bo[buf].modified = false
    return out
  end
  api.nvim_create_autocmd('BufWriteCmd', { buffer = buf, callback = function() save() end })
  U.map('n', '<CR>', function()
    local i = api.nvim_win_get_cursor(win)[1]
    local saved = save()
    api.nvim_win_close(win, true)
    if saved[i] then M.jump(i) end
  end, { buffer = buf })
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(cfg), opts or {})
  U.map('n', cfg.keys.add, M.add, { desc = 'Emarks: mark file' })
  U.map('n', cfg.keys.menu, M.menu, { desc = 'Emarks: list' })
  for i = 1, cfg.slots do
    U.map('n', cfg.keys.jump:format(i), function() M.jump(i) end, { desc = 'Emarks: file ' .. i })
    U.map('n', '<leader>j' .. i, function() M.jump(i) end, { desc = 'Emarks: file ' .. i })
  end
  -- remember where you were in a marked file
  api.nvim_create_autocmd('BufLeave',
    {
      group = api.nvim_create_augroup('emarks', { clear = true }),
      callback = function()
        local mark = current()
        if not mark or not uv.fs_stat(file()) then return end
        local list = M.list()
        for i, m in ipairs(list) do
          if m.path == mark.path and (m.row ~= mark.row or m.col ~= mark.col) then
            list[i] = mark
            return store(list)
          end
        end
      end
    })
  api.nvim_create_user_command('Emarks', function(a)
    if a.args == 'add' then M.add() else M.menu() end
  end, { nargs = '?', complete = function() return { 'add', 'menu' } end })
end

return M
