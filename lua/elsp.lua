-- Elsp: opinionated setup on top of vim.lsp.config / vim.lsp.enable.
local U = require("epack.util")
local api = vim.api
local M = {}

local presets = require("epack.servers")
local preset_keys = { "group", "rank", "optional", "detect" }

local defaults = {
	servers = {}, -- name = {} to override/add, name = false to disable
	auto_detect = true, -- enable every preset whose executable is on $PATH
	prefer = {}, -- pick among alternatives: { python = 'ty', typescript = 'vtsls' }
	completion = true, -- builtin LSP completion with autotrigger
	inlay_hints = true,
	codelens = false,
	folding = true,
	inline_completion = true,
	linked_editing = true,
	on_type_formatting = true,
	format_on_save = false, -- true, or a list of filetypes
	progress = true,
	diagnostics = {
		severity_sort = true,
		update_in_insert = false,
		underline = true,
		virtual_text = { spacing = 2, source = "if_many" },
		float = { source = true }, -- border follows 'winborder'
		signs = {},
		jump = {
			on_jump = function(d, bufnr)
				if d then
					vim.diagnostic.open_float({ bufnr = bufnr, scope = "cursor", focus = false })
				end
			end,
		},
	},
	capabilities = {},
	on_attach = nil,
}

local cfg
M.enabled, M.missing = {}, {}
local autoformat = true

local function feature(name)
	return vim.lsp[name]
end

local function want_format(buf)
	if vim.g.epack_eformat then
		return false
	end -- Eformat handles saving
	if not autoformat or vim.b[buf].elsp_noformat then
		return false
	end
	local f = cfg.format_on_save
	if type(f) == "table" then
		return vim.tbl_contains(f, vim.bo[buf].filetype)
	end
	return f == true
end

local function keymaps(client, buf)
	local function map(method, lhs, rhs, desc, mode)
		if method and not client:supports_method(method, buf) then
			return
		end
		U.map(mode or "n", lhs, rhs, { buffer = buf, desc = "LSP: " .. desc })
	end
	local b = vim.lsp.buf
	-- Neovim already provides: K, grn, gra, grr, gri, grt, gO, <C-s>, [d, ]d, <C-w>d
	map("textDocument/definition", "gd", b.definition, "definition")
	map("textDocument/declaration", "gD", b.declaration, "declaration")
	map("textDocument/typeDefinition", "<leader>lt", b.type_definition, "type definition")
	map("textDocument/implementation", "<leader>li", b.implementation, "implementations")
	map("textDocument/references", "<leader>lr", b.references, "references")
	map("textDocument/rename", "<leader>ln", b.rename, "rename")
	map("textDocument/codeAction", "<leader>la", b.code_action, "code action", { "n", "x" })
	map("textDocument/formatting", "<leader>lf", function()
		b.format({ bufnr = buf, async = true })
	end, "format", { "n", "x" })
	map("textDocument/signatureHelp", "<leader>lk", b.signature_help, "signature help")
	map("workspace/symbol", "<leader>ls", b.workspace_symbol, "workspace symbols")
	map("textDocument/documentSymbol", "<leader>lo", b.document_symbol, "document symbols")
	map("callHierarchy/incomingCalls", "<leader>lc", b.incoming_calls, "incoming calls")
	map("callHierarchy/outgoingCalls", "<leader>lC", b.outgoing_calls, "outgoing calls")
	map("typeHierarchy/subtypes", "<leader>lh", function()
		b.typehierarchy("subtypes")
	end, "subtypes")
	map("typeHierarchy/supertypes", "<leader>lH", function()
		b.typehierarchy("supertypes")
	end, "supertypes")
	map("textDocument/codeLens", "<leader>lL", vim.lsp.codelens.run, "run code lens")
	map(nil, "<leader>ld", vim.diagnostic.open_float, "line diagnostics")
	map(nil, "<leader>lq", vim.diagnostic.setqflist, "all diagnostics")
	map(nil, "<leader>lQ", vim.diagnostic.setloclist, "buffer diagnostics")
	map(nil, "<leader>lv", function()
		local c = vim.diagnostic.config()
		vim.diagnostic.config({
			virtual_lines = not c.virtual_lines,
			virtual_text = c.virtual_lines and cfg.diagnostics.virtual_text or false,
		})
	end, "toggle virtual lines")
	map("textDocument/inlayHint", "<leader>lI", function()
		vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = buf }), { bufnr = buf })
	end, "toggle inlay hints")
	map(nil, "<leader>lF", function()
		autoformat = not autoformat
		U.notify("format on save " .. (autoformat and "on" or "off"), nil, "Elsp")
	end, "toggle format on save")
