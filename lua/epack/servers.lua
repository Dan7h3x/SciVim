-- Server presets for Elsp. Every `settings` table is meant to be read and overridden:
--   elsp = { servers = { ty = { settings = { ty = { diagnosticMode = 'workspace' } } } } }
-- `optional` servers start only when you list them; `group` servers are alternatives, one is chosen.
local S = {}

local function def(name, t) S[name] = t end
local js = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact' }
local web = { 'html', 'css', 'scss', 'less', 'javascriptreact', 'typescriptreact', 'vue', 'svelte', 'astro' }
local git = '.git'
local py = { 'pyproject.toml', 'setup.py', 'setup.cfg', 'requirements.txt', git }
local pkg = { 'tsconfig.json', 'jsconfig.json', 'package.json', git }
--- Root marker matching a file name pattern.
local function like(pattern) return function(name) return name:match(pattern) ~= nil end end

-- Python -----------------------------------------------------------------------
def('ty', {
  cmd = { 'ty', 'server' },
  filetypes = { 'python' },
  group = 'python',
  rank = 3,
  root_markers = { 'ty.toml', 'pyproject.toml', 'setup.py', 'requirements.txt', git },
  settings = {
    ty = {
      disableLanguageServices = false,  -- true: type errors only
      diagnosticMode = 'openFilesOnly', -- 'off' | 'openFilesOnly' | 'workspace'
      showSyntaxErrors = true,
      inlayHints = { variableTypes = true, callArgumentNames = true },
      completions = { autoImport = true, completeFunctionParentheses = false },
    }
  }
})

local pyrefly_analysis = {
  diagnosticMode = 'openFilesOnly', -- or 'workspace'
  importFormat = 'absolute',        -- or 'relative'
  completeFunctionParens = false,
  autoImportCompletions = true,
  showHoverGoToLinks = true,
  inlayHintDebounceMs = 100,
  inlayHints = { callArgumentNames = 'partial', functionReturnTypes = true, variableTypes = true, pytestParameters = false },
}
local pyrefly_options = {
  typeCheckingMode = 'auto', -- off | basic | legacy | default | strict | all
  disableTypeErrors = false,
  disableLanguageServices = false,
  extraSearchPaths = {},
  extraProjectExcludes = {},
  configPath = '',
  streamDiagnostics = true,
  syncNotebooks = true,
  runnableCodeLens = false,
  referencesCodeLens = false,
  disabledLanguageServices = vim.empty_dict(), -- e.g. { rename = true }
}
def('pyrefly', {
  cmd = { 'pyrefly', 'lsp' },
  filetypes = { 'python' },
  group = 'python',
  rank = 4,
  root_markers = { 'pyrefly.toml', 'pyproject.toml', 'setup.py', 'requirements.txt', git },
  init_options = { analysis = pyrefly_analysis, pyrefly = pyrefly_options },
  -- sent again when the server asks for workspace/configuration
  settings = { python = { analysis = pyrefly_analysis, pyrefly = pyrefly_options } }
})

local pyright_analysis = {
  autoSearchPaths = true,
  useLibraryCodeForTypes = true,
  diagnosticMode = 'openFilesOnly',
  typeCheckingMode = 'standard',
  autoImportCompletions = true
}
def('basedpyright',
  {
    cmd = { 'basedpyright-langserver', '--stdio' },
    filetypes = { 'python' },
    group = 'python',
    rank = 1,
    root_markers = py,
    settings = {
      basedpyright = {
        disableOrganizeImports = false,
        analysis = vim.tbl_extend('force', pyright_analysis, {
          inlayHints = { variableTypes = true, callArgumentNames = true, functionReturnTypes = true, genericTypes = false } })
      }
    }
  })
def('pyright', {
  cmd = { 'pyright-langserver', '--stdio' },
  filetypes = { 'python' },
  group = 'python',
  rank = 2,
  root_markers = py,
  settings = { pyright = { disableOrganizeImports = false }, python = { analysis = pyright_analysis } }
})
def('zuban', { cmd = { 'zuban', 'server' }, filetypes = { 'python' }, group = 'python', rank = 5, root_markers = py })
def('ruff',
  {
    cmd = { 'ruff', 'server' },
    filetypes = { 'python' },
    root_markers = { 'ruff.toml', '.ruff.toml', 'pyproject.toml', git },
    init_options = {
      settings = {
        lineLength = 88,
        fixAll = true,
        organizeImports = true,
        showSyntaxErrors = true,
        lint = { enable = true, preview = false },
        format = { preview = false },
        codeAction = { disableRuleComment = { enable = true }, fixViolation = { enable = true } }
      }
    }
  })

