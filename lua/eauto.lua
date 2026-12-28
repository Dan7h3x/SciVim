-- Eauto: everyday autocommands, each one can be switched off.
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local defaults = {
  yank_highlight = true,                                       -- flash the yanked text
  restore_cursor = true,                                       -- reopen files where you left them
  resize_splits = true,                                        -- keep splits even when the terminal is resized
  checktime = true,                                            -- reload files changed outside Neovim
  mkdir_on_save = true,                                        -- create missing parent folders
  close_with_q = { 'help', 'man', 'checkhealth', 'startuptime', 'query', 'notify', 'lspinfo' },
  terminal = true,                                             -- no line numbers or sign column in terminals
  prose = { 'markdown', 'text', 'gitcommit', 'tex', 'typst' }, -- wrap and spell check
  no_comment_continuation = true,                              -- `o` does not repeat the comment leader
  active_cursorline = true,                                    -- cursor line in the focused window only
  relative_number_toggle = true,                               -- absolute numbers while inserting
  chmod_shebang = true,                                        -- make new scripts executable
  large_file = 1024 * 1024,                                    -- bytes; above this, heavy features are off (false to disable)
  trim_whitespace = false,
  autosave = false,                                            -- save when focus or the buffer is left
}
local cfg

local function is_file(buf)
  return api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == '' and api.nvim_buf_get_name(buf) ~= ''
      and not api.nvim_buf_get_name(buf):match('^%a[%w+.-]*://')
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  for _, key in ipairs({ 'close_with_q', 'prose' }) do
    if opts and opts[key] ~= nil then cfg[key] = opts[key] end
  end
  vim.g.epack_eauto = { yank = cfg.yank_highlight, cursor = cfg.restore_cursor }
  local group = api.nvim_create_augroup('eauto', { clear = true })
  local function on(event, callback, extra)
    api.nvim_create_autocmd(event, vim.tbl_extend('force', { group = group, callback = callback }, extra or {}))
  end

  if cfg.yank_highlight then on('TextYankPost', function() vim.hl.on_yank({ timeout = 180 }) end) end

  if cfg.restore_cursor then
    on('BufReadPost', function(ev)
      api.nvim_create_autocmd('BufWinEnter', {
        once = true,
        buffer = ev.buf,
        callback = function()
          local ft = vim.bo[ev.buf].filetype
          if ft == 'gitcommit' or ft == 'gitrebase' then return end
          local mark = api.nvim_buf_get_mark(ev.buf, '"')
          if mark[1] > 1 and mark[1] <= api.nvim_buf_line_count(ev.buf) and api.nvim_win_get_cursor(0)[1] == 1 then
            pcall(api.nvim_win_set_cursor, 0, mark)
          end
        end
      })
    end)
  end

  if cfg.resize_splits then
    on('VimResized', function()
      local tab = api.nvim_get_current_tabpage()
      vim.cmd('tabdo wincmd =')
      api.nvim_set_current_tabpage(tab)
    end)
  end

  if cfg.checktime then
    vim.o.autoread = true
    on({ 'FocusGained', 'TermClose', 'TermLeave', 'BufEnter' }, function(ev)
      if vim.fn.getcmdwintype() == '' and is_file(ev.buf) then vim.cmd('silent! checktime ' .. ev.buf) end
    end)
  end

  if cfg.mkdir_on_save then
    on('BufWritePre', function(ev)
      if not is_file(ev.buf) then return end
      local dir = fs.dirname(api.nvim_buf_get_name(ev.buf))
      if not uv.fs_stat(dir) then pcall(vim.fn.mkdir, dir, 'p') end
    end)
  end

  if cfg.close_with_q and #cfg.close_with_q > 0 then
    on('FileType', function(ev)
      -- only for read-only views, never a file you are editing
      if vim.bo[ev.buf].modifiable and vim.bo[ev.buf].buftype == '' then return end
      vim.keymap.set('n', 'q', function()
        if not pcall(api.nvim_win_close, 0, false) then vim.cmd('bwipeout') end
      end, { buffer = ev.buf, silent = true, nowait = true, desc = 'Close' })
    end, { pattern = cfg.close_with_q })
  end

  if cfg.terminal then
    on('TermOpen', function()
      vim.wo[0][0].number, vim.wo[0][0].relativenumber, vim.wo[0][0].signcolumn = false, false, 'no'
    end)
  end

  if cfg.prose and #cfg.prose > 0 then
    on('FileType', function(ev)
      for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
        vim.wo[win][0].wrap, vim.wo[win][0].linebreak, vim.wo[win][0].spell = true, true, true
      end
    end, { pattern = cfg.prose })
  end

  if cfg.no_comment_continuation then
    -- ftplugins set this, so it has to be removed after them
    on('FileType', function(ev)
      vim.schedule(function()
        if api.nvim_buf_is_valid(ev.buf) then
          vim.bo[ev.buf].formatoptions = vim.bo[ev.buf].formatoptions:gsub('o', '')
        end
      end)
    end)
  end

  if cfg.active_cursorline then
    local function set(value)
      if vim.bo.buftype == '' and api.nvim_win_get_config(0).relative == '' then vim.wo[0][0].cursorline = value end
    end
    on({ 'WinEnter', 'BufWinEnter' }, function() set(true) end)
    on('WinLeave', function() set(false) end)
  end

  if cfg.relative_number_toggle then
    on('InsertEnter', function()
      if vim.wo.number and vim.wo.relativenumber then
        vim.w.eauto_relative = true
        vim.wo.relativenumber = false
      end
    end)
    on({ 'InsertLeave', 'WinLeave' }, function()
      if vim.w.eauto_relative then
        vim.w.eauto_relative = nil
        vim.wo.relativenumber = true
      end
    end)
  end

  if cfg.chmod_shebang and vim.fn.has('win32') == 0 then
    on('BufWritePost', function(ev)
      if not is_file(ev.buf) or not (api.nvim_buf_get_lines(ev.buf, 0, 1, false)[1] or ''):match('^#!') then return end
      local path = api.nvim_buf_get_name(ev.buf)
      local st = uv.fs_stat(path)
      if st and st.mode % 128 < 64 then uv.fs_chmod(path, bit.bor(st.mode, 73)) end
    end)
  end

  if cfg.large_file then
    on('BufReadPre', function(ev)
      local st = uv.fs_stat(ev.match)
      if not st or st.size < cfg.large_file then return end
      vim.b[ev.buf].large_file = true
      vim.bo[ev.buf].swapfile, vim.bo[ev.buf].undofile = false, false
    end)
    on('BufReadPost', function(ev)
      if not vim.b[ev.buf].large_file then return end
      vim.schedule(function()
        if not api.nvim_buf_is_valid(ev.buf) then return end
        pcall(vim.treesitter.stop, ev.buf)
        vim.bo[ev.buf].syntax = ''
        for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do vim.wo[win][0].foldmethod = 'manual' end
        vim.notify('[Eauto] large file: highlighting and folds are off', vim.log.levels.INFO)
      end)
    end)
  end

  if cfg.trim_whitespace then
    on('BufWritePre', function()
      local ok, eedit = pcall(require, 'eedit')
      if ok then eedit.trim() end
    end)
  end

  if cfg.autosave then
    on({ 'FocusLost', 'BufLeave' }, function(ev)
      if is_file(ev.buf) and vim.bo[ev.buf].modified and not vim.bo[ev.buf].readonly then
        api.nvim_buf_call(ev.buf, function() vim.cmd('silent! update') end)
      end
    end, { nested = true })
  end
end

return M
