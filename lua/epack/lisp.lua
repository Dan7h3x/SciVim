-- Bundled highlight queries for grammars whose own are missing or very small (Lisps and LaTeX).
local M = {}

local special = [["def" "define" "define-values" "define-syntax" "define-record-type" "defn" "defn-" "defmacro"
  "defmacro-" "defonce" "defmulti" "defmethod" "defprotocol" "defrecord" "deftype" "defun" "defvar" "defvar-"
  "defparameter" "defconstant" "defclass" "defstruct" "defgeneric" "defpackage" "in-package" "var" "var-" "set"
  "set!" "setf" "setq" "let" "let*" "letrec" "let-values" "lambda" "fn" "if" "if-let" "if-not" "when" "when-let"
  "unless" "cond" "case" "match" "do" "begin" "loop" "while" "for" "each" "eachp" "eachk" "seq" "recur" "quote"
  "try" "catch" "finally" "throw" "error" "ns" "require" "import" "use" "provide" "module" "library" "and" "or" "not"]]

local definers = [[^(def|define|defn|defmacro|defun)]]

--- Queries for grammars whose lists are a node with the head as first child.
local function sexp(list, symbol, extra)
  return (([[
(%SYM%) @variable
%EXTRA%
(%LIST% . (%SYM%) @function.call)
(%LIST% . (%SYM%) @keyword (#any-of? @keyword %SPECIAL%))
(%LIST% . (%SYM%) @_def . (%SYM%) @function (#lua-match? @_def "^def"))
((%SYM%) @constant.builtin (#any-of? @constant.builtin "nil" "true" "false" "t"))
["(" ")"] @punctuation.bracket
]]):gsub('%%LIST%%', list):gsub('%%SYM%%', symbol):gsub('%%EXTRA%%', function() return extra end)
    :gsub('%%SPECIAL%%', function() return (special:gsub('%s+', ' ')) end))
end

M.scheme = sexp('list', 'symbol', [[
(number) @number
(boolean) @boolean
(character) @character
(string) @string
(escape_sequence) @string.escape
(keyword) @string.special.symbol
[(comment) (block_comment) (sexp_comment)] @comment @spell
(quote "'" @punctuation.special)
(list . (symbol) @_def . (list . (symbol) @function) (#lua-match? @_def "^def"))]])

M.racket = M.scheme .. '(lang_name) @module\n(regex) @string.regexp\n'

M.clojure = sexp('list_lit', 'sym_lit', [[
(num_lit) @number
(str_lit) @string
(regex_lit) @string.regexp
(char_lit) @character
(bool_lit) @boolean
(nil_lit) @constant.builtin
(kwd_lit) @string.special.symbol
[(comment) (dis_expr)] @comment @spell
["[" "]" "{" "}"] @punctuation.bracket]])

M.janet_simple = [[
(sym_lit) @variable
(num_lit) @number
[(str_lit) (long_str_lit) (buf_lit) (long_buf_lit)] @string
(kwd_lit) @string.special.symbol
(bool_lit) @boolean
(nil_lit) @constant.builtin
(comment) @comment @spell
(par_tup_lit . (sym_lit) @function.call)
(par_tup_lit . (sym_lit) @keyword (#any-of? @keyword ]] .. special:gsub('%s+', ' ') .. [[))
(par_tup_lit . (sym_lit) @_def . (sym_lit) @function (#lua-match? @_def "^def"))
["(" ")" "[" "]" "{" "}" "@(" "@[" "@{"] @punctuation.bracket
]]

M.commonlisp = [[
(sym_lit) @variable
(num_lit) @number
(str_lit) @string
(char_lit) @character
(nil_lit) @constant.builtin
(kwd_lit) @string.special.symbol
[(comment) (block_comment)] @comment @spell
(package_lit package: (sym_lit) @module)
(list_lit . (sym_lit) @function.call)
(list_lit . (sym_lit) @keyword (#any-of? @keyword ]] .. special:gsub('%s+', ' ') .. [[))
(defun_header keyword: (defun_keyword) @keyword function_name: (_) @function)
["(" ")"] @punctuation.bracket
]]

M.fennel = [[
(symbol) @variable
(symbol_binding) @variable
(number) @number
(boolean) @boolean
(nil) @constant.builtin
(string) @string
(escape_sequence) @string.escape
(comment) @comment @spell
(_ call: _ @keyword)
(list . (symbol) @function.call)
(fn_form name: (_) @function)
(lambda_form name: (_) @function)
(macro_form name: (_) @function)
["(" ")" "[" "]" "{" "}"] @punctuation.bracket
]]

M.latex = [[
(command_name) @function
[(line_comment) (block_comment) (comment_environment)] @comment @spell
(begin command: _ @keyword name: (curly_group_text (text) @type))
(end command: _ @keyword name: (curly_group_text (text) @type))
[(part) (chapter) (section) (subsection) (subsubsection) (paragraph)] @none
(section command: _ @keyword text: (curly_group (_) @markup.heading))
(subsection command: _ @keyword text: (curly_group (_) @markup.heading))
(subsubsection command: _ @keyword text: (curly_group (_) @markup.heading))
(chapter command: _ @keyword text: (curly_group (_) @markup.heading))
(part command: _ @keyword text: (curly_group (_) @markup.heading))
(class_include path: (curly_group_path (path) @module))
(package_include paths: (curly_group_path_list (path) @module))
(label_definition name: (curly_group_label (label) @label))
(label_reference names: (curly_group_label_list (label) @markup.link))
(citation keys: (curly_group_text_list (text) @markup.link))
(inline_formula) @markup.math
(displayed_equation) @markup.math
(math_environment) @markup.math
(key_value_pair key: (_) @property)
["{" "}" "[" "]"] @punctuation.bracket
]]

return M
