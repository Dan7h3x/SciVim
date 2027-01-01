-- Eui: bufferline, statusline, floating input/select/notify and small UI aids.
local U = require("epack.util")
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local defaults = {
	bufferline = { enabled = true, numbers = true, diagnostics = true, close_icon = "×" },
	statusline = {
		enabled = true,
		style = "block", -- 'round' | 'slant' | 'block' | 'plain'
		global = true,
		left = { "mode", "git", "file", "diagnostics", "context" },
		right = { "cursors", "recording", "search", "selection", "progress", "lsp", "filetype", "position" },
		components = {}, -- name = function() return 'text', 'HighlightGroup' end
	},
	-- filetypes (of the focused window) that get no bars
	hide_statusline = { "edash", "help", "man", "checkhealth", "lazy", "undotree" },
	hide_bufferline = { "edash", "help", "man", "checkhealth", "lazy", "undotree" },
	input = true,
	select = true,
	notify = true,
	notify_timeout = 3500,
	todo = true, -- highlight TODO: FIXME: HACK: NOTE: BUG: XXX:
	indent_guides = true,
	yank_highlight = true,
	restore_cursor = true,
	keys = true,
}
local cfg

-- buffers -------------------------------------------------------------------
local order, pinned = {}, {}

local function listed(b)
	return api.nvim_buf_is_valid(b)
		and vim.bo[b].buflisted
		and vim.bo[b].buftype ~= "quickfix"
		and vim.bo[b].filetype ~= "qf"
end

