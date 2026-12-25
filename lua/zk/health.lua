--- Run with :checkhealth zk
return {
  check = function()
    local options = require('zk.config').options
    local function need(ok, what) vim.health[ok and 'ok' or 'error'](what) end
    vim.health.start('zk')
    need(vim.fn.has('nvim-0.12') == 1, 'Neovim 0.12+')
    need(pcall(require, 'fzf-lua'), 'fzf-lua')
    need(vim.fn.executable('fzf') == 1, 'fzf')
    need(#options.vaults > 0, 'at least one vault')
    for _, dir in ipairs(options.vaults) do need(vim.uv.fs_stat(dir) ~= nil, 'vault ' .. dir) end
  end,
}
