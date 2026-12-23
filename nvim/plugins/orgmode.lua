return {
	"nvim-orgmode/orgmode",
	-- Off while trying org.nvim (org.lua); both own ft=org, so only one may run.
	-- `cond`, not `enabled`: keeps it installed, since org.lua borrows its parser.
	-- To switch back: remove this line and set `cond = false` in org.lua.
	cond = false,
	event = "VeryLazy",
	ft = { "org" },
	config = function()
		-- Setup orgmode
		require("orgmode").setup({
			org_agenda_files = "~/orgfiles/**/*",
			org_startup_folded = "content",
			org_default_notes_file = "~/orgfiles/refile.org",
			mappings = {
				org = {
					org_do_demote = false,
					org_do_promote = false,
				},
			},
		})

		-- NOTE: If you are using nvim-treesitter with ~ensure_installed = "all"~ option
		-- add ~org~ to ignore_install
		-- require("nvim-treesitter.configs").setup({
		-- 	ensure_installed = "all",
		-- 	ignore_install = { "org" },
		-- })
	end,
}
