--- How notes connect: backlinks, orphans, broken links and suggestions.
local note = require('zk.note')
local picker = require('zk.picker')
local util = require('zk.util')

local M = {}

--- For every note, the set of notes it links to.
local function outgoing(all)
  local out = {}
  for _, n in ipairs(all) do
    out[n] = {}
    for _, l in ipairs(note.targets(n.path)) do
      local hit = note.resolve(all, l.target)
      if hit and hit ~= n then out[n][hit] = true end
    end
  end
  return out
end

local function quickfix(title, items)
  if #items == 0 then return util.notify(title .. ': none') end
  vim.fn.setqflist({}, ' ', { title = title, items = items })
  vim.cmd.copen()
end

function M.links()
  local me, all = note.current()
  if me then picker.notes('Links', vim.tbl_keys(outgoing(all)[me])) end
end

function M.backlinks()
  local me, all = note.current()
  if not me then return end
  local out = outgoing(all)
  picker.notes('Backlinks', vim.tbl_filter(function(n) return out[n][me] end, all))
end

--- Notes with no links in or out.
function M.orphans()
  local vault = require('zk.vault').current()
  if not vault then return end
  local all, linked = note.all(vault), {}
  for from, targets in pairs(outgoing(all)) do
    for to in pairs(targets) do linked[from], linked[to] = true, true end
  end
  picker.notes('Orphans', vim.tbl_filter(function(n) return not linked[n] end, all))
end

function M.broken()
  local vault = require('zk.vault').current()
  if not vault then return end
  local all, items = note.all(vault), {}
  for _, n in ipairs(all) do
    for _, l in ipairs(note.targets(n.path)) do
      if not note.resolve(all, l.target) then
        items[#items + 1] = { filename = n.path, lnum = l.lnum, text = l.text }
      end
    end
  end
  quickfix('Broken links', items)
end

--- Lines that name this note without linking to it.
function M.mentions()
  local me, all = note.current()
  if not me then return end
  local items = {}
  for _, n in ipairs(all) do
    if n.path ~= me.path then
      local fences = 0
      for lnum, line in ipairs(vim.fn.readfile(n.path)) do
        if line == '---' then
          fences = fences + 1
        elseif fences >= 2 and line:gsub('%[%[.-%]%]', ''):lower():find(me.title:lower(), 1, true) then
          items[#items + 1] = { filename = n.path, lnum = lnum, text = line }
        end
      end
    end
  end
  quickfix('Unlinked mentions', items)
end

local function words(text)
  local set = {}
  for w in vim.fn.tolower(text):gmatch('[^%s%p]+') do
    if #w > 3 then set[w] = true end
  end
  return set
end

local function shared(a, b)
  return vim.iter(vim.tbl_keys(a)):fold(0, function(sum, k) return sum + (b[k] and 1 or 0) end)
end

local function profile(n)
  local tags = {}
  for _, t in ipairs(n.tags) do tags[t] = true end
  return { tags = tags, title = words(n.title), body = words(table.concat(vim.fn.readfile(n.path), '\n')) }
end

--- Related but unlinked notes; the pick is added under "## Related".
function M.suggest()
  local me, all = note.current()
  if not me then return end
  local linked, mine, found, score = outgoing(all)[me], profile(me), {}, {}
  for _, n in ipairs(all) do
    if n.path ~= me.path and not linked[n] then
      local other = profile(n)
      score[n] = 5 * shared(mine.tags, other.tags) + 3 * shared(mine.title, other.title)
          + math.min(shared(mine.body, other.body), 10) + (n.category == me.category and 1 or 0)
      if score[n] >= 3 then found[#found + 1] = n end
    end
  end
  table.sort(found, function(a, b) return score[a] > score[b] end)
  local buf = vim.api.nvim_get_current_buf()
  picker.notes('Related', found, function(n)
    local lines, at = vim.api.nvim_buf_get_lines(buf, 0, -1, false), nil
    for i, line in ipairs(lines) do
      if line == '## Related' then at = i end
    end
    local item = '- ' .. note.link(n)
    if not at then return vim.api.nvim_buf_set_lines(buf, -1, -1, false, { '', '## Related', '', item }) end
    while lines[at + 1] == '' or (lines[at + 1] or ''):match('^%- ') do at = at + 1 end
    vim.api.nvim_buf_set_lines(buf, at, at, false, { item })
  end)
end

return M
