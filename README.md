# epack: twenty-four plugins for Neovim 0.13+

Eterm, Etree, Elsp, Ebug, Emd, Enote, Edash, Egit, Esitter, Eui, Ecomp, Eqf, Eedit, Ekeys, Eformat, Etheme, Epeek, Esnip, Epick, Eopt, Eauto, Ekey, Emarks and Etask. Pure Lua on Neovim builtins, no plugin dependencies.

## New in 1.3: typing, completion and picking

- **Pairs:** brackets inside strings no longer confuse pairing; `rb""`, `'''`, `<>` after type names, `/* */`,
  `<!-- -->`, `$$` in TeX, closing ``` fences, and `end` / `fi` / `done` on Enter. Enter between brackets now works
  in Markdown too. Options: `eedit = { endwise = false, comments = false, generics = {} }`.
- **Completion:** `<Tab>` steps over a closing bracket or quote; nearest buffer words first; folders end in `/`, dot
  files appear after a dot, `$VAR/` paths work; recently accepted items are remembered across restarts.
  Options: `ecomp = { tabout = false, remember = false }`.
- **Picker:** smart case, `a|b` alternatives, `file:42:7`, PgUp/PgDn, `Alt-w` to insert the word under the cursor,
  resume returns to the same entry, and faster narrowing on large lists. These apply to the built-in engine, not to
  the optional `sk` engine.

## New in 1.2

**Available straight away**

- **Worktrees:** `:Egit worktrees` switches between, or creates, git worktrees.
- **Watch a task:** `<leader>ow` or `:Etask watch` reruns the last task on every save; repeat to stop.
- **Multiple cursors:** `<leader>cw` at every match of the word or selection, `<leader>cd` at diagnostics,
  `<leader>cq` at quickfix entries. The statusline counts them; `CTRL-L` clears.
- **Server status:** `:Elsp status` lists running servers; `r` restart, `s` stop, `l` log.
- **Format changes:** `:Eformat changed` formats only the blocks that differ from the git index.
- **Note graph:** `<leader>vG` opens the vault graph in your browser; `:Enote graph 2` keeps to two links around a note.
- **Paste images:** `<leader>vp` or `:Enote paste [name]` (needs `wl-paste`, `xclip` or `pngpaste`).

**Off until you turn them on**

```lua
require('epack').setup({
  etree = { trash = true },            -- d moves to a trash folder, u restores (this Neovim session)
  eformat = { changed_only = true },   -- format on save touches only your changes
  emarks = { per_branch = true },      -- each git branch keeps its own marks
  eterm = { restore = true },          -- shells return when you restore an Edash session
  ebug = { virtual_text = 'scope' },   -- values beside earlier lines, not just the stopped one
})
```

- The trash is `stdpath('data')/etree_trash`. It is not emptied automatically.
- With `changed_only`, a block of adjacent lines that includes your change is formatted as a whole. Language-server
  formatting is skipped in this mode, and files git does not track are formatted entirely.
- Restored shells are fresh shells in the same folders. Terminal commands are never saved or rerun.

## Install

Unzip to `~/.local/share/nvim/site/pack/local/start/epack`, then in `init.lua`:

```lua
vim.g.mapleader = ' '          -- set BEFORE setup
require('epack').setup({
  -- icons = false,            -- no Nerd Font
  -- ebug = false,             -- disable a module
  -- eterm = { layout = 'bottom' },
  -- elsp = { format_on_save = { 'lua', 'go' }, servers = { lua_ls = {} , jsonls = false } },
})
```

Optional tools: `git`, `rg`, a Nerd Font (`mini.icons` is used if installed), language servers,
and debug adapters (`pip install debugpy`, `gdb` 14+, `lldb-dap`, `codelldb`, `dlv`).

## Eterm: terminals (`:Eterm [float|bottom|right|new|rename|<cmd>]`)
- `<C-\>` toggle · `<leader>tn` new · `tt` select · `tx` kill · `tf/tb/tr` layout · `ts` send line/selection
- Inside: `<C-arrows>` resize · `<M-w>` focus editor · `<M-m>` maximize · `<M-l>` next layout
- `<M-n>` new · `<M-[>` `<M-]>` or `<M-1..9>` switch · `<M-r>` rename · `<M-x>` kill · `<Esc><Esc>` normal mode

## Etree: explorer (`<leader>e`, reveal `<leader>E`, `?` for help)
- `l/<CR>` open · `h` collapse · `s v t` split/vsplit/tab · `<Tab>` preview
- `a` create (end with `/` for a folder) · `r` rename/move · `d` delete · `c x p` copy/cut/paste
- `m` mark several · `E` bulk rename by editing text, then `:w` · `y Y` yank path
- `f` find · `g/` grep · `T` terminal here · `gx` system open · `- .` change root · `H` hidden

## Elsp: LSP (`:Elsp [info|restart|log]`)
Enables every known server found on `$PATH`, with completion (handled by Ecomp when on), inlay hints, folding,
document highlight, inline completion, linked editing and progress messages.
- Builtin: `K grn gra grr gri grt gO [d ]d`
- Added: `gd gD` · `<leader>l` + `t i r n a f k s o c C h H` · `ld lq lQ` diagnostics
- Toggles: `<leader>lv` virtual lines · `lI` inlay hints · `lF` format on save

## Ebug: debugger (`:Ebug`)
- `F5` start/continue · `F9` breakpoint · `F10` over · `F11` into · `S-F11` out
- `<leader>d` + `B` condition · `L` logpoint · `X` clear · `C` run to cursor · `k` evaluate
- `dw` watch · `du` UI · `dp` pause · `dr` restart · `dq` stop
- Panel: `<CR>` expand/jump · `a` add watch · `d` remove. Type expressions at the `dbg>` prompt.
- Ready for Python, C/C++/Rust and Go. Reads `.vscode/launch.json` for those adapters.

## Emd: Markdown (`:Emd [toggle|read|toc|table]`)
Renders headings, lists, checkboxes, tables, code blocks, quotes and callouts. The cursor line stays raw.
- `<CR>` follow link · `o` / insert `<CR>` continue lists
- `<leader>m` + `x` checkbox · `>` `<` heading level · `f` format table · `t` contents · `r` render · `p` reading mode
- Visual: `<leader>m` + `b i c s l` bold/italic/code/strike/link

## Enote: notes in Markdown vaults (`:Enote`)
Obsidian-style features for the folders you list, and only those. Directories are categories. Files stay plain Markdown.

```lua
require('epack').setup({
  enote = {
    vaults = {
      '~/notes',
      { name = 'work', path = '~/work/wiki', daily = 'journal', inbox = 'inbox' },
    },
  },
})
```

**Anywhere:** `<leader>v` + `f` find · `g` grep · `n` new · `d` today · `c` capture · `v` switch vault · `t` tags · `x` tasks · `k` categories

**In a note:** `<CR>` follow a link (a missing note is created) or toggle a task · `]w [w` next/previous link ·
`<leader>v` + `b` backlinks sidebar · `r` rename · `m` move to a category · `T` template · visual `e` extract into a new note

**Through LSP:** type `[[` for notes and aliases, `[[Note#` for headings, `#` for tags · `K` preview ·
`gd` definition · `grr` backlinks · `grn` rename note or tag · `gra` link a mention or create a note · `gO` outline

**Commands:** `:Enote daily yesterday|tomorrow|+3|2027-01-15` · `capture <text>` · `new ideas/Title` · `find <category>` ·
`tasks <category>` · `tags <tag>` · `orphans` · `broken` · `random`

- **Links:** `[[Note]]`, `[[category/Note#Heading|label]]`, `[[Note#^block]]`, `![[image.png]]` and relative Markdown links.
- **Safe renames:** rename and move rewrite the links, including renames made in Etree while a note of that vault is open.
- **Templates:** `templates/<category>.md`, else `templates/default.md`; `templates/daily.md` for daily notes.
  Placeholders: `{{title}} {{category}} {{date}} {{time}} {{yesterday}} {{tomorrow}} {{date:%d %B}} {{cursor}}`.
- **Tasks:** `- [ ] text due:2027-01-15` (or `📅 2027-01-15`), overdue first.
- **Options:** `daily`, `daily_format`, `templates`, `inbox`, `template`, `daily_template`, `conceal`, `diagnostics`,
  `sidebar_width` (these can be set per vault) and `keys`.

## Edash: dashboard (`<leader>h`)
Shortcuts, recent files (`1-9`), projects, sessions per directory, version and branch.
- `:Edash pin|unpin|save|restore`
- `<leader>ff` fuzzy find (`:find`, `<Tab>` completes) · `<leader>fg` grep

## Egit: git (`:Egit`, or `:Egit <any git args>`)
- `]c [c` hunks · `<leader>g` + `s` stage hunk · `r` reset · `p` preview · `b` line blame · `B` file blame
- `gg` status · `d` diff · `c` commit · `l` log · `L` file log
- Status window: `s u -` stage · `S U` all · `X` discard · `c C` commit/amend · `P` push · `gp` pull
  · `F` fetch · `b` branches · `z Z` stash/pop · `?` help
- Conflicts: `:Egit ours|theirs|both`

## Esitter: treesitter (`:Esitter`, parser manager `<leader>sm`)
- `:Esitter install python rust tsx` · `update` · `uninstall`. Needs `git` and a C compiler, and network access.
- Parsers and queries come from the upstream grammar repositories, newest commit. This compiles downloaded code;
  pin a commit with `parsers = { python = { url = ..., rev = '<sha>' } }`. Upstream highlighting is plainer than nvim-treesitter's.
- Move: `]f [f` function · `]k [k` class · `]a [a` argument · `]o [o` loop · `]i [i` conditional · capitals `]F ]K` go to ends
- Select: `a`/`i` + `f c a l i F /` (function, class, argument, loop, conditional, call, comment)
- `<M-Up>` / `<M-Down>` grow/shrink selection · `<leader>a` / `<leader>A` swap argument
- `<leader>sr` rename in function · `sR` / `sP` find and replace in buffer/project (review list, `:w` applies)
- `sq` / `sQ` structural query search or replace using `@target` · `so` outline
- Sticky context header; `folding = true` for treesitter folds

## Eui: interface
- Bufferline: `]b [b` · `<leader>1..9` · `<leader>b` + `d` close, `o` others, `h l` left/right, `p` pin, `j` pick, `b` list, `< >` move
- `<leader>uu` toggles · `uz` zen · `un` notification history · `uc` colorschemes
- Floating `vim.ui.input`, fuzzy `vim.ui.select`, notifications, indent guides, yank flash, cursor restore

```lua
eui = {
  statusline = {
    style = 'slant',  -- round | slant | block | plain
    left = { 'mode', 'git', 'file', 'clock' },
    components = { clock = function() return os.date('%H:%M') end },
  },
  notify = false,     -- also: input, select, indent_guides
}
```

Built-in components: `mode git file diagnostics context recording search selection progress lsp filetype position`.

## Ecomp: completion
Menu while typing, with kind icons, LSP results, snippets, file paths, and buffer words when there is no server.
- `<Tab>` / `<S-Tab>` select or jump placeholders · `<CR>` accept selected · `<C-Space>` open
- Signature help after `(` and `,`, plus completion in `:` `/` `?`
- `ecomp = { buffer_words = true }`

## Eqf: quickfix (`<leader>q`, location list `<leader>Q`)
- `<CR> s v t` open · `p` preview · `dd` / visual `d` remove · `f` keep matching · `F` remove matching · `<` `>` list history
- `E` edit the listed lines, then `:w` writes them to the files (changed files are saved unless they already had unsaved work)

## Eedit: editing
- Auto pairs, with skip-over, paired backspace and split on Enter
- `gsa{motion}{char}` add · `gsd{char}` delete · `gsr{old}{new}` replace; `.` repeats. `(` adds spaces, `)` does not.
  `t` = tag, `f` = function call. Visual `gsa` wraps the selection.
- `<M-j> <M-k>` move lines · `<M-h> <M-l>` indent · `<M-J>` duplicate · `:Etrim`, or `trim_on_save = true`

## Ekeys: Helix-style key popup
Press `<leader>`, `g`, `z`, `[`, `]` or `<C-w>` and pause: the panel appears bottom-right and follows each key.
`<Esc>` cancels · `<BS>` goes back · `<C-d>/<C-u>` scroll.
Options: `delay`, `groups = { ['<leader>x'] = 'name' }`, `triggers`, `helix_goto = true` (`gh gl ge`).
This is the popup only, not Helix's select-first editing model.

## Eformat: formatting and linting
- Formats on save · `<leader>cf` format · `<leader>cF` toggle · `<leader>cl` lint · `:Eformat info` shows what is installed
- Formatters: stylua, ruff, black, prettier, gofmt, goimports, rustfmt, clang-format, shfmt, taplo, else LSP
- Linters: ruff, shellcheck, eslint, luacheck
- A failing formatter leaves the buffer unchanged.

```lua
eformat = {
  format_on_save = { 'lua', 'python' },
  by_ft = { python = { 'ruff_imports', 'ruff_format' } },
  local_bin = true, -- use ./node_modules/.bin, only in projects you trust
}
```

## Etheme: colorscheme
Softened Solarized + Catppuccin. Follows `:set background=light|dark`, and covers treesitter, LSP, diagnostics and every module here.
It is applied by default; use `etheme = false` to keep your own.

```lua
etheme = { transparent = false, italic_comments = true, dim_inactive = false,
  overrides = function(hl, palette) hl.Comment = { fg = palette.teal } end }
```

## Epeek: jumping
- `s` + characters, then the label (`<CR>` = nearest) · works in visual and with operators (`ds..`)
- `S` label the treesitter nodes around the cursor and select one · `R` search, then select the node
- `yr`, `dr`, `cr`: run an operator at another place on screen, then come back
- `<C-s>` during `/` or `?` puts labels on the matches
- `char = true` makes `f F t T ; ,` cross lines
- `s` and `S` replace Vim's substitute keys (use `cl` and `cc`), or change them with `keys`

## Hiding the bars
```lua
eui = { hide_statusline = { 'edash', 'help' }, hide_bufferline = { 'edash', 'help' } }
```
Bars hide while a window of those filetypes is focused.

## Lisps
`:Esitter install scheme commonlisp janet clojure fennel racket`. Highlighting, function motions (`]f`, `daf`),
breadcrumbs and outline work, plus `ae` / `ie` for the surrounding form.

## Ecomp extras
Ghost text for the top match · `<C-y>` accepts it · `<C-f>/<C-b>` scroll docs · `()` added after accepting a function ·
ranking by prefix, source and recent use.
Options: `ghost_text`, `auto_brackets`, `disabled_filetypes`. Snippets are handled by Esnip.

## Esnip: snippets
625 bundled snippets in 37 filetype files (`snippets/`).

**Use:** type a trigger and press `<Tab>`, or pick it from the completion menu. `<Tab>` / `<S-Tab>` move between placeholders.
- `<leader>ni` search and insert · `<leader>nw` (visual) wrap the selection in `if`, `for`, `try` and so on

**Create:**
1. Select some code and press `<leader>na` (with nothing selected you get an empty one).
2. Change `trigger Description`. Select a word and press `<CR>` to make it a placeholder. Selecting the same word again mirrors it.
3. `:w`. It is ready to use.

`<leader>ne` opens your file for the current filetype. The format:

```
# <config>/snippets/lua.snippets   (all.snippets applies everywhere)
snippet pp Print inspect
	print(vim.inspect(${1:value}))$0
```

- The body is indented with one real Tab. `extends javascript` includes another filetype.
- `$1 $2` are stops, `${1:text}` has a default, `${1|a,b|}` offers choices, `$0` is the end, `\$` is a literal dollar.
- Variables: `$TM_FILENAME_BASE $CLASS_NAME $CURRENT_YEAR $CLIPBOARD $UUID $USER_NAME $LINE_COMMENT $TM_SELECTED_TEXT`.
- A placeholder holds one thing only: `${0:log($1);}` is invalid.
- Your snippets override bundled ones. VS Code JSON files in the same folder work too.
- Options: `dir`, `builtin = false`, `tab_expand = false`, `extends = { vue = { 'html', 'javascript' } }`.

## Epick: smart picker (`<leader><leader>`, `:Epick [source] [folder]`)
With no folder it uses the working directory; a missing folder falls back to it with a warning.
Smart mode mixes open buffers, recent and project files. Start the query with `>` commands, `@` symbols,
`#` grep, `?` help, `:` line.

`<leader>f` + `f` files · `g` grep · `w` word · `b` buffers · `r` recent · `s S` symbols · `d` diagnostics · `h` help ·
`k` keymaps · `c` commands · `t` TODOs · `l` lines · `G` git changes · `p` all pickers · `.` resume

### Engine
[skim](https://github.com/skim-rs/skim) 5 or newer (`sk` on `PATH`; tested with 5.9.0) draws the list and does the matching.
Neovim draws the preview. Without `sk`, on Windows, or for workspace symbols, the builtin picker is used.
It has the same main keys. `epick = { backend = 'builtin' }` forces it.

| Key | Action |
|---|---|
| `<CR>` `<C-x>` `<C-v>` `<C-t>` | open, split, vsplit, tab |
| `<Tab>` `<C-a>` `<C-q>` | mark, toggle all, send to quickfix |
| `<C-r>` | fuzzy, exact or regex matching (skim) |
| `<C-g>` | grep: switch between searching and filtering the results |
| `<C-Up>` `<C-Down>` | earlier queries |
| `<C-y>` `<C-e>` | yank, create a file named like the query |
| `<M-h>` `<M-i>` | hidden, ignored files |
| `<M-d>` `<M-s>` | close buffer, stage or unstage |
| `<M-p>` `<C-l>` `<C-d>` `<C-u>` | preview on/off, layout, scroll preview |
| `<C-/>` | help |

Query words must all match: `'literal` `^start` `end$` `!not` `a | b`, and `name:42` jumps to a line.
Grep takes path filters: `pattern -- *.lua !tests/*`.

```lua
epick = { skim = { typos = true, args = { '--algo', 'skim_v2' } }, image = { backend = 'kitty' } }
```

### Image previews
PNG, JPEG, GIF, WebP, BMP and AVIF, in the picker and in Etree's `<Tab>` preview.
- **kitty protocol:** kitty, Ghostty, WezTerm. Formats other than PNG need ImageMagick.
- **ueberzugpp:** other terminals and tmux.
- `image = { backend = false }` turns them off. `<CR>` on an image opens your system viewer.

## Debugging Neovim Lua and Common Lisp
Open a file and press `F5`. Neither needs an external adapter.
- **Lua** runs in a separate headless Neovim, so a crash or a paused program never freezes your editor.
  Choose "With my config" to load your own setup. It can't attach to the Neovim you are working in.
- **Common Lisp** needs `sbcl`. Breakpoints, stepping, locals, call stack, evaluate and stop on error.
  It works by wrapping statements in the launched file, so files it loads are not stepped, and code inside `loop`
  or your own macros isn't stopped in. A breakpoint moves to the next statement. Caller frames show where the
  function is defined. No conditions, logpoints or changing variables.
- Extra keys: `<leader>dl` run last · `<leader>dQ` breakpoints to quickfix · `s` in the panel changes a variable.
  Breakpoints and watches are saved per directory.

## Ecomp ranking
```lua
ecomp = {
  score_offset = { lsp = 40, snippets = 20, path = 30, buffer = -40, kinds = { Text = -10 } },
  score = function(item, ctx) return ctx.kind == 'Variable' and 10 or 0 end,
  sources = { buffer = false }, max_items = { snippets = 20 }, min_keyword = { buffer = 4 },
}
```
Higher totals rank first. `:Ecomp` shows the current values, `:Ecomp toggle` turns the automatic menu off.

## Look and health
`setup({ border = 'single' })` changes every float. Colors come from shared groups (`EpackKey`, `EpackSection`,
`EpackMatch`, `EpackSelection`, `EpackAccent`, `EpackMuted`), so one override restyles all modules.
`:checkhealth epack` lists missing tools.

## Popups: hover, signature help, documentation
Hover (`K`), signature help, diagnostics and completion docs have a set size, a title and wrapped text.
`<C-f>` / `<C-b>` scroll them without moving into them; press `K` twice to go inside.

```lua
popups = { max_width = 90, max_height = 0.5, min_width = 40, doc_width = 70, doc_height = 0.4 }
```
Values of 1 or less are a share of the screen. `popups = false` keeps Neovim's defaults.

## Eopt: options (`:Eopt` shows them)
Line numbers, 2-space indents, smart-case search, persistent undo, sensible splits and more. An option you already set
is left as it is. It also sets the leader to Space if you haven't set one.
`eopt = { options = { shiftwidth = 4, relativenumber = false } }`, or `eopt = false`.

## Eauto: autocommands
Yank flash, restore cursor, equal splits on resize, reload changed files, create missing folders, `q` closes help,
clean terminals, wrap and spell for prose, no comment continuation on `o`, cursor line in the active window,
absolute numbers while inserting, executable bit for `#!` files, and lighter handling of files over 1 MB.
Off by default: `autosave`, `trim_whitespace`. Switch any with `eauto = { chmod_shebang = false }`.

## Ekey: keymaps (`<leader>?` cheat sheet)
`<C-h/j/k/l>` windows · `<C-arrows>` resize · `<leader>-` `<leader>|` split · `<leader><Tab>` + `n d [ ]` tabs ·
`<C-s>` or `<leader>w` save · `<leader>y` `<leader>p` system clipboard · `<leader>r` replace word · `<Esc>` clear.
It never replaces a key you or a plugin already mapped. `ekey = { escape = 'jk', disable = { '<C-s>' } }`.
(`ekey` is these mappings; `ekeys` is the popup that shows them as you type.)

## Faster lists and less clutter
With skim, the files and smart pickers stream from `fd` (`fdfind`), falling back to `rg`, then `git`. Install `fd` for
the best speed. Package caches, virtualenvs and build folders (`.npm`, `.cargo`, `.cache`, `node_modules`, `target`,
`.venv` and more) are never listed. Set your own with `epick = { ignore = { '.git', 'node_modules' } }`.

## Smart pairs
No extra closer when one is already waiting, quotes aware of strings and comments, padded `{ | }`, Enter between pairs
or tags, `</tag>` added in markup files, and `<M-e>` to move the closer past the next word or group.

## Popups and the completion menu
Hover, signature help and diagnostic popups close when the menu opens and don't open over it.
`popups = { hide_with_menu = false }` allows them. `ecomp = { documentation = false }` also removes the
documentation window beside the menu.

## More languages
`:Esitter install latex typst matlab julia r kotlin swift elixir sql dockerfile vue ...` (`:Esitter` lists all).
LaTeX, Swift, Perl and SQL ship no prebuilt parser, so they also need the `tree-sitter` CLI and Node.js.
Query patterns that don't match the current grammar are dropped instead of losing the whole file.

## Language server presets
85 presets in `lua/epack/servers.lua`, with their settings written out. Installed ones start by themselves.

| Job | Alternatives (first installed wins) |
|---|---|
| Python types | basedpyright, pyright, ty, pyrefly, zuban (ruff runs alongside) |
| TypeScript | tsgo (TypeScript 7), vtsls, ts_ls |
| Common Lisp | sextant |
| LaTeX, Typst, MATLAB | texlab, tinymist, matlab_ls |

```lua
elsp = {
  prefer = { python = 'ty', typescript = 'vtsls' },
  servers = {
    pyrefly = { settings = { python = { pyrefly = { typeCheckingMode = 'default' } } } },
    harper_ls = {},          -- optional servers start only when listed
    clangd = false,
  },
}
```
`:Elsp settings ty` shows a server's settings as Lua you can copy; `:Elsp presets` browses them all.
`pyrefly` reports few type errors without a config file unless you set `typeCheckingMode`.
`matlab_ls` needs a MATLAB installation and `MATLAB.installPath`.

## Emarks: working files (per project)
`<leader>ja` mark · `<leader>jj` list (reorder or delete lines, `:w`) · `<M-1>`..`<M-4>` or `<leader>j1`.. jump.

## Etask: build and test
`<leader>oo` runs a task found in Makefile, justfile, package.json, Cargo, Go, Python or `.vscode/tasks.json`;
errors go to quickfix. `<leader>or` again · `<leader>os` stop · `<leader>ot` run in a terminal.
Tasks come from the project's own files, so only run them in projects you trust.

`TODO:`, `FIXME:`, `HACK:` and `NOTE:` are highlighted (`eui = { todo = false }` to turn off).

## `:Epack`
One entry point. `:Epack` lists every module (Enter opens it). `:Epack status | keys | config | health | help`.
`setup()` warns about misspelled options. `:help epack` is this document.

## Spelling
`z=` opens suggestions for the word under the cursor in the picker, with a before/after preview, plus "add to
dictionary" and "mark as wrong". `1z=` still takes the first suggestion.

## Registers
After `<C-r>` (insert mode, command line, picker) or `"` (normal, visual), a popup shows what each register holds.
Typing straight through never shows it. In the skim picker, matching mode moved from `<C-r>` to `<M-r>`.
`ekeys = { registers = false }` turns it off. The clipboard registers are listed without their contents;
`ekeys = { clipboard_preview = true }` reads them too.

## ui2 (experimental)
`setup({ ui2 = true })` uses Neovim's new message and command-line UI: no permanent command line, messages in a
bordered corner window, errors with tracebacks in the pager (`q` closes, `g<` reopens). Eui's own notification
popup is then switched off so there is one message system.

```lua
ui2 = { cmdheight = 1, target = 'cmd', timeout = 5000, targets = { emsg = 'pager' } }
```

## Performance
`setup` turns on `vim.loader` (cached bytecode); use `loader = false` to leave it off. Git signs, explorer git marks and
the smart picker's git ranking are read in the background, so they can appear a moment after the window does.

## Test
`nvim --headless -u NONE -i NONE -c 'luafile tests/run.lua'` (set `EPACK_NET=1` to also install parsers)
