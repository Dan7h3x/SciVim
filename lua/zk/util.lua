--- Small helpers shared by the modules.
local M = {}

function M.notify(msg, level)
  vim.notify('zk: ' .. msg, level or vim.log.levels.INFO)
end

function M.open(path)
  vim.cmd.edit(vim.fn.fnameescape(path))
end

--- Ask for one line of text; do nothing if the answer is empty.
function M.input(prompt, default, fn)
  vim.ui.input({ prompt = prompt, default = default }, function(text)
    if text and vim.trim(text) ~= '' then fn(vim.trim(text)) end
  end)
end

return M
