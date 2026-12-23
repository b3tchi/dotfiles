-- Insert at the end of the line. Not `startinsert!`: with this config its first
-- use in a session drops the first typed character.
local function append()
	vim.api.nvim_feedkeys("A", "ni", false)
end

-- New checkbox item: after the current list item, else start a list on this
-- line (blank) or below it. Not a second key for org's `meta_shift_return`:
-- that maps in insert mode too, where <leader> is a plain space.
local function new_checkbox()
	local line = vim.api.nvim_get_current_line()
	if line:match("^%s*[-+]%s") or line:match("^%s+%*%s") or line:match("^%s*%w+[.)]%s") then
		require("org.context").meta_shift_return()
		vim.cmd("stopinsert") -- replace its startinsert, see append()
		return append()
	end
	local row = vim.api.nvim_win_get_cursor(0)[1]
	local blank = line:match("^%s*$") ~= nil
	vim.api.nvim_buf_set_lines(0, blank and row - 1 or row, row, false, { "- [ ] " })
	vim.api.nvim_win_set_cursor(0, { blank and row or row + 1, 0 })
	append()
end

return {
	{
		"xheisenbugx/org.nvim",
		main = "org",
		lazy = false, -- heavy modules load on first use
		keys = {
			{ "<leader>oic", new_checkbox, ft = "org", desc = "org: Insert checkbox" },
		},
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
			extensions = {
				-- Logseq-style pages, journals and backlinks. Files are laid out and
				-- titled as in a Logseq graph, so the two can share a folder later.
				-- Journals are roam dailies, not the `journal` extension, so what
				-- they link to shows up in backlinks.
				roam = {
					directory = "~/orgfiles/roam",
					exclude = { "data/", "logseq/" }, -- logseq/ holds its backups
					capture_templates = {
						d = {
							description = "page",
							type = "plain",
							template = "%?",
							target = "pages/${slug}.org",
							head = "#+title: ${title}\n",
							unnarrowed = true,
						},
					},
					extract_new_file_path = "pages/${slug}.org",
					buffer = { sections = { "backlinks", "reflinks", "unlinked" } },
					dailies = {
						directory = "journals/",
						capture_templates = {
							d = {
								description = "journal",
								type = "entry",
								template = "* %?",
								target = "%<%Y_%m_%d>.org",
								head = "#+title: %<%Y-%m-%d %A>\n",
							},
						},
					},
				},
			},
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
