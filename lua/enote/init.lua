-- Enote: Obsidian-style notes for the Markdown files of configured vaults.
-- Each directory inside a vault is a category. Notes stay plain Markdown.
local U = require("epack.util")
local index = require("enote.index")
local edit = require("enote.edit")
local lsp = require("enote.lsp")
local ui = require("enote.ui")
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local defaults = {
	vaults = {
		{ name = "MyVoid", path = "~/Github/MySite/content/" },
		{ name = "Personal", path = "~/Desktop/MyNotes/" },
	}, -- { '~/notes', { name = 'work', path = '~/work/wiki', daily = 'journal' } }
	daily = "daily", -- category for daily notes
	daily_format = "%Y-%m-%d",
	templates = "templates",
	attachments = "assets", -- where pasted images go
	inbox = nil, -- note that quick capture appends to; nil = today's daily note
	template = "---\ncreated: {{date}}\ntags: []\n---\n\n# {{title}}\n\n{{cursor}}",
	daily_template = "---\ntags: [daily]\n---\n\n# {{title}}\n\n[[{{yesterday}}]] · [[{{tomorrow}}]]\n\n## Tasks\n\n- [ ] {{cursor}}\n\n## Notes\n\n",
	conceal = true,
	diagnostics = true,
	sidebar_width = 44,
	keys = {
		find = "<leader>vf",
		grep = "<leader>vg",
		new = "<leader>vn",
		today = "<leader>vd",
		capture = "<leader>vc",
		switch = "<leader>vv",
		tags = "<leader>vt",
		tasks = "<leader>vx",
		categories = "<leader>vk",
		-- only inside vault notes
		backlinks = "<leader>vb",
		rename = "<leader>vr",
		move = "<leader>vm",
		template = "<leader>vT",
		extract = "<leader>ve",
		paste = "<leader>vp",
		graph = "<leader>vG",
		follow = "<CR>",
		next_link = "]w",
		prev_link = "[w",
	},
}
local cfg
local vaults = {} -- ordered
local current -- last vault used

function M.notify(msg, level)
	U.notify(msg, level, "Enote")
end
local warn = function(msg)
	M.notify(msg, vim.log.levels.WARN)
end

local function norm(p)
	return fs.normalize(p, { expand_env = false })
end
local function real(p)
	return uv.fs_realpath(p) or p
end

