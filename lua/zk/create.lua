--- Creating, moving and renaming notes.
local config = require('zk.config')
local note = require('zk.note')
local picker = require('zk.picker')
local util = require('zk.util')
local vaults = require('zk.vault')

local M = {}
local NEW = '+ new category'

--- Choose one of the vault's subdirectories, or name a new one.
function M.ask_category(vault, fn)
  local list = vaults.categories(vault)
  -- put the current note's category first
  local mine = (vim.fs.relpath(vault, vim.api.nvim_buf_get_name(0)) or ''):match('^([^/]+)/')
  if mine then
    list = vim.tbl_filter(function(c) return c ~= mine end, list)
    table.insert(list, 1, mine)
  end
  list[#list + 1] = NEW
  picker.choose('Category', list, function(choice)
    if choice ~= NEW then return fn(choice) end
    util.input('Category name: ', nil, fn)
  end)
end

--- Timestamp id, moved forward until no note in the vault uses it.
local function new_id(vault)
  local used = {}
  for _, n in ipairs(note.all(vault)) do used[n.id or ''] = true end
  local time = os.time()
  while used[os.date('%Y%m%d%H%M%S', time)] do time = time + 1 end
  return os.date('%Y%m%d%H%M%S', time)
end

--- "Hello, World!" -> "hello-world"; letters from any language are kept.
local function slug(title)
  local s = vim.fn.tolower(title):gsub('[%p%s%c]+', '-'):gsub('^%-+', ''):gsub('%-+$', '')
  return s ~= '' and s or 'note'
end

--- A template is .templates/<category>.md in the vault (or templates/ beside it).
local function template(vault, category)
  for _, dir in ipairs({ vault .. '/.templates', vim.fs.dirname(vault) .. '/templates' }) do
    local path = vim.fs.joinpath(dir, category .. '.md')
    if vim.uv.fs_stat(path) then return vim.fn.readfile(path) end
  end
  return { '' }
end

--- Write <vault>/<category>/<slug>.md and return its path.
--- opts: body (list of lines), draft (boolean), quiet (do not open it)
function M.write(vault, category, title, opts)
  opts = opts or {}
  if category:match('[/\\]') or category:match('^%.') then
    return util.notify('invalid category name', vim.log.levels.ERROR)
  end
  local dir = vim.fs.joinpath(vault, category)
  vim.fn.mkdir(dir, 'p')
  local base, path, i = slug(title), nil, 1
  repeat
    path = vim.fs.joinpath(dir, base .. (i > 1 and '-' .. i or '') .. '.md')
    i = i + 1
  until not vim.uv.fs_stat(path) -- never overwrite a file
  local lines = { '---', 'id: ' .. new_id(vault), 'title: "' .. title:gsub('"', "'") .. '"',
    'date: ' .. os.date('%Y-%m-%d'), 'tags: []' }
  if opts.draft then lines[#lines + 1] = 'draft: true' end
  vim.list_extend(lines, { '---', '' })
  vim.list_extend(lines, opts.body or template(vault, category))
  vim.fn.writefile(lines, path)
  if not opts.quiet then util.open(path) end
  return path
end

--- `category` is optional; without it you are asked.
function M.new(category, title)
  local vault = vaults.current()
  if not vault then return end
  local function with_title(t)
    local same = note.resolve(note.all(vault), t)
    if same then
      util.notify('a note with this title exists')
      return util.open(same.path)
    end
    if category then return M.write(vault, category, t) end
    M.ask_category(vault, function(c) M.write(vault, c, t) end)
  end
  if title then return with_title(title) end
  util.input('Title: ', nil, with_title)
end

--- One note per day. It starts as a draft so it is not published by accident.
function M.daily()
  local vault = vaults.current()
  if not vault then return end
  local today = os.date('%Y-%m-%d')
  local found = note.resolve(note.all(vault), today)
  if found then return util.open(found.path) end
  M.write(vault, config.options.daily_category, today, { draft = true })
end

--- Move selected lines into a new note and leave a link behind.
function M.extract(first, last)
  local vault = vaults.current()
  if not vault then return end
  local buf = vim.api.nvim_get_current_buf()
  local body = vim.api.nvim_buf_get_lines(buf, first - 1, last, false)
  util.input('New note title: ', nil, function(title)
    M.ask_category(vault, function(category)
      local path = M.write(vault, category, title, { body = body, quiet = true })
      if not path then return end
      vim.api.nvim_buf_set_lines(buf, first - 1, last, false, { note.link(note.read(vault, path)) })
    end)
  end)
end

--- Change category. [[id]] links keep working.
function M.move(category)
  local me, _, vault = note.current()
  if not me then return end
  local function go(c)
    local dest = vim.fs.joinpath(vault, c, vim.fs.basename(me.path))
    if vim.uv.fs_stat(dest) then return util.notify('a file is already there', vim.log.levels.ERROR) end
    vim.cmd.write()
    vim.fn.mkdir(vim.fs.dirname(dest), 'p')
    local old = vim.api.nvim_get_current_buf()
    if vim.fn.rename(me.path, dest) ~= 0 then return util.notify('move failed', vim.log.levels.ERROR) end
    util.open(dest)
    vim.api.nvim_buf_delete(old, { force = true })
  end
  if category then return go(category) end
  M.ask_category(vault, go)
end

--- Delete the current note, after saying who links to it.
function M.delete()
  local me, all = note.current()
  if not me then return end
  local users = vim.tbl_filter(function(n)
    if n.path == me.path then return false end
    return vim.iter(note.targets(n.path)):any(function(l) return note.resolve(all, l.target) == me end)
  end, all)
  local warning = #users > 0 and ('\n%d note(s) link here and will break.'):format(#users) or ''
  if vim.fn.confirm('Delete "' .. me.title .. '"?' .. warning, '&Yes\n&No', 2) ~= 1 then return end
  local buf = vim.api.nvim_get_current_buf()
  if vim.fn.delete(me.path) ~= 0 then return util.notify('delete failed', vim.log.levels.ERROR) end
  vim.api.nvim_buf_delete(buf, { force = true })
end

--- Retitle the current note and update link labels that used the old title.
function M.rename()
  local me, all = note.current()
  if not me or not me.id then return end
  if #vim.fn.getbufinfo({ bufmodified = 1 }) > 0 then return util.notify('save all files first') end
  util.input('New title: ', me.title, function(title)
    if title == me.title or title:find('["%[%]|]') then return end
    local new_link = ('[[%s|%s]]'):format(me.id, title)
    for _, n in ipairs(all) do
      local fences, changed = 0, false
      local lines = vim.tbl_map(function(line)
        local out = line
        if line == '---' then fences = fences + 1 end
        if n.path == me.path and fences == 1 and line:match('^title:') then out = 'title: "' .. title .. '"' end
        for _, old in ipairs({ note.link(me), '[[' .. me.title .. ']]' }) do
          -- vim.pesc escapes the text so gsub treats it literally
          out = out:gsub(vim.pesc(old), (new_link:gsub('%%', '%%%%')))
        end
        changed = changed or out ~= line
        return out
      end, vim.fn.readfile(n.path))
      if changed then vim.fn.writefile(lines, n.path) end
    end
    vim.cmd.checktime()
  end)
end

return M