-- JavaScript / TypeScript and the web ------------------------------------------
local ts_hints = {
  parameterNames = { enabled = 'literals', suppressWhenArgumentMatchesName = true },
  parameterTypes = { enabled = true },
  variableTypes = { enabled = false },
  propertyDeclarationTypes = { enabled = true },
  functionLikeReturnTypes = { enabled = true },
  enumMemberValues = { enabled = true }
}
local ts_prefs = { importModuleSpecifier = 'shortest', quoteStyle = 'auto' }
local ts_lang = {
  inlayHints = ts_hints,
  preferences = ts_prefs,
  suggest = { completeFunctionCalls = true },
  updateImportsOnFileMove = { enabled = 'always' }
}
local ts_settings = { typescript = ts_lang, javascript = ts_lang }

def('tsgo', {
  cmd = { 'tsgo', '--lsp', '--stdio' },
  filetypes = js,
  root_markers = pkg,
  group = 'typescript',
  rank = 1,
  settings = ts_settings,
  -- TypeScript 7 ships the server inside `tsc`
  detect = function()
    if vim.fn.executable('tsgo') == 1 then return { 'tsgo', '--lsp', '--stdio' } end
    if vim.fn.executable('tsc') == 0 then return nil end
    -- read the version from the package: running `tsc` would start Node on every launch
    local real = vim.uv.fs_realpath(vim.fn.exepath('tsc'))
    if not real then return nil end
    local fd = io.open(vim.fs.joinpath(vim.fs.dirname(vim.fs.dirname(real)), 'package.json'))
    if not fd then return nil end
    local ok, pkg_json = pcall(vim.json.decode, fd:read('*a'))
    fd:close()
    local major = ok and type(pkg_json) == 'table' and pkg_json.name == 'typescript' and
        tonumber(tostring(pkg_json.version):match('^(%d+)'))
    if major and major >= 7 then return { 'tsc', '--lsp', '--stdio' } end
  end
})
def('vtsls', {
  cmd = { 'vtsls', '--stdio' },
  filetypes = js,
  root_markers = pkg,
  group = 'typescript',
  rank = 2,
  settings = vim.tbl_extend('force', {
    vtsls = {
      autoUseWorkspaceTsdk = true,
      experimental = { completion = { enableServerSideFuzzyMatch = true } }
    }
  }, ts_settings)
})
def('ts_ls',
  {
    cmd = { 'typescript-language-server', '--stdio' },
    filetypes = js,
    root_markers = pkg,
    group = 'typescript',
    rank = 3,
    init_options = {
      hostInfo = 'neovim',
      preferences = {
        includeInlayParameterNameHints = 'literals',
        includeInlayFunctionLikeReturnTypeHints = true,
        includeInlayVariableTypeHints = false,
        includeCompletionsForModuleExports = true
      }
    }
  })
def('denols', {
  cmd = { 'deno', 'lsp' },
  filetypes = js,
  root_markers = { 'deno.json', 'deno.jsonc' },
  optional = true,
  settings = { deno = { enable = true, lint = true, suggest = { imports = { hosts = { ['https://deno.land'] = true } } } } }
})
def('biome', {
  cmd = { 'biome', 'lsp-proxy' },
  filetypes = vim.list_extend({ 'json', 'jsonc', 'css' }, js),
  root_markers = { 'biome.json', 'biome.jsonc' },
  workspace_required = true
})
def('oxlint',
  { cmd = { 'oxlint', '--lsp' }, filetypes = js, root_markers = { '.oxlintrc.json' }, workspace_required = true })
