-- Enote language server: runs inside Neovim, so completion, definition, references,
-- hover, rename, outline and code actions work with the usual LSP keys.
local index = require('enote.index')
local edit = require('enote.edit')
local api, fs = vim.api, vim.fs
local M = {}

local function range(lnum, col, end_col)
  return { start = { line = lnum - 1, character = col }, ['end'] = { line = lnum - 1, character = end_col } }
end
local function location(path, lnum, col, end_col)
  return { uri = vim.uri.from_fname(path), range = range(lnum or 1, col or 0, end_col or col or 0) }
end

--- Line (1-based) of a "#Heading" or "#^block" anchor.
function M.anchor_line(note, anchor)
  if not (note and anchor) then return end
  if anchor:sub(1, 1) == '^' then return note.blocks[anchor:sub(2)] end
  local want = index.slug(anchor:match('[^#]*$'))
  for _, h in ipairs(note.headings) do
    if index.slug(h.text) == want then return h.lnum end
  end
end

--- Context of a request: path, current lines parsed, 1-based line, byte column.
local function context(params)
  local path = fs.normalize(vim.uri.to_fname(params.textDocument.uri), { expand_env = false })
  local buf = vim.uri.to_buf(params.textDocument.uri)
  local note = index.parse(api.nvim_buf_get_lines(buf, 0, -1, false))
  local pos = params.position
  return { path = path, buf = buf, note = note, lnum = pos and pos.line + 1, col = pos and pos.character }
end

local function at(list, lnum, col, from)
  for _, x in ipairs(list) do
    if x.lnum == lnum and col >= (from and x[from] or x.col) and col < x.end_col then return x end
  end
end

function M.link_at(note, lnum, col) return at(note.links, lnum, col) end
function M.tag_at(note, lnum, col)
  for _, t in ipairs(note.tags) do
    if t.lnum == lnum and col >= t.col - 1 and col < t.end_col then return t end
  end
end

local methods = {}

local KIND = { File = 17, Reference = 18, Keyword = 14, Folder = 19 }

