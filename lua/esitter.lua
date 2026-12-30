-- Esitter: parser manager, motions, text objects, swap, find/replace, context and outline.
local U = require('epack.util')
local api, uv, fs, ts = vim.api, vim.uv, vim.fs, vim.treesitter
local M = {}

local function gh(repo, extra) return vim.tbl_extend('force', { url = 'https://github.com/' .. repo }, extra or {}) end
local T, G = 'tree-sitter/tree-sitter-', 'tree-sitter-grammars/tree-sitter-'
M.registry = {
  bash = gh(T .. 'bash'),
  cpp = gh(T .. 'cpp', { inherits = 'c' }),                         -- the C queries ship with Neovim c_sharp = gh(T .. 'c-sharp'),
  css = gh(T .. 'css'),
  go = gh(T .. 'go'),
  html = gh(T .. 'html'),
  java = gh(T .. 'java'),
  javascript = gh(T .. 'javascript'),
  json = gh(T .. 'json'),
  python = gh(T .. 'python'),
  regex = gh(T .. 'regex'),
  ruby = gh(T .. 'ruby'),
  rust = gh(T .. 'rust'),
  haskell = gh(T .. 'haskell'),
  php = gh(T .. 'php', { location = 'php' }),
  typescript = gh(T .. 'typescript', { location = 'typescript', inherits = 'ecma', requires = 'javascript' }),
  tsx = gh(T .. 'typescript', { location = 'tsx', inherits = 'typescript,jsx', requires = 'typescript' }),
  toml = gh(G .. 'toml'),
  yaml = gh(G .. 'yaml'),
  zig = gh(G .. 'zig'),
  make = gh(G .. 'make'),
  scheme = gh('6cdh/tree-sitter-scheme'),
  racket = gh('6cdh/tree-sitter-racket'),
  commonlisp = gh(G .. 'commonlisp'),
  clojure = gh('sogaiu/tree-sitter-clojure'),
  janet_simple = gh('sogaiu/tree-sitter-janet-simple'),
  fennel = gh('alexmozaidze/tree-sitter-fennel'),
  -- documents and science (`generate`: the repository ships no parser.c, so the tree-sitter CLI builds it)
  latex = gh('latex-lsp/tree-sitter-latex', { generate = true }),
  bibtex = gh('latex-lsp/tree-sitter-bibtex'),
  typst = gh('uben0/tree-sitter-typst'),
  matlab = gh('acristoffers/tree-sitter-matlab'),
  julia = gh(T .. 'julia'),
  r = gh('r-lib/tree-sitter-r'),
  fortran = gh('stadelmanma/tree-sitter-fortran'),
  -- languages
  kotlin = gh('fwcd/tree-sitter-kotlin'),
  swift = gh('alex-pinkus/tree-sitter-swift', { generate = true }),
  dart = gh('UserNobody14/tree-sitter-dart'),
  scala = gh(T .. 'scala'),
  ocaml = gh(T .. 'ocaml', { location = 'grammars/ocaml' }),
  elixir = gh('elixir-lang/tree-sitter-elixir'),
  erlang = gh('WhatsApp/tree-sitter-erlang'),
  gleam = gh('gleam-lang/tree-sitter-gleam'),
  nix = gh('nix-community/tree-sitter-nix'),
  nim = gh('alaviss/tree-sitter-nim'),
  odin = gh(G .. 'odin'),
  perl = gh('tree-sitter-perl/tree-sitter-perl', { generate = true }),
  elm = gh('elm-tooling/tree-sitter-elm'),
  solidity = gh('JoranHonig/tree-sitter-solidity'),
  asm = gh('RubixDev/tree-sitter-asm'),
  -- shell, build, infrastructure and data
  powershell = gh('airbus-cert/tree-sitter-powershell'),
  fish = gh('ram02z/tree-sitter-fish'),
  sql = gh('DerekStride/tree-sitter-sql', { generate = true }),
  dockerfile = gh('camdencheek/tree-sitter-dockerfile'),
  cmake = gh('uyha/tree-sitter-cmake'),
  ninja = gh('alemuller/tree-sitter-ninja'),
  hcl = gh(G .. 'hcl'),
  terraform = gh(G .. 'hcl', { location = 'dialects/terraform' }),
  ini = gh('justinmk/tree-sitter-ini'),
  diff = gh('the-mikedavis/tree-sitter-diff'),
  gitcommit = gh('gbprod/tree-sitter-gitcommit'),
  git_rebase = gh('the-mikedavis/tree-sitter-git-rebase'),
  graphql = gh('bkegley/tree-sitter-graphql'),
  proto = gh('treywood/tree-sitter-proto'),
  kdl = gh(G .. 'kdl'),
  ssh_config = gh(G .. 'ssh-config'),
  requirements = gh(G .. 'requirements'),
  prisma = gh('victorhqc/tree-sitter-prisma'),
  -- web and graphics
  vue = gh(G .. 'vue'),
  svelte = gh(G .. 'svelte'),
  scss = gh('serenadeai/tree-sitter-scss', { inherits = 'css', requires = 'css' }),
  xml = gh(G .. 'xml', { location = 'xml' }),
  glsl = gh(G .. 'glsl'),
  wgsl = gh('szebniok/tree-sitter-wgsl'),
}

M.aliases = {
  janet = 'janet_simple',
  lisp = 'commonlisp',
  common_lisp = 'commonlisp',
  tex = 'latex',
  cs = 'c_sharp',
  csharp = 'c_sharp',
  ['c++'] = 'cpp',
  rs = 'rust',
  py = 'python',
  js = 'javascript',
  ts = 'typescript',
  md = 'markdown',
  docker = 'dockerfile',
  tf = 'terraform',
  octave = 'matlab',
  bib = 'bibtex'
}
-- parsers whose name differs from the filetype
local filetypes = {
  commonlisp = 'lisp',
  janet_simple = 'janet',
  latex = { 'tex', 'plaintex' },
  bibtex = 'bib',
  c_sharp = 'cs',
  tsx = 'typescriptreact',
  javascript = 'javascriptreact',
  bash = { 'sh', 'zsh' },
  ssh_config = 'sshconfig',
  git_rebase = 'gitrebase',
  terraform = { 'terraform', 'terraform-vars' },
  ini = { 'dosini', 'confini' },
  powershell = 'ps1',
  glsl = { 'glsl', 'vert', 'frag' }
}
local lisps = { scheme = true, racket = true, commonlisp = true, clojure = true, janet_simple = true, fennel = true }
local lisp_query = require('epack.lisp')

