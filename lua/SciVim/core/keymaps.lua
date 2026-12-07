local map = vim.keymap.set

map({ "n", "x" }, "j", "v:count == 2 ? 'gj' : 'j'", { desc = "Down", expr = true, silent = true })
map({ "n", "x" }, "<Down>", "v:count == 2 ? 'gj' : 'j'", { desc = "Down", expr = true, silent = true })
map({ "n", "x" }, "k", "v:count == 2 ? 'gk' : 'k'", { desc = "Up", expr = true, silent = true })
map({ "n", "x" }, "<Up>", "v:count == 2 ? 'gk' : 'k'", { desc = "Up", expr = true, silent = true })

map({ "n", "x" }, "<Home>", "^", { desc = "Go to first non-blank character", noremap = true })
map({ "i" }, "<Home>", "<C-o>^", { desc = "Go to first non-blank character", noremap = true })
map({ "n", "x" }, "<End>", "$", { desc = "Go to end Line", noremap = true })

map({ "n", "i", "v", "s" }, "<C-s>", "<Cmd>w<CR><esc>", { desc = "Save", noremap = true, silent = true })
map({ "n", "i" }, "<leader>xx", "<Cmd>source $MYVIMRC <CR><esc>", { desc = "Source", noremap = true, silent = true })

map("n", "<C-q>", "<Cmd>q!<CR>", { desc = "Quit", noremap = true, silent = true })

map("n", "<C-d>", "<C-d>zz", { desc = "Scroll down and center" })
map("n", "<C-u>", "<C-u>zz", { desc = "Scroll up and center" })
map("n", "<S-Down>", "<cmd>m .+1<cr>==", { desc = "Move Down" })
map("n", "<S-Up>", "<cmd>m .-2<cr>==", { desc = "Move Up" })
map("i", "<S-Down>", "<esc><cmd>m .+1<cr>==gi", { desc = "Move Down" })
map("i", "<S-Up>", "<esc><cmd>m .-2<cr>==gi", { desc = "Move Up" })
map("v", "<S-Down>", ":m '>+1<cr>gv=gv", { desc = "Move Down" })
map("v", "<S-Up>", ":m '<-2<cr>gv=gv", { desc = "Move Up" })

map("n", "<C-h>", "<C-w>h", { desc = "Focus Left", noremap = true, silent = true })
map("n", "<C-j>", "<C-w>j", { desc = "Focus Down", noremap = true, silent = true })
map("n", "<C-k>", "<C-w>k", { desc = "Focus Up", noremap = true, silent = true })
map("n", "<C-l>", "<C-w>l", { desc = "Focus Right", noremap = true, silent = true })

map("n", "<M-k>", "<Cmd> resize +2<CR>", { desc = "Inc Height", noremap = true, silent = true })
map("n", "<M-j>", "<Cmd> resize -2<CR>", { desc = "Dec Height", noremap = true, silent = true })
map("n", "<M-l>", "<Cmd> vertical resize +2<CR>", { desc = "Inc Width", noremap = true, silent = true })
map("n", "<M-h>", "<Cmd> vertical resize -2<CR>", { desc = "Dec Width", noremap = true, silent = true })

map("n", "n", "'Nn'[v:searchforward].'zzzv'", { expr = true, desc = "Next Search Result" })
map("n", "N", "'nN'[v:searchforward].'zzzv'", { expr = true, desc = "Prev Search Result" })

map("n", "<leader>K", "<cmd>norm! K<cr>", { desc = "Keyword help", noremap = true, silent = true })
map({ "i", "n" }, "<esc>", "<cmd>noh<cr><esc>", { desc = "Escape and Clear hlsearch" })

map("v", "<", "<gv")
map("v", ">", ">gv")

map("n", "<leader>co", "O<esc>Vcx<esc><cmd>normal gcc<cr>fxa<bs>", { desc = "Add Comment above" })
map("n", "<leader>xl", "<cmd>lopen<cr>", { desc = "Location List" })
map("n", "<leader>xq", "<cmd>copen<cr>", { desc = "Quickfix List" })

map("n", "[q", vim.cmd.cprev, { desc = "Previous Quickfix" })
map("n", "]q", vim.cmd.cnext, { desc = "Next Quickfix" })

local diagnostic_goto = function(next, severity)
  return function()
    vim.diagnostic.jump({
      count = (next and 1 or -1) * vim.v.count1,
      severity = severity and vim.diagnostic.severity[severity] or nil,
      float = true,
    })
  end
end
map("n", "<leader>cd", vim.diagnostic.open_float, { desc = "Line Diagnostics" })
map("n", "]d", diagnostic_goto(true), { desc = "Next Diagnostic" })
map("n", "[d", diagnostic_goto(false), { desc = "Prev Diagnostic" })
map("n", "]e", diagnostic_goto(true, "ERROR"), { desc = "Next Error" })
map("n", "[e", diagnostic_goto(false, "ERROR"), { desc = "Prev Error" })
map("n", "]w", diagnostic_goto(true, "WARN"), { desc = "Next Warning" })
map("n", "[w", diagnostic_goto(false, "WARN"), { desc = "Prev Warning" })

map("n", "<leader>ui", vim.show_pos, { desc = "inspect pos" })
map("n", "<leader>uI", "<cmd>InspectTree<cr>", { desc = "inspect tree" })

map("t", "<C-]>", "<c-\\><c-n>", { desc = "Enter Normal Mode" })
map("t", "<C-h>", "<cmd>wincmd h<cr>", { desc = "Go to Left Window" })
map("t", "<C-j>", "<cmd>wincmd j<cr>", { desc = "Go to Lower Window" })
map("t", "<C-k>", "<cmd>wincmd k<cr>", { desc = "Go to Upper Window" })
map("t", "<C-l>", "<cmd>wincmd l<cr>", { desc = "Go to Right Window" })