def('eslint', {
  cmd = { 'vscode-eslint-language-server', '--stdio' },
  filetypes = js,
  optional = true,
  root_markers = { 'eslint.config.js', 'eslint.config.mjs', '.eslintrc.json', '.eslintrc.js', 'package.json' },
  settings = {
    validate = 'on',
    run = 'onType',
    format = false,
    quiet = false,
    problems = { shortenToSingleLine = false },
    workingDirectory = { mode = 'location' },
    nodePath = '',
    rulesCustomizations = {},
    codeAction = { disableRuleComment = { enable = true, location = 'separateLine' }, showDocumentation = { enable = true } }
  }
})
def('vue_ls', { cmd = { 'vue-language-server', '--stdio' }, filetypes = { 'vue' }, root_markers = pkg })
def('svelte', { cmd = { 'svelteserver', '--stdio' }, filetypes = { 'svelte' }, root_markers = pkg })
def('astro', {
  cmd = { 'astro-ls', '--stdio' },
  filetypes = { 'astro' },
  root_markers = pkg,
  init_options = { typescript = {} }
})
def('tailwindcss', {
  cmd = { 'tailwindcss-language-server', '--stdio' },
  filetypes = web,
  optional = true,
  root_markers = { 'tailwind.config.js', 'tailwind.config.ts', 'postcss.config.js', 'package.json', git },
  settings = {
    tailwindCSS = {
      validate = true,
      classAttributes = { 'class', 'className', 'classList', 'ngClass' },
      lint = { cssConflict = 'warning', invalidApply = 'error', unknownAtRule = 'warning' }
    }
  }
})
def('emmet_language_server',
  { cmd = { 'emmet-language-server', '--stdio' }, filetypes = web, optional = true, root_markers = { git } })
def('html',
  {
    cmd = { 'vscode-html-language-server', '--stdio' },
    filetypes = { 'html' },
    root_markers = { 'package.json', git },
    init_options = {
      provideFormatter = true,
      embeddedLanguages = { css = true, javascript = true },
      configurationSection = { 'html', 'css', 'javascript' }
    },
    settings = { html = { format = { wrapLineLength = 120 }, hover = { documentation = true, references = true } } }
  })
def('cssls', {
  cmd = { 'vscode-css-language-server', '--stdio' },
  filetypes = { 'css', 'scss', 'less' },
  root_markers = { 'package.json', git },
  init_options = { provideFormatter = true },
  settings = { css = { validate = true, lint = { unknownAtRules = 'ignore' } }, scss = { validate = true }, less = { validate = true } }
})
def('graphql', {
  cmd = { 'graphql-lsp', 'server', '-m', 'stream' },
  filetypes = { 'graphql' },
  root_markers = { '.graphqlrc', '.graphqlrc.json', '.graphqlrc.yaml', 'graphql.config.json' }
})
def('prismals',
  { cmd = { 'prisma-language-server', '--stdio' }, filetypes = { 'prisma' }, root_markers = { 'schema.prisma', 'package.json', git } })

-- systems ------------------------------------------------------------------------
def('lua_ls', {
  cmd = { 'lua-language-server' },
  filetypes = { 'lua' },
  root_markers = { { '.luarc.json', '.luarc.jsonc', '.stylua.toml' }, git },
  settings = {
    Lua = {
      runtime = { version = 'LuaJIT' },
      workspace = { checkThirdParty = false, library = { vim.env.VIMRUNTIME } },
      completion = { callSnippet = 'Replace', keywordSnippet = 'Replace' },
      diagnostics = { globals = { 'vim' }, disable = {} },
      format = { enable = true },
      hint = { enable = true, arrayIndex = 'Disable', setType = true, paramName = 'Literal' },
      codeLens = { enable = true },
      doc = { privateName = { '^_' } },
      telemetry = { enable = false }
    }
  }
})
def('rust_analyzer', {
  cmd = { 'rust-analyzer' },
  filetypes = { 'rust' },
  root_markers = { 'Cargo.toml', git },
  settings = {
    ['rust-analyzer'] = {
      cargo = { allFeatures = true, buildScripts = { enable = true } },
      procMacro = { enable = true },
      check = { command = 'clippy', extraArgs = { '--no-deps' } },
      checkOnSave = true,
      completion = { callable = { snippets = 'fill_arguments' }, postfix = { enable = true }, autoimport = { enable = true } },
      imports = { granularity = { group = 'module' }, prefix = 'self' },
      inlayHints = {
        bindingModeHints = { enable = false },
        closingBraceHints = { minLines = 25 },
        closureReturnTypeHints = { enable = 'with_block' },
        lifetimeElisionHints = { enable = 'skip_trivial' },
        parameterHints = { enable = true },
        typeHints = { enable = true }
      },
      lens = { enable = true, references = { adt = { enable = false }, method = { enable = false } } },
      files = { excludeDirs = { '.direnv', '.git', 'target', 'node_modules' } }
    }
  }
})
def('gopls',
  {
    cmd = { 'gopls' },
    filetypes = { 'go', 'gomod', 'gowork', 'gotmpl' },
    root_markers = { 'go.work', 'go.mod', git },
    settings = {
      gopls = {
        gofumpt = true,
        staticcheck = true,
        usePlaceholders = true,
        completeUnimported = true,
        semanticTokens = true,
        directoryFilters = { '-.git', '-node_modules', '-vendor' },
        analyses = { nilness = true, unusedparams = true, unusedwrite = true, useany = true, shadow = false },
        codelenses = {
          generate = true,
          gc_details = false,
          regenerate_cgo = true,
          run_govulncheck = true,
          test = true,
          tidy = true,
          upgrade_dependency = true,
          vendor = true
        },
        hints = {
          assignVariableTypes = true,
          compositeLiteralFields = true,
          compositeLiteralTypes = true,
          constantValues = true,
          functionTypeParameters = true,
          parameterNames = true,
          rangeVariableTypes = true
        }
      }
    }
  })
