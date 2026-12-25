--- Public entry point: setup() and the table of commands.
local M = {}

M.setup = require('zk.config').setup

--- command name -> { module, function }. Modules load on first use.
M.commands = {
  find = { 'browse', 'find' },
  recent = { 'browse', 'recent' },
  grep = { 'browse', 'grep' },
  tags = { 'browse', 'tags' },
  random = { 'browse', 'random' },
  stats = { 'browse', 'stats' },
  new = { 'create', 'new' },
  daily = { 'create', 'daily' },
  extract = { 'create', 'extract' },
  move = { 'create', 'move' },
  delete = { 'create', 'delete' },
  rename = { 'create', 'rename' },
  link = { 'links', 'insert' },
  follow = { 'links', 'follow' },
  hover = { 'links', 'hover' },
  yank = { 'links', 'yank' },
  links = { 'graph', 'links' },
  backlinks = { 'graph', 'backlinks' },
  orphans = { 'graph', 'orphans' },
  broken = { 'graph', 'broken' },
  mentions = { 'graph', 'mentions' },
  suggest = { 'graph', 'suggest' },
  vault = { 'vault', 'select' },
  capture = { 'actions', 'capture' },
  todos = { 'actions', 'todos' },
  toggle = { 'actions', 'toggle' },
  headings = { 'actions', 'headings' },
  tag = { 'actions', 'tag' },
  yesterday = { 'actions', 'yesterday' },
  tomorrow = { 'actions', 'tomorrow' },
  check = { 'site', 'check' },
  draft = { 'site', 'draft' },
  publish = { 'site', 'publish' },
  preview = { 'site', 'preview' },
  stop = { 'site', 'stop' },
}

function M.run(name, ...)
  local command = M.commands[name]
  if not command then return require('zk.util').notify('unknown command ' .. name) end
  require('zk.' .. command[1])[command[2]](...)
end

return M
