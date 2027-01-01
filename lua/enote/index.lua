-- Enote index: parses the notes of a vault and answers questions about them.
-- A directory is a category. Columns are 0-based byte offsets throughout.
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local lower = vim.fn.tolower -- names may not be ASCII
M.lower = lower

local function is_note(path) return path:match('%.md$') ~= nil or path:match('%.markdown$') ~= nil end
M.is_note = is_note

function M.slug(s) return (lower(s):gsub('[^%w%s_%-\128-\255]', ''):gsub('%s', '-')) end

--- Blank out inline code spans without moving any column.
local function mask_code(line)
  return (line:gsub('(`+)(.-)%1', function(ticks, body) return string.rep(' ', #ticks * 2 + #body) end))
end

local function add_tag(note, tag, lnum, col)
  tag = tag:gsub('/+$', '')
  if tag == '' or not tag:find('[^%d/]') then return end
  note.tags[#note.tags + 1] = { tag = tag, lnum = lnum, col = col, end_col = col + #tag }
end

--- Frontmatter: only the YAML a note needs (title, aliases, tags).
local function frontmatter(note, lines)
  if not (lines[1] or ''):match('^%-%-%-%s*$') then return 0 end
  local last
  for i = 2, #lines do
    if lines[i]:match('^%-%-%-%s*$') or lines[i]:match('^%.%.%.%s*$') then last = i break end
  end
  if not last then return 0 end
  local key
  local function value(raw, lnum, col)
    local lead = raw:match('^[%s"\'#]*')
    local v = vim.trim(raw:sub(#lead + 1)):gsub('["\']$', '')
    if v == '' then return end
    if key == 'tags' or key == 'tag' then add_tag(note, v, lnum, col + #lead)
    elseif key == 'aliases' or key == 'alias' then note.aliases[#note.aliases + 1] = v
    elseif key == 'title' then note.title = v end
  end
  for i = 2, last - 1 do
    local line = lines[i]
    local k, after, rest = line:match('^([%w_%-]+):()%s*(.-)%s*$')
    if k then
      key = k:lower()
      if rest ~= '' then
        if key == 'title' then
          value(rest, i, 0)
        else
          local from = line:find('%[', after)
          local stop = from and (line:find('%]%s*$') or #line + 1) or #line + 1
          from = from and from + 1 or after
          for at, part in line:sub(from, stop - 1):gmatch('()([^,]+)') do value(part, i, from + at - 2) end
        end
      end
    else
      local at, item = line:match('^%s*%-%s+()(.-)%s*$')
      if at then value(item, i, at - 1) end
    end
  end
  return last
end

--- Parse the lines of one note.
function M.parse(lines)
  local note = { title = nil, aliases = {}, tags = {}, headings = {}, links = {}, tasks = {}, blocks = {}, lines = lines }
  local skip = frontmatter(note, lines)
  note.body = skip + 1
  local fence
  for i = skip + 1, #lines do
    local line = lines[i]:gsub('\r$', '')
    local ticks = line:match('^%s*(```+)') or line:match('^%s*(~~~+)')
    if fence then
      if ticks and ticks:sub(1, 1) == fence:sub(1, 1) and #ticks >= #fence then fence = nil end
    elseif ticks then
      fence = ticks
    else
      local hashes, text = line:match('^(#+)%s+(.-)%s*#*%s*$')
      if hashes and #hashes <= 6 then
        note.headings[#note.headings + 1] = { level = #hashes, text = text, lnum = i }
        if #hashes == 1 and not note.title then note.title = text end
      end
      local state, body = line:match('^%s*[-*+]%s+%[([ xX%-])%]%s+(.*)$')
      if state then
        note.tasks[#note.tasks + 1] = { lnum = i, state = state, text = body,
          due = body:match('📅%s*(%d%d%d%d%-%d%d%-%d%d)') or body:match('due:%s*(%d%d%d%d%-%d%d%-%d%d)') }
      end
      local block = line:match('%s%^([%w%-]+)%s*$')
      if block then note.blocks[block] = i end

      local masked = mask_code(line)
      -- [[target#heading|alias]] and ![[embed]]
      masked = masked:gsub('()(!?)%[%[([^%[%]]+)%]%]()', function(s, bang, inner, e)
        local dest, alias = inner:match('^([^|]*)|(.*)$')
        dest = dest or inner
        dest = dest:gsub('\\$', '') -- "\|" inside a table
        local target, anchor = dest:match('^([^#]*)#?(.*)$')
        local tstart = s - 1 + #bang + 2
        note.links[#note.links + 1] = { kind = 'wiki', embed = bang == '!', target = vim.trim(target),
          anchor = anchor ~= '' and anchor or nil, alias = alias, lnum = i, col = s - 1, end_col = e - 1,
          tcol = tstart, tend = tstart + #target }
        return string.rep(' ', e - s)
      end)
      -- [text](relative/path.md#anchor)
      masked = masked:gsub('()(!?)%[([^%[%]]*)%]%(()([^()]*)%)()', function(s, bang, label, ustart, url, e)
        if not url:match('^%a[%w+.-]+:') then
          local dest = url:match('^<([^>]*)>') or url:match('^(%S*)') or ''
          local target, anchor = dest:match('^([^#]*)#?(.*)$')
          local tstart = ustart - 1 + (url:sub(1, 1) == '<' and 1 or 0)
          note.links[#note.links + 1] = { kind = 'md', embed = bang == '!', target = vim.uri.decode(target),
            anchor = anchor ~= '' and anchor or nil, alias = label, lnum = i, col = s - 1, end_col = e - 1,
            tcol = tstart, tend = tstart + #target }
        end
        return string.rep(' ', e - s)
      end)
      masked = masked:gsub('%a[%w+.-]+://%S+', function(u) return string.rep(' ', #u) end)
      for at, tag in masked:gmatch('()#([%w_/\128-\255%-]+)') do
        if at == 1 or masked:sub(at - 1, at - 1):match('[%s(,;]') then add_tag(note, tag, i, at) end
      end
    end
  end
  return note
end

--- Lines of a file (BOM removed and remembered; CR kept so rewriting preserves it).
function M.read(path)
  local fd = io.open(path, 'rb')
  if not fd then return nil end
  local data = fd:read('*a')
  fd:close()
  local bom = data:sub(1, 3) == '\239\187\191'
  if bom then data = data:sub(4) end
  return vim.split(data, '\n', { plain = true }), bom
end

local function loaded_buf(path)
  local buf = vim.fn.bufnr('^' .. vim.fn.fnameescape(path) .. '$')
  if buf > 0 and api.nvim_buf_is_loaded(buf) then return buf end
end
M.loaded_buf = loaded_buf

local Vault = {}
Vault.__index = Vault

--- path must be absolute.
function M.vault(spec)
  return setmetatable({ name = spec.name, path = spec.path, opts = spec, notes = {}, files = {}, dirs = {}, at = -1e9 }, Vault)
end

function Vault:rel(path)
  if path == self.path then return '' end
  if vim.startswith(path, self.path .. '/') then return path:sub(#self.path + 2) end
end

function Vault:category(path) local d = fs.dirname(self:rel(path) or '') return d == '.' and '' or d end

local function ignored(self, name, rel)
  return name:sub(1, 1) == '.' or name == 'node_modules' or (rel == self.opts.templates)
end

--- Rescan. Only files whose time or size changed are parsed again.
function Vault:refresh(force)
  if not force and uv.now() - self.at < 5000 then return self end
  local notes, files, dirs = {}, {}, {}
  local function walk(dir, prefix, depth)
    local handle = uv.fs_scandir(dir)
    if not handle then return end
    while true do
      local name, kind = uv.fs_scandir_next(handle)
      if not name then break end
      local rel, full = prefix .. name, dir .. '/' .. name
      if not ignored(self, name, rel) then
        if kind == 'directory' then
          dirs[#dirs + 1] = rel
          if depth < 20 then walk(full, rel .. '/', depth + 1) end
        elseif is_note(name) then
          local st = uv.fs_stat(full) -- follows file links, never directory links
          if st and st.type == 'file' and st.size < 2 * 1024 * 1024 then
            local stamp = ('%d.%d.%d'):format(st.mtime.sec, st.mtime.nsec, st.size)
            local old = self.notes[full]
            if old and old.stamp == stamp then
              notes[full] = old
            else
              local lines = M.read(full)
              if lines then
                local n = M.parse(lines)
                n.path, n.rel, n.stamp, n.mtime = full, rel, stamp, st.mtime.sec
                n.name = name:gsub('%.%w+$', '')
                notes[full] = n
              end
            end
          end
        else
          files[rel] = full
        end
      end
    end
  end
  walk(self.path, '', 1)
  table.sort(dirs)
  self.notes, self.files, self.dirs, self.at, self.maps = notes, files, dirs, uv.now(), nil
  return self
end

--- A note as it is right now: unsaved buffer text wins over the file.
function Vault:view(note)
  local buf = loaded_buf(note.path)
  if not buf or not vim.bo[buf].modified then return note end
  local tick = api.nvim_buf_get_changedtick(buf)
  if note.live and note.live.tick == tick and note.live.buf == buf then return note.live.note end
  local n = M.parse(api.nvim_buf_get_lines(buf, 0, -1, false))
  n.path, n.rel, n.name, n.mtime = note.path, note.rel, note.name, note.mtime
  note.live = { buf = buf, tick = tick, note = n }
  return n
end

function Vault:get(path)
  local n = self.notes[path]
  return n and self:view(n)
end

--- Notes sorted by relative path.
function Vault:list()
  self:refresh()
  local out = {}
  for _, n in pairs(self.notes) do out[#out + 1] = self:view(n) end
  table.sort(out, function(a, b) return a.rel < b.rel end)
  return out
end

local function lookup(self)
  if self.maps then return self.maps end
  local maps = { rel = {}, name = {}, alias = {}, file = {} }
  local function push(t, k, v) t[k] = t[k] or {} table.insert(t[k], v) end
  for path, n in pairs(self.notes) do
    maps.rel[lower((n.rel:gsub('%.%w+$', '')))] = path
    push(maps.name, lower(n.name), path)
    for _, a in ipairs(n.aliases) do push(maps.alias, lower(a), path) end
  end
  for rel, path in pairs(self.files) do
    maps.file[lower(rel)] = path
    push(maps.file, '/' .. lower(fs.basename(rel)), path)
  end
  self.maps = maps
  return maps
end

--- Same category first, then the shortest path.
local function closest(self, list, from)
  if not list then return end
  local here = from and fs.dirname(from)
  table.sort(list, function(a, b)
    local x, y = fs.dirname(a) == here, fs.dirname(b) == here
    if x ~= y then return x end
    if #a ~= #b then return #a < #b end
    return a < b
  end)
  return list[1]
end

--- Path a link points to (note or attachment), or nil when broken.
--- link: { kind, target }; from: path of the linking note.
function Vault:resolve(link, from)
  self:refresh()
  local maps, target = lookup(self), link.target
  if target == '' then return from end
  if link.kind == 'md' then
    local base = target:sub(1, 1) == '/' and self.path or fs.dirname(from)
    local full = fs.normalize(base .. '/' .. target, { expand_env = false })
    if self.notes[full] then return full end
    if self.notes[full .. '.md'] then return full .. '.md' end
    return uv.fs_stat(full) and full or nil
  end
  local key = lower((target:gsub('^/', ''):gsub('%.md$', '')))
  if maps.rel[key] then return maps.rel[key] end
  if key:find('/') then
    local tail = {}
    for k, path in pairs(maps.rel) do
      if vim.endswith(k, '/' .. key) then tail[#tail + 1] = path end
    end
    if #tail > 0 then return closest(self, tail, from) end
  end
  return closest(self, maps.name[key], from) or closest(self, maps.alias[key], from)
    or maps.file[lower(target)] or closest(self, maps.file['/' .. lower(target)], from)
end

--- Shortest way to write a wiki link to `path`.
function Vault:link_name(path)
  local maps = lookup(self)
  local rel = self:rel(path):gsub('%.md$', '')
  local name = fs.basename(rel)
  local same = maps.name[lower(name)]
  return (same and #same > 1) and rel or name
end

--- Links from other notes (and this one) that point at `path`.
function Vault:backlinks(path)
  local out = {}
  for _, n in ipairs(self:list()) do
    for _, l in ipairs(n.links) do
      if l.target ~= '' and self:resolve(l, n.path) == path then
        out[#out + 1] = { path = n.path, lnum = l.lnum, col = l.col, end_col = l.end_col, text = vim.trim(n.lines[l.lnum]), link = l }
      end
    end
  end
  return out
end

--- Places that name this note without linking to it.
function Vault:mentions(path, limit)
  local target = self:get(path)
  if not target then return {} end
  local words = {}
  for _, w in ipairs(vim.list_extend({ target.name, target.title }, target.aliases)) do
    if w and vim.fn.strchars(w) >= 3 then words[#words + 1] = lower(w) end
  end
  local function wordy(c) return c:match('[%w_\128-\255]') ~= nil end
  local out = {}
  for _, n in ipairs(self:list()) do
    if n.path ~= path then
      local taken = {}
      for _, l in ipairs(n.links) do taken[l.lnum] = taken[l.lnum] or {} table.insert(taken[l.lnum], l) end
      local fenced = false
      for i = n.body, #n.lines do
        local line = n.lines[i]
        if line:match('^%s*```') or line:match('^%s*~~~') then fenced = not fenced end
        if not fenced and not line:match('^#+%s') then
          local hay = line:lower() -- byte-for-byte with `line`, so columns stay right
          for _, w in ipairs(words) do
            local a, b = hay:find(w:lower(), 1, true)
            local inside = false
            for _, l in ipairs(taken[i] or {}) do
              if a and a - 1 < l.end_col and b > l.col then inside = true end
            end
            if a and not inside and not wordy(hay:sub(a - 1, a - 1)) and not wordy(hay:sub(b + 1, b + 1)) then
              out[#out + 1] = { path = n.path, lnum = i, col = a - 1, end_col = b, text = vim.trim(line) }
              break
            end
          end
        end
        if limit and #out >= limit then return out end
      end
    end
  end
  return out
end

--- tag -> list of { path, lnum, col, end_col, tag }
function Vault:tags()
  local out = {}
  for _, n in ipairs(self:list()) do
    for _, t in ipairs(n.tags) do
      out[t.tag] = out[t.tag] or {}
      table.insert(out[t.tag], { path = n.path, lnum = t.lnum, col = t.col, end_col = t.end_col, tag = t.tag })
    end
  end
  return out
end

--- Every category (directory), with the number of notes directly in it.
function Vault:categories()
  self:refresh()
  local count = { [''] = 0 }
  for _, d in ipairs(self.dirs) do count[d] = 0 end
  for _, n in pairs(self.notes) do
    local c = self:category(n.path)
    count[c] = (count[c] or 0) + 1
  end
  return count
end

function Vault:broken()
  local out = {}
  for _, n in ipairs(self:list()) do
    for _, l in ipairs(n.links) do
      if not self:resolve(l, n.path) then
        out[#out + 1] = { path = n.path, lnum = l.lnum, col = l.col, end_col = l.end_col, text = 'broken link: ' .. l.target, link = l }
      end
    end
  end
  return out
end

--- Notes nothing links to and that link nowhere.
function Vault:orphans()
  local linked = {}
  for _, n in ipairs(self:list()) do
    for _, l in ipairs(n.links) do
      local to = l.target ~= '' and self:resolve(l, n.path)
      if to and to ~= n.path then linked[to], linked[n.path] = true, true end
    end
  end
  return vim.tbl_filter(function(n) return not linked[n.path] end, self:list())
end

return M