def('clangd', {
  cmd = { 'clangd', '--background-index', '--clang-tidy', '--header-insertion=iwyu',
    '--completion-style=detailed', '--function-arg-placeholders', '--fallback-style=llvm' },
  filetypes = { 'c', 'cpp', 'objc', 'objcpp', 'cuda' },
  root_markers = { 'compile_commands.json', 'compile_flags.txt', '.clangd', '.clang-format', git },
  capabilities = { offsetEncoding = { 'utf-16' } },
  init_options = { usePlaceholders = true, completeUnimported = true, clangdFileStatus = true }
})
def('zls', {
  cmd = { 'zls' },
  filetypes = { 'zig' },
  root_markers = { 'build.zig', git },
  settings = { zls = { enable_build_on_save = true, semantic_tokens = 'partial', inlay_hints_show_builtin = true } }
})
def('ols', { cmd = { 'ols' }, filetypes = { 'odin' }, root_markers = { 'ols.json', git } })
def('nimlangserver', { cmd = { 'nimlangserver' }, filetypes = { 'nim' }, root_markers = { like('%.nimble$'), git } })
def('asm_lsp', { cmd = { 'asm-lsp' }, filetypes = { 'asm', 'vmasm' }, root_markers = { '.asm-lsp.toml', git } })
def('sourcekit', { cmd = { 'sourcekit-lsp' }, filetypes = { 'swift' }, root_markers = { 'Package.swift', git } })

-- JVM, .NET, mobile -------------------------------------------------------------
def('jdtls',
  {
    cmd = { 'jdtls' },
    filetypes = { 'java' },
    root_markers = { 'pom.xml', 'build.gradle', 'build.gradle.kts', git },
    settings = {
      java = {
        signatureHelp = { enabled = true },
        inlayHints = { parameterNames = { enabled = 'all' } },
        completion = { favoriteStaticMembers = { 'org.junit.jupiter.api.Assertions.*' } }
      }
    }
  })
def('kotlin_lsp', {
  cmd = { 'kotlin-lsp', '--stdio' },
  filetypes = { 'kotlin' },
  root_markers = { 'settings.gradle', 'settings.gradle.kts', 'build.gradle.kts', 'pom.xml', git }
})
def('metals', {
  cmd = { 'metals' },
  filetypes = { 'scala', 'sbt' },
  root_markers = { 'build.sbt', 'build.sc', git },
  settings = { metals = { showInferredType = true, showImplicitArguments = false } }
})
def('dartls',
  {
    cmd = { 'dart', 'language-server', '--protocol=lsp' },
    filetypes = { 'dart' },
    root_markers = { 'pubspec.yaml' },
    settings = { dart = { completeFunctionCalls = true, showTodos = true } },
    init_options = { closingLabels = true, outline = true, suggestFromUnimportedLibraries = true }
  })
def('csharp_ls',
  { cmd = { 'csharp-ls' }, filetypes = { 'cs' }, root_markers = { like('%.slnx?$'), like('%.csproj$'), git } })
def('fsautocomplete', {
  cmd = { 'fsautocomplete', '--adaptive-lsp-server-enabled' },
  filetypes = { 'fsharp' },
  root_markers = { like('%.slnx?$'), like('%.fsproj$'), git }
})