map("n", "<leader>wd", "<C-W>c", { desc = "Delete Window", remap = true })
-- tabs
map("n", "<leader><tab>l", "<cmd>tablast<cr>", { desc = "Last Tab" })
map("n", "<leader><tab>o", "<cmd>tabonly<cr>", { desc = "Close Other Tabs" })
map("n", "<leader><tab>f", "<cmd>tabfirst<cr>", { desc = "First Tab" })
map("n", "<leader><tab><tab>", "<cmd>tabnew<cr>", { desc = "New Tab" })
map("n", "<leader><tab>]", "<cmd>tabnext<cr>", { desc = "Next Tab" })
map("n", "<leader><tab>d", "<cmd>tabclose<cr>", { desc = "Close Tab" })
map("n", "<leader><tab>[", "<cmd>tabprevious<cr>", { desc = "Previous Tab" })

local function get_all_buffer_filetypes()
  local buffer_filetypes = {}

  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    local filetype = vim.api.nvim_get_option_value("filetype", { buf = bufnr })

    buffer_filetypes[bufnr] = filetype
  end
  return buffer_filetypes
end

map("n", "<leader>Bf", function()
  local files = get_all_buffer_filetypes()
  for bufnr, filetype in pairs(files) do
    vim.notify(vim.inspect("Buffer " .. bufnr .. " has ft: " .. filetype))
  end
end, { desc = "Filetype Checker" })

map("n", "<leader>ss", ":%s/\\<<C-r><C-w>\\>/<C-r><C-w>/gI<Left><Left><Left>", { desc = "Replace word under cursor" })

local function exec(cmd, with_line)
  local uri = vim.uri_from_bufnr(0)
  local args = { uri }
  if with_line then table.insert(args, vim.api.nvim_win_get_cursor(0)[1] - 1) end
  vim.lsp.buf_request(0, "workspace/executeCommand", { command = cmd, arguments = args }, function(err)
    if err then vim.notify("vitex: " .. err.message, vim.log.levels.ERROR) end
  end)
end

map({ "n" }, "<F5>", function()
  exec("vitex.build")
end, { silent = true, desc = "Build Latex" })
map({ "n" }, "<F6>", function()
    exec("vitex.clean", true)
  end,
  { silent = true, desc = "Clean Latex" })
map({ "n", "i" }, "<F8>", "<Cmd>OpenPDF<CR>", { silent = true })
map("n", "<F9>", "<cmd>Undotree<cr>", { silent = true })
map("n", "<leader>X", "<cmd>!chmod +x %<CR>", { desc = "Make executable", silent = true })

map("n", "<leader>rg", "<CMD>.lua<CR>", { desc = "Exec line in lua" })
map("n", "<leader>rf", "<CMD>source %<CR>", { desc = "Exec file in lua" })
map("n", "<M-C-j>", function()
  if vim.opt.diff:get() then
    vim.cmd([[normal! ]c]])
  else
    vim.cmd([[m .+1<CR>==]])
  end
end)

map("n", "<M-C-k>", function()
  if vim.opt.diff:get() then
    vim.cmd([[normal! [c]])
  else
    vim.cmd([[m .-2<CR>==]])
  end
end)

map("n", "=ap", "ma=ap'a", { desc = "Indenter" })

map("i", "<C-M-g>", function()
  local digraphs = require("SciVim.extras.digraphs")
  local items = {}
  for _, d in ipairs(digraphs) do
    table.insert(items, {
      value = d.symbol,
      display = string.format("%s  %-4s  %s", d.symbol, d.digraph, d.name),
      digraph = d.digraph,
      name = d.name,
    })
  end

  vim.ui.select(items, {
    prompt = "Select a digraph:",
    format_item = function(item)
      return item.display
    end,
    kind = "digraph",
  }, function(choice)
    if choice then
      -- Insert the selected symbol at cursor position
      vim.api.nvim_put({ choice.value }, "c", false, true)
    end
  end)
end, { silent = true })

map("n", "<leader>cv", function()
  require("SciVim.extras.cdfzf").CdFzf()
end, { desc = "Change Dir", silent = false })

map("n", "gs", function()
  local bufnr = vim.api.nvim_create_buf(false, false)
  vim.bo[bufnr].buftype = "prompt"
  vim.fn.prompt_setprompt(bufnr, " ")
  vim.api.nvim_buf_set_extmark(bufnr, vim.api.nvim_create_namespace("WebSearch"), 0, 0, {
    line_hl_group = "String",
  })
  local width = math.floor(vim.o.columns * 0.5)
  local winid = vim.api.nvim_open_win(bufnr, true, {
    relative = "editor",
    row = 5,
    width = width,
    height = 5,
    col = math.floor(vim.o.columns / 2) - math.floor(width / 2),
    border = "rounded",
    title = "Google Search",
    title_pos = "center",
  })
  vim.cmd.startinsert()
  vim.wo[winid].number = false
  vim.wo[winid].stc = ""
  vim.wo[winid].lcs = "trail: "
  vim.wo[winid].wrap = true
  vim.wo[winid].signcolumn = "no"
  vim.fn.prompt_setcallback(bufnr, function(text)
    vim.ui.open(("https://google.com/search?q=%s"):format(vim.trim(text)))
    vim.api.nvim_win_close(winid, true)
    vim.cmd.stopinsert()
  end)
  vim.keymap.set({ "n", "i" }, "<C-c>", function()
    pcall(vim.api.nvim_win_close, winid, true)
  end, { buf = bufnr })
end, { desc = "Web Search" })