function M.buffers()
	local seen, out = {}, {}
	for _, b in ipairs(order) do
		if listed(b) and not seen[b] then
			seen[b] = true
			out[#out + 1] = b
		end
	end
	for _, b in ipairs(api.nvim_list_bufs()) do
		if listed(b) and not seen[b] then
			out[#out + 1] = b
		end
	end
	local front, back = {}, {}
	for _, b in ipairs(out) do
		table.insert(pinned[b] and front or back, b)
	end
	order = vim.list_extend(front, back)
	return order
end

local function index(b)
	for i, v in ipairs(M.buffers()) do
		if v == b then
			return i
		end
	end
end

local function labels(bufs)
	local count, out = {}, {}
	for _, b in ipairs(bufs) do
		local name = api.nvim_buf_get_name(b)
		local tail = name == "" and "[No Name]" or fs.basename(name)
		out[b] = tail
		count[tail] = (count[tail] or 0) + 1
	end
	for _, b in ipairs(bufs) do
		local name = api.nvim_buf_get_name(b)
		if count[out[b]] > 1 and name ~= "" then
			out[b] = fs.basename(fs.dirname(name)) .. "/" .. out[b]
		end
	end
	return out
end

function M.go(i)
	local b = M.buffers()[i]
	if b then
		if not U.is_edit_win(api.nvim_get_current_win()) then
			api.nvim_set_current_win(U.edit_win())
		end
		api.nvim_set_current_buf(b)
	end
end

function M.cycle(step)
	local bufs = M.buffers()
	if #bufs == 0 then
		return
	end
	local i = index(api.nvim_get_current_buf())
	M.go(i and ((i - 1 + step) % #bufs + 1) or 1)
end

function M.move(step)
	local cur = api.nvim_get_current_buf()
	local i = index(cur)
	local j = i and i + step
	if not i or j < 1 or j > #order or (pinned[order[j]] ~= pinned[cur]) then
		return
	end
	order[i], order[j] = order[j], order[i]
	vim.cmd.redrawtabline()
end

function M.pin(b)
	b = b or api.nvim_get_current_buf()
	pinned[b] = not pinned[b] or nil
	M.buffers()
	vim.cmd.redrawtabline()
end

--- Delete a buffer but keep the window layout.
function M.close(b, force)
	b = (b and b ~= 0) and b or api.nvim_get_current_buf()
	if not api.nvim_buf_is_valid(b) then
		return
	end
	if vim.bo[b].modified and not force then
		local name = fs.basename(api.nvim_buf_get_name(b))
		local answer =
			vim.fn.confirm("Save changes to " .. (name ~= "" and name or "[No Name]") .. "?", "&Yes\n&No\n&Cancel", 1)
		if answer == 1 then
			local ok, e = pcall(api.nvim_buf_call, b, function()
				vim.cmd("write")
			end)
			if not ok then
				return U.notify(e, 4, "Eui")
			end
		elseif answer ~= 2 then
			return
		end
	end
	local i = index(b)
	local nxt = i and (order[i + 1] or order[i - 1])
	for _, win in ipairs(vim.fn.win_findbuf(b)) do
		local target = nxt
		if not target then
			target = api.nvim_create_buf(true, false)
			nxt = target
		end
		api.nvim_win_set_buf(win, target)
	end
	pinned[b] = nil
	if api.nvim_buf_is_valid(b) then
		pcall(api.nvim_buf_delete, b, { force = true })
	end
	vim.cmd.redrawtabline()
end

--- mode: 'others' | 'left' | 'right'. Pinned and modified buffers are kept.
function M.close_many(mode)
	local cur = api.nvim_get_current_buf()
	local bufs = vim.deepcopy(M.buffers())
	local i = index(cur) or 0
	for j, b in ipairs(bufs) do
		local match = mode == "others" and b ~= cur or mode == "left" and j < i or mode == "right" and j > i
		if match and not pinned[b] and not vim.bo[b].modified then
			M.close(b)
		end
	end
end

local picking
function M.pick()
	local keys = "asdfjklghqwertyuiopzxcvbnm"
	picking = {}
	for i, b in ipairs(M.buffers()) do
		if i <= #keys then
			picking[b] = keys:sub(i, i)
		end
	end
	vim.cmd.redrawtabline()
	local ok, char = pcall(vim.fn.getcharstr)
	local map = picking
	picking = nil
	if ok then
		for b, k in pairs(map) do
			if k == char then
				M.go(index(b))
			end
		end
	end
	vim.cmd.redrawtabline()
end

_G.EuiClick = function(b, _, button)
	if button == "m" then
		M.close(b)
	else
		local i = index(b)
		if i then
			M.go(i)
		end
	end
end
_G.EuiClose = function(b)
	M.close(b)
end

local function esc(s)
	return (s:gsub("%%", "%%%%"))
end

function M.tabline()
	local bufs = M.buffers()
	local cur = api.nvim_get_current_buf()
	local names = labels(bufs)
	local offset, offset_width = "", 0
	local first_win = api.nvim_tabpage_list_wins(0)[1]
	if first_win and vim.bo[api.nvim_win_get_buf(first_win)].filetype == "etree" then
		offset_width = api.nvim_win_get_width(first_win) + 1
		offset = "%#EuiOffset#" .. (" Explorer" .. string.rep(" ", offset_width)):sub(1, offset_width)
	end
	local tabs = vim.fn.tabpagenr("$")
	local suffix = tabs > 1 and (" tab %d/%d "):format(vim.fn.tabpagenr(), tabs) or ""
	local items, current = {}, 1
	for i, b in ipairs(bufs) do
		local active = b == cur
		if active then
			current = i
		end
		local hl = active and "EuiBufActive" or "EuiBuf"
		local icon = U.icon(names[b], "file")
		local head = (picking and picking[b]) and ("[" .. picking[b] .. "] ")
			or cfg.bufferline.numbers and (i .. " ")
			or ""
		local flags = (pinned[b] and "• " or "") .. (vim.bo[b].modified and " ●" or "")
		local diag, dhl = "", nil
		if cfg.bufferline.diagnostics then
			local c = vim.diagnostic.count(b)
			local state = active and "Active" or ""
			if c[1] then
				diag, dhl = " " .. U.diag(1) .. " " .. c[1], "EuiBufError" .. state
			elseif c[2] then
				diag, dhl = " " .. U.diag(2) .. " " .. c[2], "EuiBufWarn" .. state
			end
		end
		local body = " " .. head .. icon .. " " .. names[b] .. flags
		local width = api.nvim_strwidth(body .. diag .. " " .. cfg.bufferline.close_icon .. " ")
		local text = ("%%#%s#%%%d@v:lua.EuiClick@%s%%X"):format(hl, b, esc(body))
		if dhl then
			text = text .. "%#" .. dhl .. "#" .. diag .. "%#" .. hl .. "#"
		end
		text = text .. (" %%%d@v:lua.EuiClose@%s%%X "):format(b, cfg.bufferline.close_icon)
		items[i] = { text = text, width = width }
	end
	-- keep the current buffer visible
	local room = vim.o.columns - offset_width - #suffix - 8
	local lo, hi, used = current, current, items[current] and items[current].width or 0
	while true do
		local grew = false
		if items[hi + 1] and used + items[hi + 1].width <= room then
			hi = hi + 1
			used = used + items[hi].width
			grew = true
		end
		if items[lo - 1] and used + items[lo - 1].width <= room then
			lo = lo - 1
			used = used + items[lo].width
			grew = true
		end
		if not grew then
			break
		end
	end
	local out = { offset }
	if lo > 1 then
		out[#out + 1] = "%#EuiBuf# ‹" .. (lo - 1) .. " "
	end
	for i = lo, hi do
		if items[i] then
			out[#out + 1] = items[i].text
		end
	end
	if hi < #items then
		out[#out + 1] = "%#EuiBuf# " .. (#items - hi) .. "› "
	end
	out[#out + 1] = "%#TabLineFill#%=%#EuiBuf#" .. suffix
	return table.concat(out)
end

-- statusline ------------------------------------------------------------------
local modes = {
	n = { "NORMAL", "Function" },
	i = { "INSERT", "String" },
	v = { "VISUAL", "Statement" },
	V = { "V-LINE", "Statement" },
	["\22"] = { "V-BLOCK", "Statement" },
	c = { "COMMAND", "Constant" },
	R = { "REPLACE", "DiagnosticError" },
	t = { "TERMINAL", "Special" },
	s = { "SELECT", "Type" },
}

local C = {}
function C.mode()
	local m = api.nvim_get_mode().mode:sub(1, 1)
	local info = modes[m] or modes[m:lower()] or modes.n
	return info[1], "EuiMode" .. info[1]:gsub("%-", ""), true
end
function C.git()
	local branch = vim.b.egit_branch
	if not branch or branch == "" then
		return
	end
	local stat = vim.b.egit_status
	return (U.nerd and "\u{e0a0} " or "") .. branch .. ((stat and stat ~= "+0 ~0 -0") and (" " .. stat) or ""), "EuiAlt"
end
function C.file()
	if vim.bo.filetype == "epick" then
		return vim.b.epick_title or "Epick"
	end
	local name = vim.fn.expand("%:~:.")
	if name == "" then
		name = "[No Name]"
	end
	if #name > 45 then
		name = vim.fn.pathshorten(name)
	end
	local flags = (vim.bo.modified and " ●" or "") .. ((vim.bo.readonly or not vim.bo.modifiable) and " [RO]" or "")
	return U.icon(fs.basename(name), "file") .. " " .. name .. flags
end
function C.diagnostics()
	local c = vim.diagnostic.count(0)
	local out = {}
	for i, name in ipairs({ "Error", "Warn", "Info", "Hint" }) do
		if c[i] then
			out[#out + 1] = ("%%#EuiDiag%s#%s %d"):format(name, U.diag(i), c[i])
		end
	end
	if #out > 0 then
		return table.concat(out, " "), "StatusLine", "raw"
	end
end
function C.context()
	if vim.o.columns < 100 or not package.loaded.esitter then
		return
	end
	local ok, text = pcall(require("esitter").breadcrumbs)
	if ok and text ~= "" then
		return text, "Comment"
	end
end
function C.recording()
	local r = vim.fn.reg_recording()
	if r ~= "" then
		return "● REC @" .. r, "DiagnosticError"
	end
end
function C.search()
	if vim.v.hlsearch == 0 then
		return
	end
	local ok, s = pcall(vim.fn.searchcount, { maxcount = 999, timeout = 50 })
	if ok and s.total and s.total > 0 then
		return ("%d/%d"):format(s.current, s.total)
	end
end
function C.selection()
	if not vim.fn.mode():match("^[vV\22]") then
		return
	end
	return math.abs(vim.fn.line(".") - vim.fn.line("v")) + 1 .. " lines"
end
function C.progress()
	local ok, s = pcall(vim.ui.progress_status)
	if ok and s ~= "" then
		return s, "Comment"
	end
end
function C.lsp()
	local names = {}
	for _, c in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
		if c.name ~= "ecomp" then
			names[#names + 1] = c.name
		end
	end
	if #names > 0 then
		return table.concat(names, ",")
	end
end
function C.filetype()
	if vim.bo.filetype ~= "" then
		return vim.bo.filetype
	end
end
function C.position()
	local line, col = vim.fn.line("."), vim.fn.virtcol(".")
	return ("%d:%d  %d%%"):format(line, col, math.floor(line / math.max(1, vim.fn.line("$")) * 100)), "EuiAlt"
end

local separators =
	{ round = { "\u{e0b6}", "\u{e0b4}" }, slant = { "\u{e0ba}", "\u{e0bc}" }, block = { "", "" }, plain = { "", "" } }

local function segment(text, hl, raw)
	if raw then
		return (" %s%%#StatusLine# "):format(text)
	end
	local style = U.nerd and cfg.statusline.style or (cfg.statusline.style == "plain" and "plain" or "block")
	text = esc(text)
	if not hl or style == "plain" or not (hl:match("^EuiMode") or hl == "EuiAlt") then
		return ("%%#%s# %s "):format(hl or "StatusLine", text)
	end
	local sep = separators[style]
	return ("%%#%sSep#%s%%#%s# %s %%#%sSep#%s%%#StatusLine#"):format(hl, sep[1], hl, text, hl, sep[2])
end

--- Number of cursors while multicursor editing; empty otherwise.
function C.cursors()
	local ns = api.nvim_get_namespaces()["nvim.multicursor"]
	local n = ns and #api.nvim_buf_get_extmarks(0, ns, 0, -1, {}) or 0
	if n > 0 then
		return (n + 1) .. " cursors", "EuiModeVISUAL"
	end
end

function M.statusline()
	-- a hidden filetype can still own a separator line between stacked windows
	local owner = vim.g.statusline_winid
	if
		owner
		and api.nvim_win_is_valid(owner)
		and vim.list_contains(cfg.hide_statusline, vim.bo[api.nvim_win_get_buf(owner)].filetype)
	then
		return "%#WinSeparator#"
	end
	local function side(list)
		local out = {}
		for _, name in ipairs(list) do
			local fn = type(name) == "function" and name or cfg.statusline.components[name] or C[name]
			if fn then
				local ok, text, hl, raw = pcall(fn)
				if ok and text and text ~= "" then
					out[#out + 1] = segment(text, hl, raw == "raw")
				end
			end
		end
		return table.concat(out)
	end
	return side(cfg.statusline.left) .. "%#StatusLine#%<%=" .. side(cfg.statusline.right)
end

local function branch(buf)
	if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
		return
	end
	local name = api.nvim_buf_get_name(buf)
	local dir = name ~= "" and fs.dirname(name) or U.cwd()
	local root = fs.root(dir, ".git")
	if not root then
		vim.b[buf].egit_branch = nil
		return
	end
	local head = root .. "/.git/HEAD"
	local st = uv.fs_stat(root .. "/.git")
	if st and st.type == "file" then -- worktree or submodule
		local fd = io.open(root .. "/.git")
		local dir_line = fd and fd:read("*l")
		if fd then
			fd:close()
		end
		local gitdir = dir_line and dir_line:match("^gitdir: (.*)")
		if not gitdir then
			return
		end
		if gitdir:sub(1, 1) ~= "/" then
			gitdir = root .. "/" .. gitdir
		end
		head = gitdir .. "/HEAD"
	end
	local fd = io.open(head)
	if not fd then
		return
	end
	local line = fd:read("*l") or ""
	fd:close()
	vim.b[buf].egit_branch = line:match("ref: refs/heads/(.*)") or line:sub(1, 7)
end

local function colors()
	local function get(name)
		return api.nvim_get_hl(0, { name = name, link = false })
	end
	local normal, status = get("Normal"), get("StatusLine")
	local dark = vim.o.background == "dark"
	local base = normal.bg or (dark and 0x14161b or 0xe0e2ea)
	local bar = status.bg or base
	for _, info in pairs(modes) do
		local name = "EuiMode" .. info[1]:gsub("%-", "")
		local color = get(info[2]).fg or normal.fg or 0x87afff
		api.nvim_set_hl(0, name, { fg = base, bg = color, bold = true, default = true })
		api.nvim_set_hl(0, name .. "Sep", { fg = color, bg = bar, default = true })
	end
	local alt = get("Visual").bg or bar
	api.nvim_set_hl(0, "EuiAlt", { fg = normal.fg, bg = alt, default = true })
	api.nvim_set_hl(0, "EuiAltSep", { fg = alt, bg = bar, default = true })
end

-- visibility ----------------------------------------------------------------
local shown = {}

--- Show or hide the bars according to the focused window. Floats change nothing.
function M.update_bars()
	local win = api.nvim_get_current_win()
	if api.nvim_win_get_config(win).relative ~= "" then
		return
	end
	local ft = vim.bo[api.nvim_win_get_buf(win)].filetype
	if cfg.statusline.enabled then
		local value = vim.list_contains(cfg.hide_statusline, ft) and 0 or shown.laststatus
		if vim.o.laststatus ~= value then
			vim.o.laststatus = value
		end
	end
	if cfg.bufferline.enabled then
		local value = vim.list_contains(cfg.hide_bufferline, ft) and 0 or 2
		if vim.o.showtabline ~= value then
			vim.o.showtabline = value
		end
	end
end

-- input / select / notify -----------------------------------------------------
function M.input(opts, on_confirm)
	opts = opts or {}
	local default = (opts.default or ""):gsub("\n", " ")
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.b[buf].completion = false
	api.nvim_buf_set_lines(buf, 0, -1, false, { default })
	local title = " " .. vim.trim((opts.prompt or "Input"):gsub(":%s*$", "")) .. " "
	local width =
		math.min(vim.o.columns - 4, math.max(40, api.nvim_strwidth(title) + 4, api.nvim_strwidth(default) + 10))
	local prev = api.nvim_get_current_win()
	local win = api.nvim_open_win(buf, true, {
		relative = "editor",
		style = "minimal",
		border = U.border,
		width = width,
		height = 1,
		row = math.floor(vim.o.lines / 3),
		col = math.floor((vim.o.columns - width) / 2),
		title = title,
		title_pos = "center",
	})
	vim.bo[buf].buftype = "nofile"
	local done = false
	local function finish(value)
		if done then
			return
		end
		done = true
		vim.cmd.stopinsert()
		if api.nvim_win_is_valid(win) then
			api.nvim_win_close(win, true)
		end
		if api.nvim_win_is_valid(prev) then
			api.nvim_set_current_win(prev)
		end
		vim.schedule(function()
			on_confirm(value)
		end)
	end
	U.map({ "i", "n" }, "<CR>", function()
		finish(api.nvim_buf_get_lines(buf, 0, 1, false)[1])
	end, { buffer = buf })
	U.map("n", "<Esc>", function()
		finish(nil)
	end, { buffer = buf })
	U.map("i", "<C-c>", function()
		finish(nil)
	end, { buffer = buf })
	if opts.completion then
		U.map("i", "<Tab>", function()
			local line = api.nvim_get_current_line()
			local found = vim.fn.getcompletion(line, opts.completion)
			if #found > 0 then
				vim.fn.complete(1, found)
			end
		end, { buffer = buf })
	end
	api.nvim_create_autocmd("BufLeave", {
		buf = buf,
		once = true,
		callback = function()
			finish(nil)
		end,
	})
	vim.cmd("startinsert!")
end

function M.select(items, opts, on_choice)
	opts = opts or {}
	local format = opts.format_item or tostring
	local entries, texts = {}, {}
	for i, item in ipairs(items) do
		local text = tostring(format(item)):gsub("\n", " ")
		entries[i] = { text = text, item = item, idx = i }
		texts[#texts + 1] = text
	end
	local shown, sel = entries, 1
	local prev = api.nvim_get_current_win()
	local width = 40
	for _, t in ipairs(texts) do
		width = math.max(width, api.nvim_strwidth(t) + 4)
	end
	width = math.min(width, vim.o.columns - 6)
	local height = math.max(1, math.min(#items, math.floor(vim.o.lines * 0.5)))
	local row, col = math.max(0, math.floor((vim.o.lines - height - 5) / 2)), math.floor((vim.o.columns - width) / 2)
	local input, list = api.nvim_create_buf(false, true), api.nvim_create_buf(false, true)
	vim.bo[input].bufhidden, vim.bo[list].bufhidden = "wipe", "wipe"
	local lwin = api.nvim_open_win(list, false, {
		relative = "editor",
		style = "minimal",
		border = U.border,
		width = width,
		height = height,
		row = row + 3,
		col = col,
	})
	local iwin = api.nvim_open_win(input, true, {
		relative = "editor",
		style = "minimal",
		border = U.border,
		width = width,
		height = 1,
		row = row,
		col = col,
		title = " " .. vim.trim((opts.prompt or "Select"):gsub(":%s*$", "")) .. " ",
		title_pos = "center",
	})
	vim.wo[lwin].cursorline = true
	local function draw()
		vim.bo[list].modifiable = true
		api.nvim_buf_set_lines(
			list,
			0,
			-1,
			false,
			vim.tbl_map(function(e)
				return " " .. e.text
			end, shown)
		)
		vim.bo[list].modifiable = false
		sel = math.max(1, math.min(sel, math.max(1, #shown)))
		if api.nvim_win_is_valid(lwin) then
			api.nvim_win_set_cursor(lwin, { sel, 0 })
		end
	end
	local done = false
	local function finish(choice)
		if done then
			return
		end
		done = true
		vim.cmd.stopinsert()
		for _, w in ipairs({ iwin, lwin }) do
			if api.nvim_win_is_valid(w) then
				api.nvim_win_close(w, true)
			end
		end
		if api.nvim_win_is_valid(prev) then
			api.nvim_set_current_win(prev)
		end
		vim.schedule(function()
			on_choice(choice and choice.item, choice and choice.idx)
		end)
	end
	local query = ""
	local function filter()
		local q = api.nvim_buf_get_lines(input, 0, 1, false)[1] or ""
		if q == query then
			return
		end
		query, sel = q, 1
		if q == "" then
			shown = entries
		else
			-- match on plain copies so the caller's own values are returned untouched
			local plain = vim.tbl_map(function(x)
				return { text = x.text, idx = x.idx }
			end, entries)
			shown = vim.tbl_map(function(m)
				return entries[m.idx]
			end, vim.fn.matchfuzzypos(plain, q, { key = "text" })[1])
		end
		draw()
	end
	local function move(step)
		filter()
		if #shown == 0 then
			return
		end
		sel = (sel - 1 + step) % #shown + 1
		api.nvim_win_set_cursor(lwin, { sel, 0 })
	end
	local function map(lhs, fn)
		U.map({ "i", "n" }, lhs, fn, { buffer = input })
	end
	map("<CR>", function()
		filter()
		finish(shown[sel])
	end)
	map("<C-n>", function()
		move(1)
	end)
	map("<Down>", function()
		move(1)
	end)
	map("<Tab>", function()
		move(1)
	end)
	map("<C-p>", function()
		move(-1)
	end)
	map("<Up>", function()
		move(-1)
	end)
	map("<S-Tab>", function()
		move(-1)
	end)
	map("<C-c>", function()
		finish(nil)
	end)
	U.map("n", "<Esc>", function()
		finish(nil)
	end, { buffer = input })
	U.map("i", "<Esc>", function()
		finish(nil)
	end, { buffer = input })
	api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, { buf = input, callback = filter })
	api.nvim_create_autocmd("BufLeave", {
		buf = input,
		once = true,
		callback = function()
			finish(nil)
		end,
	})
	draw()
	vim.cmd("startinsert")
end

M.history = {}
local notes = {}
local original_notify = vim.notify

local function layout_notes()
	local row = 1
	for i = #notes, 1, -1 do
		if not api.nvim_win_is_valid(notes[i].win) then
			table.remove(notes, i)
		end
	end
	for _, n in ipairs(notes) do
		api.nvim_win_set_config(n.win, { relative = "editor", anchor = "NE", row = row, col = vim.o.columns })
		row = row + api.nvim_win_get_height(n.win) + 2
	end
end

function M.notify(msg, level, opts)
	if vim.in_fast_event() then
		return vim.schedule(function()
			M.notify(msg, level, opts)
		end)
	end
	level = level or vim.log.levels.INFO
	msg = tostring(msg)
	if level < vim.log.levels.INFO then
		return
	end
	M.history[#M.history + 1] = { msg = msg, level = level, time = os.date("%H:%M:%S") }
	if #M.history > 200 then
		table.remove(M.history, 1)
	end
	local ok = pcall(function()
		local lines = vim.split(vim.trim(msg), "\n")
		local width = 1
		for i, l in ipairs(lines) do
			lines[i] = " " .. l .. " "
			width = math.max(width, api.nvim_strwidth(lines[i]))
		end
		width = math.min(width, math.max(20, math.floor(vim.o.columns * 0.5)))
		local height = 0
		for _, l in ipairs(lines) do
			height = height + math.max(1, math.ceil(api.nvim_strwidth(l) / width))
		end
		height = math.min(height, 10)
		local buf = U.scratch(lines)
		local hl = level >= 4 and "DiagnosticError" or level == 3 and "DiagnosticWarn" or "DiagnosticInfo"
		local win = api.nvim_open_win(buf, false, {
			relative = "editor",
			anchor = "NE",
			row = 1,
			col = vim.o.columns,
			width = width,
			height = height,
			style = "minimal",
			border = U.border,
			focusable = false,
			zindex = 200,
			noautocmd = true,
		})
		vim.wo[win].winhighlight, vim.wo[win].wrap = "FloatBorder:" .. hl, true
		notes[#notes + 1] = { win = win }
		while #notes > 5 do
			local old = table.remove(notes, 1)
			if api.nvim_win_is_valid(old.win) then
				api.nvim_win_close(old.win, true)
			end
		end
		layout_notes()
		vim.defer_fn(function()
			if api.nvim_win_is_valid(win) then
				pcall(api.nvim_win_close, win, true)
			end
			pcall(layout_notes)
		end, level >= 4 and cfg.notify_timeout * 2 or cfg.notify_timeout)
	end)
	if not ok then
		original_notify(msg, level, opts)
	end
end

function M.messages()
	local lines = {}
	for _, h in ipairs(M.history) do
		for i, l in ipairs(vim.split(h.msg, "\n")) do
			lines[#lines + 1] = (i == 1 and h.time .. "  " or "          ") .. l
		end
	end
	U.float(#lines > 0 and lines or { "no notifications" }, { title = "Notifications", height = 20 })
end

-- aids ----------------------------------------------------------------------
local guides = true
local function indent_guides()
	if vim.bo.buftype ~= "" then
		return
	end
	local sw = vim.fn.shiftwidth()
	local lc = vim.opt_global.listchars:get()
	if guides then
		lc.leadmultispace = "│" .. string.rep(" ", math.max(0, sw - 1))
		vim.wo[0][0].list = true
	end
	local parts = {}
	for k, v in pairs(lc) do
		parts[#parts + 1] = k .. ":" .. v
	end
	vim.wo[0][0].listchars = table.concat(parts, ",")
end

local zen
function M.zen()
	if zen and api.nvim_win_is_valid(zen) then
		local pos, buf = api.nvim_win_get_cursor(zen), api.nvim_win_get_buf(zen)
		api.nvim_win_close(zen, false)
		zen = nil
		if api.nvim_get_current_buf() == buf then
			api.nvim_win_set_cursor(0, pos)
		end
		return
	end
	local width = math.min(100, vim.o.columns)
	local pos = api.nvim_win_get_cursor(0)
	zen = api.nvim_open_win(0, true, {
		relative = "editor",
		width = width,
		height = vim.o.lines - 2,
		row = 0,
		col = math.floor((vim.o.columns - width) / 2),
		border = "none",
		zindex = 30,
	})
	api.nvim_win_set_cursor(zen, pos)
	vim.wo[zen][0].number, vim.wo[zen][0].relativenumber, vim.wo[zen][0].signcolumn = false, false, "yes"
	vim.wo[zen][0].winhighlight = "NormalFloat:Normal"
end

function M.toggles()
	local function opt(name)
		return {
			name,
			function()
				vim.wo[name] = not vim.wo[name]
			end,
			function()
				return vim.wo[name]
			end,
		}
	end
	local list = {
		opt("number"),
		opt("relativenumber"),
		opt("wrap"),
		opt("spell"),
		opt("cursorline"),
		{
			"diagnostics",
			function()
				vim.diagnostic.enable(not vim.diagnostic.is_enabled())
			end,
			vim.diagnostic.is_enabled,
		},
		{
			"inlay hints",
			function()
				vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled())
			end,
			vim.lsp.inlay_hint.is_enabled,
		},
		{
			"indent guides",
			function()
				guides = not guides
				indent_guides()
				if not guides then
					vim.wo[0][0].list = false
				end
			end,
			function()
				return guides
			end,
		},
		{
			"zen mode",
			M.zen,
			function()
				return zen ~= nil and api.nvim_win_is_valid(zen)
			end,
		},
		{
			"light background",
			function()
				vim.o.background = vim.o.background == "dark" and "light" or "dark"
			end,
			function()
				return vim.o.background == "light"
			end,
		},
	}
	vim.ui.select(list, {
		prompt = "Toggle",
		format_item = function(t)
			return (t[3]() and "[x] " or "[ ] ") .. t[1]
		end,
	}, function(t)
		if t then
			t[2]()
		end
	end)
end

function M.colorschemes()
	vim.ui.select(vim.fn.getcompletion("", "color"), { prompt = "Colorscheme" }, function(c)
		if c then
			vim.cmd.colorscheme(c)
		end
	end)
end

function M.buffer_list()
	vim.ui.select(M.buffers(), {
		prompt = "Buffers",
		format_item = function(b)
			local name = api.nvim_buf_get_name(b)
			return (vim.bo[b].modified and "● " or "  ")
				.. (name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]")
		end,
	}, function(b)
		if b then
			M.go(index(b))
		end
	end)
end

local function keymaps()
	local maps = {
		{
			"]b",
			function()
				M.cycle(vim.v.count1)
			end,
			"next buffer",
		},
		{
			"[b",
			function()
				M.cycle(-vim.v.count1)
			end,
			"previous buffer",
		},
		{
			"<leader>bd",
			function()
				M.close()
			end,
			"close buffer",
		},
		{
			"<leader>bo",
			function()
				M.close_many("others")
			end,
			"close others",
		},
		{
			"<leader>bh",
			function()
				M.close_many("left")
			end,
			"close left",
		},
		{
			"<leader>bl",
			function()
				M.close_many("right")
			end,
			"close right",
		},
		{
			"<leader>bp",
			function()
				M.pin()
			end,
			"pin",
		},
		{ "<leader>bj", M.pick, "pick" },
		{ "<leader>bb", M.buffer_list, "list" },
		{
			"<leader>b<",
			function()
				M.move(-1)
			end,
			"move left",
		},
		{
			"<leader>b>",
			function()
				M.move(1)
			end,
			"move right",
		},
		{ "<leader>uu", M.toggles, "toggles" },
		{ "<leader>uz", M.zen, "zen mode" },
		{ "<leader>un", M.messages, "notifications" },
		{ "<leader>uc", M.colorschemes, "colorschemes" },
	}
	for i = 1, 9 do
		maps[#maps + 1] = {
			"<leader>" .. i,
			function()
				M.go(i)
			end,
			"buffer " .. i,
		}
	end
	for _, m in ipairs(maps) do
		U.map("n", m[1], m[2], { desc = "Eui: " .. m[3] })
	end
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	-- lists replace the defaults instead of merging into them
	for _, key in ipairs({ "hide_statusline", "hide_bufferline" }) do
		if opts and opts[key] then
			cfg[key] = opts[key]
		end
	end
	for _, side in ipairs({ "left", "right" }) do
		local user = opts and opts.statusline and opts.statusline[side]
		if user then
			cfg.statusline[side] = user
		end
	end
	U.links({
		EuiBuf = "TabLine",
		EuiBufActive = "TabLineSel",
		EuiOffset = "EpackSection",
		EuiDiagError = "DiagnosticError",
		EuiDiagWarn = "DiagnosticWarn",
		EuiDiagInfo = "DiagnosticInfo",
		EuiDiagHint = "DiagnosticHint",
		EuiBufError = "DiagnosticError",
		EuiBufWarn = "DiagnosticWarn",
		EuiBufErrorActive = "DiagnosticError",
		EuiBufWarnActive = "DiagnosticWarn",
	})
	colors()
	local group = api.nvim_create_augroup("eui", { clear = true })
	api.nvim_create_autocmd("ColorScheme", { group = group, callback = colors })
	if cfg.bufferline.enabled then
		vim.o.showtabline = 2
		vim.o.tabline = "%!v:lua.require'eui'.tabline()"
		api.nvim_create_autocmd("OptionSet", {
			group = group,
			pattern = "modified",
			callback = function()
				vim.schedule(M.update_bars)
			end,
		})
		api.nvim_create_autocmd({ "BufAdd", "BufDelete", "DiagnosticChanged" }, {
			group = group,
			callback = function()
				vim.schedule(function()
					vim.cmd.redrawtabline()
				end)
			end,
		})
	end
	if cfg.statusline.enabled then
		if cfg.statusline.global then
			vim.o.laststatus = 3
		end
		vim.o.showmode = false
		vim.o.statusline = "%!v:lua.require'eui'.statusline()"
		api.nvim_create_autocmd({ "BufEnter", "FocusGained", "BufWritePost", "TermClose" }, {
			group = group,
			callback = function(ev)
				branch(ev.buf)
			end,
		})
		api.nvim_create_autocmd({ "RecordingEnter", "RecordingLeave", "ModeChanged" }, {
			group = group,
			callback = function()
				vim.schedule(function()
					vim.cmd.redrawstatus()
				end)
			end,
		})
		branch(api.nvim_get_current_buf())
	end
	shown.laststatus = cfg.statusline.global and 3 or 2
	api.nvim_create_autocmd({ "WinEnter", "BufEnter", "BufWinEnter", "FileType", "WinClosed" }, {
		group = group,
		callback = function()
			vim.schedule(M.update_bars)
		end,
	})
	M.update_bars()
	if cfg.input then
		vim.ui.input = M.input
	end
	if cfg.select then
		vim.ui.select = M.select
	end
	if cfg.notify then
		vim.notify = M.notify
	end
	if cfg.indent_guides then
		guides = true
		api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
			group = group,
			callback = function()
				vim.schedule(indent_guides)
			end,
		})
		api.nvim_create_autocmd(
			"OptionSet",
			{ group = group, pattern = { "shiftwidth", "tabstop" }, callback = indent_guides }
		)
	end
	local auto = vim.g.epack_eauto or {} -- Eauto does these two when it is on
	if cfg.yank_highlight and not auto.yank then
		api.nvim_create_autocmd("TextYankPost", {
			group = group,
			callback = function()
				vim.hl.hl_op()
			end,
		})
	end
	if cfg.restore_cursor and not auto.cursor then
		api.nvim_create_autocmd("BufReadPost", {
			group = group,
			callback = function(ev)
				api.nvim_create_autocmd("BufWinEnter", {
					once = true,
					buf = ev.buf,
					callback = function()
						local mark = api.nvim_buf_get_mark(ev.buf, '"')
						if
							vim.bo[ev.buf].filetype ~= "gitcommit"
							and mark[1] > 0
							and mark[1] <= api.nvim_buf_line_count(ev.buf)
						then
							pcall(api.nvim_win_set_cursor, 0, mark)
						end
					end,
				})
			end,
		})
	end
	if cfg.todo then
		U.links({ EpackTodo = "Todo", EpackFixme = "ErrorMsg", EpackNote = "DiagnosticInfo" })
		local marks = { EpackTodo = "TODO\\|XXX\\|HACK", EpackFixme = "FIXME\\|BUG", EpackNote = "NOTE" }
		local function todo()
			if vim.w.epack_todo or vim.bo.buftype ~= "" then
				return
			end
			vim.w.epack_todo = true
			for name, words in pairs(marks) do
				-- the colon or bracket keeps ordinary words untouched
				vim.fn.matchadd(name, "\\C\\<\\%(" .. words .. "\\)\\ze[:(]", 20)
			end
		end
		api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, { group = group, callback = todo })
		todo()
	end
	if cfg.keys then
		keymaps()
	end
	api.nvim_create_user_command("Eui", function(a)
		local f = ({
			toggles = M.toggles,
			zen = M.zen,
			messages = M.messages,
			buffers = M.buffer_list,
			pick = M.pick,
			pin = M.pin,
			close = M.close,
			colors = M.colorschemes,
		})[a.args];
		(f or M.toggles)()
	end, {
		nargs = "?",
		complete = function()
			return { "toggles", "zen", "messages", "buffers", "pick", "pin", "close", "colors" }
		end,
	})
end

return M
