-- opencode.nvim na `main`, que é a linha do OpenCode v2. A v2 não tem mais
-- `opencode --port`: o TUI fala com um servidor em segundo plano
-- (`opencode service`), e o plugin o acha sozinho pelo service.json em
-- ~/.local/state/opencode. Não fixe `version = "*"`: as releases estáveis do
-- plugin são da v1 e procuram um processo com --port, que não existe mais.
return {
	"nickjvandyke/opencode.nvim",
	dependencies = {
		-- Recommended for `ask()` and `select()`; also provides the terminal.
		{ "folke/snacks.nvim", opts = { input = {}, picker = {}, terminal = {} } },
	},
	config = function()
		local custom_opencode = require("custom.helpers.opencode")

		vim.g.opencode_opts = {
			contexts = {
				["@staged_diff"] = custom_opencode.staged_diff,
			},
			select = {
				prompts = custom_opencode.prompts,
			},
		}

		-- Required for `vim.g.opencode_opts.events.reload`
		vim.opt.autoread = true

		-- O toggle() do plugin saiu na v2: o terminal agora é do snacks.
		local function toggle_terminal()
			require("snacks.terminal").toggle("opencode", { win = { position = "right" } })
		end

		vim.keymap.set({ "n", "x" }, "<leader>oa", function()
			require("opencode").ask("@this: ")
		end, { desc = "Ask about this" })
		vim.keymap.set({ "n", "x" }, "<leader>os", function()
			require("opencode").select()
		end, { desc = "Select prompt" })
		vim.keymap.set("n", "<leader>ot", toggle_terminal, { desc = "Toggle opencode terminal" })
		vim.keymap.set("n", "<leader>oc", function()
			custom_opencode.select_command()
		end, { desc = "Select opencode command" })
		vim.keymap.set("n", "<leader>om", function()
			require("opencode").prompt(custom_opencode.prompts.commit)
		end, { desc = "Generate commit message prompt" })

		vim.api.nvim_create_user_command("OpencodeCommitMessage", custom_opencode.generate_commit_message, {})
		vim.api.nvim_create_autocmd("FileType", {
			pattern = "gitcommit",
			callback = function(args)
				vim.keymap.set("n", "<leader>og", custom_opencode.generate_commit_message, {
					buffer = args.buf,
					desc = "Generate commit message with opencode",
				})
			end,
		})
	end,
}