end

local function on_attach(ev)
	local client = vim.lsp.get_client_by_id(ev.data.client_id)
	if not client or client.name == "ecomp" then
		return
	end
	local buf = ev.buf
	local function has(m)
		return client:supports_method(m, buf)
	end

	keymaps(client, buf)

	if cfg.completion and not vim.g.epack_ecomp and has("textDocument/completion") then
		vim.lsp.completion.enable(true, client.id, buf, { autotrigger = true })
		U.map("i", "<C-Space>", vim.lsp.completion.get, { buffer = buf, desc = "LSP: complete" })
	end
	if cfg.inlay_hints and has("textDocument/inlayHint") then
		vim.lsp.inlay_hint.enable(true, { bufnr = buf })
	end
	if cfg.codelens and has("textDocument/codeLens") then
		vim.lsp.codelens.enable(true, { bufnr = buf })
	end

	if cfg.inline_completion and has("textDocument/inlineCompletion") and feature("inline_completion") then
		vim.lsp.inline_completion.enable(true, { bufnr = buf })
		U.map("i", "<M-CR>", function()
			if not vim.lsp.inline_completion.get() then
				return "<M-CR>"
			end
		end, { buffer = buf, expr = true, desc = "LSP: accept inline completion" })
	end
	if cfg.linked_editing and has("textDocument/linkedEditingRange") and feature("linked_editing_range") then
		vim.lsp.linked_editing_range.enable(true, { client_id = client.id })
	end
	if cfg.on_type_formatting and has("textDocument/onTypeFormatting") and feature("on_type_formatting") then
		vim.lsp.on_type_formatting.enable(true, { client_id = client.id })
	end

	if cfg.folding and has("textDocument/foldingRange") then
		for _, win in ipairs(vim.fn.win_findbuf(buf)) do
			vim.wo[win][0].foldmethod = "expr"
			vim.wo[win][0].foldexpr = "v:lua.vim.lsp.foldexpr()"
			vim.wo[win][0].foldlevel = 99
		end
	end

	if cfg.document_highlight and has("textDocument/documentHighlight") then
		local group = api.nvim_create_augroup("elsp_highlight_" .. buf, { clear = true })
		api.nvim_create_autocmd(
			{ "CursorHold", "CursorHoldI" },
			{ group = group, buf = buf, callback = vim.lsp.buf.document_highlight }
		)
		api.nvim_create_autocmd(
			{ "CursorMoved", "CursorMovedI", "BufLeave" },
			{ group = group, buf = buf, callback = vim.lsp.buf.clear_references }
		)
	end

	if cfg.on_attach then
		cfg.on_attach(client, buf)
	end
end

local function progress(ev)
	local value = ev.data.params.value
	if type(value) ~= "table" or not value.kind then
		return
	end
	local client = vim.lsp.get_client_by_id(ev.data.client_id)
	if not client then
		return
	end
	local done = value.kind == "end"
	pcall(api.nvim_echo, { { value.message or (done and "done" or value.title or "") } }, false, {
		id = ("elsp.%d.%s"):format(client.id, tostring(ev.data.params.token)),
		kind = "progress",
		source = "elsp",
		title = client.name,
		status = done and "success" or "running",
		percent = value.percentage,
	})
end

