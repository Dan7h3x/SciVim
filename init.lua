vim.g.mapleader = " "
vim.keymap.set({ "i", "n" }, "<C-s>", "<Esc><Cmd>w<CR>", { desc = "Save" })
vim.keymap.set({ "n" }, "<Esc>", "<Cmd>nohlsearch<CR>", { desc = "Save" })

vim.pack.add({ 'https://github.com/nvim-mini/mini.icons' })

local function exec(cmd, with_line)
  local uri = vim.uri.from_buf(0)
  local args = { uri }
  if with_line then table.insert(args, vim.api.nvim_win_get_cursor(0)[1] - 1) end
  vim.lsp.buf_request(0, "workspace/executeCommand", { command = cmd, arguments = args }, function(err)
    if err then vim.notify("vitex: " .. err.message, vim.log.levels.ERROR) end
  end)
end

local function show(cmd)
  vim.lsp.buf_request(0, "workspace/executeCommand", { command = cmd, arguments = { vim.uri_from_bufnr(0) } },
    function(err, res)
      vim.notify(err and ("vitex: " .. err.message) or vim.inspect(res), err and vim.log.levels.ERROR)
    end)
end

vim.keymap.set({ "n" }, "<F5>", function()
  exec("vitex.build")
end, { silent = true, desc = "Build Latex" })
vim.keymap.set({ "n" }, "<F6>", function()
    exec("vitex.clean", true)
  end,
  { silent = true, desc = "Clean Latex" })
vim.keymap.set({ "n" }, "<F7>", function()
    show("vitex.buildStatus")
  end,
  { silent = true, desc = "Status Latex" })

vim.keymap.set({ "n" }, "<leader>lt", function()
  exec("vitex.forwardSearch", true)
end, { silent = true, desc = "Forward Search"
})


vim.api.nvim_create_autocmd({ "BufReadPost" }, {
  pattern = {
    "*.pdf",
  },
  callback = function()
    vim.fn.jobstart({ "oxucu", "--id", "'Nvim'", vim.fn.expand("%:p") }, { detach = true })
    vim.api.nvim_buf_delete(0, {})
  end,
})

vim.api.nvim_create_user_command("OpenPDF", function()
  local file = vim.api.nvim_buf_get_name(0)
  local ext = vim.fn.fnamemodify(file, ":e")
  if not ext then
    vim.notify("There is no file to open", vim.log.levels.ERROR)
  end
  local pdf = file:gsub("%." .. ext .. "$", ".pdf")
  vim.fn.jobstart({ "oxucu", "--id", "'Nvim'", pdf }, { detach = true })
end, { force = true })

vim.keymap.set({ "n", "i" }, "<F8>", "<Cmd>OpenPDF<CR>", { silent = true })

require("epack").setup({})