-- functional ----------------------------------------------------------------------
def('hls', {
  cmd = { 'haskell-language-server-wrapper', '--lsp' },
  filetypes = { 'haskell', 'lhaskell' },
  root_markers = { 'hie.yaml', 'stack.yaml', 'cabal.project', like('%.cabal$'), git },
  settings = { haskell = { formattingProvider = 'fourmolu', checkProject = true } }
})
def('ocamllsp', {
  cmd = { 'ocamllsp' },
  filetypes = { 'ocaml', 'ocamlinterface', 'reason', 'dune' },
  root_markers = { 'dune-project', like('%.opam$'), git },
  settings = { codelens = { enable = true }, inlayHints = { enable = true } }
})
def('expert',
  {
    cmd = { 'expert', '--stdio' },
    filetypes = { 'elixir', 'eelixir', 'heex' },
    root_markers = { 'mix.exs', git },
    group = 'elixir',
    rank = 1
  })
def('elixirls', {
  cmd = { 'elixir-ls' },
  filetypes = { 'elixir', 'eelixir', 'heex' },
  root_markers = { 'mix.exs', git },
  group = 'elixir',
  rank = 2,
  settings = { elixirLS = { dialyzerEnabled = true, fetchDeps = false } }
})
def('elp',
  {
    cmd = { 'elp', 'server' },
    filetypes = { 'erlang' },
    root_markers = { 'rebar.config', 'erlang.mk', git },
    group =
    'erlang',
    rank = 1
  })
def('erlang_ls',
  { cmd = { 'erlang_ls' }, filetypes = { 'erlang' }, root_markers = { 'rebar.config', git }, group = 'erlang', rank = 2 })
def('gleam', { cmd = { 'gleam', 'lsp' }, filetypes = { 'gleam' }, root_markers = { 'gleam.toml', git } })
def('elmls', { cmd = { 'elm-language-server' }, filetypes = { 'elm' }, root_markers = { 'elm.json' } })

-- Lisps ------------------------------------------------------------------------------
def('sextant', { cmd = { 'sextant' }, filetypes = { 'lisp' }, root_markers = { like('%.asd$'), 'qlfile', git } })
def('clojure_lsp',
  { cmd = { 'clojure-lsp' }, filetypes = { 'clojure', 'edn' }, root_markers = { 'deps.edn', 'project.clj', 'bb.edn', git } })
def('fennel_ls', { cmd = { 'fennel-ls' }, filetypes = { 'fennel' }, root_markers = { 'flsproject.fnl', git } })
def('racket_langserver',
  {
    cmd = { 'racket', '-l', 'racket-langserver' },
    filetypes = { 'racket', 'scheme' },
    root_markers = { 'info.rkt', git },
    optional = true
  })

-- documents and science ----------------------------------------------------------------
-- def('texlab',
--   {
--     cmd = { 'texlab' },
--     filetypes = { 'tex', 'plaintex', 'bib' },
--     root_markers = { '.latexmkrc', 'latexmkrc', '.texlabroot', 'Tectonic.toml', git },
--     settings = {
--       texlab = {
--         build = {
--           executable = 'latexmk',
--           args = { '-pdf', '-interaction=nonstopmode', '-synctex=1', '%f' },
--           onSave = false,
--           forwardSearchAfter = false
--         },
--         forwardSearch = {},
--         chktex = { onOpenAndSave = true, onEdit = false },
--         diagnosticsDelay = 300,
--         latexFormatter = 'latexindent',
--         latexindent = { modifyLineBreaks = false },
--         inlayHints = { labelDefinitions = true, labelReferences = true },
--         completion = { matcher = 'fuzzy-ignore-case' }
--       }
--     }
--   })

def("vitex", {
  cmd = { "vitex", "--stdio" },
  filetypes = { "tex", "plaintex", "bib" },
  root_markers = { ".latexmkrc", "latexmkrc", ".git", "main.tex" },
  settings = {
    vitex = {
      diagnostics   = { delayMs = 300, references = true },
      completion    = { snippets = true },
      build         = {
        executable = "latexmk",
        args = { "-pdf", "-interaction=nonstopmode", "-synctex=1", "%f" },
        onSave = false
      },
      codeLens      = { build = true, labels = true },
      spell         = { enabled = true, language = "en_US" },
      formatting    = { indentEnvironments = true, indentWidth = 2 },
      -- Zathura example. Placeholders: %p pdf, %l line (1-based), %F tex file
      forwardSearch = {
        executable = "oxucu",
        args = { "--synctex-forward", "%l:1:%F", "%p" }
      },
    },
  },
})


