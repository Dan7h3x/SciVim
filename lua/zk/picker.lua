--- fzf-lua front end, with vim.ui.select as the fallback.
local util = require('zk.util')

local M = {}

local function fzf()
  local ok, lib = pcall(require, 'fzf-lua')
  return ok and lib or nil
end

--- Pick one string.
function M.choose(prompt, list, on_choice)
  local lib = fzf()
  if not lib then
    return vim.ui.select(list, { prompt = prompt }, function(c) if c then on_choice(c) end end)
  end
  lib.fzf_exec(list, {
    prompt = prompt .. '> ',
    actions = { default = function(sel)
      -- schedule: let the fzf window close before doing more UI work
      if sel and sel[1] then vim.schedule(function() on_choice(sel[1]) end) end
    end },
  })
end

local function label(note)
  local tags = #note.tags > 0 and '  #' .. table.concat(note.tags, ' #') or ''
  return ('[%s] %s%s'):format(note.category, note.title, tags)
end

--- Pick a note with a file preview.
--- `keys` maps extra fzf keys to fn(note_or_nil, typed_query).
function M.notes(prompt, list, on_choice, keys)
  on_choice = on_choice or function(note) util.open(note.path) end
  if #list == 0 and not keys then return util.notify('nothing found') end
  local lib = fzf()
  if not lib then
    return vim.ui.select(list, { prompt = prompt, format_item = label },
      function(c) if c then on_choice(c) end end)
  end
  -- each line is "path<TAB>label": the path is hidden but used for preview
  local by_path, lines = {}, {}
  for _, note in ipairs(list) do
    by_path[note.path] = note
    lines[#lines + 1] = note.path .. '\t' .. label(note)
  end
  local function selected(sel)
    return sel and sel[1] and by_path[sel[1]:match('^[^\t]+')]
  end
  local actions = { default = function(sel)
    local note = selected(sel)
    if note then vim.schedule(function() on_choice(note) end) end
  end }
  for key, fn in pairs(keys or {}) do
    actions[key] = function(sel, opts)
      local note, query = selected(sel), opts and opts.last_query
      vim.schedule(function() fn(note, query) end)
    end
  end
  lib.fzf_exec(lines, {
    prompt = prompt .. '> ',
    preview = 'cat {1}',
    fzf_opts = { ['--delimiter'] = '\t', ['--with-nth'] = '2..' },
    actions = actions,
  })
end

function M.grep(dir)
  local lib = fzf()
  if lib then return lib.live_grep({ cwd = dir }) end
  util.input('Search: ', nil, function(q)
    vim.cmd.vimgrep({ args = { '/\\V' .. vim.fn.escape(q, '/\\') .. '/j', vim.fn.fnameescape(dir) .. '/**/*.md' }, mods = { emsg_silent = true } })
    vim.cmd.copen()
  end)
end

return M
