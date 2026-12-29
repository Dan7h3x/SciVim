-- Size, border and titles for hover, signature help, diagnostics and completion documentation.
local U = require('epack.util')
local api = vim.api
local M = {}

local defaults = {
  -- numbers above 1 are cells; 1 or less is a share of the screen
  max_width = 50,
  max_height = 0.4,
  min_width = 20,
  doc_width = 40,
  doc_height = 0.3,      -- completion documentation
  border = nil,          -- nil: the pack-wide border
  titles = true,
  hide_with_menu = true, -- no hover / signature / diagnostic window while the menu is open
  scroll_keys = { down = '<C-f>', up = '<C-b>' },
}
local cfg = vim.deepcopy(defaults)
local original

local function cells(value, total)
  if value <= 1 then value = math.floor(total * value) end
  return math.max(1, math.min(math.floor(value), total))
end

function M.limits()
  local width = math.max(20, vim.o.columns - 4)
  local height = math.max(3, vim.o.lines - vim.o.cmdheight - 4)
  return cells(cfg.max_width, width), cells(cfg.max_height, height)
end

local titles = {
  ['textDocument/hover'] = 'Hover',
  ['textDocument/signatureHelp'] = 'Signature',
  cursor = 'Diagnostics',
  line = 'Diagnostics',
  buffer = 'Diagnostics'
}

local function longest(contents)
  local n = 0
  for _, line in ipairs(contents) do
    if not line:match('^%s*```') then n = math.max(n, api.nvim_strwidth(line)) end
  end
  return n
end

local function open(contents, syntax, opts)
  opts = vim.tbl_extend('force', {}, opts or {})
  local max_w, max_h = M.limits()
  opts.max_width = math.min(opts.max_width or max_w, max_w)
  opts.max_height = math.min(opts.max_height or max_h, max_h)
  opts.border = opts.border or cfg.border or U.border
  if not opts.width then
    -- wide enough to read comfortably, never wider than the limit
    opts.width = math.max(math.min(cfg.min_width, opts.max_width), math.min(longest(contents), opts.max_width))
    opts.wrap_at = opts.width
  end
  local signature = opts.focus_id == 'textDocument/signatureHelp'
  if signature then opts.anchor_bias = opts.anchor_bias or 'above' end
  if cfg.titles and not opts.title and titles[opts.focus_id] then
    opts.title, opts.title_pos = ' ' .. titles[opts.focus_id] .. ' ', 'left'
  end
  local blocked = cfg.hide_with_menu and titles[opts.focus_id] and vim.fn.pumvisible() == 1
  local buf, win = original(contents, syntax, opts)
  if blocked and win and api.nvim_win_is_valid(win) then
    -- callers expect a window back, so hide it now and close it right after
    api.nvim_win_set_config(win, { hide = true })
    vim.schedule(function() pcall(api.nvim_win_close, win, true) end)
    return buf, win
  end
  if win and api.nvim_win_is_valid(win) then
    vim.wo[win].linebreak, vim.wo[win].breakindent, vim.wo[win].smoothscroll = true, true, true
    vim.wo[win].winhighlight = 'NormalFloat:NormalFloat,FloatBorder:FloatBorder'
  end
  return buf, win
end

--- The hover / signature / diagnostic window belonging to the current buffer.
function M.current()
  local win = vim.b.lsp_floating_preview
  if win and api.nvim_win_is_valid(win) then return win end
end

--- Scroll that window without moving into it. Returns false when there is none.
function M.scroll(down)
  local win = M.current()
  if not win then return false end
  vim.schedule(function()
    if not api.nvim_win_is_valid(win) then return end
    api.nvim_win_call(win, function()
      local step = math.max(1, math.floor(api.nvim_win_get_height(win) / 2))
      vim.cmd('normal! ' .. step .. vim.keycode(down and '<C-e>' or '<C-y>'))
    end)
  end)
  return true
end

function M.close()
  local win = M.current()
  if win then api.nvim_win_close(win, true) end
end

--- Apply the limits to the completion documentation window.
function M.fit_doc(win)
  if not (win and api.nvim_win_is_valid(win)) then return end
  local conf = api.nvim_win_get_config(win)
  if conf.relative == '' then return end
  local max_w = cells(cfg.doc_width, math.max(20, vim.o.columns - 4))
  local max_h = cells(cfg.doc_height, math.max(3, vim.o.lines - 6))
  vim.wo[win].wrap, vim.wo[win].linebreak = true, true
  local width = math.min(api.nvim_win_get_width(win), max_w)
  api.nvim_win_set_config(win, { width = width, border = cfg.border or U.border })
  local ok, size = pcall(api.nvim_win_text_height, win, {})
  local height = math.max(1, math.min(ok and size.all or api.nvim_win_get_height(win), max_h))
  api.nvim_win_set_config(win, { height = height })
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  if not original then
    original = vim.lsp.util.open_floating_preview
    vim.lsp.util.open_floating_preview = open
  end
  -- Ecomp owns the insert-mode keys and calls scroll() itself
  local modes = vim.g.epack_ecomp and { 'n', 's' } or { 'n', 's', 'i' }
  for dir, lhs in pairs(cfg.scroll_keys or {}) do
    U.map(modes, lhs, function()
      if M.scroll(dir == 'down') then return '' end
      return lhs
    end, { expr = true, desc = 'Popup: scroll ' .. dir })
  end
  local group = api.nvim_create_augroup('epack_popups', { clear = true })
  api.nvim_create_autocmd('CompleteChanged', {
    group = group,
    callback = function()
      if cfg.hide_with_menu then
        local open_popup = M.current()
        if open_popup then
          pcall(api.nvim_win_set_config, open_popup, { hide = true })
          vim.schedule(function() pcall(api.nvim_win_close, open_popup, true) end)
        end
      end
      local function fit()
        if vim.fn.pumvisible() == 1 then M.fit_doc(vim.fn.complete_info({ 'selected' }).preview_winid) end
      end
      vim.schedule(fit)
      vim.defer_fn(fit, 180) -- again after the server has resolved the documentation
    end
  })
end

return M