def('tinymist', {
  cmd = { 'tinymist' },
  filetypes = { 'typst' },
  root_markers = { 'typst.toml', git },
  settings = { formatterMode = 'typstyle', exportPdf = 'never', semanticTokens = 'enable' }
})
def('matlab_ls', {
  cmd = { 'matlab-language-server', '--stdio' },
  filetypes = { 'matlab' },
  root_markers = { git },
  settings = { MATLAB = { indexWorkspace = true, installPath = '', matlabConnectionTiming = 'onStart', telemetry = false } }
})
def('julials', {
  cmd = { 'julia', '--startup-file=no', '--history-file=no', '-e',
    'using LanguageServer; runserver()' },
  filetypes = { 'julia' },
  root_markers = { 'Project.toml', 'JuliaProject.toml', git },
  optional = true
})
def('r_language_server',
  {
    cmd = { 'R', '--no-echo', '-e', 'languageserver::run()' },
    filetypes = { 'r', 'rmd', 'quarto' },
    root_markers = { 'DESCRIPTION', like('%.Rproj$'), git },
    optional = true,
    settings = { r = { lsp = { rich_documentation = true } } }
  })
def('fortls',
  {
    cmd = { 'fortls', '--notify_init', '--hover_signature', '--use_signature_help' },
    filetypes = { 'fortran' },
    root_markers = { '.fortls', git }
  })
def('marksman',
  {
    cmd = { 'marksman', 'server' },
    filetypes = { 'markdown' },
    root_markers = { '.marksman.toml', git },
    group =
    'markdown',
    rank = 1
  })
def('markdown_oxide',
  {
    cmd = { 'markdown-oxide' },
    filetypes = { 'markdown' },
    root_markers = { '.moxide.toml', '.obsidian', git },
    group = 'markdown',
    rank = 2
  })
def('harper_ls',
  {
    cmd = { 'harper-ls', '--stdio' },
    filetypes = { 'markdown', 'text', 'gitcommit', 'typst', 'tex' },
    optional = true,
    root_markers = { git },
    settings = {
      ['harper-ls'] = {
        linters = { SentenceCapitalization = false, SpellCheck = true },
        diagnosticSeverity = 'hint'
      }
    }
  })
def('ltex_plus',
  {
    cmd = { 'ltex-ls-plus' },
    filetypes = { 'tex', 'markdown', 'typst', 'gitcommit' },
    optional = true,
    root_markers = { git },
    settings = { ltex = { language = 'en-US', checkFrequency = 'save', additionalRules = { enablePickyRules = false } } }
  })
def('typos_lsp',
  {
    cmd = { 'typos-lsp' },
    filetypes = { 'markdown', 'text', 'lua', 'python', 'rust', 'go', 'c', 'cpp' },
    optional = true,
    root_markers = { 'typos.toml', '_typos.toml', git },
    init_options = { diagnosticSeverity = 'Hint' }
  })

-- shell, build, infrastructure, data -----------------------------------------------------
def('bashls', {
  cmd = { 'bash-language-server', 'start' },
  filetypes = { 'sh', 'bash' },
  root_markers = { git },
  settings = { bashIde = { globPattern = '*@(.sh|.inc|.bash|.command)', shellcheckPath = 'shellcheck', shfmt = { path = 'shfmt' } } }
})
def('fish_lsp', { cmd = { 'fish-lsp', 'start' }, filetypes = { 'fish' }, root_markers = { 'config.fish', git } })
def('powershell_es',
  { cmd = { 'powershell-editor-services', '-Stdio' }, filetypes = { 'ps1' }, optional = true, root_markers = { git } })
def('nixd', {
  cmd = { 'nixd' },
  filetypes = { 'nix' },
  root_markers = { 'flake.nix', git },
  group = 'nix',
  rank = 1,
  settings = { nixd = { formatting = { command = { 'nixfmt' } } } }
})
def('nil_ls', {
  cmd = { 'nil' },
  filetypes = { 'nix' },
  root_markers = { 'flake.nix', git },
  group = 'nix',
  rank = 2,
  settings = { ['nil'] = { formatting = { command = { 'nixfmt' } }, nix = { flake = { autoArchive = false } } } }
})
def('neocmake', { cmd = { 'neocmakelsp', 'stdio' }, filetypes = { 'cmake' }, root_markers = { 'CMakeLists.txt', git } })
def('dockerls',
  {
    cmd = { 'docker-langserver', '--stdio' },
    filetypes = { 'dockerfile' },
    root_markers = { 'Dockerfile', git },
    settings = { docker = { languageserver = { formatter = { ignoreMultilineInstructions = true } } } }
  })
