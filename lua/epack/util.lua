local M = {}
local api, uv = vim.api, vim.uv

function M.notify(msg, level, title)
  vim.notify(('[%s] %s'):format(title or 'epack', msg), level or vim.log.levels.INFO)
end

function M.map(mode, lhs, rhs, opts)
  if not lhs or lhs == '' then return end
  opts = vim.tbl_extend('keep', opts or {}, { silent = true })
  vim.keymap.set(mode, lhs, rhs, opts)
end

M.border = 'rounded' -- one border style for every float

--- Package caches, build output and virtualenvs: never worth listing.
M.ignore = { '.git', 'node_modules', '.npm', '.cargo', '.rustup', '.cache', 'target', '__pycache__', '.venv', 'venv',
  '.yarn', '.pnpm-store', '.bun', '.deno', '.gradle', '.m2', '.mypy_cache', '.pytest_cache', '.ruff_cache', '.tox',
  '.next', '.nuxt', '.turbo', '.parcel-cache', '.direnv', '.terraform', '.zig-cache', 'zig-out', '.stack-work',
  '.opam', '.DS_Store' }

--- The working directory, or a fallback when it no longer exists.
function M.cwd()
  local cwd = uv.cwd()
  if cwd and uv.fs_stat(cwd) then return cwd end
  return uv.os_homedir() or '/'
end

local shared = { EpackTitle = 'FloatTitle', EpackSelection = 'PmenuSel', EpackMatch = 'PmenuMatch',
  EpackKey = 'Special', EpackSection = 'Statement', EpackMuted = 'Comment', EpackAccent = 'Function' }
local palette_set = false

--- Groups every module builds on, so a colorscheme can restyle them in one place.
function M.palette()
  if palette_set then return end
  palette_set = true
  M.links(shared)
end

local signs = { 'E', 'W', 'I', 'H' }
local nerd_signs = { '\u{ea87}', '\u{ea6c}', '\u{ea74}', '\u{ea61}' }
--- The diagnostic symbol used everywhere.
function M.diag(severity) return (M.nerd and nerd_signs or signs)[severity] or '?' end

--- Define highlight links that the colorscheme or user may override.
function M.links(tbl)
  local function apply()
    for name, target in pairs(tbl) do
      local def = type(target) == 'table' and vim.deepcopy(target) or { link = target }
      def.default = true
      api.nvim_set_hl(0, name, def)
    end
  end
  apply()
  api.nvim_create_autocmd('ColorScheme', { callback = apply })
end

function M.scratch(lines, ft)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  api.nvim_buf_set_lines(buf, 0, -1, false, lines or {})
  if ft then vim.bo[buf].filetype = ft end
  return buf
end

function M.set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
end

--- Centered float. `q`/<Esc> close it.
function M.float(lines, opts)
  opts = opts or {}
  local buf = M.scratch(lines, opts.ft)
  local width = opts.width or 20
  for _, l in ipairs(lines) do width = math.max(width, api.nvim_strwidth(l) + 2) end
  width = math.max(1, math.min(width, vim.o.columns - 4))
  local height = math.max(1, math.min(opts.height or #lines, vim.o.lines - 6))
  local win = api.nvim_open_win(buf, opts.enter ~= false, {
    relative = 'editor', style = 'minimal',
    width = width, height = height, border = M.border,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    title = opts.title and (' ' .. opts.title .. ' ') or nil,
    title_pos = opts.title and 'center' or nil,
  })
  vim.bo[buf].modifiable = false
  local function close()
    if api.nvim_win_is_valid(win) then api.nvim_win_close(win, true) end
  end
  M.map('n', 'q', close, { buffer = buf, nowait = true })
  M.map('n', '<Esc>', close, { buffer = buf, nowait = true })
  return buf, win, close
end

--- Run a command synchronously. Returns ok, stdout, stderr.
function M.run(cmd, opts)
  opts = opts or {}
  local ok, proc = pcall(vim.system, cmd, { cwd = opts.cwd, stdin = opts.stdin, text = true })
  if not ok then return false, '', tostring(proc) end
  local res = proc:wait(opts.timeout or 10000)
  return res.code == 0, res.stdout or '', res.stderr or ''
end

--- Is the window a normal editing window (not float, sidebar or terminal)?
function M.is_edit_win(win)
  if not api.nvim_win_is_valid(win) then return false end
  if api.nvim_win_get_config(win).relative ~= '' then return false end
  local bt = vim.bo[api.nvim_win_get_buf(win)].buftype
  return bt == '' or vim.bo[api.nvim_win_get_buf(win)].filetype == 'edash'
end

--- Window suited for opening files; creates one if needed.
function M.edit_win()
  local prev = vim.fn.win_getid(vim.fn.winnr('#'))
  if prev ~= 0 and M.is_edit_win(prev) then return prev end
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    if M.is_edit_win(w) then return w end
  end
  vim.cmd('botright vnew')
  return api.nvim_get_current_win()
end

function M.root(path, markers)
  return vim.fs.root(path or 0, markers or { '.git' }) or M.cwd()
end

-- icons: mini.icons when installed, otherwise a small built-in Nerd Font set.
M.nerd = true
local by_ext = {
  lua = { '\u{e620}', 'Function' }, py = { '\u{e606}', 'Type' }, js = { '\u{e74e}', 'Type' },
  ts = { '\u{e628}', 'Function' }, jsx = { '\u{e7ba}', 'Special' }, tsx = { '\u{e7ba}', 'Special' },
  rs = { '\u{e7a8}', 'Constant' }, go = { '\u{e627}', 'Special' }, c = { '\u{e61e}', 'Function' },
  h = { '\u{e61e}', 'Identifier' }, cpp = { '\u{e61d}', 'Function' }, java = { '\u{e738}', 'Constant' },
  html = { '\u{e736}', 'Constant' }, css = { '\u{e749}', 'Function' }, json = { '\u{e60b}', 'Type' },
  md = { '\u{e73e}', 'Special' }, sh = { '\u{e795}', 'String' }, toml = { '\u{e615}', 'Comment' },
  yaml = { '\u{e615}', 'Comment' }, yml = { '\u{e615}', 'Comment' }, vim = { '\u{e62b}', 'String' },
  png = { '\u{f1c5}', 'Constant' }, jpg = { '\u{f1c5}', 'Constant' }, svg = { '\u{f1c5}', 'Constant' },
}

local mini -- nil = not looked up yet, false = not installed

function M.icon(name, kind, open)
  if mini == nil then
    local ok, mod = pcall(require, 'mini.icons')
    mini = ok and mod or false
  end
  if mini then
    local good, icon, hl = pcall(mini.get, kind == 'dir' and 'directory' or 'file', name)
    if good then return icon, hl end
  end
  if not M.nerd then
    if kind == 'dir' then return open and 'v' or '>', 'Directory' end
    return '-', 'EpackMuted'
  end
  if kind == 'dir' then return open and '\u{f07c}' or '\u{f07b}', 'Directory' end
  local e = by_ext[(name:match('%.([%w]+)$') or ''):lower()]
  if e then return e[1], e[2] end
  return '\u{f15b}', 'EpackMuted'
end

return M
