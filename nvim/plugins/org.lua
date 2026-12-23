return {
	{
		"xheisenbugx/org.nvim",
		main = "org",
		lazy = false, -- heavy modules load on first use
		init = function()
			-- org.nvim needs no tree-sitter parser, but wzor's "send chapter
			-- blocks" walks the org tree. Borrow the one nvim-orgmode ships.
			pcall(vim.treesitter.language.add, "org", {
				path = vim.fn.stdpath("data") .. "/lazy/orgmode/parser/org.so",
			})
			-- `nvim file.org`: FileType fires twice during startup, and the second
			-- run reopens the folds org.nvim had closed. Apply them once more.
			vim.api.nvim_create_autocmd("VimEnter", {
				once = true,
				callback = function()
					if vim.bo.filetype == "org" then
						require("org.fold").apply_startup(0)
					end
				end,
			})
		end,
		opts = {
			org_directory = "~/orgfiles",
			agenda_files = { "~/orgfiles/**/*.org" },
			default_notes_file = "~/orgfiles/refile.org",
			startup_folded = "content",
			mappings = {
				org = {
					promote_heading = false,
					demote_heading = false,
				},
			},
		},
	},
	{
		"saghen/blink.cmp",
		optional = true,
		opts = {
			sources = {
				per_filetype = { org = { inherit_defaults = true, "org" } },
				providers = { org = { name = "Org", module = "org.completion.blink" } },
			},
		},
	},
}
