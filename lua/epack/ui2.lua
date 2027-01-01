-- Neovim's experimental message and command-line UI, set up to match the rest of the pack.
local U = require("epack.util")
local api = vim.api
local M = {}

local defaults = {
	cmdheight = 0, -- the command line appears only when you use it
	target = "msg", -- ordinary messages: 'msg' (corner window) or 'cmd'
	-- message kinds (and triggers) that belong somewhere else
	targets = {
		emsg = "msg",
		echoerr = "msg",
		lua_error = "pager",
		rpc_error = "pager",
		list_cmd = "pager",
		search_cmd = "cmd",
		search_count = "cmd",
		undo = "cmd",
		wmsg = "msg",
	},
	timeout = 3500, -- how long the corner window stays
	msg_height = 0.4,
}
M.active = false

local function style(ev)
	local win = vim.fn.bufwinid(ev.buf)
	if win == -1 then
		return
	end
	if ev.match == "msg" then
		pcall(api.nvim_win_set_config, win, { border = U.border })
		vim.wo[win].winhighlight = "Normal:NormalFloat,FloatBorder:FloatBorder,Search:,CurSearch:,IncSearch:"
		vim.wo[win].linebreak = true
	elseif ev.match == "pager" then
		vim.wo[win].winhighlight = "Normal:NormalFloat"
		vim.keymap.set("n", "<Esc>", "<Cmd>wincmd c<CR>", { buffer = ev.buf, silent = true })
	end
end

--- opts: see defaults. Returns false when this Neovim has no ui2.
function M.setup(opts)
	local cfg = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
	local ok, ui2 = pcall(require, "vim._core.ui2")
	if not ok then
		U.notify("this Neovim build has no ui2", vim.log.levels.WARN, "epack")
		return false
	end
	local group = api.nvim_create_augroup("epack_ui2", { clear = true })
	api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = { "msg", "pager", "cmd", "dialog" },
		callback = function(ev)
			vim.schedule(function()
				if api.nvim_buf_is_valid(ev.buf) then
					style(ev)
				end
			end)
		end,
	})
	local function enable()
		local good, err = pcall(
			ui2.enable,
			{
				enable = true,
				msg = {
					target = cfg.target,
					targets = vim.deepcopy(cfg.targets),
					msg = { height = cfg.msg_height },
				},
			}
		)
		if not good then
			return U.notify("ui2: " .. tostring(err), vim.log.levels.WARN, "epack")
		end
		-- 0.13 moved the message timeout from ui2.enable() into 'messagesopt'
		local mopt = vim.tbl_filter(function(v)
			return not v:match("^timeout:")
		end, vim.split(vim.o.messagesopt, ","))
		mopt[#mopt + 1] = "timeout:" .. cfg.timeout
		vim.o.messagesopt = table.concat(mopt, ",")
		vim.o.cmdheight = cfg.cmdheight
		M.active = true
	end
	-- ui2 does nothing without an attached UI, so wait for one if need be
	if #api.nvim_list_uis() > 0 then
		enable()
	else
		api.nvim_create_autocmd("UIEnter", { group = group, once = true, callback = vim.schedule_wrap(enable) })
	end
	return true
end

return M
