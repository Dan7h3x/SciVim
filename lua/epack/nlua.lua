-- Debug Neovim Lua: the program runs in a child Neovim that pauses inside a debug hook.
local M = {}
local sessions, count = {}, 0
local agent = vim.fs.joinpath(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h'), 'nlua_agent.lua')

function _G.EpackDebugEvent(id, event)
  if sessions[id] then sessions[id](event) end
end

function M.backend(args, breakpoints, on_event)
  count = count + 1
  local id, done = count, false
  sessions[id] = on_event
  local argv = { vim.v.progpath, '--embed', '--headless', '-i', 'NONE', '-n' }
  if not args.config then vim.list_extend(argv, { '-u', 'NONE' }) end
  local function finish(code)
    if done then return end
    done = true
    on_event({ type = 'exit', code = code })
    sessions[id] = nil
  end
  local chan = vim.fn.jobstart(argv, { rpc = true, cwd = args.cwd, on_exit = function(_, code) finish(code) end })
  if chan <= 0 then error('could not start a child Neovim') end
  vim.rpcnotify(chan, 'nvim_exec_lua', 'local a, o = ... dofile(a).start(o)', { agent, {
    id = id,
    program = args.program,
    cwd = args.cwd,
    breakpoints = breakpoints,
    rtp = args.rtp,
    stop_on_entry = args.stopOnEntry == true,
    wait = args.waitMs or 300
  } })
  return {
    send = function(cmd) if not done then pcall(vim.rpcnotify, chan, 'nvim_exec_lua', 'EpackAgent(...)', { cmd }) end end,
    close = function()
      done = true
      sessions[id] = nil
      pcall(vim.fn.jobstop, chan)
    end,
  }
end

return M