local defaults = {
  parsers = {},          -- extra/override registry entries: name = { url=, rev=, location=, inherits= }
  ensure_installed = {}, -- installed in the background at startup
  highlight = true,
  folding = false,
  context = true, -- sticky enclosing function/class header
  context_lines = 3,
  keys = true,
}
local cfg

local function notify(msg, level) U.notify(msg, level, 'Esitter') end

-- manager -------------------------------------------------------------------
local function site() return fs.joinpath(vim.fn.stdpath('data'), 'site') end
local function parser_path(lang) return fs.joinpath(site(), 'parser', lang .. '.so') end

function M.has_parser(lang)
  -- the runtime file cache may not yet know about a parser installed this session
  if uv.fs_stat(parser_path(lang)) then return true end
  return #api.nvim_get_runtime_file('parser/' .. lang .. '.*', false) > 0
end

local function read(path)
  local fd = io.open(path, 'rb')
  if not fd then return end
  local data = fd:read('*a')
  fd:close()
  return data
end

local function write_query(dir, name, text)
  local out = fs.joinpath(site(), 'queries', dir)
  vim.fn.mkdir(out, 'p')
  local fd = io.open(fs.joinpath(out, name .. '.scm'), 'w')
  if fd then
    fd:write(text)
    fd:close()
  end
end

-- predicates from the tree-sitter CLI that Neovim does not implement
local function clean(text)
  return (text:gsub('%(#is%-not%?[^%)]*%)', ''):gsub('%(#is%?[^%)]*%)', ''))
end

