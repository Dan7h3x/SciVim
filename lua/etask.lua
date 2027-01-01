-- Etask: find the project's build and test commands, run them, send errors to quickfix.
local U = require("epack.util")
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local cfg = {
	keys = {
		pick = "<leader>oo",
		rerun = "<leader>or",
		stop = "<leader>os",
		terminal = "<leader>ot",
		watch = "<leader>ow",
	},
	tasks = {},
} -- your own: { { name = 'deploy', cmd = { 'make', 'deploy' } } }
local last, running

local function notify(msg, level)
	U.notify(msg, level, "Etask")
end

local function read(path)
	local fd = io.open(path)
	if not fd then
		return
	end
	local text = fd:read("*a")
	fd:close()
	return text
end

local function root()
	return U.root(0, { "Makefile", "justfile", "package.json", "Cargo.toml", "go.mod", "pyproject.toml", ".git" })
end

--- Tasks found in the project files.
function M.detect(dir)
	dir = dir or root()
	local out = {}
	local function add(name, cmd)
		out[#out + 1] = { name = name, cmd = cmd, cwd = dir }
	end
	local function has(name)
		return uv.fs_stat(fs.joinpath(dir, name)) ~= nil
	end
	for _, t in ipairs(cfg.tasks) do
		add(t.name, t.cmd)
	end
	local make = read(fs.joinpath(dir, "Makefile"))
	if make then
		local seen = {}
		for name in ("\n" .. make):gmatch("\n([%w][%w_%-%.]*)%s*:[^=]") do
			if not seen[name] then
				seen[name] = true
				add("make " .. name, { "make", name })
			end
		end
	end
	local just = read(fs.joinpath(dir, "justfile"))
	if just then
		for name in ("\n" .. just):gmatch("\n([%a][%w_%-]*)[^\n:=]*:[^=]") do
			add("just " .. name, { "just", name })
		end
	end
	local package = read(fs.joinpath(dir, "package.json"))
	if package then
		local ok, data = pcall(vim.json.decode, package)
		if ok and type(data) == "table" and type(data.scripts) == "table" then
			local tool = has("pnpm-lock.yaml") and "pnpm"
				or has("yarn.lock") and "yarn"
				or (has("bun.lockb") or has("bun.lock")) and "bun"
				or "npm"
			local names = vim.tbl_keys(data.scripts)
			table.sort(names)
			for _, n in ipairs(names) do
				add(tool .. " run " .. n, { tool, "run", n })
			end
		end
	end
	if has("Cargo.toml") then
		for _, sub in ipairs({ "build", "test", "run", "clippy", "check" }) do
			add("cargo " .. sub, { "cargo", sub })
		end
	end
	if has("go.mod") then
		add("go build", { "go", "build", "./..." })
		add("go test", { "go", "test", "./..." })
		add("go vet", { "go", "vet", "./..." })
	end
	if has("pyproject.toml") or has("pytest.ini") then
		add("pytest", { "pytest", "-q" })
		add("ruff check", { "ruff", "check", "." })
	end
	local vscode = read(fs.joinpath(dir, ".vscode/tasks.json"))
	if vscode then
		local ok, data = pcall(vim.json.decode, vscode, { skip_comments = true })
		for _, t in ipairs(ok and data.tasks or {}) do
			if t.command and (t.type == "shell" or t.type == "process") then
				add(t.label or t.command, vim.list_extend({ t.command }, t.args or {}))
			end
		end
	end
	return out
end

local formats = table.concat(
	{
		"%DEtask: entering %f",
		"%E%.%#error[E%n]: %m",
		"%Z%*[ ]--> %f:%l:%c",
		"%*[ ]--> %f:%l:%c",
		"%f(%l\\,%c): %m",
		"%f:%l:%c: %m",
		"%f:%l: %m",
		'  File "%f"\\, line %l%.%#',
	},
	","
)

local function to_quickfix(task, output)
	local lines = { "Etask: entering " .. task.cwd }
	vim.list_extend(lines, vim.split((output:gsub("\27%[[%d;]*m", "")), "\n", { trimempty = true }))
	vim.fn.setqflist({}, " ", { title = task.name, lines = lines, efm = formats })
	return #vim.tbl_filter(function(i)
		return i.valid == 1
	end, vim.fn.getqflist())
end