function M.info()
	local lines = {
		"# Elsp",
		"",
		"Enabled servers: " .. (next(M.enabled) and table.concat(M.enabled, ", ") or "none"),
		"Not installed:   " .. (next(M.missing) and table.concat(M.missing, ", ") or "none"),
		"",
		"## Attached here",
	}
	local clients = vim.tbl_filter(function(c)
		return c.name ~= "ecomp"
	end, vim.lsp.get_clients({ bufnr = 0 }))
	if #clients == 0 then
		lines[#lines + 1] = "- none"
	end
	for _, c in ipairs(clients) do
		lines[#lines + 1] = ("- %s (id %d)  root: %s"):format(c.name, c.id, c.root_dir or "-")
		local caps = {}
		for key, v in pairs(c.server_capabilities or {}) do
			if v then
				caps[#caps + 1] = key:gsub("Provider$", "")
			end
		end
		table.sort(caps)
		lines[#lines + 1] = "  " .. table.concat(caps, " ")
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Log: " .. vim.lsp.log.get_filename()
	U.float(lines, { title = "LSP", ft = "markdown", width = 90 })
end

--- The preset (or effective) configuration of a server, as Lua text.
function M.show(name)
	if not presets[name] and not vim.lsp.config[name] then
		return U.notify("unknown server: " .. tostring(name), 3, "Elsp")
	end
	local conf = vim.deepcopy(
		vim.tbl_contains(M.enabled, name) and vim.lsp.config[name] or presets[name] or vim.lsp.config[name]
	)
	conf.capabilities, conf.on_attach, conf.detect = nil, nil, nil
	local lines = vim.split("vim.lsp.config('" .. name .. "', " .. vim.inspect(conf) .. ")", "\n")
	local buf = U.float(lines, { title = name, width = 100, height = 30 })
	pcall(vim.treesitter.start, buf, "lua")
	return lines
end

M.presets = presets

local function status_rows()
	local rows = {}
	for _, c in ipairs(vim.lsp.get_clients()) do
		if c.name ~= "ecomp" then
			local count = { 0, 0, 0, 0 }
			local buffers = vim.tbl_keys(c.attached_buffers)
			for _, b in ipairs(buffers) do
				for _, d in ipairs(vim.diagnostic.get(b, { namespace = vim.lsp.diagnostic.get_namespace(c.id) })) do
					count[d.severity] = count[d.severity] + 1
				end
			end
			rows[#rows + 1] = {
				client = c,
				buffers = #buffers,
				errors = count[1],
				warnings = count[2],
				pending = vim.tbl_count(c.requests),
			}
		end
	end
	table.sort(rows, function(a, b)
		return a.client.name < b.client.name
	end)
	return rows
end

--- Every running server, with keys to restart or stop it.
function M.status()
	local rows = status_rows()
	local lines = { ("%-22s %4s %5s %5s %5s  %s"):format("server", "bufs", "err", "warn", "wait", "root") }
	for _, r in ipairs(rows) do
		lines[#lines + 1] = ("%-22s %4d %5d %5d %5d  %s"):format(
			r.client.name,
			r.buffers,
			r.errors,
			r.warnings,
			r.pending,
			r.client.root_dir and vim.fn.fnamemodify(r.client.root_dir, ":~") or "-"
		)
	end
	if #rows == 0 then
		lines[#lines + 1] = "no language server is running"
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "r restart   s stop   l log   q close"
	local buf, win = U.float(lines, { title = "Language servers", width = 78 })
	local function chosen()
		local r = rows[api.nvim_win_get_cursor(win)[1] - 1]
		return r and r.client
	end
	local function close()
		if api.nvim_win_is_valid(win) then
			api.nvim_win_close(win, true)
		end
	end
	local function act(restart)
		local c = chosen()
		if not c then
			return
		end
		local name, buffers = c.name, vim.tbl_keys(c.attached_buffers)
		local config = c.config
		close()
		c:stop(true)
		if not restart then
			return U.notify("stopped " .. name, nil, "Elsp")
		end
		vim.wait(2000, function()
			return c:is_stopped()
		end, 20)
		for _, b in ipairs(buffers) do
			if api.nvim_buf_is_valid(b) then
				vim.lsp.start(config, { bufnr = b })
			end
		end
		U.notify("restarted " .. name, nil, "Elsp")
	end
	U.map("n", "r", function()
		act(true)
	end, { buffer = buf, nowait = true })
	U.map("n", "s", function()
		act(false)
	end, { buffer = buf, nowait = true })
	U.map("n", "l", function()
		close()
		vim.cmd.edit(vim.fn.fnameescape(vim.lsp.log.get_filename()))
	end, { buffer = buf, nowait = true })
	if #rows > 0 then
		api.nvim_win_set_cursor(win, { 2, 0 })
	end
end

function M.setup(opts)
	cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	M.enabled, M.missing = {}, {}
	if not cfg.diagnostics.signs.text then
		cfg.diagnostics.signs.text = { U.diag(1), U.diag(2), U.diag(3), U.diag(4) }
	end
	vim.diagnostic.config(cfg.diagnostics)
	vim.lsp.config("*", {
		capabilities = vim.tbl_deep_extend("force", vim.lsp.protocol.make_client_capabilities(), {
			workspace = { fileOperations = { willRename = true, didRename = true } },
			textDocument = vim.g.epack_ecomp and { completion = { completionItem = { preselectSupport = true } } }
				or nil,
		}, cfg.capabilities),
		root_markers = { ".git" },
	})

	local explicit = {}
	for n, v in pairs(cfg.servers) do
		explicit[n] = v ~= false or nil
	end
	local names = vim.tbl_extend("force", {}, explicit)
	if cfg.auto_detect then
		for n, p in pairs(presets) do
			if not p.optional and cfg.servers[n] ~= false then
				names[n] = true
			end
		end
	end

	--- The command of a preset when its program is installed.
	local function command(name)
		local user = type(cfg.servers[name]) == "table" and cfg.servers[name] or {}
		local preset = presets[name] or {}
		local cmd = user.cmd or (preset.detect and preset.detect()) or preset.cmd or (vim.lsp.config[name] or {}).cmd
		if type(cmd) == "function" or (cmd and vim.fn.executable(cmd[1]) == 1) then
			return cmd
		end
	end

	-- alternatives for one job: keep your choice, else the best ranked one that is installed
	local commands, winners = {}, {}
	for name in pairs(names) do
		commands[name] = command(name)
	end
	for name, cmd in pairs(commands) do
		local p = presets[name]
		if cmd and p and p.group and not explicit[name] then
			local group, best = p.group, winners[p.group]
			local preferred = cfg.prefer[group]
			if name == preferred or (not best or (best ~= preferred and p.rank < presets[best].rank)) then
				winners[group] = name
			end
		end
	end
	local chosen = {} -- groups where you named a server yourself
	for n in pairs(explicit) do
		if presets[n] and presets[n].group then
			chosen[presets[n].group] = true
		end
	end

	for name in pairs(names) do
		local p = presets[name]
		local lost = p
			and p.group
			and not explicit[name]
			and (chosen[p.group] or (winners[p.group] ~= nil and winners[p.group] ~= name))
		if not lost then
			local user = type(cfg.servers[name]) == "table" and cfg.servers[name] or {}
			local conf = vim.deepcopy(p or {})
			for _, key in ipairs(preset_keys) do
				conf[key] = nil
			end
			conf = vim.tbl_deep_extend("force", conf, user)
			if commands[name] then
				conf.cmd = commands[name]
			end
			if next(conf) then
				vim.lsp.config(name, conf)
			end
			if commands[name] then
				M.enabled[#M.enabled + 1] = name
			else
				M.missing[#M.missing + 1] = name
			end
		end
	end
	table.sort(M.enabled)
	table.sort(M.missing)
	if #M.enabled > 0 then
		vim.lsp.enable(M.enabled)
	end

	if cfg.completion and not vim.g.epack_ecomp then
		vim.opt.completeopt = { "menuone", "noselect", "popup", "fuzzy" }
	end

	local group = api.nvim_create_augroup("elsp", { clear = true })
	api.nvim_create_autocmd("LspAttach", { group = group, callback = on_attach })
	api.nvim_create_autocmd("BufWritePre", {
		group = group,
		callback = function(ev)
			if
				want_format(ev.buf)
				and #vim.lsp.get_clients({ bufnr = ev.buf, method = "textDocument/formatting" }) > 0
			then
				vim.lsp.buf.format({ bufnr = ev.buf, timeout_ms = 2000 })
			end
		end,
	})
	if cfg.progress then
		api.nvim_create_autocmd("LspProgress", { group = group, callback = progress })
	end

	api.nvim_create_user_command("Elsp", function(a)
		local show = a.args:match("^settings%s+(%S+)")
		if show then
			M.show(show)
		elseif a.args == "status" then
			M.status()
		elseif a.args == "presets" then
			local names = vim.tbl_keys(presets)
			table.sort(names)
			vim.ui.select(names, {
				prompt = "Server settings",
				format_item = function(n)
					local mark = vim.tbl_contains(M.enabled, n) and "● " or "○ "
					return mark .. n .. "  (" .. table.concat(presets[n].filetypes, " ") .. ")"
				end,
			}, function(n)
				if n then
					M.show(n)
				end
			end)
		elseif a.args == "restart" then
			local clients = vim.lsp.get_clients({ bufnr = 0 })
			for _, c in ipairs(clients) do
				if vim.lsp.config[c.name] then
					vim.lsp.enable(c.name, false)
					vim.defer_fn(function()
						vim.lsp.enable(c.name)
					end, 500)
				end
			end
		elseif a.args == "log" then
			vim.cmd.tabedit(vim.fn.fnameescape(vim.lsp.log.get_filename()))
		else
			M.info()
		end
	end, {
		nargs = "*",
		complete = function(_, line)
			if line:match("settings%s") then
				local names = vim.tbl_keys(presets)
				table.sort(names)
				return names
			end
			return { "info", "status", "restart", "log", "presets", "settings" }
		end,
	})
end

return M
