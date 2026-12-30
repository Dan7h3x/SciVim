-- Eqf: quickfix/location list with preview, filtering, history and editing in place.
local U = require('epack.util')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local defaults = {
  preview = false, -- open the preview automatically
  keys = { qf = '<leader>q', loc = '<leader>Q' },
}
local cfg
local preview = { win = nil }

local function info(win)
  local w = vim.fn.getwininfo(win or api.nvim_get_current_win())[1]
  return w, w and w.loclist == 1
end

local function get(win)
  local _, loc = info(win)
  if loc then return vim.fn.getloclist(win, { items = 1, title = 1 }) end
  return vim.fn.getqflist({ items = 1, title = 1 })
end

--- Push a new list so that `<` brings the previous one back.
local function push(win, items, title)
  local _, loc = info(win)
  local what = { items = items, title = title }
  if loc then vim.fn.setloclist(win, {}, ' ', what) else vim.fn.setqflist({}, ' ', what) end
end

local function item_name(it)
  local name = it.bufnr > 0 and api.nvim_buf_get_name(it.bufnr) or ''
  return name == '' and '' or vim.fn.fnamemodify(name, ':~:.')
end

function M.textfunc(args)
  local list = args.quickfix == 1 and vim.fn.getqflist({ id = args.id, items = 1 }).items
      or vim.fn.getloclist(args.winid, { id = args.id, items = 1 }).items
  local places, width = {}, 0
  for i = args.start_idx, args.end_idx do
    local it = list and list[i]
    local name = item_name(it)
    if #name > 40 then name = '…' .. name:sub(-39) end
    places[i] = it.valid == 1 and ('%s:%d'):format(name, it.lnum) or ''
    width = math.max(width, api.nvim_strwidth(places[i]))
  end
  local out = {}
  for i = args.start_idx, args.end_idx do
    local it = list and list[i]
    local kind = it and it.type ~= '' and (it.type:upper() .. ' ') or ''
    out[#out + 1] = it and places[i] .. string.rep(' ', width - api.nvim_strwidth(places[i])) .. ' │ ' .. kind
        .. vim.trim((it.text:gsub('\n', ' ')))
  end
  return out
end

function M.toggle(loc)
  for _, w in ipairs(vim.fn.getwininfo()) do
    if w.tabnr == vim.fn.tabpagenr() and w.quickfix == 1 and (w.loclist == 1) == (loc or false) then
      return api.nvim_win_close(w.winid, false)
    end
  end
  if loc then
    if vim.fn.getloclist(0, { size = 0 }).size == 0 then return U.notify('location list is empty', nil, 'Eqf') end
    vim.cmd.lopen()
  else
    vim.cmd('botright copen')
  end
end

local function close_preview()
  if preview.win and api.nvim_win_is_valid(preview.win) then api.nvim_win_close(preview.win, true) end
  preview.win = nil
end

function M.preview()
  local win = api.nvim_get_current_win()
  local it = get(win).items[api.nvim_win_get_cursor(win)[1]]
  close_preview()
  if not it or it.valid ~= 1 or it.bufnr <= 0 then return end
  local ok = pcall(vim.fn.bufload, it.bufnr)
  if not ok then return end
  local total = api.nvim_buf_line_count(it.bufnr)
  local height = math.min(15, math.max(3, api.nvim_win_get_position(win)[1] - 3))
  preview.win = api.nvim_open_win(it.bufnr, false, {
    relative = 'win',
    win = win,
    anchor = 'SW',
    row = -1,
    col = 0,
    width = math.max(20, api.nvim_win_get_width(win) - 2),
    height = height,
    border = U.border,
    focusable = false,
    title = ' ' .. item_name(it) .. ' ',
    noautocmd = true
  })
  local wo = vim.wo[preview.win][0]
  wo.cursorline, wo.number, wo.winhighlight = true, true, 'CursorLine:Visual'
  api.nvim_win_set_cursor(preview.win, { math.max(1, math.min(it.lnum, total)), 0 })
  api.nvim_win_call(preview.win, function() vim.cmd('normal! zz') end)
  local lang = vim.treesitter.language.get_lang(vim.filetype.match({ buf = it.bufnr }) or '')
  if lang then pcall(vim.treesitter.start, it.bufnr, lang) end
end

--- Remove the entries under the cursor / selection.
function M.remove()
  local win = api.nvim_get_current_win()
  local a, b = vim.fn.line('.'), vim.fn.line('.')
  if vim.fn.mode():match('^[vV]') then
    a = vim.fn.line('v')
    if a > b then a, b = b, a end
    api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  end
  local list = get(win)
  for i = b, a, -1 do table.remove(list.items, i) end
  push(win, list.items, list.title)
  if #list.items > 0 then api.nvim_win_set_cursor(0, { math.min(a, #list.items), 0 }) end
end

--- Keep (or drop) entries whose path or text matches a Vim regex.
function M.filter(pattern, keep)
  local win = api.nvim_get_current_win()
  local function apply(p)
    if not p or p == '' then return end
    local ok, re = pcall(vim.regex, p)
    if not ok then return U.notify('bad pattern: ' .. p, 4, 'Eqf') end
    local list = get(win)
    local items = vim.tbl_filter(function(it)
      return (re:match_str(item_name(it) .. ' ' .. it.text) ~= nil) == keep
    end, list.items)
    push(win, items, list.title .. (keep and ' | keep ' or ' | drop ') .. p)
  end
  if pattern then return apply(pattern) end
  vim.ui.input({ prompt = keep and 'Keep matching: ' or 'Remove matching: ' }, apply)
end

local function history(step)
  local _, loc = info()
  local prefix = loc and 'l' or 'c'
  local ok = pcall(vim.cmd, prefix .. (step < 0 and 'older' or 'newer'))
  if not ok then U.notify(step < 0 and 'no older list' or 'no newer list', nil, 'Eqf') end
end

local function open(how)
  local win = api.nvim_get_current_win()
  local it = get(win).items[api.nvim_win_get_cursor(win)[1]]
  if not it or it.bufnr <= 0 then return end
  close_preview()
  api.nvim_set_current_win(U.edit_win())
  if how == 'tab' then vim.cmd('tab split') else vim.cmd(how) end
  vim.bo[it.bufnr].buflisted = true
  api.nvim_win_set_buf(0, it.bufnr)
  pcall(api.nvim_win_set_cursor, 0, { it.lnum, math.max(0, it.col - 1) })
end

--- Turn the listed lines into an editable buffer; :w writes changes back to the files.
function M.edit()
  local win = api.nvim_get_current_win()
  local entries, lines, seen = {}, {}, {}
  for _, it in ipairs(get(win).items) do
    if it.valid == 1 and it.bufnr > 0 and it.lnum > 0 then
      vim.fn.bufload(it.bufnr)
      local key = ('%s:%d'):format(item_name(it), it.lnum)
      local text = api.nvim_buf_get_lines(it.bufnr, it.lnum - 1, it.lnum, false)[1]
      if text and not seen[key] then
        seen[key] = true
        entries[key] = { buf = it.bufnr, lnum = it.lnum, text = text }
        lines[#lines + 1] = key .. '│' .. text
      end
    end
  end
  if #lines == 0 then return U.notify('nothing to edit', nil, 'Eqf') end
  close_preview()
  vim.cmd('botright new')
  local buf = api.nvim_get_current_buf()
  api.nvim_buf_set_name(buf, 'eqf://edit/' .. buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = 'acwrite', 'wipe', false
  local undo = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = undo
  vim.bo[buf].modified = false
  vim.cmd([[syntax match Comment /^.\{-}│/]])
  U.notify('edit the text after │, then :w', nil, 'Eqf')
  api.nvim_create_autocmd('BufWriteCmd', {
    buffer = buf,
    callback = function()
      local changed, skipped, touched = 0, 0, {}
      for _, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
        local key, text = line:match('^(.-:%d+)│(.*)$')
        local e = key and entries[key]
        if e and text ~= e.text then
          if api.nvim_buf_get_lines(e.buf, e.lnum - 1, e.lnum, false)[1] == e.text then
            if touched[e.buf] == nil then touched[e.buf] = not vim.bo[e.buf].modified end
            api.nvim_buf_set_text(e.buf, e.lnum - 1, 0, e.lnum - 1, #e.text, { text })
            e.text = text
            changed = changed + 1
          else
            skipped = skipped + 1
          end
        elseif not e and line ~= '' then
          skipped = skipped + 1
        end
      end
      local files = 0
      for b, save in pairs(touched) do
        vim.bo[b].buflisted = true
        files = files + 1
        -- buffers that already had unsaved work are left for the user to save
        if save then
          local ok, err = pcall(api.nvim_buf_call, b, function() vim.cmd('silent noautocmd write') end)
          if not ok then U.notify(err, 4, 'Eqf') end
        end
      end
      vim.bo[buf].modified = false
      U.notify(('changed %d line(s) in %d file(s)%s'):format(changed, files,
        skipped > 0 and (', skipped ' .. skipped) or ''), skipped > 0 and 3 or 2, 'Eqf')
    end
  })
end

local help = {
  '<CR> open   s split   v vsplit   t tab',
  'p preview   dd / d (visual) remove',
  'f keep matching   F remove matching',
  '< older list   > newer list',
  'E edit lines, then :w   q close',
}

local function attach(buf)
  local auto = cfg.preview
  api.nvim_buf_call(buf, function()
    vim.cmd([[
      syntax clear
      syntax match EqfFile /^[^│]\{-}\ze:\d\+\s*│/ nextgroup=EqfLine
      syntax match EqfLine /:\d\+/ contained
      syntax match EqfSep /│/
      syntax match DiagnosticError /│ \zsE /
      syntax match DiagnosticWarn /│ \zsW /
    ]])
  end)
  local function map(lhs, fn, mode) U.map(mode or 'n', lhs, fn, { buffer = buf, nowait = true }) end
  map('s', function() open('split') end)
  map('v', function() open('vsplit') end)
  map('t', function() open('tab') end)
  map('p', function()
    auto = not (preview.win and api.nvim_win_is_valid(preview.win))
    if auto then M.preview() else close_preview() end
  end)
  U.map('n', 'dd', M.remove, { buffer = buf })
  map('d', M.remove, 'x')
  map('f', function() M.filter(nil, true) end)
  map('F', function() M.filter(nil, false) end)
  map('<', function() history(-1) end)
  map('>', function() history(1) end)
  map('E', M.edit)
  map('q', function()
    close_preview()
    vim.cmd('close')
  end)
  map('?', function() U.float(help, { title = 'Eqf keys' }) end)
  local group = api.nvim_create_augroup('eqf_' .. buf, { clear = true })
  api.nvim_create_autocmd('CursorMoved', {
    group = group,
    buffer = buf,
    callback = function() if auto then M.preview() end end
  })
  api.nvim_create_autocmd({ 'BufLeave', 'BufWipeout', 'BufWinLeave' },
    { group = group, buffer = buf, callback = close_preview })
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  U.links({ EqfFile = 'Directory', EqfLine = 'Number', EqfSep = 'WinSeparator' })
  vim.o.quickfixtextfunc = "v:lua.require'eqf'.textfunc"
  local group = api.nvim_create_augroup('eqf', { clear = true })
  api.nvim_create_autocmd('FileType', { group = group, pattern = 'qf', callback = function(ev) attach(ev.buf) end })
  U.map('n', cfg.keys.qf, function() M.toggle(false) end, { desc = 'Eqf: quickfix' })
  U.map('n', cfg.keys.loc, function() M.toggle(true) end, { desc = 'Eqf: location list' })
end

return M
