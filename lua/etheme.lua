-- Etheme: a soft Solarized + Catppuccin blend that follows 'background'.
local M = {}
local api = vim.api

M.palettes = {
  dark = { -- low-glare slate blue
    bg = '#1c242f',
    bg_alt = '#171e28',
    surface = '#242e3b',
    overlay = '#313d4e',
    border = '#475870',
    fg = '#cbd3de',
    fg_dim = '#a7b2c3',
    comment = '#8291a7',
    faint = '#57677d',
    red = '#e8929a',
    orange = '#e8a882',
    yellow = '#dbc48c',
    green = '#a6c795',
    teal = '#85c7bd',
    sky = '#8cc7da',
    blue = '#8db2e6',
    lavender = '#adb6ea',
    mauve = '#c6a5e3',
    pink = '#dea8c8',
  },
  light = { -- quiet paper with dark, saturated ink
    bg = '#faf8f2',
    bg_alt = '#f1eee4',
    surface = '#ebe7da',
    overlay = '#ddd8c7',
    border = '#a49b84',
    fg = '#27313b',
    fg_dim = '#3f4b57',
    comment = '#59646a',
    faint = '#8d8975',
    red = '#9a1f2e',
    orange = '#853a0c',
    yellow = '#624800',
    green = '#2f590b',
    teal = '#0e564f',
    sky = '#0b5471',
    blue = '#19488f',
    lavender = '#3d3f94',
    mauve = '#642f94',
    pink = '#85245a',
  },
}

local defaults = {
  enabled = true,
  transparent = false,
  italic_comments = true,
  dim_inactive = false,
  overrides = nil, -- function(highlights, palette) to change anything
}
local cfg = vim.deepcopy(defaults)

local function rgb(hex) return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16) end
--- Mix colour `a` into `b`: alpha 1 gives a, 0 gives b.
function M.blend(a, b, alpha)
  local r1, g1, b1 = rgb(a)
  local r2, g2, b2 = rgb(b)
  local function mix(x, y) return math.floor(x * alpha + y * (1 - alpha) + 0.5) end
  return ('#%02x%02x%02x'):format(mix(r1, r2), mix(g1, g2), mix(b1, b2))
end

