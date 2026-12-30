-- Common Lisp debugging with SBCL: statements are wrapped in (ebug-rt:at N ...) before loading.
local M = {}
local runtime = vim.fs.joinpath(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h'), 'lisp', 'ebug.lisp')

-- reader -----------------------------------------------------------------------
--- Parse source into nodes { s, e, line, kind, kids, quoted } (byte positions, inclusive).
function M.parse(text)
  local pos, line, len = 1, 1, #text
  local function advance(to)
    for _ in text:sub(pos, to - 1):gmatch('\n') do line = line + 1 end
    pos = to
  end
  local function skip()
    while pos <= len do
      local c = text:sub(pos, pos)
      if c:match('%s') then
        advance(pos + 1)
      elseif c == ';' then
        advance(text:find('\n', pos, true) or len + 1)
      elseif text:sub(pos, pos + 1) == '#|' then
        local level, i = 1, pos + 2
        while i <= len and level > 0 do
          local two = text:sub(i, i + 1)
          if two == '|#' then
            level, i = level - 1, i + 2
          elseif two == '#|' then
            level, i = level + 1, i + 2
          else
            i = i + 1
          end
        end
        advance(i)
      else
        return
      end
    end
  end
  local function closing(quote, from)
    local i = from
    while i <= len do
      local c = text:sub(i, i)
      if c == '\\' then
        i = i + 2
      elseif c == quote then
        return i
      else
        i = i + 1
      end
    end
    error('unterminated ' .. quote)
  end
  local read
  read = function()
    skip()
    if pos > len then return end
    local start, at_line, c = pos, line, text:sub(pos, pos)
    local two = text:sub(pos, pos + 1)
    if c == ')' then return end
    if c == "'" or c == '`' or c == ',' or two == "#'" then
      advance(pos + ((two == ',@' or two == "#'") and 2 or 1))
      local node = read()
      if not node then error('nothing after quote at line ' .. at_line) end
      node.s, node.quoted = start, node.quoted or c ~= ','
      return node
    end
    if two == '#+' or two == '#-' then
      advance(pos + 2)
      read()
      local node = read()
      if node then node.s, node.quoted = start, true end
      return node
    end
    if two == '#(' then
      advance(pos + 1)
      c = '('
    end
    if c == '(' then
      local node = { s = start, line = at_line, kind = 'list', kids = {}, quoted = two == '#(' }
      advance(pos + 1)
      while true do
        local kid = read()
        if not kid then break end
        node.kids[#node.kids + 1] = kid
      end
      if text:sub(pos, pos) ~= ')' then error('unbalanced parenthesis opened at line ' .. at_line) end
      node.e = pos
      advance(pos + 1)
      return node
    end
    if c == '"' or c == '|' then
      local e = closing(c, pos + 1)
      advance(e + 1)
      return { s = start, e = e, line = at_line, kind = c == '"' and 'string' or 'atom' }
    end
    local i = pos
    if two == '#\\' then i = pos + 3 end
    while i <= len and not text:sub(i, i):match('[%s%(%)";\'`,]') do i = i + 1 end
    advance(i)
    return { s = start, e = i - 1, line = at_line, kind = 'atom' }
  end
  local forms = {}
  while true do
    local node = read()
    if not node then break end
    forms[#forms + 1] = node
  end
  if pos <= len then error('unexpected ) at line ' .. line) end
  return forms
end

-- instrumentation -----------------------------------------------------------
local definitions = {
  defpackage = true,
  ['in-package'] = true,
  defstruct = true,
  defclass = true,
  declaim = true,
  require = true,
  defgeneric = true,
  ['define-condition'] = true,
  deftype = true
}

function M.instrument(text)
  local forms = M.parse(text)
  local points, opens, closes, defs = {}, {}, {}, {}
  local function head(n)
    local first = n.kids and n.kids[1]
    return first and first.kind == 'atom' and text:sub(first.s, first.e):lower() or ''
  end
  local visit, statement
  local function body(n, from)
    for i = from, #n.kids do statement(n.kids[i]) end
  end
  local function each(n, from)
    for i = from, #n.kids do visit(n.kids[i]) end
  end
  statement = function(n)
    if n.kind ~= 'list' or n.quoted or #n.kids == 0 then return end
    local h = head(n)
    if h == 'declare' then return end
    points[#points + 1] = n.line
    opens[n.s] = '(ebug-rt:at ' .. #points .. ' '
    closes[n.e] = ')'
    visit(n)
  end
  local function clauses(n, from, first)
    for i = from, #n.kids do
      local c = n.kids[i]
      if c.kind == 'list' and not c.quoted then
        if c.kids[1] and first then visit(c.kids[1]) end
        body(c, 2)
      end
    end
  end
  local function lambda_list_at(n)
    for i = 3, #n.kids do
      if n.kids[i].kind == 'list' then return i end
    end
    return #n.kids
  end
  visit = function(n)
    if n.kind ~= 'list' or n.quoted then return end
    local h, k = head(n), n.kids
    if (h == 'defun' or h == 'defmethod') and k[2] and k[2].kind == 'atom' then
      defs[text:sub(k[2].s, k[2].e):lower()] = n.line
    end
    if h == 'defun' or h == 'defmacro' then
      body(n, 4)
    elseif h == 'defmethod' then
      body(n, lambda_list_at(n) + 1)
    elseif h == 'lambda' then
      body(n, 3)
    elseif h == 'let' or h == 'let*' then
      for _, b in ipairs(k[2] and k[2].kids or {}) do
        if b.kind == 'list' and b.kids[2] then visit(b.kids[2]) end
      end
      body(n, 3)
    elseif h == 'flet' or h == 'labels' or h == 'macrolet' then
      for _, f in ipairs(k[2] and k[2].kids or {}) do
        if f.kind == 'list' then body(f, 3) end
      end
      body(n, 3)
    elseif h == 'progn' or h == 'locally' or h == 'unwind-protect' then
      body(n, 2)
    elseif h == 'eval-when' or h == 'block' or h == 'catch' then
      body(n, 3)
    elseif h == 'when' or h == 'unless' or h == 'dolist' or h == 'dotimes' then
      if k[2] then visit(k[2]) end
      body(n, 3)
    elseif h == 'if' then
      if k[2] then visit(k[2]) end
      body(n, 3)
    elseif h == 'cond' then
      clauses(n, 2, true)
    elseif h:match('^[ce]?case$') or h:match('^[ce]?typecase$') then
      if k[2] then visit(k[2]) end
      clauses(n, 3, false)
    elseif h == 'handler-case' or h == 'restart-case' then
      if k[2] then statement(k[2]) end
      for i = 3, #k do
        if k[i].kind == 'list' then body(k[i], 3) end
      end
    elseif h == 'do' or h == 'do*' then
      body(n, 4)
    elseif h == 'multiple-value-bind' or h == 'destructuring-bind' then
      if k[3] then visit(k[3]) end
      body(n, 4)
    elseif h:match('^with%-') or h == 'handler-bind' or h == 'restart-bind' then
      body(n, 3)
    elseif h == 'quote' or h == 'loop' or definitions[h] then
      return
    else
      each(n, 2)
    end
  end
  for _, n in ipairs(forms) do
    local h = head(n)
    if h == 'defun' or h == 'defmethod' or h == 'defmacro' or h == 'eval-when' or h == 'progn' then
      visit(n)
    elseif h == 'defvar' or h == 'defparameter' or h == 'defconstant' then
      if n.kids[3] then visit(n.kids[3]) end
    elseif not definitions[h] then
      statement(n)
    end
  end
  local out = {}
  for i = 1, #text do
    out[#out + 1] = (opens[i] or '') .. text:sub(i, i) .. (closes[i] or '')
  end
  return table.concat(out), points, defs
end

-- backend ---------------------------------------------------------------------
local function quote(s) return '"' .. s:gsub('[\\"]', '\\%0') .. '"' end

function M.backend(args, breakpoints, on_event)
  local program = vim.fs.normalize(args.program)
  local text = table.concat(vim.fn.readfile(program), '\n') .. '\n'
  local instrumented, points, defs = M.instrument(text)
  local temp = vim.fn.tempname() .. '.lisp'
  vim.fn.writefile(vim.split(instrumented, '\n'), temp)
  temp = vim.uv.fs_realpath(temp)

  local stops, sorted = {}, {}
  for _, l in ipairs(points) do
    if not stops[l] then
      stops[l] = true
      sorted[#sorted + 1] = l
    end
  end
  table.sort(sorted)
  local function mapped(all)
    local out, hints = {}, {}
    for path, list in pairs(all) do
      if vim.uv.fs_realpath(path) == vim.uv.fs_realpath(program) then
        for _, b in ipairs(list) do
          -- move to the next line that starts a statement
          for _, l in ipairs(sorted) do
            if l >= b.line then
              out[#out + 1] = l
              if l ~= b.line then hints[#hints + 1] = ('breakpoint %d moved to line %d\n'):format(b.line, l) end
              break
            end
          end
          if b.condition or b.log then hints[#hints + 1] = 'conditions and logpoints are not supported for Lisp\n' end
        end
      end
    end
    return out, table.concat(hints)
  end

  local lines, hint = mapped(breakpoints)
  if hint ~= '' then on_event({ type = 'output', text = hint }) end
  local pairs_ = {}
  for id, l in ipairs(points) do pairs_[#pairs_ + 1] = ('(%d . %d)'):format(id, l) end
  local call = ("(ebug-rt:run :file %s :original %s :points '(%s) :breaks '(%s) :stop-on-entry %s)"):format(
    quote(temp), quote(program), table.concat(pairs_, ' '), table.concat(lines, ' '), args.stopOnEntry and 't' or 'nil')

  local buffer, closed = '', false
  local function feed(data)
    buffer = buffer .. data
    while true do
      local nl = buffer:find('\n', 1, true)
      local mark = buffer:find('\30EBUG ', 1, true)
      if not nl then
        -- partial program output (a prompt without newline) is passed on at once
        if not mark and #buffer > 0 and not buffer:find('\30') then
          on_event({ type = 'output', text = buffer })
          buffer = ''
        end
        return
      end
      local chunk = buffer:sub(1, nl - 1)
      buffer = buffer:sub(nl + 1)
      local at = chunk:find('\30EBUG ', 1, true)
      if at then
        if at > 1 then on_event({ type = 'output', text = chunk:sub(1, at - 1) .. '\n' }) end
        local ok, event = pcall(vim.json.decode, chunk:sub(at + 6), { luanil = { object = true, array = true } })
        if ok then
          -- only the innermost frame knows its line; callers show where they are defined
          for i, f in ipairs(event.frames or {}) do if i > 1 then f.line = defs[f.name] or 1 end end
          on_event(event)
        end
      else
        on_event({ type = 'output', text = chunk .. '\n' })
      end
    end
  end

  local proc = vim.system({ args.sbcl or 'sbcl', '--noinform', '--disable-debugger', '--no-sysinit', '--no-userinit',
    '--load', runtime, '--eval', call }, {
    cwd = args.cwd,
    stdin = true,
    stdout = function(_, data) if data then vim.schedule(function() feed(data) end) end end,
    stderr = function(_, data) if data then on_event({ type = 'output', text = data, category = 'stderr' }) end end,
  }, function(res)
    vim.schedule(function()
      vim.fn.delete(temp)
      if not closed then on_event({ type = 'exit', code = res.code }) end
    end)
  end)

  local names = { continue = ':continue', next = ':next', step_in = ':step-in', step_out = ':step-out' }
  local function write(s) pcall(proc.write, proc, s .. '\n') end
  return {
    send = function(c)
      if names[c.cmd] then
        write('(' .. names[c.cmd] .. ')')
      elseif c.cmd == 'breakpoints' then
        write('(:breakpoints ' .. table.concat((mapped(c.breakpoints)), ' ') .. ')')
      elseif c.cmd == 'eval' then
        write(('(:eval %d %s %d)'):format(c.id, quote((c.expr:gsub('\n', ' '))), c.frame))
      elseif c.cmd == 'children' then
        write(('(:children %d %d)'):format(c.id, c.ref))
      elseif c.cmd == 'set' then
        on_event({ type = 'result', id = c.id, error = 'Lisp locals cannot be changed' })
      end
    end,
    close = function()
      closed = true
      pcall(proc.kill, proc, 9)
    end,
  }
end

return M
