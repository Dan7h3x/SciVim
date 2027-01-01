-- Etree: file explorer with icons, git status, diagnostics and file operations.
local U = require("epack.util")
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local defaults = {
	trash = true, -- true: `d` moves to a trash folder and `u` restores
	width = 34,
	side = "left",
	hidden = false,
	follow = true,
	git = true,
	diagnostics = true,
	ignore = U.ignore, -- hidden unless H
	keys = { toggle = "<leader>e", reveal = "<leader>E" },
}

local cfg
local S = { buf = nil, win = nil, root = nil, open = {}, nodes = {}, marks = {}, clip = nil, git = {}, hidden = false }
local ns = api.nvim_create_namespace("etree")

local function win_ok()
	return S.win ~= nil
		and api.nvim_win_is_valid(S.win)
		and api.nvim_win_get_tabpage(S.win) == api.nvim_get_current_tabpage()
end
local function buf_ok()
	return S.buf ~= nil and api.nvim_buf_is_valid(S.buf)
end
local function err(msg)
	U.notify(msg, vim.log.levels.ERROR, "Etree")
end
local function exists(p)
	return uv.fs_lstat(p) ~= nil
end
local function is_dir(p)
	local s = uv.fs_stat(p)
	return s ~= nil and s.type == "directory"
end
local function join(a, b)
	return fs.normalize(fs.joinpath(a, b))
end
local function inside(path, dir)
	return path == dir or vim.startswith(path, (dir:gsub("/$", "")) .. "/")
end

