--- Reading notes. The Markdown files are the only database.
local M = {}

--- A file is read again only when its size or modification time changes.
local cache = {}

local function entry(path)
  local stat = vim.uv.fs_stat(path)
  local stamp = stat and ('%d.%d.%d'):format(stat.mtime.sec, stat.mtime.nsec, stat.size) or ''
  local hit = cache[path]
  if not hit or hit.stamp ~= stamp then
    hit = { stamp = stamp, lines = stat and vim.fn.readfile(path) or {} }
    cache[path] = hit
  end
  return hit
end

--- The lines of a file (cached; do not modify the returned table).
function M.lines(path)
  return entry(path).lines
end

--- Turn one file into a table: path, category, id, title, tags.
function M.read(vault, path)
  local hit = entry(path)
  if hit.note and hit.vault == vault then return hit.note end
  local rel = vim.fs.relpath(vault, path)
  local note = { path = path, rel = rel, category = rel:match('^([^/]+)/') or '', tags = {} }
  local key -- the last front matter key, for "- item" lists under it
  local function add_tags(text)
    for tag in text:gmatch('[^%[%],%s"\']+') do note.tags[#note.tags + 1] = tag end
  end
  if hit.lines[1] == '---' then
    for i = 2, #hit.lines do
      local line = hit.lines[i]
      if line == '---' then break end
      local k, value = line:match('^([%w_-]+):%s*(.-)%s*$')
      local item = line:match('^%s*%-%s+(.+)$')
      if k then
        key = k
        if k == 'id' then note.id = value end
        if k == 'title' then note.title = value:gsub('^"(.*)"$', '%1') end
        if k == 'tags' then add_tags(value) end
      elseif item and key == 'tags' then
        add_tags(item)
      end
    end
  end
  note.title = note.title or vim.fs.basename(path):gsub('%.md$', '')
  hit.note, hit.vault = note, vault
  return note
end

--- All notes of a vault, optionally only one category.
function M.all(vault, category)
  local dir = category and vim.fs.joinpath(vault, category) or vault
  local files = vim.fn.globpath(dir, '**/*.md', false, true)
  return vim.iter(files):map(function(path) return M.read(vault, path) end):totable()
end

--- The note in the current buffer, plus every note and the vault.
function M.current()
  local vault = require('zk.vault').current()
  if not vault then return end
  local all, here = M.all(vault), vim.api.nvim_buf_get_name(0)
  for _, note in ipairs(all) do
    if note.path == here then return note, all, vault end
  end
  require('zk.util').notify('this buffer is not a saved note')
end

--- Find by id, then by title, then by title ignoring case. "#heading" is ignored.
function M.resolve(all, target)
  target = vim.trim((target:gsub('#.*$', '')))
  for _, key in ipairs({ 'id', 'title' }) do
    for _, note in ipairs(all) do
      if note[key] == target then return note end
    end
  end
  local lower = vim.fn.tolower(target)
  for _, note in ipairs(all) do
    if vim.fn.tolower(note.title) == lower then return note end
  end
end

function M.link(note)
  return ('[[%s|%s]]'):format(note.id or note.title, note.title)
end

--- Links written in a file. Code blocks and inline code are examples, so skip them.
function M.targets(path)
  local out, fenced = {}, false
  for lnum, line in ipairs(M.lines(path)) do
    if line:match('^%s*```') then fenced = not fenced end
    local prose = fenced and '' or line:gsub('`[^`]*`', '')
    for target in prose:gmatch('%[%[([^%]|#\n]+)') do
      out[#out + 1] = { target = target, lnum = lnum, text = line }
    end
  end
  return out
end

return M
