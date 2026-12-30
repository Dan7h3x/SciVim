-- A small in-process debug adapter. A backend drives the debuggee and reports
-- { type = 'stopped', reason, text, frames = { { name, path, line, locals, upvalues } } },
-- { type = 'output', text }, { type = 'children', id, list }, { type = 'result', id, value, error },
-- { type = 'points', lines } and { type = 'exit', code }.
local M = {}

function M.create(make_backend, emit)
  local S = { frames = {}, breakpoints = {}, waiting = {}, next_id = 0, refs = {}, next_ref = 100000 }
  local backend

  local function respond(msg, body, err)
    emit({
      type = 'response',
      request_seq = msg.seq,
      command = msg.command,
      success = err == nil,
      message = err,
      body = body or {}
    })
  end
  local function event(name, body) emit({ type = 'event', event = name, body = body or {} }) end

  local function ask(cmd, cb)
    S.next_id = S.next_id + 1
    cmd.id = S.next_id
    S.waiting[cmd.id] = cb
    backend.send(cmd)
  end

  local function on_event(e)
    if e.type == 'stopped' then
      S.frames, S.refs = e.frames or {}, {}
      event('stopped', { reason = e.reason, description = e.text, threadId = 1 })
    elseif e.type == 'output' then
      event('output', { category = e.category or 'stdout', output = e.text })
    elseif e.type == 'children' or e.type == 'result' then
      local cb = S.waiting[e.id]
      S.waiting[e.id] = nil
      if cb then cb(e) end
    elseif e.type == 'exit' then
      event('exited', { exitCode = e.code })
      event('terminated')
    end
  end

  local function variable(v)
    local ref = 0
    if v.ref and v.ref ~= 0 then
      S.next_ref = S.next_ref + 1
      S.refs[S.next_ref] = { remote = v.ref }
      ref = S.next_ref
    end
    return { name = v.name, value = v.value, type = v.type, variablesReference = ref }
  end

  local handlers = {}
  function handlers.initialize(msg)
    respond(msg, {
      supportsConfigurationDoneRequest = true,
      supportsSetVariable = true,
      supportsEvaluateForHovers = true
    })
    event('initialized')
  end

  function handlers.launch(msg)
    S.args = msg.arguments
    respond(msg)
  end

  function handlers.setBreakpoints(msg)
    local path = vim.fs.normalize(msg.arguments.source.path)
    local lines, out = {}, {}
    for _, b in ipairs(msg.arguments.breakpoints or {}) do
      lines[#lines + 1] = { line = b.line, condition = b.condition, log = b.logMessage, hit = tonumber(b.hitCondition) }
      out[#out + 1] = { verified = true, line = b.line }
    end
    S.breakpoints[path] = #lines > 0 and lines or nil
    if backend then backend.send({ cmd = 'breakpoints', breakpoints = S.breakpoints }) end
    respond(msg, { breakpoints = out })
  end

  function handlers.configurationDone(msg)
    respond(msg)
    local ok, result = pcall(make_backend, S.args, S.breakpoints, vim.schedule_wrap(on_event))
    if not ok then
      event('output', { output = tostring(result) .. '\n', category = 'stderr' })
      return event('terminated')
    end
    backend = result
  end

  function handlers.threads(msg) respond(msg, { threads = { { id = 1, name = 'main' } } }) end

  function handlers.stackTrace(msg)
    local out = {}
    for i, f in ipairs(S.frames) do
      out[i] = {
        id = i,
        name = f.name,
        line = f.line,
        column = 1,
        source = f.path and { name = vim.fs.basename(f.path), path = f.path } or nil
      }
    end
    respond(msg, { stackFrames = out, totalFrames = #out })
  end

  function handlers.scopes(msg)
    local i = msg.arguments.frameId
    local scopes = { { name = 'Locals', variablesReference = i * 10 + 1, expensive = false } }
    if S.frames[i] and S.frames[i].upvalues then
      scopes[2] = { name = 'Upvalues', variablesReference = i * 10 + 2, expensive = true }
    end
    respond(msg, { scopes = scopes })
  end

  function handlers.variables(msg)
    local ref = msg.arguments.variablesReference
    if S.refs[ref] then
      return ask({ cmd = 'children', ref = S.refs[ref].remote }, function(e)
        respond(msg, { variables = vim.tbl_map(variable, e.list or {}) })
      end)
    end
    local frame = S.frames[math.floor(ref / 10)]
    local list = frame and (ref % 10 == 1 and frame.locals or frame.upvalues) or {}
    respond(msg, { variables = vim.tbl_map(variable, list) })
  end

  function handlers.evaluate(msg)
    ask({ cmd = 'eval', expr = msg.arguments.expression, frame = msg.arguments.frameId or 1 }, function(e)
      if e.error then return respond(msg, nil, e.error) end
      respond(msg, { result = e.value, variablesReference = 0 })
    end)
  end

  function handlers.setVariable(msg)
    local ref = msg.arguments.variablesReference
    if S.refs[ref] then return respond(msg, nil, 'only locals and upvalues can be changed') end
    ask({ cmd = 'set', frame = math.floor(ref / 10), name = msg.arguments.name, expr = msg.arguments.value }, function(e)
      if e.error then return respond(msg, nil, e.error) end
      local frame = S.frames[math.floor(ref / 10)]
      for _, v in ipairs(ref % 10 == 1 and frame.locals or frame.upvalues) do
        if v.name == msg.arguments.name then v.value = e.value end
      end
      respond(msg, { value = e.value })
    end)
  end

  for request, cmd in pairs({ continue = 'continue', next = 'next', stepIn = 'step_in', stepOut = 'step_out' }) do
    handlers[request] = function(msg)
      respond(msg)
      backend.send({ cmd = cmd })
    end
  end
  function handlers.disconnect(msg)
    if backend then
      backend.close()
      backend = nil
    end
    respond(msg)
  end

  return {
    request = function(msg)
      vim.schedule(function()
        local h = handlers[msg.command]
        if h then h(msg) else respond(msg, nil, 'not supported: ' .. msg.command) end
      end)
    end,
    close = function() if backend then
        backend.close()
        backend = nil
      end end,
  }
end

return M
