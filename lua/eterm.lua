-- Eterm: managed terminals (float / bottom / right) with tabs, resize and focus.
local U = require("epack.util")
local api = vim.api
local M = {}

local defaults = {
	shell = nil, -- nil = 'shell' option
	layout = "float", -- 'float' | 'bottom' | 'right'
	float = { width = 0.8, height = 0.75 },
	bottom = { height = 15 },
	right = { width = 70 },
	close_on_exit = true,
	restore = false, -- true: remember shell terminals and bring them back with an Edash session
	keys = {
		toggle = "<C-\\>",
		new = "<leader>tn",
		select = "<leader>tt",
		close = "<leader>tx",
		float = "<leader>tf",
		bottom = "<leader>tb",
		right = "<leader>tr",
		send = "<leader>ts",
	},
}

local cfg
local S = { terms = {}, current = nil, win = nil, prev = nil, seq = 0, maximized = false }

local function win_ok()
	return S.win ~= nil
		and api.nvim_win_is_valid(S.win)
		and api.nvim_win_get_tabpage(S.win) == api.nvim_get_current_tabpage()
end

local function index_of(t)
	for i, v in ipairs(S.terms) do
		if v == t then
			return i
		end
	end
end

local function prune()
	for i = #S.terms, 1, -1 do
		if not api.nvim_buf_is_valid(S.terms[i].buf) then
			table.remove(S.terms, i)
		end
	end
	if S.current and not index_of(S.current) then
		S.current = S.terms[#S.terms]
	end
end

local function float_config()
	local w = S.maximized and 1 or cfg.float.width
	local h = S.maximized and 1 or cfg.float.height
	local width = math.max(20, math.min(math.floor(vim.o.columns * w), vim.o.columns - 2))
	local height = math.max(5, math.min(math.floor(vim.o.lines * h), vim.o.lines - vim.o.cmdheight - 3))
	return {
		relative = "editor",
		border = U.border,
		width = width,
		height = height,
		row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
		col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
	}
end

local function winbar()
	if not win_ok() then
		return
	end
	local parts = {}
	for i, t in ipairs(S.terms) do
		local hl = t == S.current and "EtermTabActive" or "EtermTab"
		parts[#parts + 1] = ("%%#%s# %d:%s "):format(hl, i, (t.name:gsub("%%", "%%%%")))
	end
	vim.wo[S.win][0].winbar = table.concat(parts) .. "%#Normal#"
end

local function close_win()
	if not (S.win and api.nvim_win_is_valid(S.win)) then
		S.win = nil
		return
	end
	if not pcall(api.nvim_win_close, S.win, true) then
		api.nvim_win_call(S.win, function()
			vim.cmd("enew")
		end)
	end
	S.win = nil
end

local function open_win(buf)
	if win_ok() then
		api.nvim_win_set_buf(S.win, buf)
		api.nvim_set_current_win(S.win)
	else
		close_win()
		local cur = api.nvim_get_current_win()
		if api.nvim_win_get_config(cur).relative == "" then
			S.prev = cur
		end
		local conf
		if cfg.layout == "float" then
			conf = float_config()
		elseif cfg.layout == "right" then
			conf = { split = "right", win = -1, width = S.maximized and vim.o.columns or cfg.right.width }
		else
			conf = { split = "below", win = -1, height = S.maximized and vim.o.lines or cfg.bottom.height }
		end
		S.win = api.nvim_open_win(buf, true, conf)
	end
	local wo = vim.wo[S.win][0]
	wo.number, wo.relativenumber, wo.signcolumn, wo.foldcolumn = false, false, "no", "0"
	wo.winfixheight = cfg.layout == "bottom"
	wo.winfixwidth = cfg.layout == "right"
	winbar()
end

local function remove(t)
	local i = index_of(t)
	if not i then
		return
	end
	table.remove(S.terms, i)
	if S.current == t then
		S.current = S.terms[math.min(i, #S.terms)]
	end
	if win_ok() and api.nvim_win_get_buf(S.win) == t.buf then
		if S.current then
			api.nvim_win_set_buf(S.win, S.current.buf)
		else
			close_win()
		end
	end
	if api.nvim_buf_is_valid(t.buf) then
		pcall(api.nvim_buf_delete, t.buf, { force = true })
	end
	winbar()
end

local function buffer_keys(buf)
	local function map(lhs, rhs, desc, modes)
		U.map(modes or { "n", "t" }, lhs, rhs, { buffer = buf, desc = "Eterm: " .. desc })
	end
	map("<Esc><Esc>", "<C-\\><C-n>", "normal mode", "t")
	map("<C-Up>", function()
		M.resize(2, "height")
	end, "taller")
	map("<C-Down>", function()
		M.resize(-2, "height")
	end, "shorter")
	map("<C-Right>", function()
		M.resize(4, "width")
	end, "wider")
	map("<C-Left>", function()
		M.resize(-4, "width")
	end, "narrower")
	map("<M-n>", function()
		M.new()
	end, "new")
	map("<M-]>", function()
		M.cycle(1)
	end, "next")
	map("<M-[>", function()
		M.cycle(-1)
	end, "previous")
	map("<M-x>", function()
		M.close()
	end, "kill current")
	map("<M-m>", function()
		M.maximize()
	end, "maximize")
	map("<M-l>", function()
		M.next_layout()
	end, "next layout")
	map("<M-w>", function()
		M.focus()
	end, "focus editor")
	map("<M-r>", function()
		M.rename()
	end, "rename")
	for i = 1, 9 do
		map("<M-" .. i .. ">", function()
			M.go(i)
		end, "terminal " .. i)
	end
	for _, d in ipairs({ "h", "j", "k", "l" }) do
		map("<C-" .. d .. ">", function()
			if S.win and api.nvim_win_get_config(S.win).relative ~= "" then
				return api.nvim_feedkeys(api.nvim_replace_termcodes("<C-" .. d .. ">", true, false, true), "n", false)
			end
			vim.cmd.stopinsert()
			vim.cmd.wincmd(d)
		end, "window " .. d, "t")
	end
end

local function focus_term()
	if win_ok() then
		api.nvim_set_current_win(S.win)
		vim.cmd.startinsert()
	end
end

--- Create a terminal. opts: { cmd = string|string[], name = string, cwd = string }
function M.new(opts)
	opts = opts or {}
	prune()
	local cmd = opts.cmd or cfg.shell or vim.o.shell
	S.seq = S.seq + 1
	local exe = type(cmd) == "table" and cmd[1] or cmd:match("^%S+") or "term"
	local name = opts.name or vim.fs.basename(exe)
	local buf = api.nvim_create_buf(false, true)
	local t = { id = S.seq, buf = buf, name = name, shell = opts.cmd == nil, cwd = opts.cwd or U.cwd() }
	table.insert(S.terms, t)
	S.current = t
	open_win(buf)
	local ok, job = pcall(vim.fn.jobstart, cmd, {
		term = true,
		cwd = opts.cwd or U.cwd(),
		on_exit = function(_, code)
			vim.schedule(function()
				if cfg.close_on_exit and code == 0 then
					remove(t)
				end
			end)
		end,
	})
	if not ok or job <= 0 then
		remove(t)
		return U.notify("could not start: " .. vim.inspect(cmd), vim.log.levels.ERROR, "Eterm")
	end
	t.job = job
	vim.bo[buf].buflisted = false
	vim.bo[buf].filetype = "eterm"
	buffer_keys(buf)
	winbar()
	focus_term()
	return t
end

function M.show(t)
	prune()
	t = t or S.current
	if not t then
		return M.new()
	end
	S.current = t
	open_win(t.buf)
	focus_term()
end

function M.hide()
	close_win()
	if S.prev and api.nvim_win_is_valid(S.prev) then
		api.nvim_set_current_win(S.prev)
	end
	vim.cmd.stopinsert()
end

function M.toggle()
	if win_ok() then
		M.hide()
	else
		M.show()
	end
end

--- Jump between the terminal and the editor without closing it.
function M.focus()
	if win_ok() and api.nvim_get_current_win() == S.win then
		vim.cmd.stopinsert()
		local target = (S.prev and api.nvim_win_is_valid(S.prev)) and S.prev or U.edit_win()
		if cfg.layout == "float" then
			close_win()
		end
		api.nvim_set_current_win(target)
	else
		M.show()
	end
end

function M.go(i)
	prune()
	if S.terms[i] then
		M.show(S.terms[i])
	end
end

function M.cycle(step)
	prune()
	if #S.terms == 0 then
		return M.new()
	end
	local i = index_of(S.current) or 1
	M.show(S.terms[(i - 1 + step) % #S.terms + 1])
end

function M.close(t)
	prune()
	t = t or S.current
	if not t then
		return
	end
	if t.job then
		pcall(vim.fn.jobstop, t.job)
	end
	remove(t)
	if win_ok() then
		focus_term()
	end
end

function M.close_all()
	for i = #S.terms, 1, -1 do
		M.close(S.terms[i])
	end
end

function M.rename(name)
	if not S.current then
		return
	end
	local function apply(n)
		if n and n ~= "" then
			S.current.name = n
			winbar()
		end
	end
	if name and name ~= "" then
		return apply(name)
	end
	vim.ui.input({ prompt = "Terminal name: ", default = S.current.name }, apply)
end

function M.select()
	prune()
	if #S.terms == 0 then
		return M.new()
	end
	vim.ui.select(S.terms, {
		prompt = "Terminals",
		format_item = function(t)
			return ("%d: %s"):format(index_of(t), t.name)
		end,
	}, function(t)
		if t then
			M.show(t)
		end
	end)
end

function M.resize(delta, dim)
	if not win_ok() then
		return
	end
	S.maximized = false
	if cfg.layout == "float" then
		local total = dim == "width" and vim.o.columns or vim.o.lines
		cfg.float[dim] = math.min(1, math.max(0.2, cfg.float[dim] + delta / total))
		api.nvim_win_set_config(S.win, float_config())
	elseif cfg.layout == "bottom" and dim == "height" then
		cfg.bottom.height = math.max(3, api.nvim_win_get_height(S.win) + delta)
		api.nvim_win_resize(S.win, -1, cfg.bottom.height)
	elseif cfg.layout == "right" and dim == "width" then
		cfg.right.width = math.max(20, api.nvim_win_get_width(S.win) + delta)
		api.nvim_win_resize(S.win, cfg.right.width, -1)
	end
end

local function reopen()
	if win_ok() then
		close_win()
		M.show()
	end
end

function M.maximize()
	S.maximized = not S.maximized
	reopen()
end

function M.set_layout(layout)
	if not vim.tbl_contains({ "float", "bottom", "right" }, layout) then
		return
	end
	local was = win_ok()
	close_win()
	cfg.layout = layout
	if was or #S.terms > 0 then
		M.show()
	else
		M.new()
	end
end

function M.next_layout()
	M.set_layout(({ float = "bottom", bottom = "right", right = "float" })[cfg.layout])
end

--- Send text (or lines) to the current terminal.
function M.send(lines)
	prune()
	if not S.current then
		local back = api.nvim_get_current_win()
		M.new()
		if api.nvim_win_is_valid(back) then
			api.nvim_set_current_win(back)
			vim.cmd.stopinsert()
		end
	end
	if not (S.current and S.current.job) then
		return
	end
	if type(lines) == "string" then
		lines = { lines }
	end
	vim.fn.chansend(S.current.job, table.concat(lines, "\r") .. "\r")
end

local function layout_file()
	return vim.fs.joinpath(vim.fn.stdpath("state"), "eterm_sessions", (U.cwd():gsub("[/\\:]", "%%")) .. ".json")
end

--- Remember name and folder of each shell. Commands are never saved, so nothing is rerun.
function M.save_layout()
	prune()
	local list = {}
	for _, t in ipairs(S.terms) do
		if t.shell then
			list[#list + 1] = { name = t.name, cwd = t.cwd }
		end
	end
	local file = layout_file()
	if #list == 0 then
		return vim.fn.delete(file)
	end
	vim.fn.mkdir(vim.fs.dirname(file), "p")
	vim.fn.writefile({ vim.json.encode(list) }, file)
end

--- Start the saved shells again, hidden. Returns how many were started.
function M.restore_layout()
	local file = layout_file()
	if vim.fn.filereadable(file) == 0 then
		return 0
	end
	local ok, list = pcall(vim.json.decode, table.concat(vim.fn.readfile(file), "\n"))
	if not ok or type(list) ~= "table" then
		return 0
	end
	prune()
	local have, count = {}, 0
	for _, t in ipairs(S.terms) do
		have[t.name .. "\0" .. t.cwd] = true
	end
	local back = api.nvim_get_current_win()
	for _, t in ipairs(list) do
		if type(t.cwd) == "string" and vim.uv.fs_stat(t.cwd) and not have[t.name .. "\0" .. t.cwd] then
			M.new({ name = t.name, cwd = t.cwd })
			M.hide()
			count = count + 1
		end
	end
	if api.nvim_win_is_valid(back) then
		api.nvim_set_current_win(back)
	end
	vim.cmd.stopinsert()
	return count
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	U.links({ EtermTab = "TabLine", EtermTabActive = "TabLineSel" })
	local k = cfg.keys
	U.map({ "n", "t" }, k.toggle, M.toggle, { desc = "Eterm: toggle" })
	U.map("n", k.new, function()
		M.new()
	end, { desc = "Eterm: new" })
	U.map("n", k.select, M.select, { desc = "Eterm: select" })
	U.map("n", k.close, function()
		M.close()
	end, { desc = "Eterm: close" })
	for _, l in ipairs({ "float", "bottom", "right" }) do
		U.map("n", k[l], function()
			M.set_layout(l)
		end, { desc = "Eterm: " .. l })
	end
	U.map("n", k.send, function()
		M.send(api.nvim_get_current_line())
	end, { desc = "Eterm: send line" })
	U.map("x", k.send, function()
		local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = vim.fn.mode() })
		api.nvim_feedkeys(vim.keycode("<Esc>"), "n", false)
		M.send(lines)
	end, { desc = "Eterm: send selection" })

	api.nvim_create_user_command("Eterm", function(a)
		local sub = a.fargs[1]
		if not sub then
			M.toggle()
		elseif sub == "float" or sub == "bottom" or sub == "right" then
			M.set_layout(sub)
		elseif sub == "new" then
			M.new()
		elseif sub == "close" then
			M.close()
		elseif sub == "closeall" then
			M.close_all()
		elseif sub == "select" then
			M.select()
		elseif sub == "save" then
			M.save_layout()
		elseif sub == "restore" then
			M.restore_layout()
		elseif sub == "rename" then
			M.rename(table.concat(a.fargs, " ", 2))
		else
			M.new({ cmd = a.args })
		end
	end, {
		nargs = "*",
		complete = function()
			return { "float", "bottom", "right", "new", "close", "closeall", "select", "rename", "save", "restore" }
		end,
	})

	local group = api.nvim_create_augroup("eterm", { clear = true })
	api.nvim_create_autocmd("VimResized", {
		group = group,
		callback = function()
			if win_ok() and cfg.layout == "float" then
				api.nvim_win_set_config(S.win, float_config())
			end
		end,
	})
	if cfg.restore then
		api.nvim_create_autocmd("VimLeavePre", { group = group, callback = M.save_layout })
		api.nvim_create_autocmd("User", {
			group = group,
			pattern = "EpackSessionRestored",
			callback = function()
				vim.schedule(M.restore_layout)
			end,
		})
	end
end

M._state = S
return M