def('terraformls',
  { cmd = { 'terraform-ls', 'serve' }, filetypes = { 'terraform', 'terraform-vars' }, root_markers = { '.terraform', git } })
def('jsonls',
  {
    cmd = { 'vscode-json-language-server', '--stdio' },
    filetypes = { 'json', 'jsonc' },
    root_markers = { git },
    init_options = { provideFormatter = true },
    settings = { json = { validate = { enable = true }, format = { enable = true } } }
  })
def('yamlls', {
  cmd = { 'yaml-language-server', '--stdio' },
  filetypes = { 'yaml' },
  root_markers = { git },
  settings = {
    redhat = { telemetry = { enabled = false } },
    yaml = {
      keyOrdering = false,
      validate = true,
      hover = true,
      completion = true,
      format = { enable = true },
      schemaStore = { enable = true }
    }
  }
})
def('tombi',
  {
    cmd = { 'tombi', 'lsp' },
    filetypes = { 'toml' },
    root_markers = { 'tombi.toml', 'pyproject.toml', git },
    group =
    'toml',
    rank = 1
  })
def('taplo',
  {
    cmd = { 'taplo', 'lsp', 'stdio' },
    filetypes = { 'toml' },
    root_markers = { '.taplo.toml', 'taplo.toml', git },
    group = 'toml',
    rank = 2
  })
def('lemminx', { cmd = { 'lemminx' }, filetypes = { 'xml', 'xsd', 'svg' }, root_markers = { git } })
def('sqls',
  { cmd = { 'sqls' }, filetypes = { 'sql' }, root_markers = { 'config.yml', git }, settings = { sqls = { connections = {} } } })
def('postgres_lsp', {
  cmd = { 'postgres-language-server', 'lsp-proxy' },
  filetypes = { 'sql' },
  optional = true,
  root_markers = { 'postgres-language-server.jsonc' }
})
def('buf_ls', { cmd = { 'buf', 'lsp', 'serve' }, filetypes = { 'proto' }, root_markers = { 'buf.yaml', git } })
def('vimls', { cmd = { 'vim-language-server', '--stdio' }, filetypes = { 'vim' }, root_markers = { git } })
def('glsl_analyzer', { cmd = { 'glsl_analyzer' }, filetypes = { 'glsl', 'vert', 'frag' }, root_markers = { git } })
def('wgsl_analyzer', { cmd = { 'wgsl-analyzer' }, filetypes = { 'wgsl' }, root_markers = { git } })
def('solidity_ls', {
  cmd = { 'nomicfoundation-solidity-language-server', '--stdio' },
  filetypes = { 'solidity' },
  root_markers = { 'hardhat.config.js', 'foundry.toml', git }
})
def('intelephense',
  {
    cmd = { 'intelephense', '--stdio' },
    filetypes = { 'php' },
    root_markers = { 'composer.json', git },
    group = 'php',
    rank = 1,
    settings = { intelephense = { files = { maxSize = 2000000 }, format = { enable = true } } }
  })
def('phpactor',
  {
    cmd = { 'phpactor', 'language-server' },
    filetypes = { 'php' },
    root_markers = { 'composer.json', git },
    group =
    'php',
    rank = 2
  })
def('ruby_lsp',
  {
    cmd = { 'ruby-lsp' },
    filetypes = { 'ruby', 'eruby' },
    root_markers = { 'Gemfile', git },
    group = 'ruby',
    rank = 1,
    init_options = { formatter = 'auto' }
  })
def('solargraph',
  {
    cmd = { 'solargraph', 'stdio' },
    filetypes = { 'ruby' },
    root_markers = { 'Gemfile', git },
    group = 'ruby',
    rank = 2,
    settings = { solargraph = { diagnostics = true } }
  })
def('perlnavigator', {
  cmd = { 'perlnavigator', '--stdio' },
  filetypes = { 'perl' },
  root_markers = { git },
  settings = { perlnavigator = { perlPath = 'perl', enableWarnings = true } }
})

return S
