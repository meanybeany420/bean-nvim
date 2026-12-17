-- Bean, without a distribution. Each module owns one part of the editor.
require("bean.options").setup()
require("bean.packages").setup()
vim.cmd.colorscheme("bean_refined")
require("config.ghost").setup()
require("bean.ui").setup()
require("bean.completion").setup()
require("bean.treesitter").setup()
require("bean.markdown").setup()
require("bean.format").setup()
require("bean.lsp").setup()
require("bean.oil").setup()
require("bean.reload").setup()
require("config.recent_files").setup()
require("bean.keymaps").setup()
require("bean.harpoon").setup()
require("bean.debug").setup()
require("bean.cpp").setup()

-- Keep normal :q / :qa protection even without the desktop integrations.
vim.o.confirm = true
for _, name in ipairs({ "pdf-reader", "nvim-thinkpad", "nvim-window-close" }) do
	local path = vim.fs.joinpath(vim.env.HOME, ".local/share", name, "editor.lua")
	if vim.fn.filereadable(path) == 1 then
		local ok, err = pcall(function()
			dofile(path).setup(name ~= "pdf-reader" and "nvim" or nil)
		end)
		if not ok then
			vim.notify(name .. ": " .. tostring(err), vim.log.levels.WARN)
		end
	end
end
