vim.keymap.set("i", '<Tab>', '<C-n>', { desc = "Next Completion" })
vim.keymap.set("i", '<S-Tab>', '<C-p>', { desc = "Prev Completion" })

vim.keymap.set('i', '<CR>', function()
  if vim.fn.pumvisible() == 1 then
    return '<C-y>'
  else
    return '<CR>'
  end
end, { expr = true, desc = "Confirm or newline" })


vim.keymap.set({ "n", "i" }, "<C-s>", "<esc><Cmd>w<CR>", { desc = "Save" })