methods['textDocument/completion'] = function(vault, params)
  local c = context(params)
  local line = api.nvim_buf_get_lines(c.buf, c.lnum - 1, c.lnum, false)[1] or ''
  local before, after = line:sub(1, c.col), line:sub(c.col + 1)
  local items = {}
  local function add(label, new, from, kind, detail, filter)
    items[#items + 1] = { label = label, kind = kind, detail = detail, filterText = filter or label,
      sortText = ('%05d'):format(#items), textEdit = { range = range(c.lnum, from, c.col), newText = new } }
  end
  local inner = before:match('%[%[([^%[%]]*)$')
  if inner then
    local from = c.col - #inner
    -- autopairs may already have typed one or both of the closers
    local close = string.rep(']', math.max(0, 2 - #after:match('^%]*')))
    local target, typed = inner:match('^([^#]*)#(.*)$')
    if target then -- headings and blocks of that note
      local dest = vault:resolve({ kind = 'wiki', target = vim.trim(target) }, c.path)
      local note = target == '' and c.note or dest and vault:get(dest)
      for _, h in ipairs(note and note.headings or {}) do
        add(h.text, h.text .. close, c.col - #typed, KIND.Reference, ('h%d'):format(h.level))
      end
      for id in pairs(note and note.blocks or {}) do add('^' .. id, '^' .. id .. close, c.col - #typed, KIND.Reference, 'block') end
    elseif not inner:find('|') then
      local notes = vault:list()
      table.sort(notes, function(a, b) return (a.mtime or 0) > (b.mtime or 0) end)
      for _, n in ipairs(notes) do
        if n.path ~= c.path then
          local name, cat = vault:link_name(n.path), vault:category(n.path)
          add(name, name .. close, from, KIND.File, cat, n.rel:gsub('%.md$', ''))
          items[#items].filterText = name
          for _, a in ipairs(n.aliases) do add(a, name .. '|' .. a .. close, from, KIND.Reference, '→ ' .. name) end
        end
      end
    end
    return { isIncomplete = false, items = items }
  end
  local tag = before:match('#([%w_/\128-\255%-]*)$')
  if tag and c.lnum >= c.note.body then
    local head = before:sub(1, #before - #tag - 1)
    if head == '' and tag == '' then return { isIncomplete = false, items = {} } end -- a heading
    if head == '' or head:match('[%s(,;]$') then
      local all = vault:tags()
      local names = vim.tbl_keys(all)
      table.sort(names, function(a, b) if #all[a] == #all[b] then return a < b end return #all[a] > #all[b] end)
      for _, t in ipairs(names) do
        if t ~= tag then add(t, t, c.col - #tag, KIND.Keyword, ('%d use(s)'):format(#all[t])) end
      end
    end
  end
  return { isIncomplete = false, items = items }
end

methods['textDocument/definition'] = function(vault, params)
  local c = context(params)
  local link = M.link_at(c.note, c.lnum, c.col)
  if not link then return nil end
  local dest = vault:resolve(link, c.path)
  if not dest then return nil end
  local note = dest == c.path and c.note or vault:get(dest)
  return location(dest, M.anchor_line(note, link.anchor) or 1, 0)
end

--- What the cursor is on decides what "references" means: a tag, a link target or this note.
methods['textDocument/references'] = function(vault, params)
  local c = context(params)
  local tag = M.tag_at(c.note, c.lnum, c.col)
  if tag then
    return vim.tbl_map(function(u) return location(u.path, u.lnum, u.col, u.end_col) end, vault:tags()[tag.tag] or {})
  end
  local link = M.link_at(c.note, c.lnum, c.col)
  local path = link and vault:resolve(link, c.path) or c.path
  return vim.tbl_map(function(b) return location(b.path, b.lnum, b.col, b.end_col) end, vault:backlinks(path))
end

methods['textDocument/hover'] = function(vault, params)
  local c = context(params)
  local tag = M.tag_at(c.note, c.lnum, c.col)
  if tag then
    local uses = vault:tags()[tag.tag] or {}
    return { contents = { kind = 'markdown', value = ('**#%s** — %d use(s)'):format(tag.tag, #uses) } }
  end
  local link = M.link_at(c.note, c.lnum, c.col)
  if not link then return nil end
  local dest = vault:resolve(link, c.path)
  if not dest then return { contents = { kind = 'markdown', value = '*Missing note.* `<CR>` creates it.' } } end
  local note = vault:get(dest)
  if not note then return { contents = { kind = 'markdown', value = vault:rel(dest) or dest } } end
  local first = M.anchor_line(note, link.anchor) or note.body
  local out = { ('*%s* · %d backlink(s)'):format(note.rel, #vault:backlinks(dest)), '' }
  for i = first, math.min(#note.lines, first + 30) do out[#out + 1] = (note.lines[i]:gsub('\r$', '')) end
  return { contents = { kind = 'markdown', value = table.concat(out, '\n') } }
end

methods['textDocument/documentSymbol'] = function(_, params)
  local c = context(params)
  local root, stack = {}, {}
  local total = #c.note.lines
  for i, h in ipairs(c.note.headings) do
    local last = total
    for j = i + 1, #c.note.headings do
      if c.note.headings[j].level <= h.level then last = c.note.headings[j].lnum - 1 break end
    end
    local sel = range(h.lnum, 0, #c.note.lines[h.lnum])
    local symbol = { name = h.text ~= '' and h.text or '#', kind = 15, selectionRange = sel, children = {},
      range = { start = sel.start, ['end'] = { line = last - 1, character = #c.note.lines[last] } } }
    while #stack > 0 and stack[#stack].level >= h.level do stack[#stack] = nil end
    table.insert(#stack > 0 and stack[#stack].symbol.children or root, symbol)
    stack[#stack + 1] = { level = h.level, symbol = symbol }
  end
  return root
end

methods['workspace/symbol'] = function(vault, params)
  local query, out = index.lower(params.query or ''), {}
  for _, n in ipairs(vault:list()) do
    local names = { { n.name, 1 } }
    for _, h in ipairs(n.headings) do names[#names + 1] = { h.text, h.lnum } end
    for _, x in ipairs(names) do
      if query == '' or index.lower(x[1]):find(query, 1, true) then
        out[#out + 1] = { name = x[1], kind = 15, containerName = n.rel, location = location(n.path, x[2], 0) }
      end
    end
    if #out > 500 then break end
  end
  return out
end

--- grn: a tag renames everywhere; a link renames its note; anything else renames this note.
local function rename_subject(vault, c)
  local tag = M.tag_at(c.note, c.lnum, c.col)
  if tag then return { tag = tag.tag, range = range(c.lnum, tag.col, tag.end_col), name = tag.tag } end
  local link = M.link_at(c.note, c.lnum, c.col)
  local path = link and vault:resolve(link, c.path) or c.path
  local name = fs.basename(path):gsub('%.md$', '')
  return { path = path, name = name,
    range = link and range(c.lnum, link.tcol, link.tend) or range(c.lnum, c.col, c.col) }
end

methods['textDocument/prepareRename'] = function(vault, params)
  local s = rename_subject(vault, context(params))
  return { range = s.range, placeholder = s.name }
end

methods['textDocument/rename'] = function(vault, params)
  local s = rename_subject(vault, context(params))
  vim.schedule(function()
    local ok, msg
    if s.tag then
      ok, msg = edit.rename_tag(vault, s.tag, params.newName)
    else
      local clean = edit.clean(params.newName)
      if clean then
        local dir = clean:find('/') and vault.path or fs.dirname(s.path)
        ok, msg = edit.move(vault, s.path, dir .. '/' .. clean .. '.md')
      else
        msg = 'invalid name'
      end
    end
    require('enote').notify(msg, not ok and vim.log.levels.ERROR or nil)
    require('enote').redraw()
  end)
  return { changes = vim.empty_dict() }
end

methods['textDocument/codeAction'] = function(vault, params)
  local path = fs.normalize(vim.uri.to_fname(params.textDocument.uri), { expand_env = false })
  local buf = vim.uri.to_buf(params.textDocument.uri)
  local note = index.parse(api.nvim_buf_get_lines(buf, 0, -1, false))
  local lnum, col = params.range.start.line + 1, params.range.start.character
  local out = {}
  local function command(title, name, args)
    out[#out + 1] = { title = title, command = { title = title, command = name, arguments = args or {} } }
  end
  local link = M.link_at(note, lnum, col)
  if link and not vault:resolve(link, path) then
    command('Create note "' .. link.target .. '"', 'enote.follow')
  end
  -- the text names another note: offer to link it
  local line = note.lines[lnum] or ''
  for _, n in ipairs(vault:list()) do
    if n.path ~= path then
      for _, w in ipairs(vim.list_extend({ n.name }, n.aliases)) do
        local a, b = line:lower():find(w:lower(), 1, true)
        if #w >= 3 and a and col >= a - 1 and col < b and not M.link_at(note, lnum, a - 1) then
          local name = vault:link_name(n.path)
          local found = line:sub(a, b)
          local text = found == name and ('[[%s]]'):format(name) or ('[[%s|%s]]'):format(name, found)
          out[#out + 1] = { title = 'Link to "' .. name .. '"', edit = { changes = {
            [params.textDocument.uri] = { { range = range(lnum, a - 1, b), newText = text } } } } }
          break
        end
      end
    end
  end
  command('Show backlinks', 'enote.backlinks')
  command('Rename this note', 'enote.rename')
  command('Move to another category', 'enote.move')
  return out
end

-- Etree asks before it renames, so links follow files moved in the explorer.
local pending = {}
methods['workspace/willRenameFiles'] = function(vault, params)
  local changes = {}
  for _, f in ipairs(params.files) do
    local from, to = vim.uri.to_fname(f.oldUri), vim.uri.to_fname(f.newUri)
    if vault:rel(from) and vault:rel(to) then
      for _, c in ipairs(edit.plan_move(vault, from, to)) do
        local uri = vim.uri.from_fname(c.path)
        changes[uri] = changes[uri] or {}
        table.insert(changes[uri], { range = range(c.lnum, c.col, c.end_col), newText = c.text })
        local buf = index.loaded_buf(c.path)
        if not buf or not vim.bo[buf].modified then
          local final = (c.path == from or vim.startswith(c.path, from .. '/')) and to .. c.path:sub(#from + 1) or c.path
          pending[final] = true
        end
      end
    end
  end
  return next(changes) and { changes = changes } or nil
end

local function did_rename(vault)
  -- save the notes whose links were just rewritten, unless they had other unsaved work
  vim.schedule(function()
    for path in pairs(pending) do
      local buf = index.loaded_buf(path)
      if buf and vim.bo[buf].modified then api.nvim_buf_call(buf, function() vim.cmd('silent! write!') end) end
    end
    pending = {}
    vault:refresh(true)
  end)
end

M.methods = methods

local function capabilities()
  local glob = { filters = { { pattern = { glob = '**' } } } }
  return {
    positionEncoding = 'utf-8',
    completionProvider = { triggerCharacters = { '[', '#' } },
    definitionProvider = true, referencesProvider = true, hoverProvider = true,
    documentSymbolProvider = true, workspaceSymbolProvider = true,
    renameProvider = { prepareProvider = true }, codeActionProvider = true,
    executeCommandProvider = { commands = { 'enote.follow', 'enote.backlinks', 'enote.rename', 'enote.move' } },
    workspace = { fileOperations = { willRename = glob, didRename = glob } },
  }
end

--- The `cmd` for vim.lsp.start().
function M.server(vault)
  return function(dispatchers)
    local closing, exited, id = false, false, 0
    -- the client only counts as stopped once on_exit has been called
    local function exit()
      closing = true
      if exited then return end
      exited = true
      vim.schedule(function() dispatchers.on_exit(0, 0) end)
    end
    return {
      request = function(method, params, callback)
        id = id + 1
        vim.schedule(function()
          if method == 'initialize' then
            return callback(nil, { capabilities = capabilities() })
          elseif method == 'workspace/executeCommand' then
            callback(nil, nil)
            local action = require('enote')[params.command:match('[^.]+$')]
            return action and action()
          end
          local handler = methods[method]
          if not handler then return callback(nil, nil) end
          local ok, result = pcall(handler, vault, params)
          if ok then callback(nil, result) else callback({ code = -32603, message = tostring(result) }) end
        end)
        return true, id
      end,
      notify = function(method)
        if method == 'exit' then exit()
        elseif method == 'workspace/didRenameFiles' then did_rename(vault) end
        return true
      end,
      is_closing = function() return closing end,
      terminate = exit,
    }
  end
end

return M
