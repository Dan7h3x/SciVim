-- Edash: start screen with shortcuts, recent files, projects, sessions and info.
local U = require("epack.util")
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}
local ns = api.nvim_create_namespace("edash")

local defaults = {
	auto_open = true,
	header = {
		"███╗   ██╗██╗   ██╗██╗███╗   ███╗",
		"████╗  ██║██║   ██║██║████╗ ████║",
		"██╔██╗ ██║██║   ██║██║██╔████╔██║",
		"██║╚██╗██║╚██╗ ██╔╝██║██║╚██╔╝██║",
		"██║ ╚████║ ╚████╔╝ ██║██║ ╚═╝ ██║",
		"╚═╝  ╚═══╝  ╚═══╝  ╚═╝╚═╝     ╚═╝",
	},
	recent = 5,
	projects = 5,
	session = true, -- save a session per directory on exit
	project_markers = { ".git", "package.json", "Cargo.toml", "go.mod", "pyproject.toml", "Makefile" },
	keys = { open = "<leader>h" },
}
local cfg
local start_ms = uv.hrtime()
local startup_ms
local state = { buf = nil, items = {} }

local function data_file()
	return fs.joinpath(vim.fn.stdpath("data"), "edash_projects.json")
end

local function load_pinned()
	local fd = io.open(data_file())
	if not fd then
		return {}
	end
	local ok, data = pcall(vim.json.decode, fd:read("*a"))
	fd:close()
	return ok and type(data) == "table" and data or {}
end

local function save_pinned(list)
	vim.fn.mkdir(vim.fn.stdpath("data"), "p")
	local fd = io.open(data_file(), "w")
	if fd then
		fd:write(vim.json.encode(list))
		fd:close()
	end
end

function M.add_project(dir)
	dir = fs.normalize(vim.fn.fnamemodify(dir or U.cwd(), ":p")):gsub("(.)/$", "%1")
	local list = load_pinned()
	if not vim.tbl_contains(list, dir) then
		table.insert(list, 1, dir)
	end
	save_pinned(list)
	U.notify("pinned " .. dir, nil, "Edash")
end

function M.remove_project(dir)
	save_pinned(vim.tbl_filter(function(d)
		return d ~= dir
	end, load_pinned()))
end

