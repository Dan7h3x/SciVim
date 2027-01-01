-- Eformat: external formatters (on save or on demand) and linters as diagnostics.
local U = require("epack.util")
local api, uv, fs = vim.api, vim.uv, vim.fs
local M = {}

local prettier = { cmd = { "prettier", "--stdin-filepath", "$FILE" } }
M.formatters = {
	stylua = { cmd = { "stylua", "--search-parent-directories", "--stdin-filepath", "$FILE", "-" } },
	ruff_format = { cmd = { "ruff", "format", "--stdin-filename", "$FILE", "-" } },
	ruff_imports = { cmd = { "ruff", "check", "--select", "I", "--fix", "--quiet", "--stdin-filename", "$FILE", "-" } },
	black = { cmd = { "black", "--quiet", "--stdin-filename", "$FILE", "-" } },
	prettier = prettier,
	gofmt = { cmd = { "gofmt" } },
	goimports = { cmd = { "goimports" } },
	rustfmt = { cmd = { "rustfmt", "--emit=stdout", "--edition", "2021", "--quiet" } },
	clang_format = { cmd = { "clang-format", "--assume-filename=$FILE" } },
	shfmt = { cmd = { "shfmt", "-filename", "$FILE" } },
	taplo = { cmd = { "taplo", "format", "-" } },
}

local severity = { error = 1, fatal = 1, warning = 2, info = 3, style = 4, note = 3 }
M.linters = {
	ruff = {
		cmd = { "ruff", "check", "--output-format", "json", "--quiet", "--stdin-filename", "$FILE", "-" },
		parse = function(out)
			return vim.tbl_map(function(d)
				return {
					lnum = d.location.row - 1,
					col = d.location.column - 1,
					end_lnum = d.end_location.row - 1,
					end_col = d.end_location.column - 1,
					message = d.message,
					code = d.code,
					severity = 2,
				}
			end, vim.json.decode(out))
		end,
	},
	shellcheck = {
		cmd = { "shellcheck", "--format=json1", "-" },
		parse = function(out)
			return vim.tbl_map(function(d)
				return {
					lnum = d.line - 1,
					col = d.column - 1,
					end_lnum = d.endLine - 1,
					end_col = d.endColumn - 1,
					message = d.message,
					code = "SC" .. d.code,
					severity = severity[d.level] or 2,
				}
			end, vim.json.decode(out).comments)
		end,
	},
	eslint = {
		cmd = { "eslint", "--format", "json", "--stdin", "--stdin-filename", "$FILE" },
		parse = function(out)
			local first = vim.json.decode(out, { luanil = { object = true } })[1]
			return vim.tbl_map(function(d)
				return {
					lnum = math.max((d.line or 1) - 1, 0),
					col = math.max((d.column or 1) - 1, 0),
					message = d.message,
					code = d.ruleId,
					severity = d.severity == 2 and 1 or 2,
				}
			end, first and first.messages or {})
		end,
	},
	luacheck = {
		cmd = { "luacheck", "--formatter", "plain", "--codes", "--ranges", "--filename", "$FILE", "-" },
		parse = function(out)
			local list = {}
			for l, c, e, code, msg in out:gmatch(":(%d+):(%d+)%-(%d+): %((%u%d+)%) ([^\n]*)") do
				list[#list + 1] = {
					lnum = l - 1,
					col = c - 1,
					end_col = tonumber(e),
					message = msg,
					code = code,
					severity = code:sub(1, 1) == "E" and 1 or 2,
				}
			end
			return list
		end,
	},
}

local web = { "prettier" }
local defaults = {
	format_on_save = true, -- true, false, or a list of filetypes
	lsp_fallback = true, -- use the language server when no formatter is available
	timeout = 3000,
	changed_only = false, -- in git files, format only what differs from the index
	local_bin = false, -- true: prefer ./node_modules/.bin (runs programs from the project)
	by_ft = {
		lua = { "stylua" },
		python = { "ruff_format" },
		go = { "gofmt" },
		rust = { "rustfmt" },
		c = { "clang_format" },
		cpp = { "clang_format" },
		sh = { "shfmt" },
		bash = { "shfmt" },
		toml = { "taplo" },
		javascript = web,
		javascriptreact = web,
		typescript = web,
		typescriptreact = web,
		json = web,
		jsonc = web,
		html = web,
		css = web,
		scss = web,
		yaml = web,
		markdown = web,
	},
	lint = true,
	linters_by_ft = {
		python = { "ruff" },
		sh = { "shellcheck" },
		bash = { "shellcheck" },
		lua = { "luacheck" },
		javascript = { "eslint" },
		typescript = { "eslint" },
	},
	formatters = {},
	linters = {}, -- add or override definitions by name
	keys = { format = "<leader>cf", toggle = "<leader>cF", lint = "<leader>cl" },
}
local cfg
local enabled = true

