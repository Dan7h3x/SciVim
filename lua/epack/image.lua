-- Draw images over a Neovim window: kitty graphics protocol or ueberzugpp.
local api, uv = vim.api, vim.uv
local M = {}

M.config = {
  backend = 'auto', -- 'auto' | 'kitty' | 'ueberzug' | false
  cell_ratio = 2.0, -- cell height / width, used to keep the aspect ratio
  write = nil,      -- function(bytes) for terminal escapes (default: nvim_ui_send)
}

local extensions = { png = true, jpg = true, jpeg = true, gif = true, webp = true, bmp = true, avif = true }
local KITTY_ID = 4177

function M.is_image(path)
  return path ~= nil and extensions[(path:match('%.(%w+)$') or ''):lower()] == true
end

local function ueberzug_bin()
  for _, n in ipairs({ 'ueberzugpp', 'ueberzug' }) do
    if vim.fn.executable(n) == 1 then return n end
  end
end

local function kitty_terminal()
  local env = vim.env
  return env.KITTY_WINDOW_ID ~= nil or env.TERM == 'xterm-kitty' or env.TERM == 'xterm-ghostty'
      or env.TERM_PROGRAM == 'ghostty' or env.TERM_PROGRAM == 'WezTerm' or env.GHOSTTY_RESOURCES_DIR ~= nil
end

function M.backend()
  local want = M.config.backend
  if want == false then return nil end
  if want == 'kitty' then return 'kitty' end
  if want == 'ueberzug' then return ueberzug_bin() and 'ueberzug' or nil end
  -- inside a multiplexer the kitty protocol needs passthrough; ueberzugpp handles it
  if kitty_terminal() and not vim.env.TMUX then return 'kitty' end
  if ueberzug_bin() then return 'ueberzug' end
  if kitty_terminal() then return 'kitty' end
end

--- Pixel size from the file header (PNG, GIF, JPEG).
function M.size(path)
  local fd = io.open(path, 'rb')
  if not fd then return end
  local head = fd:read(64 * 1024) or ''
  fd:close()
  local function be(i, n)
    local v = 0
    for k = i, i + n - 1 do v = v * 256 + (head:byte(k) or 0) end
    return v
  end
  if head:sub(1, 8) == '\137PNG\r\n\26\n' then return be(17, 4), be(21, 4) end
  if head:sub(1, 3) == 'GIF' then return head:byte(7) + 256 * head:byte(8), head:byte(9) + 256 * head:byte(10) end
  if head:sub(1, 2) == '\255\216' then
    local i = 3
    while i + 8 < #head do
      if head:byte(i) ~= 255 then return end
      local marker = head:byte(i + 1)
      if marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
        return be(i + 7, 2), be(i + 5, 2)
      end
      i = i + 2 + be(i + 2, 2)
    end
  end
end

local function send(bytes)
  if M.config.write then return M.config.write(bytes) end
  if vim.env.TMUX then bytes = '\27Ptmux;' .. bytes:gsub('\27', '\27\27') .. '\27\\' end
  if api.nvim_ui_send then api.nvim_ui_send(bytes) else io.stdout:write(bytes) end
end

local shown, generation = nil, 0
local ueberzug_job

local function ueberzug(message)
  if not ueberzug_job then
    local bin = ueberzug_bin()
    if not bin then return end
    local job = vim.fn.jobstart({ bin, 'layer', '--silent', '--parser', 'json' }, {
      on_exit = function() ueberzug_job = nil end })
    if job <= 0 then return end
    ueberzug_job = job
  end
  pcall(vim.fn.chansend, ueberzug_job, vim.json.encode(message) .. '\n')
end

function M.clear()
  generation = generation + 1
  if shown == 'kitty' then
    send(('\27_Ga=d,d=I,i=%d,q=2\27\\'):format(KITTY_ID))
  elseif shown == 'ueberzug' then
    ueberzug({ action = 'remove', identifier = 'epack' })
  end
  shown = nil
end

--- Columns and rows that fit the box while keeping the aspect ratio.
function M.fit(pw, ph, cols, rows)
  if not pw or pw == 0 or ph == 0 then return cols, rows end
  local c = cols
  local r = math.floor(c * ph / pw / M.config.cell_ratio + 0.5)
  if r > rows then
    r = rows
    c = math.floor(r * pw / ph * M.config.cell_ratio + 0.5)
  end
  return math.max(1, math.min(c, cols)), math.max(1, r)
end

local function draw_kitty(path, row, col, cols, rows, mine)
  local function transmit(png)
    if mine ~= generation then return end
    local w, h = M.size(png)
    local c, r = M.fit(w, h, cols, rows)
    send(('\27[s\27[%d;%dH\27_Ga=T,f=100,t=f,i=%d,c=%d,r=%d,C=1,q=2;%s\27\\\27[u'):format(
      row, col, KITTY_ID, c, r, vim.base64.encode(png)))
    shown = 'kitty'
  end
  if path:lower():match('%.png$') then return transmit(path) end
  local tool = vim.fn.executable('magick') == 1 and 'magick' or vim.fn.executable('convert') == 1 and 'convert'
  if not tool then return false end
  local out = vim.fn.tempname() .. '.png'
  vim.system({ tool, path .. '[0]', '-resize', '1600x1600>', out }, {}, function(res)
    vim.schedule(function() if res.code == 0 then transmit(out) end end)
  end)
end

--- Show `path` inside window `win`. Returns false when it cannot be drawn.
function M.show(path, win)
  M.clear()
  local backend = M.backend()
  if not backend or not api.nvim_win_is_valid(win) then return false end
  vim.cmd('redraw')
  local pos = vim.fn.screenpos(win, 1, 1)
  if pos.row == 0 then return false end
  local cols, rows = api.nvim_win_get_width(win), api.nvim_win_get_height(win)
  if backend == 'kitty' then
    return draw_kitty(path, pos.row, pos.col, cols, rows, generation) ~= false
  end
  ueberzug({
    action = 'add',
    identifier = 'epack',
    x = pos.col - 1,
    y = pos.row - 1,
    max_width = cols,
    max_height = rows,
    path = path
  })
  shown = 'ueberzug'
  return true
end

--- Fill a preview buffer for an image and draw it on top.
function M.preview(path, buf, win)
  local st = uv.fs_stat(path)
  local w, h = M.size(path)
  local info = ('%s%s · %.1f KB'):format(vim.fs.basename(path), w and (' · %d×%d'):format(w, h) or '',
    (st and st.size or 0) / 1024)
  local lines = {}
  for i = 1, api.nvim_win_get_height(win) do lines[i] = '' end
  if not M.backend() then lines = { info, '', 'No image backend: use a kitty-compatible terminal or install ueberzugpp.' } end
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  api.nvim_win_set_cursor(win, { 1, 0 })
  if M.backend() and not M.show(path, win) then
    api.nvim_buf_set_lines(buf, 0, -1, false, { info, '', 'Install ImageMagick to show this format in kitty.' })
  end
end

api.nvim_create_autocmd({ 'VimLeavePre', 'VimResized' }, {
  group = api.nvim_create_augroup('epack_image', { clear = true }),
  callback = function(ev)
    M.clear()
    if ev.event == 'VimLeavePre' and ueberzug_job then vim.fn.jobstop(ueberzug_job) end
  end
})

return M
