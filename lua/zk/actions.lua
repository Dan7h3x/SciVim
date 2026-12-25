--- Day-to-day shortcuts: capture, tasks, tags, dates and the backlink hint.
local config = require('zk.config')
local note = require('zk.note')
local picker = require('zk.picker')
local util = require('zk.util')
local vaults = require('zk.vault')

local M = {}

--- Today's note (or `offset` days away), created when missing. Returns its path.
local function day(vault, offset)
  local date = os.date('*t')
  date.day, date.hour = date.day + offset, 12 -- noon avoids daylight saving jumps
  local title = os.date('%Y-%m-%d', os.time(date))
  local found = note.resolve(note.all(vault), title)
  if found then return found.path end
  return require('zk.create').write(vault, config.options.daily_category, title, { draft = true, quiet = true })
end

function M.yesterday()
  local vault = vaults.current()
  if vault then util.open(day(vault, -1)) end
end

function M.tomorrow()
  local vault = vaults.current()
  if vault then util.open(day(vault, 1)) end
end

--- Add a timestamped line to today's note without leaving what you are doing.
function M.capture()
  local vault = vaults.current()
  if not vault then return end
  util.input('Capture: ', nil, function(text)
    -- go through a buffer, so unsaved edits to today's note are not lost
    local buf = vim.fn.bufadd(day(vault, 0))
    vim.fn.bufload(buf)
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { ('- %s %s'):format(os.date('%H:%M'), text) })
    vim.api.nvim_buf_call(buf, function() vim.cmd('silent write') end)
    util.notify('captured')
  end)
end

--- Turn the current line into a task, or tick and untick it.
function M.toggle()
  local line = vim.api.nvim_get_current_line()
  local new, n = line:gsub('^(%s*[-*] )%[ %]', '%1[x]')
  if n == 0 then new, n = line:gsub('^(%s*[-*] )%[[xX]%]', '%1[ ]') end
  if n == 0 then new, n = line:gsub('^(%s*[-*] )', '%1[ ] ') end
  if n == 0 then new = line:gsub('^(%s*)', '%1- [ ] ') end
  vim.api.nvim_set_current_line(new)
end

--- Put every matching line of the vault in the quickfix list.
local function collect(title, pattern)
  local vault = vaults.current()
  if not vault then return end
  local items = {}
  for _, n in ipairs(note.all(vault)) do
    local fenced = false
    for lnum, line in ipairs(vim.fn.readfile(n.path)) do
      if line:match('^%s*```') then fenced = not fenced end
      if not fenced and line:match(pattern) then
        items[#items + 1] = { filename = n.path, lnum = lnum, text = vim.trim(line) }
      end
    end
  end
  if #items == 0 then return util.notify(title .. ': none') end
  vim.fn.setqflist({}, ' ', { title = title, items = items })
  vim.cmd.copen()
end

function M.todos() collect('Open tasks', '^%s*[-*] %[ %]') end

function M.headings() collect('Headings', '^##?#? ') end

--- Add an existing (or new) tag to the current note's front matter.
function M.tag()
  local me, all = note.current()
  if not me then return end
  local buf, seen, names = vim.api.nvim_get_current_buf(), {}, {}
  for _, n in ipairs(all) do
    for _, t in ipairs(n.tags) do
      if not seen[t] then seen[t], names[#names + 1] = true, t end
    end
  end
  table.sort(names)
  names[#names + 1] = '+ new tag'
  local function add(tag)
    for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, 20, false)) do
      local list = line:match('^tags:%s*%[(.*)%]%s*$')
      if list then
        local tags = vim.split(list, ',%s*', { trimempty = true })
        if not vim.tbl_contains(tags, tag) then tags[#tags + 1] = tag end
        return vim.api.nvim_buf_set_lines(buf, i - 1, i, false, { 'tags: [' .. table.concat(tags, ', ') .. ']' })
      end
    end
    util.notify('no `tags: [...]` line in the front matter')
  end
  picker.choose('Tag', names, function(choice)
    if choice ~= '+ new tag' then return add(choice) end
    util.input('Tag name: ', nil, add)
  end)
end

--- Show "N backlinks" at the top of a note, as virtual text (never saved).
local namespace = vim.api.nvim_create_namespace('zk_backlinks')

function M.hint(buf)
  if not config.options.backlink_hint then return end
  local path = vim.api.nvim_buf_get_name(buf)
  local vault = vaults.of(path)
  if not vault then return end
  local all, me = note.all(vault), nil
  for _, n in ipairs(all) do
    if n.path == path then me = n end
  end
  vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
  if not me then return end
  -- warn about links in this note that lead nowhere
  local problems = {}
  for _, l in ipairs(note.targets(path)) do
    if not note.resolve(all, l.target) then
      problems[#problems + 1] = {
        lnum = l.lnum - 1,
        col = 0,
        message = 'broken link: ' .. l.target,
        severity = vim.diagnostic.severity.WARN,
        source = 'zk'
      }
    end
  end
  vim.diagnostic.set(namespace, buf, problems)
  local count = 0
  for _, n in ipairs(all) do
    for _, l in ipairs(n ~= me and note.targets(n.path) or {}) do
      if note.resolve(all, l.target) == me then
        count = count + 1
        break -- count notes, not links
      end
    end
  end
  vim.api.nvim_buf_set_extmark(buf, namespace, 0, 0, {
    virt_text = { { ('  %d backlink%s'):format(count, count == 1 and '' or 's'), 'Comment' } },
  })
end

return M