--- Split a query into its top-level patterns.
local function patterns_of(text)
  local out, depth, i, start = {}, 0, 1, 1
  local n = #text
  while i <= n do
    local c = text:sub(i, i)
    if c == ';' then
      i = (text:find('\n', i, true) or n)
    elseif c == '"' then
      i = i + 1
      while i <= n and text:sub(i, i) ~= '"' do i = i + (text:sub(i, i) == '\\' and 2 or 1) end
      if depth == 0 then
        -- a top-level string such as "if" @keyword
        local _, e = text:find('^%s*[?*+]?%s*@[%w_%.%-]+', i + 1)
        out[#out + 1] = text:sub(start, e or i)
        i = e or i
        start = i + 1
      end
    elseif c == '(' or c == '[' then
      depth = depth + 1
    elseif c == ')' or c == ']' then
      depth = depth - 1
      if depth == 0 then
        local at = i
        while true do
          local _, e = text:find('^%s*[?*+]?%s*@[%w_%.%-]+', at + 1)
          if not e then break end
          at = e
        end
        out[#out + 1] = text:sub(start, at)
        i, start = at, at + 1
      end
    end
    i = i + 1
  end
  return out
end

--- Keep the patterns this parser accepts; upstream queries often lag behind their grammar.
function M.salvage(lang, text)
  if pcall(ts.query.parse, lang, text) then return text, 0 end
  local good, dropped = {}, 0
  for _, pattern in ipairs(patterns_of(text)) do
    if pcall(ts.query.parse, lang, pattern) then good[#good + 1] = pattern else dropped = dropped + 1 end
  end
  if #good == 0 then return nil, dropped end
  return table.concat(good, '\n'), dropped
end

local function install_queries(lang, repo, spec)
  local skipped = {}
  if lisp_query[lang] then
    if pcall(ts.query.parse, lang, lisp_query[lang]) then
      write_query(lang, 'highlights', lisp_query[lang])
    else
      skipped[1] = 'highlights'
    end
    return skipped
  end
  local dirs = { fs.joinpath(repo, 'queries', 'neovim'), fs.joinpath(repo, 'queries', lang), fs.joinpath(repo, 'queries') }
  if spec.location then
    table.insert(dirs, 2, fs.joinpath(repo, spec.location, 'queries'))
  end
  for _, name in ipairs({ 'highlights', 'injections', 'locals', 'folds', 'indents' }) do
    local text
    for _, d in ipairs(dirs) do
      text = read(fs.joinpath(d, name .. '.scm'))
      if text then break end
    end
    if text then
      text = clean(text)
      local kept = M.salvage(lang, text)
      local good = kept ~= nil
      if good then
        text = spec.inherits and ('; inherits: ' .. spec.inherits .. '\n' .. kept) or kept
      end
      if good and lang == 'javascript' and name == 'highlights' then
        -- split so TypeScript can inherit the shared part without the JSX patterns
        write_query('ecma', name, text)
        local jsx = read(fs.joinpath(repo, 'queries', 'highlights-jsx.scm'))
        if jsx and pcall(ts.query.parse, lang, clean(jsx)) then
          write_query('jsx', name, clean(jsx))
          write_query(lang, name, '; inherits: ecma,jsx\n')
        else
          write_query(lang, name, '; inherits: ecma\n')
        end
      elseif good then
        write_query(lang, name, text)
      else
        skipped[#skipped + 1] = name
      end
    end
  end
  return skipped
end

local pending = {} -- lang -> callbacks waiting for the running install
--- Clone, compile and install one parser. done(ok) is optional.
function M.install(lang, done)
  lang = M.aliases[lang] or lang
  local spec = M.registry[lang]
  if pending[lang] then
    table.insert(pending[lang], done)
    return
  end
  local waiting = { done }
  local function finish(ok, msg)
    pending[lang] = nil
    notify(msg, ok and 2 or 4)
    for _, cb in pairs(waiting) do cb(ok) end
  end
  if not spec then return finish(false, 'unknown language: ' .. lang) end
  local cc = vim.env.CC or (vim.fn.executable('cc') == 1 and 'cc') or (vim.fn.executable('gcc') == 1 and 'gcc') or
  'clang'
  if vim.fn.executable('git') == 0 or vim.fn.executable(cc) == 0 then return finish(false,
      'git and a C compiler are required') end
  pending[lang] = waiting
  local tmp = vim.fn.tempname()
  local function step(cmd, cwd, next)
    vim.system(cmd, { cwd = cwd, text = true, env = { GIT_TERMINAL_PROMPT = '0' } }, function(res)
      vim.schedule(function()
        if res.code ~= 0 then
          vim.fn.delete(tmp, 'rf')
          return finish(false, lang .. ': ' .. vim.trim(res.stderr or 'command failed'))
        end
        next()
      end)
    end)
  end
  local function build()
    local root = spec.location and fs.joinpath(tmp, spec.location) or tmp
    local src = fs.joinpath(root, 'src')
    if not uv.fs_stat(fs.joinpath(src, 'parser.c')) then
      if spec.generate and not spec.generated and vim.fn.executable('tree-sitter') == 1 then
        spec = vim.tbl_extend('force', spec, { generated = true })
        notify(lang .. ': generating the parser (this can take a minute)…')
        return step({ 'tree-sitter', 'generate' }, root, build)
      end
      vim.fn.delete(tmp, 'rf')
      return finish(false, lang .. (spec.generate and ': needs the tree-sitter CLI (and node) to generate the parser'
        or ': repository has no generated parser.c'))
    end
    local cmd = { cc, '-shared', '-fPIC', '-Os', '-I', src, fs.joinpath(src, 'parser.c') }
    if uv.fs_stat(fs.joinpath(src, 'scanner.c')) then cmd[#cmd + 1] = fs.joinpath(src, 'scanner.c') end
    vim.fn.mkdir(fs.joinpath(site(), 'parser'), 'p')
    local out = parser_path(lang)
    vim.list_extend(cmd, { '-o', out .. '.new' })
    step(cmd, tmp, function()
      local ok, e = uv.fs_rename(out .. '.new', out)
      if not ok then return finish(false, e) end
      local loaded, le = pcall(ts.language.add, lang, { path = out })
      if not loaded then
        uv.fs_unlink(out)
        vim.fn.delete(tmp, 'rf')
        return finish(false, lang .. ': incompatible parser: ' .. tostring(le))
      end
      local skipped = install_queries(lang, tmp, spec)
      vim.fn.delete(tmp, 'rf')
      vim.o.runtimepath = vim.o.runtimepath -- make the new files visible now
      for _, b in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(b) and ts.language.get_lang(vim.bo[b].filetype) == lang then M.start(b) end
      end
      finish(true,
        lang .. ' installed' .. (#skipped > 0 and (' (skipped queries: ' .. table.concat(skipped, ', ') .. ')') or ''))
    end)
  end
  local function fetch()
    notify('installing ' .. lang .. '…')
    local clone = { 'git', 'clone', '--quiet', '--depth', '1', spec.url, tmp }
    step(clone, nil, function()
      if not spec.rev then return build() end
      step({ 'git', 'fetch', '--quiet', '--depth', '1', 'origin', spec.rev }, tmp, function()
        step({ 'git', 'checkout', '--quiet', 'FETCH_HEAD' }, tmp, build)
      end)
    end)
  end
  if spec.requires and not M.has_parser(spec.requires) then
    return M.install(spec.requires, function(ok)
      if ok then fetch() else finish(false, lang .. ': needs ' .. spec.requires) end
    end)
  end
  fetch()
end

function M.uninstall(lang)
  lang = M.aliases[lang] or lang
  local had = uv.fs_unlink(parser_path(lang))
  vim.fn.delete(fs.joinpath(site(), 'queries', lang), 'rf')
  notify(had and (lang .. ' removed (restart to unload)') or (lang .. ' was not installed by Esitter'))
end

function M.installed()
  local out = {}
  for name in fs.dir(fs.joinpath(site(), 'parser')) do
    local lang = name:match('^(.*)%.so$')
    if lang then out[#out + 1] = lang end
  end
  table.sort(out)
  return out
end

function M.manager()
  local names = vim.tbl_keys(M.registry)
  table.sort(names)
  local mine = M.installed()
  local lines = { '  i install/update   x remove   U update all   q close', '' }
  for _, n in ipairs(names) do
    local state = vim.list_contains(mine, n) and '● installed' or M.has_parser(n) and '● bundled' or '○'
    lines[#lines + 1] = ('  %-14s %s'):format(n, state)
  end
  local buf, _, close = U.float(lines, { title = 'Treesitter parsers', width = 60 })
  local function lang() return api.nvim_get_current_line():match('^%s+([%w_]+)') end
  U.map('n', 'i', function()
    local l = lang()
    if l and M.registry[l] then
      close()
      M.install(l)
    end
  end, { buffer = buf })
  U.map('n', 'x', function()
    local l = lang()
    if l then
      close()
      M.uninstall(l)
    end
  end, { buffer = buf })
  U.map('n', 'U', function()
      close()
      for _, l in ipairs(M.installed()) do if M.registry[l] then M.install(l) end end
    end,
    { buffer = buf })
end

-- nodes ---------------------------------------------------------------------
local function set(list)
  local s = {}
  for _, v in ipairs(list) do s[v] = true end
  return s
end
M.kinds = {
  ['function'] = set({ 'function_definition', 'function_declaration', 'method_definition', 'method_declaration',
    'function_item', 'arrow_function', 'func_literal', 'function_expression', 'lambda_expression',
    'closure_expression', 'method', 'singleton_method', 'constructor_declaration', 'short_function_definition',
    'generic_environment', 'math_environment', 'function_clause', 'subroutine' }),
  class = set({ 'class_definition', 'class_declaration', 'class_specifier', 'struct_specifier', 'struct_item',
    'impl_item', 'trait_item', 'enum_item', 'interface_declaration', 'enum_declaration', 'type_declaration',
    'class', 'module', 'chapter', 'section', 'subsection', 'subsubsection', 'class_definition', 'module_definition',
    'struct_definition', 'object_definition', 'protocol_declaration' }),
  conditional = set({ 'if_statement', 'if_expression', 'switch_statement', 'switch_expression', 'match_statement',
    'match_expression', 'case_statement', 'expression_switch_statement' }),
  loop = set({ 'for_statement', 'while_statement', 'for_in_statement', 'for_expression', 'while_expression',
    'loop_expression', 'repeat_statement', 'do_statement', 'enhanced_for_statement' }),
  call = set({ 'call', 'call_expression', 'function_call', 'method_invocation' }),
  comment = set({ 'comment', 'line_comment', 'block_comment' }),
}
local list_types = set({ 'parameters', 'arguments', 'argument_list', 'parameter_list', 'formal_parameters',
  'formal_parameter_list', 'type_parameters', 'type_arguments' })

local function get_parser(buf)
  local ok, parser = pcall(ts.get_parser, buf or 0)
  if ok and parser then return parser end
end

-- get_node() does not parse, so bring the tree up to date first
local function node_at_cursor()
  local parser = get_parser()
  if not parser then return nil end
  parser:parse()
  return ts.get_node()
end

local function walk(node, fn)
  fn(node)
  for child in node:iter_children() do
    if child:named() then walk(child, fn) end
  end
end

local lisp_lists = set({ 'list', 'list_lit', 'par_tup_lit' })
local lisp_forms = set({ 'list', 'list_lit', 'par_tup_lit', 'sqr_tup_lit', 'vec_lit', 'map_lit', 'struct_lit',
  'tbl_lit', 'sqr_arr_lit', 'par_arr_lit', 'vector', 'sequence', 'table', 'let_form', 'fn_form', 'lambda_form',
  'macro_form', 'if_form', 'each_form', 'for_form', 'local_form', 'var_form', 'set_form', 'match_form', 'case_form' })

--- Lisp definitions are ordinary lists, so look at the head symbol.
local function lisp_match(node, kind, buf)
  local t = node:type()
  if kind == 'form' then return lisp_forms[t] == true end
  if kind == 'function' and (t == 'defun' or t == 'fn_form' or t == 'lambda_form' or t == 'macro_form') then return true end
  if not lisp_lists[t] then return false end
  local head = node:named_child(0)
  if not head or head:named_child_count() > 2 then return false end
  local word = ts.get_node_text(head, buf)
  if kind == 'function' then
    return word == 'fn' or word == 'lambda' or word:match('^def[%w%-]*$') ~= nil
        and not word:match('^def[%w%-]*class') and not word:match('struct') and not word:match('record')
  end
  if kind == 'class' then
    return word:match('^defclass') ~= nil or word:match('struct') ~= nil or word:match('record') ~= nil
        or word == 'deftype' or word == 'defprotocol'
  end
  return false
end

local queries = {} -- [lang][kind] = query, or false when the grammar has none of those nodes

local function node_query(lang, kind)
  local per = queries[lang] or {}
  queries[lang] = per
  if per[kind] ~= nil then return per[kind] end
  local ok, info = pcall(ts.language.inspect, lang)
  local patterns = {}
  if ok then
    local types = vim.tbl_keys(kind == 'parameter' and list_types or M.kinds[kind] or {})
    table.sort(types)
    for _, t in ipairs(types) do
      if info.symbols[t] then
        patterns[#patterns + 1] = kind == 'parameter' and ('(' .. t .. ' (_) @n)') or ('(' .. t .. ') @n')
      end
    end
  end
  local good, query = pcall(ts.query.parse, lang, table.concat(patterns, '\n'))
  per[kind] = #patterns > 0 and good and query or false
  return per[kind]
end

local cache = {}
--- All nodes of a kind in the buffer, in document order.
function M.nodes(kind, buf)
  buf = buf and buf ~= 0 and buf or api.nvim_get_current_buf()
  local parser = get_parser(buf)
  if not parser then return {} end
  local tick = api.nvim_buf_get_changedtick(buf)
  local c = cache[buf]
  if not c or c.tick ~= tick then
    c = { tick = tick }
    cache[buf] = c
  end
  if c[kind] then return c[kind] end
  parser:parse(true)
  local out = {}
  local lisp = lisps[parser:lang()]
  parser:for_each_tree(function(tree, ltree)
    if not lisp then
      local query = node_query(ltree:lang(), kind)
      if not query then return end
      for _, node in query:iter_captures(tree:root(), buf) do
        if kind == 'parameter' then
          if not M.kinds.comment[node:type()] then out[#out + 1] = node end
          -- a bare `struct x` type reference is not a definition
        elseif not (node:type() == 'struct_specifier' and #node:field('body') == 0) then
          out[#out + 1] = node
        end
      end
      return
    end
    walk(tree:root(), function(node)
      if lisp and (kind == 'function' or kind == 'class' or kind == 'form') then
        -- a commonlisp defun sits inside its own list: keep the outer list only
        local inner = node:type() == 'defun' and node:parent() and lisp_lists[node:parent():type()]
        local wraps = lisp_lists[node:type()] and node:named_child(0) and node:named_child(0):type() == 'defun'
        if (wraps and kind == 'function') or (not inner and lisp_match(node, kind, buf)) then out[#out + 1] = node end
      elseif kind == 'parameter' then
        if list_types[node:type()] then
          for child in node:iter_children() do
            if child:named() and not M.kinds.comment[child:type()] then out[#out + 1] = child end
          end
        end
      elseif kind ~= 'form' and M.kinds[kind][node:type()] then
        out[#out + 1] = node
      end
    end)
  end)
  table.sort(out, function(a, b)
    local ar, ac = a:start()
    local br, bc = b:start()
    return ar < br or (ar == br and ac < bc)
  end)
  c[kind] = out
  return out
end

local function cursor()
  local pos = api.nvim_win_get_cursor(0)
  return pos[1] - 1, pos[2]
end

local function contains(node, row, col)
  local sr, sc, er, ec = node:range()
  return (row > sr or (row == sr and col >= sc)) and (row < er or (row == er and col < ec))
end

--- Innermost node of a kind around the cursor, else the next one starting after it.
function M.find(kind)
  local row, col = cursor()
  local best, ahead
  for _, n in ipairs(M.nodes(kind)) do
    if contains(n, row, col) then
      best = n -- document order: later containing nodes are deeper
    elseif not ahead then
      local sr, sc = n:start()
      if sr > row or (sr == row and sc > col) then ahead = n end
    end
  end
  return best or ahead
end

function M.goto_node(kind, forward, to_end)
  local count = vim.v.count1
  local positions = {}
  for _, n in ipairs(M.nodes(kind)) do
    local sr, sc, er, ec = n:range()
    if to_end then
      if ec == 0 and er > sr then
        er = er - 1
        ec = #(api.nvim_buf_get_lines(0, er, er + 1, false)[1] or '')
      end
      positions[#positions + 1] = { er, math.max(ec - 1, 0) }
    else
      positions[#positions + 1] = { sr, sc }
    end
  end
  table.sort(positions, function(a, b) return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]) end)
  local row, col = cursor()
  local found = {}
  for _, p in ipairs(positions) do
    if forward then
      if p[1] > row or (p[1] == row and p[2] > col) then found[#found + 1] = p end
    elseif p[1] < row or (p[1] == row and p[2] < col) then
      table.insert(found, 1, p)
    end
  end
  local target = found[math.min(count, #found)]
  if not target then return end
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { target[1] + 1, target[2] })
end

local function inner_range(node, kind)
  if kind == 'form' then
    local sr, sc, er, ec = node:range()
    local first = api.nvim_buf_get_text(0, sr, sc, sr, sc + 1, {})[1]
    return sr, sc + (first == '@' and 2 or 1), er, ec - 1
  end
  if kind == 'parameter' then return node:range() end
  local body = node:field('body')[1] or node:field('consequence')[1]
  if not body then
    if kind == 'call' then body = node:field('arguments')[1] end
    if not body then return node:range() end
  end
  local first, last
  for child in body:iter_children() do
    if child:named() then
      first = first or child
      last = child
    end
  end
  if not first then return body:range() end
  local sr, sc = first:start()
  local er, ec = last:end_()
  return sr, sc, er, ec
end

local function select_range(sr, sc, er, ec)
  local function line(r) return api.nvim_buf_get_lines(0, r, r + 1, false)[1] or '' end
  if ec == 0 and er > sr then
    er = er - 1
    ec = #line(er)
  end
  local linewise = line(sr):sub(1, sc):match('^%s*$') and line(er):sub(ec + 1):match('^%s*$') and er > sr
  local last = math.max(ec - 1, 0)
  if last > 0 and last < #line(er) then last = last + vim.str_utf_start(line(er), last + 1) end
  if vim.fn.mode():match('^[vV\22]') then vim.cmd('normal! \27') end
  api.nvim_win_set_cursor(0, { sr + 1, sc })
  vim.cmd('normal! ' .. (linewise and 'V' or 'v'))
  api.nvim_win_set_cursor(0, { er + 1, last })
end

function M.select(kind, inner)
  local node = M.find(kind)
  if not node then return end
  local sr, sc, er, ec
  if inner then
    sr, sc, er, ec = inner_range(node, kind)
  else
    sr, sc, er, ec = node:range()
    if kind == 'parameter' then
      local nxt, prv = node:next_named_sibling(), node:prev_named_sibling()
      if nxt then er, ec = nxt:start() elseif prv then sr, sc = prv:end_() end
    end
  end
  select_range(sr, sc, er, ec)
end

--- Swap the parameter (or node) under the cursor with its neighbour.
function M.swap(step)
  local node = M.find('parameter')
  local row, col = cursor()
  if not node or not contains(node, row, col) then
    node = node_at_cursor()
    while node and not (node:next_named_sibling() or node:prev_named_sibling()) do node = node:parent() end
  end
  if not node then return end
  local other
  if step > 0 then other = node:next_named_sibling() else other = node:prev_named_sibling() end
  if not other then return end
  local first, second = node, other
  if step < 0 then first, second = other, node end
  local a1, a2, a3, a4 = first:range()
  local b1, b2, b3, b4 = second:range()
  local at = api.nvim_buf_get_text(0, a1, a2, a3, a4, {})
  local bt = api.nvim_buf_get_text(0, b1, b2, b3, b4, {})
  api.nvim_buf_set_text(0, b1, b2, b3, b4, at)
  api.nvim_buf_set_text(0, a1, a2, a3, a4, bt)
  if step < 0 then
    api.nvim_win_set_cursor(0, { a1 + 1, a2 })
  else
    local nr, nc = b1, b2
    if a3 == b1 and #at == 1 and #bt == 1 then nc = b2 + #bt[1] - #at[1] else nr = b1 + #bt - #at end
    api.nvim_win_set_cursor(0, { nr + 1, math.max(nc, 0) })
  end
end

-- find and replace ----------------------------------------------------------
local function ident_type(t) return t:find('identifier') ~= nil or t == 'name' or t == 'constant' or t == 'word' end

--- Matches in one source (string). where: all|code|strings|comments|identifier
local function search_source(source, lang, pattern, where)
  local ok, parser = pcall(ts.get_string_parser, source, lang or '')
  if not ok then parser = nil end
  if not parser and where ~= 'all' then return {} end
  local lines = vim.split(source, '\n', { plain = true })
  local out = {}
  local root
  if parser then
    local trees = parser:parse(true)
    root = trees and trees[1] and trees[1]:root()
  end
  if where == 'identifier' then
    if not root then return {} end
    walk(root, function(n)
      if ident_type(n:type()) and n:named_child_count() == 0 and ts.get_node_text(n, source) == pattern then
        local r, c = n:start()
        out[#out + 1] = { row = r, col = c, old = pattern }
      end
    end)
    return out
  end
  for i, line in ipairs(lines) do
    local from = 1
    while true do
      local s, e = line:find(pattern, from, true)
      if not s then break end
      local good = true
      if where ~= 'all' and root then
        local node = root:named_descendant_for_range(i - 1, s - 1, i - 1, e)
        local in_string, in_comment = false, false
        while node do
          local t = node:type()
          if t:find('comment') then in_comment = true end
          if t:find('string') and not t:find('interpolation') then in_string = true end
          if t:find('interpolation') or t:find('substitution') then break end
          node = node:parent()
        end
        good = where == 'comments' and in_comment or where == 'strings' and in_string
            or where == 'code' and not (in_comment or in_string)
      end
      if good then out[#out + 1] = { row = i - 1, col = s - 1, old = pattern } end
      from = e + 1
    end
  end
  return out
end

--- Matches of a treesitter query; capture @target (or the first one) is replaced by template.
local function query_source(source, lang, query, template)
  local ok, parser = pcall(ts.get_string_parser, source, lang or '')
  if not ok or not parser then return {} end
  local trees = parser:parse(true)
  local out = {}
  for _, match in query:iter_matches(trees[1]:root(), source) do
    local values, target = {}, nil
    for id, nodes in pairs(match) do
      local name, node = query.captures[id], nodes[#nodes]
      values[name] = ts.get_node_text(node, source)
      if name == 'target' or (not target and name:sub(1, 1) ~= '_' and not vim.list_contains(query.captures, 'target')) then
        target = node
      end
    end
    if target then
      local r, c = target:start()
      local new = template and template:gsub('@([%w_%.]+)', function(n) return values[n] end)
      out[#out + 1] = { row = r, col = c, old = ts.get_node_text(target, source), new = new }
    end
  end
  return out
end

local function sources(project)
  local out = {}
  local function add_buf(buf, file)
    out[#out + 1] = {
      file = file,
      buf = buf,
      ft = vim.bo[buf].filetype,
      text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
    }
  end
  if not project then
    add_buf(api.nvim_get_current_buf(), api.nvim_buf_get_name(0))
    return out
  end
  local root = U.root(0)
  local ok, list = U.run({ 'git', 'ls-files', '-co', '--exclude-standard' }, { cwd = root })
  if not ok then ok, list = U.run({ 'rg', '--files' }, { cwd = root }) end
  if not ok then
    notify('project search needs git or rg', 3)
    return out
  end
  for _, rel in ipairs(vim.split(list, '\n', { trimempty = true })) do
    local file = fs.normalize(fs.joinpath(root, rel))
    local buf = vim.fn.bufnr('^' .. vim.fn.fnameescape(file) .. '$')
    if buf ~= -1 and api.nvim_buf_is_loaded(buf) then
      add_buf(buf, file)
    else
      local st = uv.fs_stat(file)
      local text = st and st.type == 'file' and st.size < 512 * 1024 and read(file)
      if text and not text:find('\0') then
        out[#out + 1] = { file = file, text = text:gsub('\r\n', '\n'), ft = vim.filetype.match({ filename = file }) }
      end
    end
  end
  return out
end

local function lang_of(ft)
  if not ft or ft == '' then return nil end
  local lang = ts.language.get_lang(ft) or ft
  return M.has_parser(lang) and lang or nil
end

--- opts: { pattern, replacement, where, project, query, template }. Returns matches.
function M.collect(opts)
  local all, queries = {}, {}
  for _, src in ipairs(sources(opts.project)) do
    local lang = lang_of(src.ft)
    local found = {}
    if opts.query then
      if lang then
        if queries[lang] == nil then
          local ok, q = pcall(ts.query.parse, lang, opts.query)
          queries[lang] = ok and q or false
          if not ok and not opts.project then notify('query error: ' .. tostring(q), 4) end
        end
        if queries[lang] then found = query_source(src.text, lang, queries[lang], opts.template) end
      end
    else
      found = search_source(src.text, lang, opts.pattern, opts.where or 'all')
    end
    for _, m in ipairs(found) do
      m.file, m.buf = src.file, src.buf
      m.new = m.new or opts.replacement
      m.line = vim.split(src.text, '\n', { plain = true })[m.row + 1]
      all[#all + 1] = m
    end
  end
  return all
end

--- Apply matches, last first. Skips entries whose text changed. Returns count.
function M.apply(matches)
  local groups, count = {}, 0
  for _, m in ipairs(matches) do
    local key = m.buf or m.file
    groups[key] = groups[key] or {}
    table.insert(groups[key], m)
  end
  for key, list in pairs(groups) do
    local buf = key
    if type(key) == 'string' then
      buf = vim.fn.bufadd(key)
      vim.fn.bufload(buf)
      vim.bo[buf].buflisted = true
    end
    local was_modified = vim.bo[buf].modified
    table.sort(list, function(a, b) return a.row > b.row or (a.row == b.row and a.col > b.col) end)
    for _, m in ipairs(list) do
      local old = vim.split(m.old, '\n', { plain = true })
      local er = m.row + #old - 1
      local ec = #old == 1 and m.col + #old[1] or #old[#old]
      local ok, now = pcall(api.nvim_buf_get_text, buf, m.row, m.col, er, ec, {})
      if ok and table.concat(now, '\n') == m.old then
        api.nvim_buf_set_text(buf, m.row, m.col, er, ec, vim.split(m.new, '\n', { plain = true }))
        count = count + 1
      end
    end
    if type(key) == 'string' and not was_modified then
      api.nvim_buf_call(buf, function() vim.cmd('silent! noautocmd write') end)
    end
  end
  return count
end

--- Review list: delete the lines to skip, then :w applies the rest.
function M.review(matches)
  if #matches == 0 then return notify('no matches') end
  local lines = { '# Delete lines to skip them. :w applies, q cancels.' }
  for i, m in ipairs(matches) do
    local name = m.file ~= '' and vim.fn.fnamemodify(m.file, ':~:.') or '[buffer]'
    lines[#lines + 1] = ('%d│ %s:%d  %s → %s   ┆ %s'):format(i, name, m.row + 1,
      (m.old:gsub('\n', '⏎')), (m.new:gsub('\n', '⏎')), vim.trim(m.line or ''))
  end
  vim.cmd('botright new')
  local buf = api.nvim_get_current_buf()
  api.nvim_buf_set_name(buf, 'esitter://replace/' .. buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = 'acwrite', 'wipe', false
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = false
  U.map('n', 'q', '<cmd>bwipeout!<cr>', { buffer = buf, nowait = true })
  api.nvim_create_autocmd('BufWriteCmd', {
    buffer = buf,
    callback = function()
      local chosen = {}
      for _, l in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
        local i = tonumber(l:match('^(%d+)│'))
        if i and matches[i] then
          chosen[#chosen + 1] = matches[i]
          matches[i] = nil
        end
      end
      local n = M.apply(chosen)
      vim.bo[buf].modified = false
      notify(('replaced %d match(es)'):format(n))
      vim.schedule(function() if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end end)
    end
  })
end

function M.replace(project)
  vim.ui.input({ prompt = 'Find (literal): ', default = vim.fn.expand('<cword>') }, function(pattern)
    if not pattern or pattern == '' then return end
    vim.ui.input({ prompt = 'Replace with: ', default = pattern }, function(replacement)
      if not replacement then return end
      vim.ui.select({ 'all', 'code', 'strings', 'comments', 'identifier' }, { prompt = 'Match inside' }, function(where)
        if where then
          M.review(M.collect({ pattern = pattern, replacement = replacement, where = where, project = project }))
        end
      end)
    end)
  end)
end

function M.structural(project)
  vim.ui.input({ prompt = 'Query: ', default = '(identifier) @target' }, function(query)
    if not query or query == '' then return end
    vim.ui.input({ prompt = 'Replace @target with (empty = search only): ' }, function(template)
      if template == nil then return end
      local found = M.collect({ query = query, project = project, template = template ~= '' and template or nil })
      if template ~= '' then return M.review(found) end
      local items = vim.tbl_map(function(m)
        return {
          bufnr = m.buf,
          filename = not m.buf and m.file or nil,
          lnum = m.row + 1,
          col = m.col + 1,
          text = vim.trim(m.line or m.old)
        }
      end, found)
      vim.fn.setqflist({}, ' ', { title = query, items = items })
      vim.cmd('botright copen')
    end)
  end)
end

--- Rename the identifier under the cursor inside the enclosing function or file.
function M.rename(new, whole_file)
  local node = node_at_cursor()
  if not node or not ident_type(node:type()) then return notify('cursor is not on an identifier') end
  local buf = api.nvim_get_current_buf()
  local old = ts.get_node_text(node, buf)
  local scope = node:parent()
  while scope and not M.kinds['function'][scope:type()] do scope = scope:parent() end
  -- the name of a function belongs to the outer scope
  if scope and scope:field('name')[1] and scope:field('name')[1]:equal(node) then scope = nil end
  if whole_file or not scope then scope = node:tree():root() end
  local function run(name)
    if not name or name == '' or name == old then return end
    local found = {}
    walk(scope, function(n)
      if n:named_child_count() == 0 and ident_type(n:type()) and ts.get_node_text(n, buf) == old then
        local r, c = n:start()
        found[#found + 1] = { buf = buf, row = r, col = c, old = old, new = name }
      end
    end)
    notify(('renamed %d occurrence(s)'):format(M.apply(found)))
  end
  if new then return run(new) end
  vim.ui.input({ prompt = 'Rename ' .. old .. ' to: ', default = old }, run)
end

-- context, breadcrumbs, outline ---------------------------------------------
local function node_name(node)
  if lisp_lists[node:type()] then
    local second = node:named_child(1)
    if node:named_child(0) and node:named_child(0):type() == 'defun' then
      second = node:named_child(0):named_child(0)
      second = second and second:field('function_name')[1]
    end
    if not second then return nil end
    if second:named_child_count() > 0 and lisp_lists[second:type()] then second = second:named_child(0) end
    return (ts.get_node_text(second, 0):match('^[^\n]*'))
  end
  local target = node:field('name')[1] or node:field('declarator')[1] or node:field('type')[1]
  while target and target:field('declarator')[1] do target = target:field('declarator')[1] end
  if not target then return nil end
  return (ts.get_node_text(target, 0):match('^[^\n%(]*'))
end

local function ancestors()
  local out = {}
  local ok, node = pcall(node_at_cursor)
  if not ok then return out end
  local parser = node and get_parser()
  if not parser then return out end
  while node do
    local t = node:type()
    local lisp = lisps[parser:lang()]
    if M.kinds['function'][t] or M.kinds.class[t]
        or t == 'fn_form' or t == 'macro_form'
        or (lisp and lisp_lists[t] and (lisp_match(node, 'function', 0) or lisp_match(node, 'class', 0)
          or (node:named_child(0) and node:named_child(0):type() == 'defun'))) then
      table.insert(out, 1, node)
    end
    node = node:parent()
  end
  return out
end

function M.breadcrumbs(sep)
  local parts = {}
  for _, n in ipairs(ancestors()) do parts[#parts + 1] = node_name(n) end
  return table.concat(parts, sep or ' › ')
end

function M.outline()
  local src, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local nodes = vim.list_extend(vim.list_extend({}, M.nodes('function')), M.nodes('class'))
  local items = {}
  for _, n in ipairs(nodes) do
    local name = node_name(n)
    if name then
      local depth, p = 0, n:parent()
      while p do
        if M.kinds['function'][p:type()] or M.kinds.class[p:type()] then depth = depth + 1 end
        p = p:parent()
      end
      local r, c = n:start()
      items[#items + 1] = {
        r = r,
        c = c,
        text = string.rep('  ', depth)
            .. (M.kinds.class[n:type()] and '◆ ' or 'ƒ ') .. name
      }
    end
  end
  if #items == 0 then return notify('no symbols found (is a parser installed?)') end
  table.sort(items, function(a, b) return a.r < b.r end)
  local out = U.scratch(vim.tbl_map(function(i) return i.text end, items), 'esitter-outline')
  vim.bo[out].modifiable = false
  local win = api.nvim_open_win(out, true, { split = 'right', win = -1, width = 36 })
  vim.wo[win][0].number, vim.wo[win][0].cursorline, vim.wo[win][0].wrap = false, true, false
  U.map('n', 'q', '<cmd>close<cr>', { buffer = out, nowait = true })
  U.map('n', '<CR>', function()
    local it = items[api.nvim_win_get_cursor(0)[1]]
    if it and api.nvim_win_is_valid(src) and api.nvim_win_get_buf(src) == buf then
      api.nvim_set_current_win(src)
      api.nvim_win_set_cursor(src, { it.r + 1, it.c })
      vim.cmd('normal! zvzt')
    end
  end, { buffer = out })
end

local ctx = { win = nil, buf = nil, key = nil }
local function close_context()
  if ctx.win and api.nvim_win_is_valid(ctx.win) then pcall(api.nvim_win_close, ctx.win, true) end
  ctx.win, ctx.key = nil, nil
end

function M.update_context()
  local win = api.nvim_get_current_win()
  if not cfg.context or vim.bo.buftype ~= '' or api.nvim_win_get_config(win).relative ~= '' then return close_context() end
  local top = vim.fn.line('w0') - 1
  local lines = {}
  for _, n in ipairs(ancestors()) do
    local r = n:start()
    if r < top then lines[#lines + 1] = api.nvim_buf_get_lines(0, r, r + 1, false)[1] end
  end
  while #lines > cfg.context_lines do table.remove(lines, 1) end
  -- never cover the cursor line
  if #lines == 0 or vim.fn.winline() <= #lines then return close_context() end
  local off = vim.fn.getwininfo(win)[1].textoff
  local width = api.nvim_win_get_width(win) - off
  if width < 1 then return close_context() end
  local key = table.concat({ win, off, width, table.concat(lines, '\n') }, '|')
  if key == ctx.key and ctx.win and api.nvim_win_is_valid(ctx.win) then return end
  close_context()
  if not (ctx.buf and api.nvim_buf_is_valid(ctx.buf)) then ctx.buf = api.nvim_create_buf(false, true) end
  api.nvim_buf_set_lines(ctx.buf, 0, -1, false, lines)
  local lang = lang_of(vim.bo.filetype)
  if lang then pcall(ts.start, ctx.buf, lang) end
  local ok, w = pcall(api.nvim_open_win, ctx.buf, false, {
    relative = 'win',
    win = win,
    row = 0,
    col = off,
    width = width,
    height = #lines,
    focusable = false,
    style = 'minimal',
    border = 'none',
    zindex = 20,
    noautocmd = true
  })
  if ok then
    ctx.win, ctx.key = w, key
    vim.wo[w].winhighlight = 'NormalFloat:EsitterContext'
  end
end

function M.start(buf)
  buf = buf or api.nvim_get_current_buf()
  if vim.bo[buf].buftype ~= '' or vim.b[buf].large_file then return end
  local lang = lang_of(vim.bo[buf].filetype)
  if not lang then return end
  if cfg.highlight then pcall(ts.start, buf, lang) end
  if cfg.folding then
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      vim.wo[win][0].foldmethod, vim.wo[win][0].foldlevel = 'expr', 99
      vim.wo[win][0].foldexpr = 'v:lua.vim.treesitter.foldexpr()'
    end
  end
end

local function keymaps()
  local motions = { f = 'function', k = 'class', a = 'parameter', o = 'loop', i = 'conditional' }
  for key, kind in pairs(motions) do
    U.map({ 'n', 'x', 'o' }, ']' .. key, function() M.goto_node(kind, true) end, { desc = 'Next ' .. kind })
    U.map({ 'n', 'x', 'o' }, '[' .. key, function() M.goto_node(kind, false) end, { desc = 'Previous ' .. kind })
  end
  for key, kind in pairs({ f = 'function', k = 'class' }) do
    U.map({ 'n', 'x', 'o' }, ']' .. key:upper(), function() M.goto_node(kind, true, true) end,
      { desc = 'Next ' .. kind .. ' end' })
    U.map({ 'n', 'x', 'o' }, '[' .. key:upper(), function() M.goto_node(kind, false, true) end,
      { desc = 'Previous ' .. kind .. ' end' })
  end
  local objects = { f = 'function', c = 'class', a = 'parameter', l = 'loop', i = 'conditional', F = 'call', ['/'] =
  'comment', e = 'form' }
  for key, kind in pairs(objects) do
    U.map({ 'x', 'o' }, 'a' .. key, function() M.select(kind, false) end, { desc = 'a ' .. kind })
    U.map({ 'x', 'o' }, 'i' .. key, function() M.select(kind, true) end, { desc = 'inner ' .. kind })
  end
  -- incremental selection on top of the builtin an / in
  U.map('n', '<M-Up>', 'van', { remap = true, desc = 'Select node' })
  U.map('x', '<M-Up>', 'an', { remap = true, desc = 'Grow selection' })
  U.map('x', '<M-Down>', 'in', { remap = true, desc = 'Shrink selection' })
  local maps = {
    { '<leader>a',  function() M.swap(1) end,           'swap next' }, { '<leader>A', function() M.swap(-1) end, 'swap previous' },
    { '<leader>sr', function() M.rename() end,          'rename in scope' },
    { '<leader>sR', function() M.replace(false) end,    'replace in buffer' },
    { '<leader>sP', function() M.replace(true) end,     'replace in project' },
    { '<leader>sq', function() M.structural(false) end, 'query buffer' },
    { '<leader>sQ', function() M.structural(true) end,  'query project' },
    { '<leader>so', M.outline,                          'outline' }, { '<leader>sm', M.manager, 'parser manager' },
  }
  for _, m in ipairs(maps) do U.map('n', m[1], m[2], { desc = 'Esitter: ' .. m[3] }) end
end

function M.setup(opts)
  cfg = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
  M.registry = vim.tbl_extend('force', M.registry, cfg.parsers)
  U.links({ EsitterContext = 'CursorLine' })
  for lang, ft in pairs(filetypes) do ts.language.register(lang, ft) end
  if not vim.list_contains(vim.opt.runtimepath:get(), site()) then vim.opt.runtimepath:prepend(site()) end
  local group = api.nvim_create_augroup('esitter', { clear = true })
  api.nvim_create_autocmd('FileType', {
    group = group,
    callback = function(ev)
      vim.schedule(function() if api.nvim_buf_is_valid(ev.buf) then M.start(ev.buf) end end)
    end
  })
  api.nvim_create_autocmd({ 'CursorMoved', 'WinScrolled', 'BufEnter', 'WinResized' }, {
    group = group,
    callback = function() pcall(M.update_context) end
  })
  api.nvim_create_autocmd({ 'WinLeave', 'BufLeave', 'CmdwinEnter' }, { group = group, callback = close_context })
  api.nvim_create_autocmd('BufWipeout', { group = group, callback = function(ev) cache[ev.buf] = nil end })
  if cfg.keys then keymaps() end

  local subs = {
    manager = M.manager,
    outline = M.outline,
    rename = function() M.rename() end,
    replace = function() M.replace(false) end,
    project = function() M.replace(true) end,
    query = function() M.structural(false) end,
    inspect = function() vim.cmd('InspectTree') end
  }
  api.nvim_create_user_command('Esitter', function(a)
    local sub = a.fargs[1]
    if sub == 'install' or sub == 'update' then
      local langs = #a.fargs > 1 and vim.list_slice(a.fargs, 2) or M.installed()
      for _, l in ipairs(langs) do M.install(l) end
    elseif sub == 'uninstall' then
      for i = 2, #a.fargs do M.uninstall(a.fargs[i]) end
    else
      (subs[sub or 'manager'] or M.manager)()
    end
  end, {
    nargs = '*',
    complete = function(_, line)
      if line:match('install%s') or line:match('update%s') then return vim.list_extend(vim.tbl_keys(M.registry),
          vim.tbl_keys(M.aliases)) end
      return vim.list_extend({ 'install', 'update', 'uninstall' }, vim.tbl_keys(subs))
    end
  })

  for _, lang in ipairs(cfg.ensure_installed) do
    if not M.has_parser(M.aliases[lang] or lang) then M.install(lang) end
  end
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) then M.start(b) end
  end
end

return M
