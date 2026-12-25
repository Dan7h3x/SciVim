--- Finding notes. Every function takes an optional category.
local note = require('zk.note')
local picker = require('zk.picker')
local util = require('zk.util')
local vaults = require('zk.vault')

local M = {}

local function list(category)
  local vault = vaults.current()
  return vault and note.all(vault, category) or {}, vault
end

--- Main picker. ctrl-l inserts a link; ctrl-n creates a note from the query.
function M.find(category)
  local notes, vault = list(category)
  if not vault then return end
  picker.notes('Notes', notes, nil, {
    ['ctrl-l'] = function(n)
      if n then vim.api.nvim_put({ note.link(n) }, 'c', true, true) end
    end,
    ['ctrl-n'] = function(_, query)
      if query and query ~= '' then require('zk.create').new(category, query) end
    end,
  })
end

function M.recent(category)
  local notes = list(category)
  table.sort(notes, function(a, b) return vim.fn.getftime(a.path) > vim.fn.getftime(b.path) end)
  picker.notes('Recent', notes)
end

function M.grep(category)
  local vault = vaults.current()
  if vault then picker.grep(category and vim.fs.joinpath(vault, category) or vault) end
end

function M.tags()
  local by = {}
  for _, n in ipairs((list())) do
    for _, tag in ipairs(n.tags) do
      by[tag] = by[tag] or {}
      table.insert(by[tag], n)
    end
  end
  local names = vim.tbl_keys(by)
  table.sort(names)
  picker.choose('Tag', names, function(tag) picker.notes('#' .. tag, by[tag]) end)
end

function M.random()
  local notes = list()
  if #notes == 0 then return end
  math.randomseed(vim.uv.hrtime())
  util.open(notes[math.random(#notes)].path)
end

function M.stats()
  local vault = vaults.current()
  if not vault then return end
  local out = {}
  for _, c in ipairs(vaults.categories(vault)) do out[#out + 1] = c .. ': ' .. #note.all(vault, c) end
  util.notify(table.concat(out, ', '))
end

return M
