require("epack").setup({
  icons = true,
  eterm = { layout = 'bottom' },
  elsp = {
    servers = {
      ty = {
        cmd = { "ty", "server" },
        filetypes={"python"},
        root_markers = { '.git', 'pyproject.toml', vim.uv.cwd() },
      }
    }
  },
  edash = { auto_open = true },
})
