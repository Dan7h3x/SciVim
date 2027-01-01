-- One entry point for the whole pack: `:Epack`.
local U = require("epack.util")
local api = vim.api
local M = {}

-- name, what it does, how to open it
M.modules = {
	{ "eopt", "options", "Eopt" },
	{ "eauto", "autocommands" },
	{ "etheme", "colorscheme", "colorscheme etheme" },
	{ "eui", "tabs, statusline, toggles", "Eui" },
	{ "epeek", "jump anywhere (s)" },
	{ "eedit", "pairs, surround, move lines" },
	{ "esnip", "snippets", "Esnip" },
	{ "ecomp", "completion", "Ecomp status" },
	{ "eqf", "quickfix", "copen" },
	{ "eformat", "format and lint", "Eformat info" },
	{ "esitter", "treesitter", "Esitter" },
	{ "eterm", "terminals", "Eterm" },
	{ "etree", "file explorer", "Etree" },
	{ "elsp", "language servers", "Elsp" },
	{ "ebug", "debugger", "Ebug" },
	{ "emd", "markdown", "Emd" },
	{ "enote", "notes and vaults", "Enote" },
	{ "egit", "git", "Egit" },
	{ "edash", "dashboard", "Edash" },
	{ "emarks", "file marks", "Emarks" },
	{ "etask", "build and test tasks", "Etask" },
	{ "epick", "pickers", "Epick" },
	{ "ekey", "keymaps", "Ekey" },
	{ "ekeys", "key and register popup" },
}

local function state(name)
	local r = require("epack").result[name]
	if r == nil then
		return "not set up"
	end
	if r == true then
		return "on"
	end
	if r == false then
		return "off"
	end
	return "failed: " .. r
end

--- Every mapping the pack created: { mode, lhs, desc }.
function M.keys()
	local names = { Popup = true }
	for _, m in ipairs(M.modules) do
		names[m[1]:sub(1, 1):upper() .. m[1]:sub(2)] = true
	end
	names.LSP = true
	local out, seen = {}, {}
	for _, mode in ipairs({ "n", "x", "i", "t", "o", "c" }) do
		for _, list in ipairs({ api.nvim_get_keymap(mode), api.nvim_buf_get_keymap(0, mode) }) do
			for _, m in ipairs(list) do
				local who = (m.desc or ""):match("^(%w+):")
				local key = mode .. m.lhs
				if who and names[who] and not seen[key] then
					seen[key] = true
					out[#out + 1] = { mode = mode, lhs = (m.lhs:gsub(" ", "<Space>")), desc = m.desc }
				end
			end
		end
	end
	table.sort(out, function(a, b)
		return a.desc < b.desc
	end)
	return out
end

local function show(title, lines, ft)
	local buf = U.float(lines, { title = title, width = 72, height = 32 })
	if ft then
		pcall(vim.treesitter.start, buf, ft)
	end
end

local function run(entry)
	if entry and entry[3] then
		vim.cmd(entry[3])
	elseif entry then
		vim.cmd("help epack")
	end
end

local actions = {
	health = function()
		vim.cmd("checkhealth epack")
	end,
	help = function()
		vim.cmd("help epack")
	end,
	keys = function()
		vim.ui.select(M.keys(), {
			prompt = "Epack keys",
			format_item = function(k)
				return ("%s  %-16s %s"):format(k.mode, k.lhs, k.desc)
			end,
		}, function() end)
	end,
	config = function()
		show(
			"Your setup()",
			vim.split("require('epack').setup(" .. vim.inspect(require("epack").options) .. ")", "\n"),
			"lua"
		)
	end,
	status = function()
		local lines = { "epack " .. require("epack").version, "" }
		for _, m in ipairs(M.modules) do
			lines[#lines + 1] = ("  %-9s %-4s %s"):format(m[1], state(m[1]), m[2])
		end
		show("Status", lines)
	end,
}

function M.open()
	vim.ui.select(M.modules, {
		prompt = "Epack",
		format_item = function(m)
			return ("%s %-9s %-32s %s"):format(
				state(m[1]) == "on" and "●" or "○",
				m[1],
				m[2],
				m[3] and (":" .. m[3]) or ""
			)
		end,
	}, run)
end

function M.command(args)
	if args == "" then
		return M.open()
	end
	local action = actions[args]
	if action then
		return action()
	end
	for _, m in ipairs(M.modules) do
		if m[1] == args then
			return run(m)
		end
	end
	U.notify("unknown: " .. args, vim.log.levels.WARN, "epack")
end

function M.complete(lead)
	local all = vim.tbl_keys(actions)
	for _, m in ipairs(M.modules) do
		all[#all + 1] = m[1]
	end
	table.sort(all)
	return vim.tbl_filter(function(n)
		return vim.startswith(n, lead)
	end, all)
end

return M
