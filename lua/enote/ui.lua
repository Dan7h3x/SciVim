-- Enote interface: link/tag highlighting, diagnostics and the backlinks sidebar.
local U = require('epack.util')
local index = require('enote.index')
local api, fs = vim.api, vim.fs
local M = {}
local ns = api.nvim_create_namespace('enote')
local diag_ns = api.nvim_create_namespace('enote_links')
local side_ns = api.nvim_create_namespace('enote_side')

--- Conceal link syntax, color links and tags, and report broken links.
--- The cursor line stays raw because 'concealcursor' is empty.
function M.render(vault, buf, cfg)
  if not api.nvim_buf_is_valid(buf) then return end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local path = fs.normalize(api.nvim_buf_get_name(buf), { expand_env = false })
  local note = index.parse(api.nvim_buf_get_lines(buf, 0, -1, false))
  local diags = {}
  local function mark(lnum, col, end_col, opts)
    opts.end_col = end_col
    pcall(api.nvim_buf_set_extmark, buf, ns, lnum - 1, col, opts)
  end
  local conceal = cfg.conceal and not vim.b[buf].emd_off
  for _, l in ipairs(note.links) do
    local dest = vault:resolve(l, path)
    local hl = dest and 'EnoteLink' or 'EnoteBroken'
    if l.kind == 'wiki' then
      mark(l.lnum, l.col, l.end_col, { hl_group = hl, priority = 200 })
      if conceal then
        local line = note.lines[l.lnum]
        local open = l.col + (l.embed and 3 or 2)
        local pipe = l.alias and line:find('|', open + 1, true)
        mark(l.lnum, l.col, pipe and pipe or open, { conceal = '' })
        mark(l.lnum, l.end_col - 2, l.end_col, { conceal = '' })
      end
    end
    if not dest and cfg.diagnostics then
      diags[#diags + 1] = { lnum = l.lnum - 1, col = l.col, end_col = l.end_col, severity = vim.diagnostic.severity.HINT,
        message = 'note does not exist: ' .. l.target, source = 'enote' }
    end
  end
  for _, t in ipairs(note.tags) do
    mark(t.lnum, t.lnum < note.body and t.col or t.col - 1, t.end_col, { hl_group = 'EnoteTag', priority = 200 })
  end
  if vim.bo[buf].buftype == '' then vim.diagnostic.set(diag_ns, buf, diags) end
end

-- sidebar ------------------------------------------------------------------
local side = {} -- win, buf, rows, path, vault

local function side_open() return side.win and api.nvim_win_is_valid(side.win) end
M.side = side

function M.fill(vault, path)
  if not side_open() or not vault:get(path) then return end
  side.path, side.vault = path, vault
  local note = vault:get(path)
  local lines, rows, heads = {}, {}, {}
  local function put(text, row, hl)
    lines[#lines + 1] = text
    rows[#lines] = row
    if hl then heads[#lines] = hl end
  end
  local function group(title, list)
    put(('%s (%d)'):format(title, #list), nil, 'EpackSection')
    local last
    for _, x in ipairs(list) do
      if x.path ~= last then
        last = x.path
        put('  ' .. vault:rel(x.path):gsub('%.md$', ''), { path = x.path, lnum = x.lnum }, 'EpackAccent')
      end
      put('    ' .. x.text, { path = x.path, lnum = x.lnum, col = x.col })
    end
    put('')
  end
  put(note.title or note.name, nil, 'EpackTitle')
  local cat = vault:category(path)
  put(cat == '' and '(vault root)' or cat, nil, 'EpackMuted')
  put('')
  group('Backlinks', vault:backlinks(path))
  group('Unlinked mentions', vault:mentions(path, 50))
  local outgoing, seen = {}, {}
  for _, l in ipairs(note.links) do
    local dest = l.target ~= '' and vault:resolve(l, path)
    local key = dest or l.target
    if l.target ~= '' and not seen[key] then
      seen[key] = true
      outgoing[#outgoing + 1] = { dest = dest, name = dest and vault:rel(dest):gsub('%.md$', '') or l.target .. '  (missing)' }
    end
  end
  put(('Outgoing (%d)'):format(#outgoing), nil, 'EpackSection')
  for _, o in ipairs(outgoing) do put('  ' .. o.name, o.dest and { path = o.dest, lnum = 1 }) end
  put('')
  put('Outline', nil, 'EpackSection')
  for _, h in ipairs(note.headings) do put(string.rep('  ', h.level) .. h.text, { path = path, lnum = h.lnum }) end
  for i, l in ipairs(lines) do lines[i] = l:gsub('[\r\n]', ' ') end
  side.rows = rows
  U.set_lines(side.buf, lines)
  api.nvim_buf_clear_namespace(side.buf, side_ns, 0, -1)
  for i, hl in pairs(heads) do api.nvim_buf_set_extmark(side.buf, side_ns, i - 1, 0, { end_col = #lines[i], hl_group = hl }) end
end

local function jump(how)
  local row = side.rows and side.rows[api.nvim_win_get_cursor(0)[1]]
  if not row then return end
  local win = U.edit_win()
  api.nvim_set_current_win(win)
  vim.cmd("normal! m'")
  if how then vim.cmd(how) end
  vim.cmd.edit(vim.fn.fnameescape(row.path))
  pcall(api.nvim_win_set_cursor, 0, { row.lnum, row.col or 0 })
  vim.cmd('normal! zvzz')
end

function M.toggle_side(vault, path, width)
  if side_open() then
    api.nvim_win_close(side.win, true)
    return
  end
  local prev = api.nvim_get_current_win()
  side.buf = U.scratch({}, 'enote')
  vim.cmd('botright vsplit')
  side.win = api.nvim_get_current_win()
  api.nvim_win_set_buf(side.win, side.buf)
  api.nvim_win_resize(side.win, width, -1)
  local wo = vim.wo[side.win][0]
  wo.number, wo.relativenumber, wo.signcolumn, wo.wrap, wo.winfixwidth, wo.cursorline = false, false, 'no', false, true, true
  local function map(lhs, fn, desc) U.map('n', lhs, fn, { buffer = side.buf, nowait = true, desc = 'Enote: ' .. desc }) end
  map('<CR>', function() jump() end, 'open')
  map('v', function() jump('vsplit') end, 'open in vsplit')
  map('s', function() jump('split') end, 'open in split')
  map('q', function() api.nvim_win_close(side.win, true) end, 'close')
  map('R', function() vault:refresh(true) M.fill(side.vault, side.path) end, 'refresh')
  api.nvim_set_current_win(prev)
  M.fill(vault, path)
end

M.is_side_open = side_open
return M