local function notify(msg, level)
	U.notify(msg, level, "Eformat")
end

local function filename(buf)
	local name = api.nvim_buf_get_name(buf)
	if name == "" then
		name = fs.joinpath(U.cwd(), "unnamed." .. vim.bo[buf].filetype)
	end
	return name
end

--- Resolved argv and working directory, or nil when the program is missing.
local function command(def, buf)
	local file = filename(buf)
	local argv = vim.tbl_map(function(a)
		return (a:gsub("%$FILE", function()
			return file
		end))
	end, def.cmd)
	local dir = fs.dirname(file)
	if not uv.fs_stat(dir) then
		dir = U.cwd()
	end
	if cfg.local_bin then
		local root = fs.root(dir, "node_modules")
		local bin = root and fs.joinpath(root, "node_modules", ".bin", argv[1])
		if bin and uv.fs_stat(bin) then
			argv[1] = bin
		end
	end
	if vim.fn.executable(argv[1]) == 0 then
		return
	end
	return argv, dir
end

--- Replace only the changed hunks so marks, folds and the cursor stay put.
local function apply(buf, old, new, ranges)
	local hunks = vim.text.diff(
		table.concat(old, "\n") .. "\n",
		table.concat(new, "\n") .. "\n",
		{ result_type = "indices", algorithm = "histogram" }
	)
	for i = #hunks, 1, -1 do
		local as, ac, bs, bc = unpack(hunks[i])
		local first = ac == 0 and as or as - 1
		local wanted = not ranges
		for _, r in ipairs(ranges or {}) do
			if first < r[2] and first + math.max(ac, 1) > r[1] then
				wanted = true
			end
		end
		if wanted then
			api.nvim_buf_set_lines(buf, first, first + ac, false, bc > 0 and vim.list_slice(new, bs, bs + bc - 1) or {})
		end
	end
end