local function scan(dir)
	local items = {}
	local handle = uv.fs_scandir(dir)
	if not handle then
		return items
	end
	while true do
		local name, type = uv.fs_scandir_next(handle)
		if not name then
			break
		end
		local path = join(dir, name)
		local link = type == "link"
		if link then
			type = is_dir(path) and "directory" or "file"
		end
		if S.hidden or not (name:sub(1, 1) == "." or vim.tbl_contains(cfg.ignore, name)) then
			items[#items + 1] = { name = name, path = path, dir = type == "directory", link = link }
		end
	end
	table.sort(items, function(a, b)
		if a.dir ~= b.dir then
			return a.dir
		end
		return a.name:lower() < b.name:lower()
	end)
	return items
end

local git_generation = 0

local function apply_git(top, out)
	S.git = {}
	-- git reports the real path; map it back if root goes through a symlink
	local real_root = uv.fs_realpath(S.root) or S.root
	local parts, i = vim.split(out, "\0", { plain = true }), 1
	while i <= #parts do
		local entry = parts[i]
		if #entry > 3 then
			local xy, path = entry:sub(1, 2), join(top, (entry:sub(4):gsub("/$", "")))
			if inside(path, real_root) then
				path = S.root .. path:sub(#real_root + 1)
			end
			local mark = xy == "??" and "?" or vim.trim(xy):sub(1, 1)
			S.git[path] = mark
			for parent in fs.parents(path) do
				if not inside(parent, S.root) then
					break
				end
				S.git[parent] = S.git[parent] or "•"
			end
			if xy:find("[RC]") then
				i = i + 1
			end
		end
		i = i + 1
	end
end

local function git_status()
	git_generation = git_generation + 1
	local generation, root = git_generation, S.root
	local function stale()
		return generation ~= git_generation or root ~= S.root
	end
	local function none()
		if not stale() and next(S.git) then
			S.git = {}
			M.render()
		end
	end
	if not cfg.git or vim.fn.executable("git") == 0 then
		return none()
	end
	local function run(cmd, cwd, done)
		if not pcall(vim.system, cmd, { cwd = cwd, text = true }, vim.schedule_wrap(done)) then
			none()
		end
	end
	run({ "git", "rev-parse", "--show-toplevel" }, root, function(res)
		if res.code ~= 0 then
			return none()
		end
		local top = vim.trim(res.stdout)
		run({ "git", "status", "--porcelain", "-z" }, top, function(st)
			if st.code ~= 0 or stale() then
				return
			end
			apply_git(top, st.stdout)
			M.render()
		end)
	end)
end

--- Worst error or warning per file and its parent folders.
local function diagnostic_map()
	local map, names = {}, {}
	if not cfg.diagnostics then
		return map
	end
	for _, d in ipairs(vim.diagnostic.get(nil, { severity = { min = vim.diagnostic.severity.WARN } })) do
		local name = names[d.bufnr]
		if name == nil then
			name = api.nvim_buf_is_valid(d.bufnr) and api.nvim_buf_get_name(d.bufnr) or ""
			names[d.bufnr] = name
		end
		if name ~= "" then
			map[name] = math.min(map[name] or 4, d.severity)
			for parent in fs.parents(name) do
				map[parent] = math.min(map[parent] or 4, d.severity)
			end
		end
	end
	return map
end

function M.render()
	if not buf_ok() then
		return
	end
	local cursor_path
	if win_ok() then
		local n = S.nodes[api.nvim_win_get_cursor(S.win)[1]]
		cursor_path = n and n.path
	end
	local lines, hls, nodes = {}, {}, {}
	local diagnostics = diagnostic_map()
	lines[1] = " " .. vim.fn.fnamemodify(S.root, ":~")
	nodes[1] = { path = S.root, dir = true, root = true, name = fs.basename(S.root) }
	local function walk(dir, depth)
		for _, item in ipairs(scan(dir)) do
			local open = item.dir and S.open[item.path]
			local icon, ihl = U.icon(item.name, item.dir and "dir" or "file", open)
			local mark = S.marks[item.path] and "* " or "  "
			local indent = string.rep("  ", depth)
			local suffix = item.dir and "/" or ""
			if item.link then
				suffix = suffix .. " →"
			end
			local display = item.name:gsub("\n", "\\n")
			local line = mark .. indent .. icon .. " " .. display .. suffix
			local row = #lines
			lines[#lines + 1] = line
			nodes[#lines] = item
			item.depth = depth
			local istart = #mark + #indent
			hls[#hls + 1] = { row, istart, istart + #icon, ihl }
			local nstart = istart + #icon + 1
			for level = 0, depth - 1 do
				hls[#hls + 1] = { row, virt = { { "│", "EtreeIndent" } }, col = #mark + level * 2 }
			end
			local g = S.git[item.path]
			local ghl = (g == "?" and "EtreeGitUntracked")
				or (g == "A" and "EtreeGitAdded")
				or (g == "D" and "EtreeGitDeleted")
				or (g == "M" and "EtreeGitModified")
				or "EtreeGit"
			local nhl = S.marks[item.path] and "EtreeMarked"
				or (S.clip and S.clip.cut and S.clip.set[item.path] and "Comment")
				or (g and ghl)
				or (item.dir and "Directory")
				or nil
			if nhl then
				hls[#hls + 1] = { row, nstart, #line, nhl }
			end
			local virt = {}
			local sev = diagnostics[item.path]
			if sev then
				virt[#virt + 1] = { sev == 1 and " E" or " W", sev == 1 and "DiagnosticError" or "DiagnosticWarn" }
			end
			if g then
				virt[#virt + 1] = { " " .. g, ghl }
			end
			if #virt > 0 then
				hls[#hls + 1] = { row, virt = virt }
			end
			if open then
				walk(item.path, depth + 1)
			end
		end
	end
	walk(S.root, 0)
	S.nodes = nodes
	U.set_lines(S.buf, lines)
	api.nvim_buf_clear_namespace(S.buf, ns, 0, -1)
	api.nvim_buf_set_extmark(S.buf, ns, 0, 0, { end_col = #lines[1], hl_group = "EtreeRoot" })
	for _, h in ipairs(hls) do
		if h.col then
			api.nvim_buf_set_extmark(S.buf, ns, h[1], h.col, { virt_text = h.virt, virt_text_pos = "overlay" })
		elseif h.virt then
			api.nvim_buf_set_extmark(S.buf, ns, h[1], 0, { virt_text = h.virt, virt_text_pos = "eol" })
		else
			api.nvim_buf_set_extmark(S.buf, ns, h[1], h[2], { end_col = h[3], hl_group = h[4] })
		end
	end
	if cursor_path and win_ok() then
		for i, n in ipairs(nodes) do
			if n.path == cursor_path then
				api.nvim_win_set_cursor(S.win, { i, 0 })
				break
			end
		end
	end
end

function M.refresh()
	if not buf_ok() then
		return
	end
	M.render()
	git_status()
end

local function node()
	return win_ok() and S.nodes[api.nvim_win_get_cursor(S.win)[1]] or nil
end
local function node_dir()
	local n = node()
	if not n then
		return S.root
	end
	return n.dir and n.path or fs.dirname(n.path)
end

function M.reveal(path)
	path = path and fs.normalize(path) or fs.normalize(api.nvim_buf_get_name(0))
	if path == "" or not S.root or not inside(path, S.root) then
		return
	end
	local dir = fs.dirname(path)
	while dir ~= S.root and inside(dir, S.root) do
		S.open[dir] = true
		dir = fs.dirname(dir)
	end
	M.render()
	for i, n in ipairs(S.nodes) do
		if n.path == path and win_ok() then
			api.nvim_win_set_cursor(S.win, { i, 0 })
			return
		end
	end
end

local function open_file(how)
	local n = node()
	if not n then
		return
	end
	if n.dir then
		if n.root then
			return
		end
		S.open[n.path] = not S.open[n.path] or nil
		return M.render()
	end
	local target = U.edit_win()
	api.nvim_set_current_win(target)
	local cmd = ({ edit = "edit", split = "split", vsplit = "vsplit", tab = "tabedit" })[how]
	local ok, e = pcall(vim.cmd[cmd], { args = { n.path }, magic = { file = false, bar = false } })
	if not ok then
		err(e)
	end
end

local function collapse()
	local n = node()
	if not n or n.root then
		return
	end
	if n.dir and S.open[n.path] then
		S.open[n.path] = nil
		M.render()
	else
		local parent = fs.dirname(n.path)
		for i, m in ipairs(S.nodes) do
			if m.path == parent then
				api.nvim_win_set_cursor(S.win, { i, 0 })
			end
		end
	end
end

-- LSP + buffer bookkeeping around renames ---------------------------------
local function lsp_rename(from, to, phase)
	local params = { files = { { oldUri = vim.uri.from_fname(from), newUri = vim.uri.from_fname(to) } } }
	for _, client in ipairs(vim.lsp.get_clients()) do
		if phase == "will" and client:supports_method("workspace/willRenameFiles") then
			local res = client:request_sync("workspace/willRenameFiles", params, 1000)
			if res and res.result then
				vim.lsp.util.apply_workspace_edit(res.result, client.offset_encoding)
			end
		elseif phase == "did" and client:supports_method("workspace/didRenameFiles") then
			client:notify("workspace/didRenameFiles", params)
		end
	end
end

local function move_buffers(from, to)
	for _, b in ipairs(api.nvim_list_bufs()) do
		local name = api.nvim_buf_get_name(b)
		if name ~= "" and vim.bo[b].buftype == "" and inside(name, from) then
			local new = to .. name:sub(#from + 1)
			api.nvim_buf_set_name(b, new)
			if api.nvim_buf_is_loaded(b) and not vim.bo[b].modified then
				api.nvim_buf_call(b, function()
					vim.cmd("silent! edit!")
				end)
			end
		end
	end
end

local function rename_path(from, to)
	if from == to then
		return true
	end
	if exists(to) then
		return false, "already exists: " .. to
	end
	if inside(to, from) then
		return false, "cannot move a directory into itself"
	end
	vim.fn.mkdir(fs.dirname(to), "p")
	lsp_rename(from, to, "will")
	local ok, e = uv.fs_rename(from, to)
	if not ok then
		return false, e
	end
	move_buffers(from, to)
	lsp_rename(from, to, "did")
	if S.open[from] then
		S.open[to], S.open[from] = true, nil
	end
	return true
end

local function copy_path(from, to)
	if exists(to) then
		return false, "already exists: " .. to
	end
	if inside(to, from) then
		return false, "cannot copy a directory into itself"
	end
	local st, e = uv.fs_lstat(from)
	if not st then
		return false, e
	end
	if st.type == "link" then
		return uv.fs_symlink(uv.fs_readlink(from), to)
	end
	if st.type ~= "directory" then
		return uv.fs_copyfile(from, to, { excl = true })
	end
	local ok, me = uv.fs_mkdir(to, st.mode)
	if not ok then
		return false, me
	end
	local h = uv.fs_scandir(from)
	while h do
		local name = uv.fs_scandir_next(h)
		if not name then
			break
		end
		local good, ce = copy_path(join(from, name), join(to, name))
		if not good then
			return false, ce
		end
	end
	return true
end

local function free_name(dir, name)
	local target, i = join(dir, name), 1
	local stem, ext = name:match("^(.+)(%.[^.]*)$")
	stem, ext = stem or name, ext or ""
	while exists(target) do
		target = join(dir, ("%s_copy%s%s"):format(stem, i > 1 and i or "", ext))
		i = i + 1
	end
	return target
end

-- operations ---------------------------------------------------------------
function M.create(input, base)
	base = base or node_dir()
	local function apply(name)
		if not name or name == "" then
			return
		end
		local path = join(base, name)
		if exists(path) then
			return err("already exists: " .. path)
		end
		if name:sub(-1) == "/" then
			vim.fn.mkdir(path, "p")
		else
			vim.fn.mkdir(fs.dirname(path), "p")
			local fd, e = uv.fs_open(path, "wx", 420)
			if not fd then
				return err(e)
			end
			uv.fs_close(fd)
		end
		S.open[base] = true
		M.refresh()
		M.reveal(path)
	end
	if input then
		return apply(input)
	end
	vim.ui.input({ prompt = "New (end with / for dir): " }, apply)
end

local function rename()
	local n = node()
	if not n or n.root then
		return
	end
	vim.ui.input({ prompt = "Rename to: ", default = n.path, completion = "file" }, function(to)
		if not to or to == "" then
			return
		end
		local ok, e = rename_path(n.path, fs.normalize(vim.fn.fnamemodify(to, ":p")):gsub("/$", ""))
		if not ok then
			err(e)
		end
		M.refresh()
	end)
end

--- Marked paths, else the node(s) under cursor / visual selection.
local function targets()
	local out = vim.tbl_keys(S.marks)
	if #out == 0 then
		local mode = vim.fn.mode()
		local a, b = vim.fn.line("."), vim.fn.line(".")
		if mode:match("^[vV]") then
			a = vim.fn.line("v")
			if a > b then
				a, b = b, a
			end
			api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
		end
		for i = a, b do
			local n = S.nodes[i]
			if n and not n.root then
				out[#out + 1] = n.path
			end
		end
	end
	table.sort(out)
	-- drop children of selected directories
	local res = {}
	for _, p in ipairs(out) do
		if not (res[#res] and inside(p, res[#res])) then
			res[#res + 1] = p
		end
	end
	return res
end

-- trash (opt in with `trash = true`): deleted items are moved aside and `u` brings them back
local trashed = {} -- one entry per delete: { { from, to }, ... }

local function trash_dir()
	return fs.joinpath(vim.fn.stdpath("data"), "etree_trash")
end

--- rename, or copy then delete when the trash is on another filesystem
local function transfer(from, to)
	vim.fn.mkdir(fs.dirname(to), "p")
	if uv.fs_rename(from, to) then
		return true
	end
	if not copy_path(from, to) then
		vim.fn.delete(to, "rf")
		return false
	end
	local st = uv.fs_lstat(from)
	return vim.fn.delete(from, st and st.type == "directory" and "rf" or "") == 0
end

local function remove_path(p, batch)
	local st = uv.fs_lstat(p)
	if not cfg.trash then
		return vim.fn.delete(p, st and st.type == "directory" and "rf" or "") == 0
	end
	local slot = fs.joinpath(trash_dir(), ("%d-%d"):format(os.time(), uv.hrtime()))
	local to = fs.joinpath(slot, fs.basename(p))
	if not transfer(p, to) then
		return false
	end
	batch[#batch + 1] = { from = p, to = to }
	return true
end

function M.undo_delete()
	local batch = trashed[#trashed]
	if not batch then
		return U.notify("nothing to restore", nil, "Etree")
	end
	local left = {}
	for _, item in ipairs(batch) do
		if exists(item.from) then
			err("already exists, not restored: " .. item.from)
			left[#left + 1] = item
		elseif transfer(item.to, item.from) then
			vim.fn.delete(fs.dirname(item.to), "d")
		else
			err("could not restore " .. item.from)
			left[#left + 1] = item
		end
	end
	trashed[#trashed] = #left > 0 and left or nil
	M.refresh()
end

local function delete()
	local list = targets()
	if #list == 0 then
		return
	end
	local batch = {}
	local shown = vim.tbl_map(function(p)
		return vim.fn.fnamemodify(p, ":~:.")
	end, list)
	if
		vim.fn.confirm(
			(cfg.trash and "Move to trash?" or "Delete permanently?") .. "\n" .. table.concat(shown, "\n"),
			"&Yes\n&No",
			2
		) ~= 1
	then
		return
	end
	for _, p in ipairs(list) do
		if not remove_path(p, batch) then
			err("could not delete " .. p)
		else
			for _, b in ipairs(api.nvim_list_bufs()) do
				if inside(api.nvim_buf_get_name(b), p) and not vim.bo[b].modified then
					pcall(api.nvim_buf_delete, b, {})
				end
			end
		end
	end
	if #batch > 0 then
		trashed[#trashed + 1] = batch
	end
	S.marks = {}
	M.refresh()
end

local function clip(cut)
	local list = targets()
	if #list == 0 then
		return
	end
	local set = {}
	for _, p in ipairs(list) do
		set[p] = true
	end
	S.clip = { list = list, set = set, cut = cut }
	S.marks = {}
	U.notify(("%s %d item(s)"):format(cut and "Cut" or "Copied", #list), nil, "Etree")
	M.render()
end

local function paste()
	if not S.clip then
		return U.notify("Clipboard is empty", nil, "Etree")
	end
	local dir = node_dir()
	for _, p in ipairs(S.clip.list) do
		local name = fs.basename(p)
		local ok, e
		if S.clip.cut then
			ok, e = rename_path(p, join(dir, name))
		else
			ok, e = copy_path(p, free_name(dir, name))
		end
		if not ok then
			err(e)
		end
	end
	if S.clip.cut then
		S.clip = nil
	end
	S.open[dir] = true
	M.refresh()
end

--- Edit many names at once; :w applies, lines must stay in the same order.
local function bulk_rename()
	local list = targets()
	if vim.tbl_count(S.marks) == 0 then
		list = {}
		for i = 2, #S.nodes do
			if not S.nodes[i].dir then
				list[#list + 1] = S.nodes[i].path
			end
		end
	end
	if #list == 0 then
		return
	end
	local root = S.root
	local rel = vim.tbl_map(function(p)
		return p:sub(#root:gsub("/$", "") + 2)
	end, list)
	local buf = api.nvim_create_buf(false, true)
	api.nvim_buf_set_name(buf, "etree://bulk-rename/" .. buf)
	vim.bo[buf].buftype, vim.bo[buf].bufhidden = "acwrite", "wipe"
	api.nvim_buf_set_lines(buf, 0, -1, false, rel)
	vim.bo[buf].modified = false
	api.nvim_set_current_win(U.edit_win())
	vim.cmd("botright split")
	api.nvim_win_set_buf(0, buf)
	api.nvim_create_autocmd("BufWriteCmd", {
		buf = buf,
		callback = function()
			local new = api.nvim_buf_get_lines(buf, 0, -1, false)
			if #new ~= #list then
				return err("line count changed; nothing renamed")
			end
			local seen, plan = {}, {}
			for i, line in ipairs(new) do
				if line == "" then
					return err("empty name on line " .. i)
				end
				local to = join(root, line)
				if seen[to] then
					return err("duplicate target: " .. line)
				end
				seen[to] = true
				if to ~= list[i] then
					plan[#plan + 1] = { list[i], to }
				end
			end
			local moving = {}
			for _, p in ipairs(plan) do
				moving[p[1]] = true
			end
			for _, p in ipairs(plan) do
				if exists(p[2]) and not moving[p[2]] then
					return err("target exists: " .. p[2])
				end
			end
			-- two phases so that swaps (a <-> b) work
			for i, p in ipairs(plan) do
				p[3] = p[1] .. ".etree-tmp-" .. i
				local ok, e = rename_path(p[1], p[3])
				if not ok then
					err(e)
				end
			end
			for _, p in ipairs(plan) do
				local ok, e = rename_path(p[3], p[2])
				if not ok then
					err(e)
				end
			end
			vim.bo[buf].modified = false
			S.marks = {}
			M.refresh()
			U.notify(("Renamed %d file(s)"):format(#plan), nil, "Etree")
			vim.schedule(function()
				if api.nvim_buf_is_valid(buf) then
					pcall(api.nvim_buf_delete, buf, { force = true })
				end
			end)
		end,
	})
end

local function set_root(dir)
	S.root = fs.normalize(dir)
	S.marks = {}
	M.refresh()
	if win_ok() then
		api.nvim_win_set_cursor(S.win, { 1, 0 })
	end
end

local help = {
	"<CR>/l open    h collapse     s split     v vsplit   t tab",
	"<Tab> preview  a create       r rename    d delete   u restore (trash)   E bulk rename",
	"m mark         c copy         x cut       p paste    y/Y yank path",
	"f find in dir  g/ grep dir    T terminal  gx system open",
	"- parent root  . set root     H hidden    R refresh  q close",
}

local function set_keys(buf)
	local function map(lhs, rhs, desc, mode)
		U.map(mode or "n", lhs, rhs, { buffer = buf, nowait = true, desc = "Etree: " .. desc })
	end
	map("<CR>", function()
		open_file("edit")
	end, "open")
	map("l", function()
		open_file("edit")
	end, "open")
	map("<2-LeftMouse>", function()
		open_file("edit")
	end, "open")
	map("h", collapse, "collapse")
	map("s", function()
		open_file("split")
	end, "split")
	map("v", function()
		open_file("vsplit")
	end, "vsplit")
	map("t", function()
		open_file("tab")
	end, "tab")
	map("<Tab>", function()
		local n = node()
		if not n or n.dir then
			return
		end
		local image = require("epack.image")
		if image.is_image(n.path) then
			local pbuf, pwin = U.float(
				{ "" },
				{ title = n.name, width = math.floor(vim.o.columns * 0.6), height = math.floor(vim.o.lines * 0.6) }
			)
			vim.bo[pbuf].modifiable = true
			image.preview(n.path, pbuf, pwin)
			api.nvim_create_autocmd("BufWipeout", { buf = pbuf, once = true, callback = image.clear })
			return
		end
		local fd = io.open(n.path, "rb")
		if not fd then
			return err("cannot read file")
		end
		local data = fd:read(32 * 1024) or ""
		fd:close()
		if data:find("\0") then
			return U.notify("binary file", nil, "Etree")
		end
		local pbuf = U.float(vim.split(data, "\r?\n"), { title = n.name, width = 90, height = 30 })
		local ft = vim.filetype.match({ filename = n.path })
		if ft then
			pcall(vim.treesitter.start, pbuf, vim.treesitter.language.get_lang(ft) or ft)
		end
	end, "preview")
	map("a", function()
		M.create()
	end, "create")
	map("r", rename, "rename")
	map("d", delete, "delete", { "n", "x" })
	map("u", M.undo_delete, "restore deleted")
	map("c", function()
		clip(false)
	end, "copy", { "n", "x" })
	map("x", function()
		clip(true)
	end, "cut", { "n", "x" })
	map("p", paste, "paste")
	map("E", bulk_rename, "bulk rename")
	map("m", function()
		local n = node()
		if not n or n.root then
			return
		end
		S.marks[n.path] = not S.marks[n.path] or nil
		local row = api.nvim_win_get_cursor(0)[1]
		M.render()
		api.nvim_win_set_cursor(0, { math.min(row + 1, api.nvim_buf_line_count(0)), 0 })
	end, "mark")
	for key, mod in pairs({ y = ":.", Y = ":p" }) do
		map(key, function()
			local n = node()
			if not n then
				return
			end
			local text = vim.fn.fnamemodify(n.path, mod)
			vim.fn.setreg('"', text)
			pcall(vim.fn.setreg, "+", text)
			U.notify("Yanked " .. text, nil, "Etree")
		end, "yank path")
	end
	map("f", function()
		local dir = node_dir()
		if package.loaded.epick then
			return require("epick").open("files", { cwd = dir })
		end
		vim.ui.input({ prompt = "Find name contains: " }, function(q)
			if not q or q == "" then
				return
			end
			local found = fs.find(function(name, parent)
				return name:lower():find(q:lower(), 1, true) ~= nil
					and not parent:find("/%.git")
					and not parent:find("node_modules")
			end, { path = dir, type = "file", limit = 200 })
			vim.ui.select(found, {
				prompt = "Matches",
				format_item = function(p)
					return p:sub(#dir + 2)
				end,
			}, function(p)
				if p then
					M.reveal(p)
				end
			end)
		end)
	end, "find")
	map("g/", function()
		local dir = node_dir()
		if package.loaded.epick then
			return require("epick").open("grep", { cwd = dir })
		end
		vim.ui.input({ prompt = "Grep: " }, function(q)
			if not q or q == "" then
				return
			end
			local cmd = vim.fn.executable("rg") == 1 and { "rg", "--vimgrep", "--", q, dir }
				or { "grep", "-rnI", "--", q, dir }
			local _, out = U.run(cmd)
			vim.fn.setqflist({}, " ", {
				title = "grep " .. q,
				lines = vim.split(out, "\n", { trimempty = true }),
				efm = "%f:%l:%c:%m,%f:%l:%m",
			})
			api.nvim_set_current_win(U.edit_win())
			vim.cmd("botright copen")
		end)
	end, "grep")
	map("T", function()
		local ok, eterm = pcall(require, "eterm")
		if ok then
			eterm.new({ cwd = node_dir() })
		end
	end, "terminal here")
	map("gx", function()
		local n = node()
		if n then
			vim.ui.open(n.path)
		end
	end, "system open")
	map("-", function()
		local old = S.root
		S.open[old] = true
		set_root(fs.dirname(old))
		M.reveal(old)
	end, "parent")
	map(".", function()
		set_root(node_dir())
	end, "set root")
	map("H", function()
		S.hidden = not S.hidden
		M.render()
	end, "hidden files")
	map("R", M.refresh, "refresh")
	map("q", function()
		M.close()
	end, "close")
	map("?", function()
		U.float(help, { title = "Etree keys" })
	end, "help")
end

function M.open(dir)
	local current = api.nvim_buf_get_name(0)
	local from_file = vim.bo.buftype == "" and current ~= ""
	if dir then
		S.root = fs.normalize(vim.fn.fnamemodify(dir, ":p")):gsub("(.)/$", "%1")
	elseif not S.root then
		S.root = fs.normalize(U.cwd())
	end
	if not win_ok() then
		if not buf_ok() then
			S.buf = api.nvim_create_buf(false, true)
			vim.bo[S.buf].filetype = "etree"
			vim.bo[S.buf].modifiable = false
			set_keys(S.buf)
		end
		S.win = api.nvim_open_win(S.buf, true, { split = cfg.side, win = -1, width = cfg.width })
		local wo = vim.wo[S.win][0]
		wo.number, wo.relativenumber, wo.signcolumn, wo.foldcolumn = false, false, "no", "0"
		wo.wrap, wo.cursorline, wo.winfixwidth, wo.list = false, true, true, false
		wo.statusline = " Etree"
	end
	api.nvim_set_current_win(S.win)
	M.refresh()
	if from_file and cfg.follow then
		M.reveal(current)
	end
end

function M.close()
	if win_ok() and not pcall(api.nvim_win_close, S.win, true) then
		api.nvim_win_call(S.win, function()
			vim.cmd("enew")
		end)
	end
	S.win = nil
end

function M.toggle()
	if win_ok() then
		M.close()
	else
		M.open()
	end
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	S.hidden = cfg.hidden
	U.links({
		EtreeGit = "Changed",
		EtreeMarked = "IncSearch",
		EtreeRoot = "Title",
		EtreeIndent = "NonText",
		EtreeGitAdded = "Added",
		EtreeGitModified = "Changed",
		EtreeGitDeleted = "Removed",
		EtreeGitUntracked = "Special",
	})
	U.map("n", cfg.keys.toggle, M.toggle, { desc = "Etree: toggle" })
	U.map("n", cfg.keys.reveal, function()
		local path = api.nvim_buf_get_name(0)
		M.open()
		M.reveal(path)
	end, { desc = "Etree: reveal file" })
	api.nvim_create_user_command("Etree", function(a)
		if a.args ~= "" then
			M.open(vim.fn.expand(a.args))
		else
			M.toggle()
		end
	end, { nargs = "?", complete = "dir" })
	local group = api.nvim_create_augroup("etree", { clear = true })
	api.nvim_create_autocmd({ "BufWritePost", "FocusGained", "ShellCmdPost", "TermClose" }, {
		group = group,
		callback = function()
			if win_ok() then
				vim.schedule(M.refresh)
			end
		end,
	})
	api.nvim_create_autocmd("DiagnosticChanged", {
		group = group,
		callback = function()
			if win_ok() then
				vim.schedule(M.render)
			end
		end,
	})
	api.nvim_create_autocmd("BufEnter", {
		group = group,
		callback = function(ev)
			if cfg.follow and win_ok() and vim.bo[ev.buf].buftype == "" and api.nvim_buf_get_name(ev.buf) ~= "" then
				local name = api.nvim_buf_get_name(ev.buf)
				vim.schedule(function()
					if win_ok() then
						M.reveal(name)
					end
				end)
			end
		end,
	})
end

M._state = S
M._rename, M._copy = rename_path, copy_path
M._remove, M._trashed = remove_path, trashed
return M
