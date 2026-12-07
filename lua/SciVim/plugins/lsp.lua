---@diagnostic disable: redefined-local
return {
  {
    "neovim/nvim-lspconfig",
    event = { "BufNewFile", "BufReadPre", "BufReadPost" },
    config = function()
      local rename = vim.lsp.handlers["textDocument/rename"]
      vim.lsp.handlers["textDocument/rename"] = function(_, result, ctx)
        rename(_, result, ctx)
        local changes = result.changes or result.documentChanges
        vim.notify(("Renamed %s instance in %s file"):format(
          vim.iter(changes):fold(0, function(a, k, n)
            return a + #((n or k).edits or (n or k))
          end),
          #vim.tbl_keys(changes)
        ))
      end
      local function attacher(on_attach, name)
        return vim.api.nvim_create_autocmd("LspAttach", {
          callback = function(args)
            local buffer = args.buf
            local client = vim.lsp.get_client_by_id(args.data.client_id)
            if client and (not name or client.name == name) then
              return on_attach(client, buffer)
            end
          end,
        })
      end

      --- LSP Setter
      ---@param lsp string
      ---@param config table
      local function setlsp(lsp, config)
        vim.lsp.config(lsp, config)
        vim.lsp.enable(lsp)
      end
      local blink_ok, blink = pcall(require, "blink-cmp")
      local capabilities = vim.tbl_deep_extend(
        "force",
        {},
        vim.lsp.protocol.make_client_capabilities(),
        blink_ok and blink.get_lsp_capabilities() or {}
      )
      local icons = require("SciVim.extras.icons")

      vim.diagnostic.config({
        underline = true,
        update_in_insert = false,
        -- virtual_text = {
        -- 	spacing = 4,
        -- 	source = "if_many",
        -- 	prefix = "",
        -- },
        virtual_text = false,
        virtual_lines = {
          current_line = true,
          format = function(diagnostic)
            local severity_icons = {
              ERORR = icons.diagnostics.Error,
              HINT = icons.diagnostics.Hint,
              WARN = icons.diagnostics.Warn,
              INFO = icons.diagnostics.Info,
            }
            local function wrap_text(text, width, indent)
              indent = indent or "  "

              local lines = {}

              while #text > width do
                local line = text:sub(1, width)
                local last_space = line:reverse():find(" ")

                if last_space then
                  last_space = width - last_space + 1
                  table.insert(lines, text:sub(1, last_space - 1))
                  text = indent .. text:sub(last_space + 1):gsub("^%s+", "")
                else
                  -- No space found, force break
                  table.insert(lines, text:sub(1, width))
                  text = indent .. text:sub(width + 1)
                end
              end

              if #text > 0 then
                table.insert(lines, text)
              end

              return table.concat(lines, "\n")
            end

            -- Add prefix/source info before wrapping
            local prefix = ""
            if diagnostic.source then
              prefix = string.format(
                "%s [%s] ",
                severity_icons[vim.diagnostic.severity[diagnostic.severity]] or "[*]",
                diagnostic.source
              )
            end

            local full_text = prefix .. diagnostic.message
            return wrap_text(full_text, 70)
          end,
        },
        severity_sort = true,
        signs = {
          text = {
            [vim.diagnostic.severity.ERROR] = icons.diagnostics.Error,
            [vim.diagnostic.severity.WARN] = icons.diagnostics.Warn,
            [vim.diagnostic.severity.HINT] = icons.diagnostics.Hint,
            [vim.diagnostic.severity.INFO] = icons.diagnostics.Info,
          },
          numhl = {
            [vim.diagnostic.severity.WARN] = "WarningMsg",
            [vim.diagnostic.severity.ERROR] = "ErrorMsg",
            [vim.diagnostic.severity.INFO] = "DiagnosticInfo",
            [vim.diagnostic.severity.HINT] = "DiagnosticHint",
          },
        },
      })

      attacher(function(client, buffer)
        local floating = vim.lsp.util.open_floating_preview
        ---@diagnostic disable-next-line: duplicate-set-field
        vim.lsp.util.open_floating_preview = function(contents, syntax, opts)
          opts = vim.tbl_deep_extend("force", {
            border = "rounded",
            close_events = { "CursorMoved", "CursorMovedI" },
            max_width = 80,
            max_height = 18,
            focusable = true,
          }, opts or {})
          return floating(contents, syntax, opts)
        end
        -- Enable inlay hints if supported
        if client.server_capabilities.inlayHintProvider then
          vim.lsp.inlay_hint.enable(false, { bufnr = buffer })
        end



        -- Buffer-local keymaps helper
        local function map(mode, lhs, rhs, desc)
          vim.keymap.set(mode, lhs, rhs, { buffer = buffer, noremap = true, desc = desc })
        end

        -- Workspace management
        map("n", "<leader>wa", vim.lsp.buf.add_workspace_folder, "Add Workspace Folder")
        map("n", "<leader>wr", vim.lsp.buf.remove_workspace_folder, "Remove Workspace Folder")
        map("n", "<leader>wl", function()
          print(vim.inspect(vim.lsp.buf.list_workspace_folders()))
        end, "List Workspace Folders")

        -- Actions
        map("n", "K", vim.lsp.buf.hover, "Hover Documentation")
        map("n", "<leader>cc", function()
          local vl = not vim.diagnostic.config().virtual_lines
          vim.diagnostic.config({ virtual_lines = vl })
        end, "Toggle Virtual Lines")
        -- map("n", "<C-k>", vim.lsp.buf.signature_help, "Signature Help")
        map("n", "<leader>cr", vim.lsp.buf.rename, "Rename Symbol")
        map("n", "<leader>ch", function()
          vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = 0 }), { bufnr = 0 })
        end, "Inlay hinter")

        map({ "n", "v" }, "<leader>cf", function()
          vim.lsp.buf.format({ async = true })
        end, "Format")

        -- Diagnostics
        map("n", "<leader>q", vim.diagnostic.setloclist, "Set Diagnostic List")

        -- Codelens keymaps
        if client.server_capabilities.codeLensProvider then
          map("n", "<leader>cl", vim.lsp.codelens.run, "Run Codelens")
        end

        -- For tinymist
        map("n", "<leader>tp", function()
          client:exec_cmd({
            title = "pin",
            command = "tinymist.pinMain",
            arguments = { vim.api.nvim_buf_get_name(0) },
          }, { bufnr = buffer })
        end, "[T]inymist Pin")

        map("n", "<leader>lp", function()
          client:exec_cmd({
            title = "preview",
            command = "tinymist.startDefaultPreview",
          })
        end, "[T]inymist Preview")
        map("n", "<leader>tu", function()
          client:exec_cmd({
            title = "unpin",
            command = "tinymist.pinMain",
            arguments = { vim.v.null },
          }, { bufnr = buffer })
        end, "[T]inymist UnPin")

        -- For texlab
        map("n", "<leader>lf", "<CMD>LspTexlabForward<CR>", "forwardSearch texlab")

        -- Misc
        map("n", "<leader>lc", function()
          vim.print(vim.lsp.get_clients()[1].server_capabilities)
        end, "Lsp capabilities")
      end)

      local bashls = {
        capabilities = capabilities,
        cmd = { "bash-language-server", "start" },
        filetypes = { "bash", "dash", "sh" },
        root_markers = { '.git', vim.loop.cwd() },
        settings = {
          bashIde = {
            globPattern = "*@(.sh|.inc|.bash|.command|.zsh)",
          }
        },
        single_file_support = true,
      }
      setlsp("bashls", bashls)

      -- Lua LSP with special config
      local lua_ls = {
        capabilities = capabilities,
        cmd = { "lua-language-server" },
        root_markers = {
          "stylua.toml",
          ".stylua.toml",
          ".styluaignore",
          ".luarc.json",
          ".luarc",
          "luarc.json",
          ".luacheckrc",
          "selene.toml",
          ".selene.toml",
          ".git",
          "neoconf.json",
          ".neoconf.json",
        } or vim.loop.cwd(),
        settings = {
          Lua = {
            runtime = { version = "Lua 5.1" },
            workspace = {
              checkThirdParty = false,
              library = {
                vim.env.VIMRUNTIME,
                "${3rd}/luv/library",
              },
            },
            hint = { -- Inlay hints
              enable = true,
              arrayIndex = "Enable",
              setType = true,
              paramName = "All",
              paramType = true,
            },
            completion = {
              autoRequire = false,
              callSnippet = "Replace",
              displayContext = 5,
              keywordSnippet = "Both",
            },
            codelens = {
              enable = true,
            },
            hover = {
              enumsLimit = 3,
            },

            diagnostics = {
              globals = { "vim", "require", "it", "describe", "before_each", "after_each", "Snacks" },
            },
          },
        },
      }
      setlsp("lua_ls", lua_ls)
      -- Python
      -- local basedpyright = {
      --   capabilities = capabilities,
      --   command = { "basedpyright-langserver", "--stdio" },
      --   root_markers = {
      --     "pyrightconfig.json",
      --     "pyproject.toml",
      --     "setup.py",
      --     "setup.cfg",
      --     "requirements.txt",
      --     "Pipfile",
      --     ".git",
      --   },
      --   settings = {
      --     basedpyright = {
      --       inlayHints = true,
      --       disableDiagnostics = true,
      --       disableOrganizeImports = true,
      --       openFilesOnly = true,
      --       analysis = {
      --         diagnosticMode = "openFilesOnly",
      --         autosearchPaths = false,
      --         autoImportCompletions = false,
      --         logLevel = "Trace",
      --         diagnosticSeverityOverrides = {
      --           reportMissingTypeStubs = "none",
      --           reportUnusedImport = "information",
      --           reportUnusedClass = "information",
      --           reportAny = "none",
      --           reportUnusedFunction = "information",
      --           reportOptionalMemberAccess = "none",
      --           reportUnknownVariableType = "none",
      --           reportUnknownMemberType = "none",
      --           reportUnknownArgumentType = "none",
      --           reportUnusedCallResult = "none",
      --           reportWildcardImportFromLibrary = "none",
      --           reportUnannotatedClassAttribute = "none",
      --         },
      --         typeCheckingMode = "basic",
      --       },
      --     },
      --   },
      -- }
      -- setlsp("basedpyright", basedpyright)

      local ruff = {
        root_markers = { vim.uv.cwd() },
        cmd = { "ruff", "server" },
        init_option = {
          settings = {
            loglevel = "error",
          },
        },
      }
      setlsp("ruff", ruff)

      local ty = {
        capabilities = capabilities,
        filetypes = { "python" },
        cmd = { "ty", "server" },
        root_markers = { "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", ".git", },
        settings = {
          ty = {
            diagnosticMode = "workspace",
            inlayHints = {
              variableTypes = true,
              callArgumentNames = true,
            },
            completions = {
              autoImport = false,
              completeFunctionParentheses = true,
            }
          }

        }
      }

      setlsp("ty", ty)




      -- Latex & Typst ◆
      local texlab = {
        capabilities = capabilities,
        cmd = { "texlab" },
        filetypes = { "tex" },
        settings = {
          texlab = {
            bibtexFormatter = "texlab",
            build = {
              args = { "-pdf", "-interaction=nonstopmode", "-synctex=1", "%f" },
              executable = "latexmk",
              forwardSearchAfter = false,
              onSave = false,
            },
            chktex = {
              onEdit = false,
              onOpenAndSave = true,
            },
            inlayHints = {
              labelDefinitions = true,
              labelReferences = true,
              maxLength = nil,
            },
            diagnosticsDelay = 200,
            formatterLineLength = 100,
            forwardSearch = {
              executable = "oxucu",
              args = { "--synctex-forward", "%l:1:%f", "%p" },
            },
            latexFormatter = "tex-fmt",
            completion = {
              matcher = "fuzzy",
            },
            hover = {
              symbols = "glyph",
            }
            -- latexindent = {
            -- 	modifyLineBreaks = false,
            -- },
          },
        },
      }
      -- setlsp("texlab", texlab)
      -- local texquill = {
      --   capabilities = capabilities,
      --   cmd = { "texquill", "--stdio" },
      --   filetypes = { "tex", "latex", "plaintex" },
      --   root_markers = { ".latexmkrc", 'latexmkrc', '.git' or vim.uv.cwd() },
      --   handlers = {
      --     ['workspace/diagnostic/refresh'] = function(err, result, ctx, config)
      --       local response = vim.lsp.handlers['workspace/diagnostic/refresh'](err, result, ctx, config)
      --       local client = vim.lsp.get_client_by_id(ctx.client_id)
      --       if not err and client and client:supports_method('workspace/diagnostic') then
      --         for bufnr in pairs(client.attached_buffers) do
      --           client:request('textDocument/diagnostic', {
      --             textDocument = { uri = vim.uri_from_bufnr(bufnr) },
      --             identifier = client.server_capabilities.diagnosticProvider.identifier,
      --           }, nil, bufnr)
      --         end
      --       end
      --       return response
      --     end,
      --   },
      --
      -- }
      -- setlsp("texquill", texquill)
      local vitex = {
        capabilities = capabilities,
        cmd = { "vitex", "--stdio" },
        filetypes = { "tex", "plaintex", "bib" },
        root_markers = { ".latexmkrc", "latexmkrc", ".git", "main.tex" },
        settings = {
          vitex = {
            diagnostics   = { delayMs = 150, references = true },
            completion    = { snippets = true },
            build         = { executable = "pdflatex", args = { "-pdf", "-interaction=nonstopmode", "-synctex=1", "%f" }, onSave = false },
            formatting    = { indentEnvironments = true, indentWidth = 2 },
            -- Zathura example. Placeholders: %p pdf, %l line (1-based), %F tex file
            forwardSearch = { executable = "zathura", args = { "--synctex-forward", "%l:1:%F", "%p" } },
          },
        },
      }
      setlsp("vitex", vitex)

      local tinymist = {
        capabilities = capabilities,
        root_markers = { vim.uv.cwd() },
        settings = {
          formatterMode = "typstyle",
          exportPdf = "onType",
          semanticTokens = "enable",
          syntaxonly = "disable",
          -- completion = {
          -- 	triggerOnSnippetPlaceholders = false,
          -- 	postfixUfcsLeft = false,
          -- },
          lint = {
            enabled = true,
          },
        },
      }
      setlsp("tinymist", tinymist)

      local clangd = {
        capabilities = capabilities,
        root_markers = {
          "compile_commands.json",
          "compile_flags.txt",
          "configure.ac", -- AutoTools
          "Makefile",
          "configure.ac",
          "configure.in",
          "config.h.in",
          "meson.build",
          "meson_options.txt",
          "build.ninja",
          ".git",
        },
        cmd = {
          "clangd",
          "--background-index",
          "--clang-tidy",
          "--header-insertion=iwyu",
          "--completion-style=detailed",
          "--function-arg-placeholders",
          "--fallback-style=llvm",
          "--enable-config",
        },
        init_options = {
          usePlaceholders = true,
          completeUnimported = true,
          clangdFileStatus = true,
        },
      }
      -- setlsp("clangd", clangd)


      local zls = {
        capabilities = capabilities,
        cmd = { "zls" },
        settings = {
          zls = {
            enable_argument_placeholders = false,
            inlay_hints_show_variable_type_hints = false,
            warn_style = true,
          }
        }
      }
      setlsp("zls", zls)

      local qmlls = {
        capabilities = capabilities,
        root_markers = { vim.uv.cwd() },
        cmd = { "qmlls6" },
        filetypes = { "qml" },
      }
      setlsp("qmlls", qmlls)

      local rumdl = {
        capabilities = capabilities,
        root_markers = { vim.uv.cwd() },
        cmd = { "rumdl", "server" },
        filetypes = { "markdown", "markdownx" }
      }
      setlsp("rumdl", rumdl)


      local awk = {
        capabilities = capabilities,
        root_markers = { vim.uv.cwd() },
        cmd = { "awk-language-server" },
        filetypes = { "awk" },
        single_file_support = true,
        handlers = {
          ['workspace/workspaceFolders'] = function()
            return { {
              uri = 'file://' .. vim.fn.getcwd(),
              name = 'current_dir',
            } }
          end
        }
      }
      setlsp("awk", awk)
    end,


  },
}