--- 0-based [first, last) line ranges that differ from the git index, or nil when git cannot tell.
local function changed_ranges(buf, lines)
	local file = filename(buf)
	local ok, base = U.run({ "git", "show", ":./" .. fs.basename(file) }, { cwd = fs.dirname(file) })
	if not ok then
		return
	end
	local ranges = {}
	for _, h in
		ipairs(
			vim.text.diff(
				(base:gsub("\r\n", "\n")),
				table.concat(lines, "\n") .. "\n",
				{ result_type = "indices", algorithm = "histogram" }
			)
		)
	do
		if h[4] > 0 then
			ranges[#ranges + 1] = { h[3] - 1, h[3] - 1 + h[4] }
		end
	end
	return ranges
end

local function available(buf)
	local out = {}
	for _, name in ipairs(cfg.by_ft[vim.bo[buf].filetype] or {}) do
		local def = M.formatters[name]
		if def and command(def, buf) then
			out[#out + 1] = name
		end
	end
	return out
end

--- Format a buffer. Returns false when a formatter failed (the buffer is then untouched).
function M.format(buf, opts)
	buf = (buf and buf ~= 0) and buf or api.nvim_get_current_buf()
	if not vim.bo[buf].modifiable or vim.bo[buf].buftype ~= "" then
		return false
	end
	local names = available(buf)
	local changed = cfg.changed_only
	if opts and opts.changed ~= nil then
		changed = opts.changed
	end
	local ranges = changed and changed_ranges(buf, api.nvim_buf_get_lines(buf, 0, -1, false)) or nil
	if ranges and #ranges == 0 then
		return true
	end
	if #names == 0 then
		if
			not ranges
			and cfg.lsp_fallback
			and #vim.lsp.get_clients({ bufnr = buf, method = "textDocument/formatting" }) > 0
		then
			vim.lsp.buf.format({ bufnr = buf, timeout_ms = cfg.timeout })
			return true
		end
		return false
	end
	local old = api.nvim_buf_get_lines(buf, 0, -1, false)
	local text = table.concat(old, "\n") .. "\n"
	for _, name in ipairs(names) do
		local argv, dir = command(M.formatters[name], buf)
		local ok, out, err = U.run(argv, { cwd = dir, stdin = text, timeout = cfg.timeout })
		if not ok then
			notify(name .. ": " .. vim.split(vim.trim(err ~= "" and err or "failed or timed out"), "\n")[1], 4)
			return false
		end
		-- an empty result for non-empty input means the tool did not write to stdout
		if out == "" and vim.trim(text) ~= "" then
			notify(name .. " returned nothing; buffer left unchanged", 3)
			return false
		end
		text = out:gsub("\r\n", "\n")
	end
	local new = vim.split((text:gsub("\n$", "")), "\n", { plain = true })
	apply(buf, old, new, ranges)
	return true
end

local namespaces, running = {}, {}

function M.lint(buf)
	buf = (buf and buf ~= 0) and buf or api.nvim_get_current_buf()
	if not api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
		return
	end
	for _, name in ipairs(cfg.linters_by_ft[vim.bo[buf].filetype] or {}) do
		local def = M.linters[name]
		local argv, dir
		if def then
			argv, dir = command(def, buf)
		end
		-- the same tool may already be running as a language server
		if argv and #vim.lsp.get_clients({ bufnr = buf, name = name }) == 0 then
			namespaces[name] = namespaces[name] or api.nvim_create_namespace("eformat_" .. name)
			local key = buf .. name
			running[key] = (running[key] or 0) + 1
			local ticket, tick = running[key], api.nvim_buf_get_changedtick(buf)
			local input = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n"
			vim.system(argv, { cwd = dir, stdin = input, text = true, timeout = 15000 }, function(res)
				vim.schedule(function()
					if
						ticket ~= running[key]
						or not api.nvim_buf_is_valid(buf)
						or api.nvim_buf_get_changedtick(buf) ~= tick
					then
						return
					end
					local out = res.stdout or ""
					local ok, list = pcall(def.parse, out)
					if not ok then
						if vim.trim(out) ~= "" then
							notify(name .. ": could not read its output", 3)
						end
						return
					end
					for _, d in ipairs(list) do
						d.source = name
					end
					vim.diagnostic.set(namespaces[name], buf, list)
				end)
			end)
		end
	end
end

local function wants(buf)
	if not enabled or vim.b[buf].eformat_off then
		return false
	end
	local f = cfg.format_on_save
	if type(f) == "table" then
		return vim.list_contains(f, vim.bo[buf].filetype)
	end
	return f == true
end

function M.toggle()
	enabled = not enabled
	notify("format on save " .. (enabled and "on" or "off"))
end

function M.info()
	local ft = vim.bo.filetype
	local lines = { "Filetype: " .. (ft ~= "" and ft or "-"), "Format on save: " .. (wants(0) and "on" or "off"), "" }
	local function section(title, names, defs)
		lines[#lines + 1] = title
		for _, n in ipairs(names or {}) do
			local found = defs[n] and command(defs[n], api.nvim_get_current_buf())
			lines[#lines + 1] = ("  %s %s"):format(found and "●" or "○", n .. (found and "" or " (not installed)"))
		end
		if not names then
			lines[#lines + 1] = "  none configured"
		end
	end
	section("Formatters", cfg.by_ft[ft], M.formatters)
	section("Linters", cfg.linters_by_ft[ft], M.linters)
	U.float(lines, { title = "Eformat", width = 44 })
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	-- lists replace the defaults instead of merging into them
	for _, key in ipairs({ "by_ft", "linters_by_ft" }) do
		for ft, list in pairs(opts and opts[key] or {}) do
			cfg[key][ft] = list
		end
	end
	M.formatters = vim.tbl_extend("force", M.formatters, cfg.formatters)
	M.linters = vim.tbl_extend("force", M.linters, cfg.linters)
	enabled = true
	vim.g.epack_eformat = cfg.format_on_save ~= false
	local group = api.nvim_create_augroup("eformat", { clear = true })
	api.nvim_create_autocmd("BufWritePre", {
		group = group,
		callback = function(ev)
			if wants(ev.buf) then
				M.format(ev.buf)
			end
		end,
	})
	if cfg.lint then
		api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "FileType" }, {
			group = group,
			callback = function(ev)
				vim.schedule(function()
					M.lint(ev.buf)
				end)
			end,
		})
	end
	U.map({ "n", "x" }, cfg.keys.format, function()
		M.format()
	end, { desc = "Eformat: format" })
	U.map("n", cfg.keys.toggle, M.toggle, { desc = "Eformat: toggle on save" })
	U.map("n", cfg.keys.lint, function()
		M.lint()
	end, { desc = "Eformat: lint" })
	api.nvim_create_user_command("Eformat", function(a)
		local f = ({
			toggle = M.toggle,
			info = M.info,
			lint = M.lint,
			changed = function()
				M.format(0, { changed = true })
			end,
		})[a.args];
		(f or M.format)()
	end, {
		nargs = "?",
		complete = function()
			return { "toggle", "info", "lint", "changed" }
		end,
	})
end

return M