local function recent_files()
	local out, seen = {}, {}
	for _, f in ipairs(vim.v.oldfiles) do
		local path = fs.normalize(f)
		local st = not seen[path] and not path:match("^%a+://") and uv.fs_stat(path)
		if st and st.type == "file" and not path:match("COMMIT_EDITMSG$") and not path:match("/runtime/doc/") then
			seen[path] = true
			out[#out + 1] = path
		end
		if #out >= 100 then
			break
		end
	end
	return out
end

local function projects(recent)
	local out, seen = {}, {}
	local function add(dir)
		if dir and not seen[dir] and uv.fs_stat(dir) and dir ~= uv.os_homedir() then
			seen[dir] = true
			out[#out + 1] = dir
		end
	end
	for _, d in ipairs(load_pinned()) do
		add(d)
	end
	for _, f in ipairs(recent) do
		if #out >= cfg.projects then
			break
		end
		add(fs.root(f, cfg.project_markers))
	end
	return vim.list_slice(out, 1, cfg.projects)
end

-- files -------------------------------------------------------------------
local cache
local function list_files()
	if cache then
		return cache
	end
	local ok, out = false, ""
	if vim.fn.executable("git") == 1 then
		ok, out = U.run({ "git", "ls-files", "-co", "--exclude-standard" })
	end
	if (not ok or out == "") and vim.fn.executable("rg") == 1 then
		ok, out = U.run({ "rg", "--files", "--hidden", "-g", "!.git" })
	end
	if ok and out ~= "" then
		cache = vim.split(out, "\n", { trimempty = true })
	else
		cache = {}
		for name, type in
			fs.dir(U.cwd(), {
				depth = 6,
				skip = function(d)
					return not (d:match("^%.") or vim.list_contains(U.ignore, fs.basename(d)))
				end,
			})
		do
			if type == "file" then
				cache[#cache + 1] = name
			end
			if #cache >= 20000 then
				break
			end
		end
	end
	return cache
end

function M.findfunc(arg)
	local files = list_files()
	if arg == "" then
		return files
	end
	return vim.fn.matchfuzzy(files, arg)
end

function M.find()
	if package.loaded.epick then
		return require("epick").open("files")
	end
	api.nvim_feedkeys(":find ", "n", false)
end

function M.grep()
	if package.loaded.epick then
		return require("epick").open("grep")
	end
	vim.ui.input({ prompt = "Grep: " }, function(q)
		if not q or q == "" then
			return
		end
		local cmd = vim.fn.executable("rg") == 1 and { "rg", "--vimgrep", "--smart-case", "--", q }
			or { "grep", "-rnI", "--exclude-dir=.git", "--", q, "." }
		local _, out = U.run(cmd)
		local lines = vim.split(out, "\n", { trimempty = true })
		if #lines == 0 then
			return U.notify("no matches", nil, "Edash")
		end
		vim.fn.setqflist({}, " ", { title = "grep " .. q, lines = lines, efm = "%f:%l:%c:%m,%f:%l:%m" })
		vim.cmd("botright copen")
	end)
end

-- sessions ----------------------------------------------------------------
local function session_file(dir)
	return fs.joinpath(vim.fn.stdpath("state"), "edash_sessions", ((dir or U.cwd()):gsub("[/\\:]", "%%")) .. ".vim")
end

function M.save_session()
	local has = false
	for _, b in ipairs(api.nvim_list_bufs()) do
		local name = api.nvim_buf_get_name(b)
		if vim.bo[b].buflisted and vim.bo[b].buftype == "" and name ~= "" and uv.fs_stat(name) then
			has = true
		end
	end
	if not has then
		return
	end
	local file = session_file()
	vim.fn.mkdir(fs.dirname(file), "p")
	local old = vim.o.sessionoptions
	vim.o.sessionoptions = "buffers,curdir,folds,tabpages,winsize"
	pcall(vim.cmd, "mksession! " .. vim.fn.fnameescape(file))
	vim.o.sessionoptions = old
end

function M.restore_session()
	local file = session_file()
	if not uv.fs_stat(file) then
		return U.notify("no session for this directory", nil, "Edash")
	end
	vim.cmd("silent! source " .. vim.fn.fnameescape(file))
end

-- screen ------------------------------------------------------------------
local function open_path(path)
	vim.cmd.edit(vim.fn.fnameescape(path))
end

local function open_project(dir)
	vim.cmd.cd(vim.fn.fnameescape(dir))
	cache = nil
	local ok, etree = pcall(require, "etree")
	if ok then
		vim.cmd.enew()
		etree.open(dir)
	else
		vim.cmd.edit(vim.fn.fnameescape(dir))
	end
end

local function shortcuts()
	return {
		{
			"n",
			"New file",
			function()
				vim.cmd.enew()
				vim.cmd.startinsert()
			end,
		},
		{ "f", "Find file", M.find },
		{ "g", "Grep text", M.grep },
		{ "s", "Restore session", M.restore_session },
		{
			"c",
			"Config",
			function()
				vim.cmd("silent cd " .. vim.fn.stdpath("config"))
				vim.notify("Changed to Config", vim.log.levels.INFO)
			end,
		},
		{
			"u",
			"Update plugins",
			function()
				vim.pack.update()
			end,
		},
		{
			"q",
			"Quit",
			function()
				vim.cmd("confirm qa")
			end,
		},
	}
end

local function info()
	local v = vim.version()
	local parts = { ("Neovim %d.%d.%d"):format(v.major, v.minor, v.patch) }
	local ok, plugins = pcall(function()
		return vim.pack.get(nil, { info = false })
	end)
	if ok and #plugins > 0 then
		parts[#parts + 1] = #plugins .. " plugins"
	end
	if startup_ms then
		parts[#parts + 1] = ("started in %.0f ms"):format(startup_ms)
	end
	local cwd = vim.fn.fnamemodify(U.cwd(), ":~")
	local good, branch = U.run({ "git", "branch", "--show-current" }, { timeout = 1000 })
	if good and vim.trim(branch) ~= "" then
		cwd = cwd .. "  (" .. vim.trim(branch) .. ")"
	end
	return table.concat(parts, "  ·  "), cwd
end

local function render()
	local buf = state.buf
	if not (buf and api.nvim_buf_is_valid(buf)) then
		return
	end
	local win = vim.fn.bufwinid(buf)
	if win == -1 then
		return
	end
	local width = api.nvim_win_get_width(win)
	local block = math.min(64, width - 4)
	local pad = string.rep(" ", math.max(0, math.floor((width - block) / 2)))
	local lines, hls, items = {}, {}, {}
	local function add(text, hl, action)
		lines[#lines + 1] = text == "" and "" or pad .. text
		if hl then
			hls[#hls + 1] = { #lines - 1, hl }
		end
		if action then
			items[#lines] = action
		end
	end
	local function center(text, hl)
		local extra = math.max(0, math.floor((block - api.nvim_strwidth(text)) / 2))
		add(string.rep(" ", extra) .. text, hl)
	end
	local function row(label, key, action)
		local max = block - 6
		if api.nvim_strwidth(label) > max then
			label = "…" .. vim.fn.strcharpart(label, vim.fn.strchars(label) - max + 1)
		end
		add(
			"  " .. label .. string.rep(" ", math.max(1, block - 4 - api.nvim_strwidth(label) - #key)) .. key,
			nil,
			{ key = key, run = action }
		)
	end
	add("")
	for _, l in ipairs(cfg.header) do
		center(l, "EdashHeader")
	end
	local versions, cwd = info()
	center(os.date("%A, %d %B %Y"), "EdashDate")
	add("")
	for _, s in ipairs(shortcuts()) do
		row(s[2], s[1], s[3])
	end
	local recent = recent_files()
	-- files under the working directory first
	local here = U.cwd() .. "/"
	local ordered = vim.tbl_filter(function(p)
		return vim.startswith(p, here)
	end, recent)
	vim.list_extend(
		ordered,
		vim.tbl_filter(function(p)
			return not vim.startswith(p, here)
		end, recent)
	)
	if #ordered > 0 then
		add("")
		add("Recent files", "EdashSection")
		for i = 1, math.min(cfg.recent, #ordered, 9) do
			local p = ordered[i]
			local icon = U.icon(fs.basename(p), "file")
			row(icon .. " " .. vim.fn.fnamemodify(p, ":~:."), tostring(i), function()
				open_path(p)
			end)
		end
	end
	local list = projects(recent)
	if #list > 0 then
		add("")
		add("Projects", "EdashSection")
		local keys = { "a", "b", "d", "i", "m", "o", "r", "t", "v" }
		for i, dir in ipairs(list) do
			if not keys[i] then
				break
			end
			row(U.icon(dir, "dir") .. " " .. vim.fn.fnamemodify(dir, ":~"), keys[i], function()
				open_project(dir)
			end)
		end
	end
	add("")
	center(versions, "EdashFooter")
	center(cwd, "EdashFooter")

	U.set_lines(buf, lines)
	api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	for _, h in ipairs(hls) do
		api.nvim_buf_set_extmark(buf, ns, h[1], 0, { end_col = #lines[h[1] + 1], hl_group = h[2] })
	end
	for lnum, item in pairs(items) do
		api.nvim_buf_set_extmark(
			buf,
			ns,
			lnum - 1,
			#lines[lnum] - #item.key,
			{ end_col = #lines[lnum], hl_group = "EdashKey" }
		)
		local first = #lines[lnum]:match("^%s*")
		local icon = lines[lnum]:sub(first + 1):match("^[\194-\244][\128-\191]+")
		if icon then
			api.nvim_buf_set_extmark(buf, ns, lnum - 1, first, { end_col = first + #icon, hl_group = "EdashIcon" })
		end
		vim.keymap.set("n", item.key, item.run, { buffer = buf, nowait = true, silent = true })
	end
	state.items = items
end

local function jump(step)
	local rows = vim.tbl_keys(state.items)
	table.sort(rows)
	if #rows == 0 then
		return
	end
	local cur = api.nvim_win_get_cursor(0)[1]
	local target = step > 0 and rows[1] or rows[#rows]
	if step > 0 then
		for _, r in ipairs(rows) do
			if r > cur then
				target = r
				break
			end
		end
	else
		for i = #rows, 1, -1 do
			if rows[i] < cur then
				target = rows[i]
				break
			end
		end
	end
	local line = api.nvim_buf_get_lines(state.buf, target - 1, target, false)[1]
	api.nvim_win_set_cursor(0, { target, #line:match("^%s*") + 2 })
end

function M.open()
	local buf = api.nvim_get_current_buf()
	local empty = api.nvim_buf_get_name(buf) == ""
		and not vim.bo[buf].modified
		and api.nvim_buf_line_count(buf) == 1
		and api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
	if not empty then
		buf = api.nvim_create_buf(false, true)
		api.nvim_win_set_buf(U.edit_win(), buf)
		api.nvim_set_current_win(vim.fn.bufwinid(buf))
	end
	state.buf = buf
	vim.bo[buf].buftype, vim.bo[buf].bufhidden = "nofile", "wipe"
	vim.bo[buf].buflisted, vim.bo[buf].swapfile = false, false
	vim.bo[buf].filetype = "edash"
	local wo = vim.wo[0][0]
	wo.number, wo.relativenumber, wo.signcolumn, wo.foldcolumn = false, false, "no", "0"
	wo.cursorline, wo.list, wo.wrap, wo.colorcolumn = true, false, false, ""
	render()
	local function map(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true })
	end
	map("j", function()
		jump(1)
	end)
	map("k", function()
		jump(-1)
	end)
	map("<Down>", function()
		jump(1)
	end)
	map("<Up>", function()
		jump(-1)
	end)
	map("<CR>", function()
		local item = state.items[api.nvim_win_get_cursor(0)[1]]
		if item then
			item.run()
		end
	end)
	api.nvim_win_set_cursor(0, { 1, 0 })
	jump(1)
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	U.links({
		EdashHeader = "EpackAccent",
		EdashDate = "EpackMuted",
		EdashSection = "EpackSection",
		EdashKey = "EpackKey",
		EdashIcon = "Directory",
		EdashFooter = "EpackMuted",
	})
	if cfg.findfunc then
		vim.o.findfunc = "v:lua.require'edash'.findfunc"
	end
	U.map("n", cfg.keys.find, M.find, { desc = "Edash: find file", silent = false })
	U.map("n", cfg.keys.grep, M.grep, { desc = "Edash: grep" })
	U.map("n", cfg.keys.open, M.open, { desc = "Edash: dashboard" })
	api.nvim_create_user_command("Edash", function(a)
		local sub = a.fargs[1]
		if sub == "pin" then
			M.add_project(a.fargs[2])
		elseif sub == "unpin" then
			M.remove_project(a.fargs[2] or U.cwd())
		elseif sub == "save" then
			M.save_session()
		elseif sub == "restore" then
			M.restore_session()
		else
			M.open()
		end
	end, {
		nargs = "*",
		complete = function()
			return { "pin", "unpin", "save", "restore" }
		end,
	})

	local group = api.nvim_create_augroup("edash", { clear = true })
	api.nvim_create_autocmd({ "CmdlineLeave", "DirChanged" }, {
		group = group,
		callback = function()
			cache = nil
		end,
	})
	local from_stdin = false
	api.nvim_create_autocmd("StdinReadPre", {
		group = group,
		callback = function()
			from_stdin = true
		end,
	})
	api.nvim_create_autocmd({ "VimResized", "WinResized" }, {
		group = group,
		callback = function()
			if state.buf and api.nvim_buf_is_valid(state.buf) then
				render()
			end
		end,
	})
	if cfg.session then
		api.nvim_create_autocmd("VimLeavePre", { group = group, callback = M.save_session })
	end
	local function start()
		startup_ms = (uv.hrtime() - start_ms) / 1e6
		if
			cfg.auto_open
			and vim.fn.argc() == 0
			and not from_stdin
			and api.nvim_buf_line_count(0) == 1
			and api.nvim_get_current_line() == ""
			and api.nvim_buf_get_name(0) == ""
		then
			M.open()
		end
	end
	if vim.v.vim_did_enter == 0 then
		api.nvim_create_autocmd("VimEnter", { group = group, once = true, callback = start })
	end
end

return M