--- Run in the background; the result goes to quickfix. done(code) is optional.
function M.run(task, done)
	if running then
		return notify("already running " .. running.name, 3)
	end
	if vim.fn.executable(task.cmd[1]) == 0 then
		return notify("not installed: " .. task.cmd[1], 4)
	end
	last = task
	local chunks, started = {}, uv.hrtime()
	local function collect(_, data)
		if data then
			chunks[#chunks + 1] = data
		end
	end
	notify("running " .. task.name .. "…")
	local ok, proc = pcall(
		vim.system,
		task.cmd,
		{ cwd = task.cwd, text = true, stdout = collect, stderr = collect },
		vim.schedule_wrap(function(res)
			running = nil
			local found = to_quickfix(task, table.concat(chunks))
			local seconds = (uv.hrtime() - started) / 1e9
			notify(
				("%s %s in %.1fs%s"):format(
					task.name,
					res.code == 0 and "passed" or ("failed (" .. res.code .. ")"),
					seconds,
					found > 0 and (", " .. found .. " location(s)") or ""
				),
				res.code == 0 and 2 or 4
			)
			if res.code ~= 0 then
				local cur = api.nvim_get_current_win()
				vim.cmd("botright copen")
				api.nvim_set_current_win(cur)
			end
			if done then
				done(res.code)
			end
		end)
	)
	if not ok then
		return notify(tostring(proc), 4)
	end
	running = { name = task.name, proc = proc }
end

--- Run in an Eterm terminal, for tasks that need input or keep running.
function M.terminal(task)
	last = task
	require("eterm").new({ cmd = task.cmd, cwd = task.cwd, name = task.name })
end

function M.pick(in_terminal)
	local list = M.detect()
	if #list == 0 then
		return notify("no tasks found in " .. vim.fn.fnamemodify(root(), ":~"))
	end
	vim.ui.select(list, {
		prompt = in_terminal and "Task (terminal)" or "Task",
		format_item = function(t)
			return t.name
		end,
	}, function(t)
		if t then
			(in_terminal and M.terminal or M.run)(t)
		end
	end)
end

function M.stop()
	if not running then
		return notify("nothing is running")
	end
	running.proc:kill(15)
end

function M.status()
	return running and running.name
end

local watching, pending

local function rerun_watched()
	if not watching then
		return
	end
	if running then
		pending = true
		return
	end
	M.run(watching, function()
		if pending then
			pending = false
			vim.schedule(rerun_watched)
		end
	end)
end

--- Rerun a task each time a file of its project is written. Call again to stop.
function M.watch(task)
	local group = api.nvim_create_augroup("etask_watch", { clear = true })
	if watching and not task then
		notify("stopped watching " .. watching.name)
		watching, pending = nil, false
		return
	end
	local function start(t)
		watching, pending, last = t, false, t
		local timer = assert(uv.new_timer())
		api.nvim_create_autocmd("BufWritePost", {
			group = group,
			callback = function(ev)
				local path = fs.normalize(api.nvim_buf_get_name(ev.buf))
				if not vim.startswith(path, fs.normalize(t.cwd) .. "/") then
					return
				end
				timer:stop()
				timer:start(200, 0, vim.schedule_wrap(rerun_watched))
			end,
		})
		notify("watching: " .. t.name)
	end
	if task or last then
		return start(task or last)
	end
	vim.ui.select(M.detect(), {
		prompt = "Watch task",
		format_item = function(t)
			return t.name
		end,
	}, function(t)
		if t then
			start(t)
		end
	end)
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(cfg), opts or {})
	U.map("n", cfg.keys.pick, function()
		M.pick()
	end, { desc = "Etask: run" })
	U.map("n", cfg.keys.terminal, function()
		M.pick(true)
	end, { desc = "Etask: run in terminal" })
	U.map("n", cfg.keys.rerun, function()
		if last then
			M.run(last)
		else
			M.pick()
		end
	end, { desc = "Etask: again" })
	U.map("n", cfg.keys.stop, M.stop, { desc = "Etask: stop" })
	U.map("n", cfg.keys.watch, function()
		M.watch()
	end, { desc = "Etask: watch" })
	api.nvim_create_user_command("Etask", function(a)
		if a.args == "watch" then
			M.watch()
		elseif a.args == "stop" then
			M.stop()
		elseif a.args == "terminal" then
			M.pick(true)
		else
			M.pick()
		end
	end, {
		nargs = "?",
		complete = function()
			return { "run", "terminal", "stop", "watch" }
		end,
	})
end

return M
