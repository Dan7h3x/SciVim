--- Working with [[links]]: insert, follow, preview and complete.
local note = require('zk.note')
local picker = require('zk.picker')
local util = require('zk.util')
local vaults = require('zk.vault')

local M = {}

--- The target of the link under the cursor.
local function under_cursor()
  local line, col = vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2] + 1
  local from = 1
  while true do
    local s, e, target = line:find('%[%[([^%]|]+)[^%]]*%]%]', from)
    if not s then return end
    if col >= s and col <= e then return target end
    from = e + 1
  end
end

--- Pick a note and insert a link after the cursor. Same category is listed first.
function M.insert()
  local vault = vaults.current()
  if not vault then return end
  local win, here = vim.api.nvim_get_current_win(), vim.api.nvim_buf_get_name(0)
  local mine = (vim.fs.relpath(vault, here) or ''):match('^([^/]+)/')
  local first, rest = {}, {}
  for _, n in ipairs(note.all(vault)) do
    if n.path ~= here then table.insert(n.category == mine and first or rest, n) end
  end
  vim.list_extend(first, rest)
  picker.notes('Insert link', first, function(n)
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_put({ note.link(n) }, 'c', true, true)
  end)
end

function M.follow()
  local target, vault = under_cursor(), vaults.current()
  if not target or not vault then return util.notify('no link under cursor') end
  local found = note.resolve(note.all(vault), target)
  if found then
    util.open(found.path)
    local heading = target:match('#(.+)$')
    -- \V: search the heading text literally
    if heading then vim.fn.search('\\V\\^#\\+ ' .. vim.fn.escape(vim.trim(heading), '\\'), 'w') end
    return
  end
  if vim.fn.confirm('Create "' .. target .. '"?', '&Yes\n&No') == 1 then
    require('zk.create').new(nil, target)
  end
end

--- Floating preview of the linked note.
function M.hover()
  local target, vault = under_cursor(), vaults.current()
  if not target or not vault then return util.notify('no link under cursor') end
  local found = note.resolve(note.all(vault), target)
  if not found then return util.notify('unresolved link') end
  vim.lsp.util.open_floating_preview(vim.fn.readfile(found.path, '', 30), 'markdown', { border = 'rounded', max_width = 80 })
end

function M.yank()
  local me = note.current()
  if not me then return end
  local text = note.link(me)
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, '+', text) -- the system clipboard may not exist
  util.notify('copied ' .. text)
end

--- 'omnifunc' is called twice: to find where the word starts, then for matches.
function M.omnifunc(findstart, base)
  if findstart == 1 then
    local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
    local start = before:match('.*%[%[()')
    return start and start - 1 or -3 -- -3: cancel silently
  end
  local vault, out = vaults.current(), {}
  for _, n in ipairs(vault and note.all(vault) or {}) do
    if n.title:lower():find(base:lower(), 1, true) then
      out[#out + 1] = { word = note.link(n):sub(3), abbr = n.title, menu = n.category }
    end
  end
  return out
end

return M