--- The vault a file belongs to (the deepest one), or nil.
function M.vault_of(path)
	if not path or path == "" or path:match("^%a[%w+.-]+://") then
		return
	end
	path = norm(path)
	local best
	for _, v in ipairs(vaults) do
		if v:rel(path) and (not best or #v.path > #best.path) then
			best = v
		end
	end
	return best
end

local function here()
	local path = norm(api.nvim_buf_get_name(0))
	return M.vault_of(path), path
end

--- Vault of the current file or directory, else the last one used.
local function vault()
	local v = here() or M.vault_of(U.cwd() .. "/.") or current or vaults[1]
	if not v then
		return warn('no vault configured: setup({ enote = { vaults = { "~/notes" } } })')
	end
	if not uv.fs_stat(v.path) then
		return warn("vault folder does not exist: " .. v.path)
	end
	current = v
	return v
end
M.current = vault

--- The current buffer as a vault note.
local function this_note()
	local v, path = here()
	if not v or vim.bo.filetype ~= "markdown" then
		return warn("not a note in a vault")
	end
	return v, path
end

local function open(path, lnum, col)
	if not U.is_edit_win(api.nvim_get_current_win()) then
		api.nvim_set_current_win(U.edit_win())
	end
	vim.cmd("normal! m'")
	local ok, err = pcall(vim.cmd.edit, vim.fn.fnameescape(path))
	if not ok then
		return warn((tostring(err):gsub("^.-:%d+: ", "")))
	end
	if lnum then
		pcall(api.nvim_win_set_cursor, 0, { lnum, col or 0 })
		vim.cmd("normal! zvzz")
	end
end

local function create_and_open(v, rel, opts)
	local path, created, cursor = edit.create(v, rel, opts)
	if not path then
		return warn("cannot create a note named " .. tostring(rel))
	end
	open(path)
	if created and cursor then
		pcall(api.nvim_win_set_cursor, 0, cursor)
	end
	return path
end

-- pickers ------------------------------------------------------------------
--- items: { text, path, lnum, col, value }. Uses Epick, else vim.ui.select.
local function pick(title, items, opts)
	opts = opts or {}
	if #items == 0 then
		return M.notify(title .. ": nothing found")
	end
	local function confirm(item)
		if opts.confirm then
			return opts.confirm(item.value)
		end
		open(item.file, item.lnum, item.col and item.col - 1)
	end
	local list = {}
	for i, x in ipairs(items) do
		list[i] = { text = x.text, file = x.path, lnum = x.lnum, col = x.col and x.col + 1, value = x.value }
	end
	local ok, epick = pcall(require, "epick")
	if ok and epick.config() then
		return epick.open({
			title = title,
			get = function(_, done)
				done(list)
			end,
			confirm = opts.confirm and confirm or nil,
			no_preview = opts.no_preview,
		}, { cwd = opts.cwd })
	end
	vim.ui.select(list, {
		prompt = title,
		format_item = function(x)
			return x.text
		end,
	}, function(x)
		if x then
			confirm(x)
		end
	end)
end

local function note_items(v, notes)
	local items = {}
	for _, n in ipairs(notes) do
		local tags, seen = {}, {}
		for _, t in ipairs(n.tags) do
			if not seen[t.tag] then
				seen[t.tag] = true
				tags[#tags + 1] = "#" .. t.tag
			end
		end
		local title = n.title and n.title ~= n.name and (" — " .. n.title) or ""
		local alias = #n.aliases > 0 and (" (" .. table.concat(n.aliases, ", ") .. ")") or ""
		items[#items + 1] = {
			text = vim.trim(v:rel(n.path):gsub("%.md$", "") .. title .. alias .. "  " .. table.concat(tags, " ")),
			path = n.path,
		}
	end
	return items
end

function M.find(category)
	local v = vault()
	if not v then
		return
	end
	local notes = v:list()
	if category and category ~= "" then
		notes = vim.tbl_filter(function(n)
			return vim.startswith(n.rel, category .. "/")
		end, notes)
	end
	table.sort(notes, function(a, b)
		return (a.mtime or 0) > (b.mtime or 0)
	end)
	pick("Notes: " .. v.name, note_items(v, notes), { cwd = v.path })
end

function M.grep()
	local v = vault()
	if not v then
		return
	end
	local ok, epick = pcall(require, "epick")
	if ok and epick.config() then
		return epick.open("grep", { cwd = v.path })
	end
	vim.ui.input({ prompt = "Grep notes: " }, function(q)
		if not q or q == "" then
			return
		end
		local items = {}
		for _, n in ipairs(v:list()) do
			for i, l in ipairs(n.lines) do
				if l:lower():find(q:lower(), 1, true) then
					items[#items + 1] = { filename = n.path, lnum = i, text = l }
				end
			end
		end
		vim.fn.setqflist({}, " ", { title = "Enote: " .. q, items = items })
		vim.cmd("copen")
	end)
end

function M.tags(tag)
	local v = vault()
	if not v then
		return
	end
	local all = v:tags()
	local function show(name)
		local items = {}
		for t, uses in pairs(all) do
			if t == name or vim.startswith(t, name .. "/") then
				for _, u in ipairs(uses) do
					local n = v:get(u.path)
					items[#items + 1] = {
						text = v:rel(u.path):gsub("%.md$", "") .. ":" .. u.lnum .. "  " .. vim.trim(n.lines[u.lnum]),
						path = u.path,
						lnum = u.lnum,
						col = u.col,
					}
				end
			end
		end
		table.sort(items, function(a, b)
			return a.text < b.text
		end)
		pick("#" .. name, items, { cwd = v.path })
	end
	if tag and tag ~= "" then
		return show((tag:gsub("^#", "")))
	end
	local items = {}
	for t, uses in pairs(all) do
		items[#items + 1] = { text = ("#%s  (%d)"):format(t, #uses), value = t, n = #uses }
	end
	table.sort(items, function(a, b)
		if a.n == b.n then
			return a.value < b.value
		end
		return a.n > b.n
	end)
	pick("Tags", items, {
		confirm = function(t)
			vim.schedule(function()
				show(t)
			end)
		end,
		no_preview = true,
	})
end

function M.categories()
	local v = vault()
	if not v then
		return
	end
	local counts = v:categories()
	local names = vim.tbl_keys(counts)
	table.sort(names)
	local items = {}
	for _, c in ipairs(names) do
		items[#items + 1] = { text = ("%s  (%d)"):format(c == "" and "/" or c .. "/", counts[c]), value = c }
	end
	pick("Categories", items, {
		no_preview = true,
		confirm = function(c)
			vim.schedule(function()
				M.find(c)
			end)
		end,
	})
end

--- Open checkboxes of the vault (or one category) in the quickfix list, due dates first.
function M.tasks(category)
	local v = vault()
	if not v then
		return
	end
	local items, today = {}, os.date("%Y-%m-%d")
	for _, n in ipairs(v:list()) do
		if not category or category == "" or vim.startswith(n.rel, category .. "/") then
			for _, t in ipairs(n.tasks) do
				if t.state == " " or t.state == "-" then
					local late = t.due and (t.due < today and "OVERDUE " or t.due == today and "TODAY ") or ""
					items[#items + 1] = {
						filename = n.path,
						lnum = t.lnum,
						text = late .. t.text,
						due = t.due or "9999",
						module = n.rel:gsub("%.md$", ""),
					}
				end
			end
		end
	end
	if #items == 0 then
		return M.notify("no open tasks")
	end
	table.sort(items, function(a, b)
		if a.due ~= b.due then
			return a.due < b.due
		end
		if a.filename ~= b.filename then
			return a.filename < b.filename
		end
		return a.lnum < b.lnum
	end)
	vim.fn.setqflist({}, " ", { title = ("Enote: %d open task(s)"):format(#items), items = items })
	vim.cmd("botright copen")
end

local function to_quickfix(title, v, list)
	if #list == 0 then
		return M.notify(title .. ": none")
	end
	local items = {}
	for _, x in ipairs(list) do
		items[#items + 1] =
			{ filename = x.path, lnum = x.lnum or 1, col = (x.col or 0) + 1, text = x.text or v:rel(x.path) }
	end
	vim.fn.setqflist({}, " ", { title = "Enote: " .. title, items = items })
	vim.cmd("botright copen")
end

function M.orphans()
	local v = vault()
	if v then
		v:refresh(true)
		to_quickfix("orphans", v, v:orphans())
	end
end
function M.broken()
	local v = vault()
	if v then
		v:refresh(true)
		to_quickfix("broken links", v, v:broken())
	end
end
function M.random()
	local v = vault()
	if not v then
		return
	end
	local notes = v:list()
	if #notes > 0 then
		open(notes[math.random(#notes)].path)
	end
end

--- Open the link graph in the browser. `:Enote graph 2` keeps to two links around this note.
function M.graph(depth)
	local v = vault()
	if not v then
		return
	end
	local extra = require("enote.extra")
	local center
	if depth then
		local mine, path = here()
		if mine ~= v or not v.notes[path] then
			return warn("open a note to graph its surroundings")
		end
		center = path
	end
	local graph = extra.graph(v, center, tonumber(depth))
	local dir = vim.fn.stdpath("cache") .. "/enote"
	vim.fn.mkdir(dir, "p")
	local file = ("%s/graph-%s.html"):format(dir, v.name:gsub("[^%w%-_]", "_"))
	vim.fn.writefile(vim.split(extra.html(graph), "\n"), file)
	local _, err = vim.ui.open(file)
	M.notify(err and ("graph written to " .. file) or ("graph: %d notes, %d links"):format(#graph.nodes, #graph.links))
	return file
end

--- Save the image on the clipboard into the vault and embed it at the cursor.
function M.paste(name)
	local v, path = this_note()
	if not v then
		return
	end
	local base = edit.clean(name or (fs.basename(path):gsub("%.md$", "") .. "-" .. os.date("%Y%m%d%H%M%S")))
	local folder = edit.clean(v.opts.attachments)
	if not base or not folder then
		return warn("invalid image name or attachments folder")
	end
	local file, why = require("enote.extra").save_image(v.path .. "/" .. folder, fs.basename(base))
	if not file then
		return warn(why)
	end
	v:refresh(true)
	api.nvim_put({ "![[" .. fs.basename(file) .. "]]" }, "c", true, true)
	M.redraw()
	return file
end

-- creating -------------------------------------------------------------------
--- "ideas/Title" creates directly; a bare title asks for the category first.
function M.new(title)
	local v = vault()
	if not v then
		return
	end
	local function in_category(name)
		if name:find("/") then
			return create_and_open(v, name)
		end
		local cats = vim.tbl_keys(v:categories())
		table.sort(cats)
		local _, path = here()
		local mine = v:rel(path) and v:category(path)
		if mine then
			cats = vim.tbl_filter(function(c)
				return c ~= mine
			end, cats)
			table.insert(cats, 1, mine)
		end
		cats[#cats + 1] = false
		vim.ui.select(cats, {
			prompt = "Category",
			format_item = function(c)
				return c == false and "+ new category…" or c == "" and "/ (vault root)" or c .. "/"
			end,
		}, function(c)
			if c == nil then
				return
			end
			if c ~= false then
				return create_and_open(v, c .. "/" .. name)
			end
			vim.schedule(function()
				vim.ui.input({ prompt = "New category: " }, function(new)
					if new and new ~= "" then
						create_and_open(v, new .. "/" .. name)
					end
				end)
			end)
		end)
	end
	if title and title ~= "" then
		return in_category(title)
	end
	vim.ui.input({ prompt = "Note title: " }, function(name)
		if name and vim.trim(name) ~= "" then
			vim.schedule(function()
				in_category(vim.trim(name))
			end)
		end
	end)
end

local function daily_note(v, when)
	local name = os.date(v.opts.daily_format, when)
	local tpl = edit.template(v, "", "daily") or vim.split(v.opts.daily_template, "\n")
	return edit.create(v, v.opts.daily .. "/" .. name, { lines = tpl, title = name, when = when })
end

--- when: nil/'today', 'yesterday', 'tomorrow', '+3', '-7' or 'YYYY-MM-DD'.
function M.daily(when)
	local v = vault()
	if not v then
		return
	end
	local offsets = { [""] = 0, today = 0, yesterday = -1, tomorrow = 1 }
	local offset = offsets[when or ""] or (when or ""):match("^[+-]%d+$")
	local time
	if offset then
		time = edit.day(tonumber(offset))
	else
		local y, m, d = when:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
		if not y then
			return warn("use today, yesterday, tomorrow, +N, -N or YYYY-MM-DD")
		end
		time = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
	end
	local path, created, cursor = daily_note(v, time)
	if not path then
		return
	end
	open(path)
	if created and cursor then
		pcall(api.nvim_win_set_cursor, 0, cursor)
	end
end

--- Append a line to the inbox (or today's note) without leaving what you are doing.
function M.capture(text)
	local v = vault()
	if not v then
		return
	end
	local function add(line)
		if not line or vim.trim(line) == "" then
			return
		end
		local path
		if v.opts.inbox then
			local rel = edit.clean(v.opts.inbox)
			path = rel and edit.create(v, rel, { lines = { "# Inbox", "" } })
		else
			path = daily_note(v, os.time())
		end
		if not path then
			return warn("could not create the capture note")
		end
		local entry = ("- %s %s"):format(os.date("%Y-%m-%d %H:%M"), (vim.trim(line):gsub("[\r\n]+", " ")))
		local buf = vim.fn.bufadd(path)
		vim.fn.bufload(buf)
		local dirty = vim.bo[buf].modified
		local n = api.nvim_buf_line_count(buf)
		local last = api.nvim_buf_get_lines(buf, n - 1, n, false)[1]
		api.nvim_buf_set_lines(buf, last == "" and n - 1 or n, -1, false, { entry })
		if not dirty then
			api.nvim_buf_call(buf, function()
				vim.cmd("silent write")
			end)
		end
		v:refresh(true)
		M.notify("captured to " .. v:rel(path))
	end
	if text and text ~= "" then
		return add(text)
	end
	vim.ui.input({ prompt = "Capture: " }, add)
end

function M.template(name)
	local v, path = this_note()
	if not v then
		return
	end
	local function insert(t)
		local lines = edit.template(v, v:category(path), t)
		if not lines then
			return warn("no template named " .. t)
		end
		local out = edit.expand(lines, { title = fs.basename(path):gsub("%.md$", ""), category = v:category(path) })
		local row = api.nvim_win_get_cursor(0)[1]
		local empty = api.nvim_get_current_line() == ""
		api.nvim_buf_set_lines(0, empty and row - 1 or row, row, false, out)
	end
	if name and name ~= "" then
		return insert(name)
	end
	local names = {}
	for file, kind in fs.dir(v.path .. "/" .. v.opts.templates, { depth = 5 }) do
		if kind == "file" and file:match("%.md$") then
			names[#names + 1] = (file:gsub("%.md$", ""))
		end
	end
	if #names == 0 then
		return warn("put .md files in " .. v.opts.templates .. "/ to use templates")
	end
	table.sort(names)
	vim.ui.select(names, { prompt = "Template" }, function(n)
		if n then
			insert(n)
		end
	end)
end

--- Move the selected lines into a new note and leave a link behind.
function M.extract(line1, line2, name)
	local v, path = this_note()
	if not v then
		return
	end
	local buf = api.nvim_get_current_buf()
	if not line1 then
		line1, line2 = vim.fn.line("v"), vim.fn.line(".")
		if line1 > line2 then
			line1, line2 = line2, line1
		end
		api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
	end
	local lines = api.nvim_buf_get_lines(buf, line1 - 1, line2, false)
	local tick = api.nvim_buf_get_changedtick(buf)
	local function run(title)
		local rel = edit.clean(title)
		if not rel then
			return
		end
		if not rel:find("/") and v:category(path) ~= "" then
			rel = v:category(path) .. "/" .. rel
		end
		if uv.fs_stat(v.path .. "/" .. rel .. ".md") then
			return warn("already exists: " .. rel)
		end
		if api.nvim_buf_get_changedtick(buf) ~= tick then
			return warn("the note changed, extract again")
		end
		local body = { "# " .. fs.basename(rel), "" }
		vim.list_extend(body, lines)
		-- the text is copied as it is: templates are not expanded in it
		local new = v.path .. "/" .. rel .. ".md"
		vim.fn.mkdir(fs.dirname(new), "p")
		if vim.fn.writefile(body, new) ~= 0 then
			return warn("could not write " .. rel)
		end
		v:refresh(true)
		api.nvim_buf_set_lines(buf, line1 - 1, line2, false, { "[[" .. v:link_name(new) .. "]]" })
		M.notify("extracted to " .. rel)
	end
	if name and name ~= "" then
		return run(name)
	end
	vim.ui.input({ prompt = "Extract to note: " }, function(t)
		if t and t ~= "" then
			run(t)
		end
	end)
end

-- changing -------------------------------------------------------------------
local function move_to(v, path, to)
	local ok, msg = edit.move(v, path, to)
	M.notify(msg, not ok and vim.log.levels.ERROR or nil)
	M.redraw()
end

function M.rename(name)
	local v, path = this_note()
	if not v then
		return
	end
	local function run(new)
		local rel = new and edit.clean(new)
		if not rel then
			return
		end
		move_to(v, path, (rel:find("/") and v.path or fs.dirname(path)) .. "/" .. rel .. ".md")
	end
	if name and name ~= "" then
		return run(name)
	end
	vim.ui.input({ prompt = "Rename note: ", default = fs.basename(path):gsub("%.md$", "") }, run)
end

--- Move the current note to another category.
function M.move(category)
	local v, path = this_note()
	if not v then
		return
	end
	local function run(c)
		c = c == "" and "" or edit.clean(c)
		if not c then
			return warn("invalid category")
		end
		move_to(v, path, v.path .. (c == "" and "" or "/" .. c) .. "/" .. fs.basename(path))
	end
	if category then
		return run(category == "/" and "" or category)
	end
	local cats = vim.tbl_keys(v:categories())
	table.sort(cats)
	cats[#cats + 1] = false
	vim.ui.select(cats, {
		prompt = "Move to",
		format_item = function(c)
			return c == false and "+ new category…" or c == "" and "/ (vault root)" or c .. "/"
		end,
	}, function(c)
		if c == false then
			vim.schedule(function()
				vim.ui.input({ prompt = "New category: " }, function(n)
					if n and n ~= "" then
						run(n)
					end
				end)
			end)
		elseif c then
			run(c)
		end
	end)
end

-- navigating -----------------------------------------------------------------
--- Follow the link or tag under the cursor. A missing note is created. Returns true if handled.
function M.follow()
	local v, path = here()
	if not v then
		return false
	end
	local note = index.parse(api.nvim_buf_get_lines(0, 0, -1, false))
	local row, col = unpack(api.nvim_win_get_cursor(0))
	local link = lsp.link_at(note, row, col)
	if not link then
		local tag = lsp.tag_at(note, row, col)
		if tag then
			M.tags(tag.tag)
			return true
		end
		return false
	end
	local dest = v:resolve(link, path)
	if not dest then
		v:refresh(true)
		dest = v:resolve(link, path)
	end
	if not dest then
		local target = link.target
		if link.kind == "md" then
			local full = norm(fs.dirname(path) .. "/" .. target)
			target = v:rel(full)
			if not target then
				return false
			end
		elseif not target:find("/") and v:category(path) ~= "" then
			target = v:category(path) .. "/" .. target
		end
		local ext = target:match("%.(%w+)$")
		if ext and ext:lower() ~= "md" and #ext <= 4 then
			warn("missing file: " .. target)
			return true
		end
		create_and_open(v, target)
		return true
	end
	if not index.is_note(dest) then
		local _, err = vim.ui.open(dest)
		if err then
			warn(err)
		end
		return true
	end
	local target = dest == path and note or v:get(dest)
	open(dest, lsp.anchor_line(target, link.anchor))
	return true
end

function M.jump(step)
	local note = index.parse(api.nvim_buf_get_lines(0, 0, -1, false))
	local row, col = unpack(api.nvim_win_get_cursor(0))
	local found
	for _, l in ipairs(note.links) do
		if step > 0 and (l.lnum > row or l.lnum == row and l.col > col) then
			found = l
			break
		end
		if step < 0 and (l.lnum < row or l.lnum == row and l.col < col) then
			found = l
		end
	end
	if found then
		api.nvim_win_set_cursor(0, { found.lnum, found.col })
	end
end

function M.backlinks()
	local v, path = this_note()
	if not v then
		return
	end
	v:refresh(true)
	ui.toggle_side(v, path, v.opts.sidebar_width)
end

function M.switch(name)
	local function use(v)
		current = v
		M.find()
	end
	if name and name ~= "" then
		for _, v in ipairs(vaults) do
			if v.name == name then
				return use(v)
			end
		end
		return warn("no vault named " .. name)
	end
	if #vaults < 2 then
		return use(vault())
	end
	vim.ui.select(vaults, {
		prompt = "Vault",
		format_item = function(v)
			return v.name .. "  " .. vim.fn.fnamemodify(v.path, ":~")
		end,
	}, function(v)
		if v then
			vim.schedule(function()
				-- leave the other vault's buffer behind, or it would win over the choice
				if here() and here() ~= v then
					vim.cmd("enew")
				end
				use(v)
			end)
		end
	end)
end

-- buffers --------------------------------------------------------------------
function M.redraw()
	for _, buf in ipairs(api.nvim_list_bufs()) do
		local v = vim.b[buf].enote and M.vault_of(api.nvim_buf_get_name(buf))
		if v and api.nvim_buf_is_loaded(buf) then
			ui.render(v, buf, v.opts)
		end
	end
	if ui.is_side_open() and ui.side.vault then
		local path = uv.fs_stat(ui.side.path) and ui.side.path or norm(api.nvim_buf_get_name(0))
		ui.fill(M.vault_of(path) or ui.side.vault, path)
	end
end

local function attach(buf)
	if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" or vim.bo[buf].filetype ~= "markdown" then
		return
	end
	local path = norm(api.nvim_buf_get_name(buf))
	local v = M.vault_of(path)
	if not v then
		return
	end
	current = v
	vim.lsp.start({ name = "enote", cmd = lsp.server(v), root_dir = v.path }, {
		bufnr = buf,
		reuse_client = function(c)
			return c.name == "enote" and c.root_dir == v.path
		end,
	})
	vim.b[buf].enote = v.name

	local k = cfg.keys
	local function map(mode, lhs, rhs, desc)
		U.map(mode, lhs, rhs, { buffer = buf, desc = "Enote: " .. desc })
	end
	map("n", k.follow, function()
		if M.follow() then
			return
		end
		local line = api.nvim_get_current_line()
		local emd = package.loaded.emd
		if emd and line:match("^%s*[-*+]%s+%[[ xX%-]%]") and not line:find("](", 1, true) then
			return emd.toggle_checkbox()
		end
		if not (emd and emd.follow()) then
			vim.cmd("normal! j")
		end
	end, "follow link / toggle task")
	map("n", "gf", function()
		if not M.follow() then
			pcall(vim.cmd, "normal! gf")
		end
	end, "follow link")
	map("n", k.next_link, function()
		M.jump(1)
	end, "next link")
	map("n", k.prev_link, function()
		M.jump(-1)
	end, "previous link")
	map("n", k.backlinks, M.backlinks, "backlinks sidebar")
	map("n", k.rename, function()
		M.rename()
	end, "rename note")
	map("n", k.move, function()
		M.move()
	end, "move to category")
	map("n", k.paste, function()
		M.paste()
	end, "paste image")
	map("n", k.template, function()
		M.template()
	end, "insert template")
	map("x", k.extract, function()
		M.extract()
	end, "extract to note")

	local function draw()
		if not api.nvim_buf_is_valid(buf) then
			return
		end
		local win = vim.fn.bufwinid(buf)
		if cfg.conceal and win ~= -1 and not vim.b[buf].emd_off and vim.wo[win].conceallevel == 0 then
			vim.wo[win][0].conceallevel = 2
		end
		ui.render(v, buf, v.opts)
	end
	local group = api.nvim_create_augroup("enote_buf_" .. buf, { clear = true })
	api.nvim_create_autocmd(
		{ "TextChanged", "InsertLeave", "BufWinEnter" },
		{ group = group, buf = buf, callback = draw }
	)
	api.nvim_create_autocmd("BufWritePost", {
		group = group,
		buf = buf,
		callback = function()
			v:refresh(true)
			M.redraw()
		end,
	})
	api.nvim_create_autocmd("BufEnter", {
		group = group,
		buf = buf,
		callback = function()
			current = v
			if ui.is_side_open() then
				vim.schedule(function()
					if api.nvim_get_current_buf() == buf then
						ui.fill(v, path)
					end
				end)
			end
		end,
	})
	vim.schedule(draw)
end

local commands = {
	find = M.find,
	grep = M.grep,
	new = M.new,
	daily = M.daily,
	today = function()
		M.daily()
	end,
	yesterday = function()
		M.daily("yesterday")
	end,
	tomorrow = function()
		M.daily("tomorrow")
	end,
	capture = M.capture,
	tags = M.tags,
	categories = M.categories,
	tasks = M.tasks,
	backlinks = M.backlinks,
	rename = M.rename,
	move = M.move,
	template = M.template,
	orphans = M.orphans,
	broken = M.broken,
	random = M.random,
	switch = M.switch,
	graph = M.graph,
	paste = M.paste,
}

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	vaults, current = {}, nil
	for _, spec in ipairs(cfg.vaults) do
		spec = type(spec) == "string" and { path = spec } or spec
		if type(spec) ~= "table" or type(spec.path) ~= "string" then
			warn("each vault needs a path")
		else
			local own = vim.tbl_extend("force", cfg, spec)
			own.vaults, own.keys = nil, nil
			local path = real((fs.normalize(vim.fn.fnamemodify(fs.normalize(spec.path), ":p")):gsub("(.)/$", "%1")))
			own.path = path
			own.name = spec.name or fs.basename(path)
			vaults[#vaults + 1] = index.vault(own)
		end
	end
	M.vaults = vaults
	U.links({ EnoteLink = "Underlined", EnoteBroken = "DiagnosticWarn", EnoteTag = "Label" })

	api.nvim_create_user_command("Enote", function(a)
		local name, rest = a.args:match("^(%S*)%s*(.-)%s*$")
		if name == "" then
			return M.find()
		end
		if name == "extract" then
			return M.extract(a.line1, a.line2, rest)
		end
		local f = commands[name]
		if not f then
			return warn("unknown command: " .. name)
		end
		if rest == "" then
			f()
		else
			f(rest)
		end
	end, {
		nargs = "*",
		range = true,
		complete = function(lead, line)
			if line:match("^%A*Enote%s+%S*$") then
				local names = vim.list_extend(vim.tbl_keys(commands), { "extract" })
				table.sort(names)
				return vim.tbl_filter(function(n)
					return vim.startswith(n, lead)
				end, names)
			end
			local v = vaults[1] and (here() or current or vaults[1])
			if not v then
				return {}
			end
			local list = {}
			if line:match("Enote%s+tags%s") then
				list = vim.tbl_keys(v:tags())
			elseif line:match("Enote%s+switch%s") then
				list = vim.tbl_map(function(x)
					return x.name
				end, vaults)
			else
				list = vim.tbl_filter(function(c)
					return c ~= ""
				end, vim.tbl_keys(v:categories()))
			end
			table.sort(list)
			return vim.tbl_filter(function(n)
				return vim.startswith(n, lead)
			end, list)
		end,
	})

	local group = api.nvim_create_augroup("enote", { clear = true })
	if #vaults == 0 then
		return
	end
	local k = cfg.keys
	for _, m in ipairs({
		{ k.find, M.find, "find note" },
		{ k.grep, M.grep, "grep notes" },
		{ k.new, M.new, "new note" },
		{
			k.today,
			function()
				M.daily()
			end,
			"today",
		},
		{ k.capture, M.capture, "quick capture" },
		{ k.switch, M.switch, "switch vault" },
		{ k.tags, M.tags, "tags" },
		{ k.tasks, M.tasks, "open tasks" },
		{ k.categories, M.categories, "categories" },
		{ k.graph, M.graph, "graph" },
	}) do
		U.map("n", m[1], function()
			m[2]()
		end, { desc = "Enote: " .. m[3] })
	end
	-- deferred so that Emd has set its buffer mappings first and ours win
	api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = "markdown",
		callback = function(ev)
			vim.schedule(function()
				attach(ev.buf)
			end)
		end,
	})
	api.nvim_create_autocmd("BufFilePost", {
		group = group,
		callback = function(ev)
			vim.schedule(function()
				attach(ev.buf)
			end)
		end,
	})
	for _, buf in ipairs(api.nvim_list_bufs()) do
		if api.nvim_buf_is_loaded(buf) then
			attach(buf)
		end
	end
end

return M