local function highlights(p)
  local bg = cfg.transparent and 'NONE' or p.bg
  local alt = cfg.transparent and 'NONE' or p.bg_alt
  local function tint(c, a) return M.blend(c, p.bg, a or 0.14) end
  local h = {
    -- editor
    Normal = { fg = p.fg, bg = bg },
    NormalNC = { fg = p.fg, bg = cfg.dim_inactive and alt or bg },
    NormalFloat = { fg = p.fg, bg = p.bg_alt },
    FloatBorder = { fg = p.border, bg = p.bg_alt },
    FloatTitle = { fg = p.blue, bg = p.bg_alt, bold = true },
    FloatFooter = { fg = p.comment, bg = p.bg_alt },
    Cursor = { fg = p.bg, bg = p.fg },
    CursorLine = { bg = p.surface },
    CursorColumn = { bg = p.surface },
    ColorColumn = { bg = p.surface },
    LineNr = { fg = p.faint },
    CursorLineNr = { fg = p.yellow, bold = true },
    SignColumn = { bg = bg },
    FoldColumn = { fg = p.faint },
    Folded = { fg = p.fg_dim, bg = p.surface },
    Visual = { bg = tint(p.blue, 0.28) },
    VisualNOS = { link = 'Visual' },
    Search = { fg = p.fg, bg = tint(p.yellow, 0.3) },
    IncSearch = { fg = p.bg, bg = p.orange, bold = true },
    CurSearch = { link = 'IncSearch' },
    Substitute = { fg = p.bg, bg = p.red },
    MatchParen = { fg = p.orange, bg = p.overlay, bold = true },
    NonText = { fg = p.faint },
    Whitespace = { fg = tint(p.faint, 0.6) },
    SpecialKey = { fg = p.faint },
    EndOfBuffer = { fg = p.bg },
    WinSeparator = { fg = p.overlay },
    Title = { fg = p.blue, bold = true },
    Directory = { fg = p.blue },
    ErrorMsg = { fg = p.red },
    WarningMsg = { fg = p.yellow },
    MoreMsg = { fg = p.green },
    Question = { fg = p.green },
    ModeMsg = { fg = p.fg_dim },
    MsgArea = { fg = p.fg_dim },
    OkMsg = { fg = p.green },
    Conceal = { fg = p.comment },
    QuickFixLine = { bg = tint(p.mauve, 0.2), bold = true },
    StatusLine = { fg = p.fg_dim, bg = p.bg_alt },
    StatusLineNC = { fg = p.comment, bg = p.bg_alt },
    TabLine = { fg = p.comment, bg = p.bg_alt },
    TabLineSel = { fg = p.fg, bg = p.overlay, bold = true },
    TabLineFill = { bg = p.bg_alt },
    WinBar = { fg = p.fg_dim, bold = true },
    WinBarNC = { fg = p.comment },
    Pmenu = { fg = p.fg, bg = p.bg_alt },
    PmenuSel = { bg = p.overlay, bold = true },
    PmenuKind = { fg = p.lavender, bg = p.bg_alt },
    PmenuKindSel = { fg = p.lavender, bg = p.overlay },
    PmenuExtra = { fg = p.comment, bg = p.bg_alt },
    PmenuExtraSel = { fg = p.fg_dim, bg = p.overlay },
    PmenuMatch = { fg = p.blue, bold = true },
    PmenuMatchSel = { fg = p.sky, bold = true },
    PmenuSbar = { bg = p.surface },
    PmenuThumb = { bg = p.border },
    PmenuBorder = { fg = p.border, bg = p.bg_alt },
    WildMenu = { link = 'PmenuSel' },
    SnippetTabstop = { bg = tint(p.mauve, 0.18) },
    SpellBad = { undercurl = true, sp = p.red },
    SpellCap = { undercurl = true, sp = p.yellow },
    SpellLocal = { undercurl = true, sp = p.teal },
    SpellRare = { undercurl = true, sp = p.mauve },
    -- syntax
    Comment = { fg = p.comment, italic = cfg.italic_comments },
    Constant = { fg = p.orange },
    String = { fg = p.green },
    Character = { fg = p.green },
    Number = { fg = p.orange },
    Boolean = { fg = p.orange, bold = true },
    Float = { fg = p.orange },
    Identifier = { fg = p.fg },
    Function = { fg = p.blue },
    Statement = { fg = p.mauve },
    Conditional = { fg = p.mauve },
    Repeat = { fg = p.mauve },
    Label = { fg = p.sky },
    Operator = { fg = p.sky },
    Keyword = { fg = p.mauve },
    Exception = { fg = p.red },
    PreProc = { fg = p.pink },
    Include = { fg = p.mauve },
    Define = { fg = p.mauve },
    Macro = { fg = p.pink },
    Type = { fg = p.yellow },
    StorageClass = { fg = p.yellow },
    Structure = { fg = p.yellow },
    Typedef = { fg = p.yellow },
    Special = { fg = p.teal },
    SpecialChar = { fg = p.pink },
    Delimiter = { fg = p.fg_dim },
    Tag = { fg = p.blue },
    Underlined = { fg = p.sky, underline = true },
    Error = { fg = p.red },
    Todo = { fg = p.bg, bg = p.yellow, bold = true },
    Added = { fg = p.green },
    Changed = { fg = p.yellow },
    Removed = { fg = p.red },
    DiffAdd = { bg = tint(p.green, 0.18) },
    DiffChange = { bg = tint(p.blue, 0.12) },
    DiffDelete = { fg = tint(p.red, 0.6), bg = tint(p.red, 0.14) },
    DiffText = { bg = tint(p.blue, 0.32) },
    diffAdded = { fg = p.green },
    diffRemoved = { fg = p.red },
    diffLine = { fg = p.mauve },
    diffFile = { fg = p.blue },
    -- treesitter
    ['@variable'] = { fg = p.fg },
    ['@variable.builtin'] = { fg = p.red },
    ['@variable.parameter'] = { fg = p.pink },
    ['@variable.member'] = { fg = p.lavender },
    ['@property'] = { fg = p.lavender },
    ['@module'] = { fg = p.yellow },
    ['@constant'] = { fg = p.orange },
    ['@constant.builtin'] = { fg = p.orange, bold = true },
    ['@string.escape'] = { fg = p.pink },
    ['@string.regexp'] = { fg = p.pink },
    ['@string.special.symbol'] = { fg = p.teal },
    ['@string.special.url'] = { fg = p.sky, underline = true },
    ['@function.builtin'] = { fg = p.sky },
    ['@function.macro'] = { fg = p.pink },
    ['@constructor'] = { fg = p.teal },
    ['@keyword.return'] = { fg = p.mauve, bold = true },
    ['@keyword.operator'] = { fg = p.mauve },
    ['@type.builtin'] = { fg = p.yellow, italic = true },
    ['@punctuation'] = { fg = p.fg_dim },
    ['@punctuation.special'] = { fg = p.sky },
    ['@tag'] = { fg = p.blue },
    ['@tag.attribute'] = { fg = p.yellow },
    ['@tag.delimiter'] = { fg = p.comment },
    ['@markup.heading'] = { fg = p.blue, bold = true },
    ['@markup.strong'] = { bold = true },
    ['@markup.italic'] = { italic = true },
    ['@markup.strikethrough'] = { strikethrough = true },
    ['@markup.link'] = { fg = p.sky },
    ['@markup.link.url'] = { fg = p.comment, underline = true },
    ['@markup.raw'] = { fg = p.teal },
    ['@markup.list'] = { fg = p.mauve },
    ['@markup.quote'] = { fg = p.fg_dim, italic = true },
    ['@comment.error'] = { fg = p.bg, bg = p.red, bold = true },
    ['@comment.warning'] = { fg = p.bg, bg = p.yellow, bold = true },
    ['@comment.todo'] = { fg = p.bg, bg = p.blue, bold = true },
    ['@comment.note'] = { fg = p.bg, bg = p.teal, bold = true },
    ['@diff.plus'] = { fg = p.green },
    ['@diff.minus'] = { fg = p.red },
    ['@diff.delta'] = { fg = p.yellow },
    -- LSP
    ['@lsp.type.parameter'] = { link = '@variable.parameter' },
    ['@lsp.type.property'] = { link = '@property' },
    ['@lsp.type.variable'] = {},
    ['@lsp.type.namespace'] = { link = '@module' },
    ['@lsp.type.macro'] = { link = '@function.macro' },
    ['@lsp.mod.deprecated'] = { strikethrough = true },
    LspReferenceText = { bg = p.overlay },
    LspReferenceRead = { bg = p.overlay },
    LspReferenceWrite = { bg = p.overlay, underline = true },
    LspInlayHint = { fg = p.comment, bg = p.surface },
    LspCodeLens = { fg = p.comment },
    LspSignatureActiveParameter = { fg = p.orange, bold = true, underline = true },
    DiagnosticDeprecated = { strikethrough = true, sp = p.comment },
    DiagnosticUnnecessary = { fg = p.comment },
  }
  for name, color in pairs({ Error = p.red, Warn = p.yellow, Info = p.sky, Hint = p.teal, Ok = p.green }) do
    h['Diagnostic' .. name] = { fg = color }
    h['DiagnosticUnderline' .. name] = { undercurl = true, sp = color }
    h['DiagnosticVirtualText' .. name] = { fg = color, bg = tint(color, 0.1) }
    h['DiagnosticSign' .. name] = { fg = color }
  end
  -- plugins: a few shared roles, and every module links to them, so one change restyles all
  local selection = p.overlay
  local e = {
    EpackTitle = { fg = p.blue, bg = p.bg_alt, bold = true },
    EpackSelection = { bg = selection, bold = true },
    EpackMatch = { fg = p.blue, bold = true },
    EpackKey = { fg = p.orange, bold = true },
    EpackSection = { fg = p.mauve, bold = true },
    EpackMuted = { fg = p.comment },
    EpackAccent = { fg = p.blue },
    EpackTodo = { fg = p.bg, bg = p.blue, bold = true },
    EpackFixme = { fg = p.bg, bg = p.red, bold = true },
    EpackNote = { fg = p.bg, bg = p.teal, bold = true },

    EdashHeader = { fg = p.blue, bold = true },
    EdashDate = { link = 'EpackMuted' },
    EdashSection = { link = 'EpackSection' },
    EdashKey = { link = 'EpackKey' },
    EdashIcon = { fg = p.teal },
    EdashFooter = { link = 'EpackMuted' },
    EtreeRoot = { link = 'EpackSection' },
    EtreeIndent = { fg = p.overlay },
    EtreeMarked = { fg = p.bg, bg = p.orange },
    EtreeGit = { link = 'Changed' },
    EtreeGitAdded = { link = 'Added' },
    EtreeGitModified = { link = 'Changed' },
    EtreeGitDeleted = { link = 'Removed' },
    EtreeGitUntracked = { fg = p.teal },
    EgitAdd = { link = 'Added' },
    EgitChange = { link = 'Changed' },
    EgitDelete = { link = 'Removed' },
    EgitSection = { link = 'EpackSection' },
    EgitBranch = { fg = p.teal, bold = true },
    EgitHash = { fg = p.orange },
    EbugBreakpoint = { fg = p.red },
    EbugArrow = { fg = p.yellow },
    EbugLine = { bg = tint(p.yellow, 0.18) },
    EbugSection = { link = 'EpackSection' },
    EbugName = { fg = p.lavender },
    EbugValue = { fg = p.green },
    EmdCode = { bg = p.bg_alt },
    EmdBullet = { fg = p.mauve },
    EqfFile = { link = 'Directory' },
    EqfLine = { fg = p.orange },
    EqfSep = { fg = p.border },
    EkeysKey = { link = 'EpackKey' },
    EkeysGroup = { link = 'EpackAccent' },
    EkeysDesc = { fg = p.fg },
    EpeekBackdrop = { fg = p.faint },
    EpeekMatch = { fg = p.sky, bold = true, underline = true },
    EpeekCurrent = { fg = p.bg, bg = p.sky },
    EpeekLabel = { fg = p.bg, bg = p.pink, bold = true },
    EsitterContext = { bg = p.surface },
    EcompGhost = { fg = p.faint, italic = true },
    -- tabs look the same for buffers and terminals
    EuiBuf = { fg = p.comment, bg = p.bg_alt },
    EuiBufActive = { fg = p.fg, bg = selection, bold = true },
    EtermTab = { link = 'EuiBuf' },
    EtermTabActive = { link = 'EuiBufActive' },
    EuiOffset = { fg = p.mauve, bg = p.bg_alt, bold = true },
    EuiAlt = { fg = p.fg, bg = selection },
    EuiAltSep = { fg = selection, bg = p.bg_alt },
  }
  for name, color in pairs({ Error = p.red, Warn = p.yellow, Info = p.sky, Hint = p.teal }) do
    e['EuiDiag' .. name] = { fg = color, bg = p.bg_alt }
  end
  for name, color in pairs({ Error = p.red, Warn = p.yellow }) do
    e['EuiBuf' .. name] = { fg = color, bg = p.bg_alt }
    e['EuiBuf' .. name .. 'Active'] = { fg = color, bg = selection, bold = true }
  end
  for i, c in ipairs({ p.red, p.orange, p.yellow, p.green, p.blue, p.mauve }) do
    e['EmdH' .. i] = { fg = c, bg = tint(c, 0.12), bold = true }
  end
  for mode, c in pairs({ NORMAL = p.blue, INSERT = p.green, VISUAL = p.mauve, VLINE = p.mauve, VBLOCK = p.mauve,
    COMMAND = p.orange, REPLACE = p.red, TERMINAL = p.teal, SELECT = p.yellow }) do
    e['EuiMode' .. mode] = { fg = p.bg, bg = c, bold = true }
    e['EuiMode' .. mode .. 'Sep'] = { fg = c, bg = p.bg_alt }
  end
  return vim.tbl_extend('force', h, e)
end

function M.load()
  local variant = vim.o.background == 'light' and 'light' or 'dark'
  local p = M.palettes[variant]
  if vim.g.colors_name then vim.cmd('highlight clear') end
  vim.g.colors_name = 'etheme'
  local h = highlights(p)
  if cfg.overrides then cfg.overrides(h, p) end
  for name, spec in pairs(h) do api.nvim_set_hl(0, name, spec) end
  local ansi = { p.surface, p.red, p.green, p.yellow, p.blue, p.pink, p.teal, p.fg_dim,
    p.comment, p.red, p.green, p.yellow, p.blue, p.mauve, p.sky, p.fg }
  for i, c in ipairs(ansi) do vim.g['terminal_color_' .. (i - 1)] = c end
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  if cfg.enabled then
    vim.o.termguicolors = true
    local ok = pcall(vim.cmd.colorscheme, 'etheme')
    if not ok then M.load() end
  end
end

return M
