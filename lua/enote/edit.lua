-- Enote edits: creating notes from templates and changing notes without breaking links.
local index = require('enote.index')
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

--- A safe vault-relative note path, or nil when it would leave the vault.
function M.clean(rel)
  local parts = {}
  for part in (rel or ''):gsub('\\', '/'):gmatch('[^/]+') do
    part = vim.trim((part:gsub('[%c<>:"|?*%[%]#^]', '')))
    if part == '..' then return nil end
    if part ~= '' and part ~= '.' then parts[#parts + 1] = part end
  end
  if #parts == 0 then return nil end
  return (table.concat(parts, '/'):gsub('%.md$', ''))
end

local function day(offset, from)
  local t = os.date('*t', from)
  return os.time({ year = t.year, month = t.month, day = t.day + offset, hour = 12 })
end
M.day = day

--- Fill {{title}} {{category}} {{date}} {{time}} {{yesterday}} {{tomorrow}} {{date:%d %B}}.
--- Returns lines and the position of {{cursor}}.
function M.expand(lines, ctx)
  local now = ctx.when or os.time()
  local values = { title = ctx.title, category = ctx.category, date = os.date('%Y-%m-%d', now), time = os.date('%H:%M'),
    yesterday = os.date('%Y-%m-%d', day(-1, now)), tomorrow = os.date('%Y-%m-%d', day(1, now)) }
  local out, cursor = {}, nil
  for i, line in ipairs(lines) do
    line = line:gsub('{{%s*(%a+)(:?)([^}]*)}}', function(key, colon, fmt)
      if colon == ':' and (key == 'date' or key == 'time') then
        local ok, s = pcall(os.date, vim.trim(fmt), now)
        return ok and s or nil
      end
      return values[key]
    end)
    local at = line:find('{{cursor}}', 1, true)
    if at and not cursor then cursor = { i, at - 1 } end
    out[i] = (line:gsub('{{cursor}}', ''))
  end
  return out, cursor
end

--- The template for a note: an explicit name, else one named like the category, else the default.
function M.template(vault, category, name)
  local dir = vault.path .. '/' .. vault.opts.templates
  local tries = name and { name } or {}
  if not name then
    local c = category
    while c ~= '' and c ~= '.' do
      tries[#tries + 1] = c
      c = fs.dirname(c)
    end
    tries[#tries + 1] = 'default'
  end
  for _, t in ipairs(tries) do
    local lines = index.read(dir .. '/' .. t .. '.md')
    if lines then
      if lines[#lines] == '' then lines[#lines] = nil end
      return lines
    end
  end
  return not name and vim.split(vault.opts.template, '\n') or nil
end

--- Create a note unless it exists. Returns path, created, cursor.
function M.create(vault, rel, opts)
  opts = opts or {}
  rel = M.clean(rel)
  if not rel then return nil, false end
  local path = vault.path .. '/' .. rel .. '.md'
  if uv.fs_stat(path) then return path, false end
  local category = fs.dirname(rel) == '.' and '' or fs.dirname(rel)
  local lines, cursor = M.expand(opts.lines or M.template(vault, category, opts.template),
    { title = opts.title or fs.basename(rel), category = category, when = opts.when })
  vim.fn.mkdir(fs.dirname(path), 'p')
  local fd = io.open(path, 'wbx')
  if not fd then return nil, false end
  fd:write(table.concat(lines, '\n') .. '\n')
  fd:close()
  vault:refresh(true)
  return path, true, cursor
end

--- changes: { { path, lnum, col, end_col, text } }. Loaded buffers are edited in place
--- (and saved if they had no unsaved work); other files are rewritten.
function M.apply(changes)
  local by_file = {}
  for _, c in ipairs(changes) do
    by_file[c.path] = by_file[c.path] or {}
    table.insert(by_file[c.path], c)
  end
  local count, unsaved, failed = 0, 0, {}
  for path, list in pairs(by_file) do
    table.sort(list, function(a, b) if a.lnum == b.lnum then return a.col > b.col end return a.lnum > b.lnum end)
    local buf = index.loaded_buf(path)
    if buf then
      -- never edit stale text: pick up changes made outside Neovim first
      if not vim.bo[buf].modified then pcall(vim.cmd, 'silent! checktime ' .. buf) end
      local dirty = vim.bo[buf].modified
      for _, c in ipairs(list) do
        api.nvim_buf_set_text(buf, c.lnum - 1, c.col, c.lnum - 1, c.end_col, { c.text })
      end
      if dirty then
        unsaved = unsaved + 1
      else
        local ok = pcall(api.nvim_buf_call, buf, function() vim.cmd('silent write') end)
        if not ok then failed[#failed + 1] = path end
      end
      count = count + 1
    else
      local lines, bom = index.read(path)
      if lines then
        for _, c in ipairs(list) do
          local l = lines[c.lnum]
          lines[c.lnum] = l:sub(1, c.col) .. c.text .. l:sub(c.end_col + 1)
        end
        local fd = io.open(path, 'wb')
        if fd then
          fd:write((bom and '\239\187\191' or '') .. table.concat(lines, '\n'))
          fd:close()
          count = count + 1
        else
          failed[#failed + 1] = path
        end
      else
        failed[#failed + 1] = path
      end
    end
  end
  return count, unsaved, failed
end

local function relative(from_dir, to)
  local a, b = vim.split(from_dir, '/', { trimempty = true }), vim.split(to, '/', { trimempty = true })
  local i = 1
  while a[i] and b[i] and a[i] == b[i] do i = i + 1 end
  local out = {}
  for _ = i, #a do out[#out + 1] = '..' end
  for j = i, #b do out[#out + 1] = b[j] end
  return table.concat(out, '/')
end

--- The link edits needed before `from` (a note, attachment or category) becomes `to`.
function M.plan_move(vault, from, to)
  vault:refresh(true)
  local function moved(p)
    if p == from then return to end
    if vim.startswith(p, from .. '/') then return to .. p:sub(#from + 1) end
  end
  -- how many notes carry each basename once the move is done
  local names = {}
  for path in pairs(vault.notes) do
    local n = index.lower((fs.basename(moved(path) or path):gsub('%.%w+$', '')))
    names[n] = (names[n] or 0) + 1
  end
  local changes = {}
  for _, note in ipairs(vault:list()) do
    local new_source = moved(note.path)
    for _, l in ipairs(note.links) do
      local dest = l.target ~= '' and vault:resolve(l, note.path)
      if dest then
        local new_dest = moved(dest)
        local text
        if l.kind == 'md' then
          if new_dest or new_source then
            text = relative(fs.dirname(new_source or note.path), new_dest or dest):gsub(' ', '%%20')
          end
        elseif new_dest then
          local rel = vault:rel(new_dest)
          if rel then
            local by_alias = false
            local written = index.lower((l.target:gsub('%.md$', '')))
            local old = vault:get(dest)
            for _, a in ipairs(old and old.aliases or {}) do
              if index.lower(a) == written and index.lower(old.name) ~= written then by_alias = true end
            end
            if not by_alias then
              local base = fs.basename(rel)
              if index.is_note(new_dest) then
                rel, base = rel:gsub('%.md$', ''), base:gsub('%.md$', '')
              end
              local unique = (names[index.lower(base)] or 0) <= 1
              text = (l.target:find('/') or not unique) and rel or base
            end
          end
        end
        local current = l.kind == 'md' and note.lines[l.lnum]:sub(l.tcol + 1, l.tend) or l.target
        if text and text ~= current and vim.uri.decode(text) ~= vim.uri.decode(current) then
          changes[#changes + 1] = { path = note.path, lnum = l.lnum, col = l.tcol, end_col = l.tend, text = text }
        end
      end
    end
  end
  return changes
end

--- Rename or move a note and rewrite the links to it. Returns ok, message.
function M.move(vault, from, to)
  if from == to then return false, 'same name' end
  if not vault:rel(to) then return false, 'target is outside the vault' end
  local same_file = index.lower(from) == index.lower(to)
  if uv.fs_stat(to) and not same_file then return false, 'already exists: ' .. to end
  local buf = index.loaded_buf(from)
  if buf and vim.bo[buf].modified then
    local ok, e = pcall(api.nvim_buf_call, buf, function() vim.cmd('silent write') end)
    if not ok then return false, 'could not save first: ' .. tostring(e) end
  end
  local changes = M.plan_move(vault, from, to)
  vim.fn.mkdir(fs.dirname(to), 'p')
  -- links first, while every path still exists
  local count, unsaved, failed = M.apply(changes)
  local ok, e = uv.fs_rename(from, to)
  if not ok then return false, e end
  if buf then
    api.nvim_buf_set_name(buf, to)
    api.nvim_buf_call(buf, function() vim.cmd('silent! write!') end)
    local old = vim.fn.bufnr('^' .. vim.fn.fnameescape(from) .. '$')
    if old > 0 and old ~= buf then pcall(api.nvim_buf_delete, old, { force = true }) end
  end
  vault:refresh(true)
  local msg = ('%d link(s) updated in %d note(s)'):format(#changes, count)
  if unsaved > 0 then msg = msg .. (', %d left unsaved (:wall)'):format(unsaved) end
  if #failed > 0 then msg = msg .. ', FAILED: ' .. table.concat(failed, ', ') end
  return true, msg
end

--- Rename a tag (and its children: #a -> #b also turns #a/x into #b/x).
function M.rename_tag(vault, old, new)
  new = vim.trim(new):gsub('^#', '')
  if not new:match('^[%w_/\128-\255%-]+$') or not new:find('[^%d/]') then return false, 'not a valid tag' end
  local changes = {}
  for tag, uses in pairs(vault:tags()) do
    if tag == old or vim.startswith(tag, old .. '/') then
      for _, u in ipairs(uses) do
        changes[#changes + 1] = { path = u.path, lnum = u.lnum, col = u.col, end_col = u.end_col, text = new .. tag:sub(#old + 1) }
      end
    end
  end
  local count = M.apply(changes)
  vault:refresh(true)
  return true, ('%d tag(s) renamed in %d note(s)'):format(#changes, count)
end

return M
