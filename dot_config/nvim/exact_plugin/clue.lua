-- 起動時に読むと約1ms かかる。キーの案内は最初の描画に間に合わせる必要がないので、起動時には読まない
vim.api.nvim_create_autocmd("VimEnter", {
    group = vim.api.nvim_create_augroup("__clue_lazy", { clear = true }),
    once = true,
    callback = vim.schedule_wrap(function()
        require("mini_nvim")()
        local clue = require("mini.clue")
        clue.setup({
            triggers = {
                { mode = { "n", "x" }, keys = "<Leader>" },
                { mode = "n", keys = "[" },
                { mode = "n", keys = "]" },
                { mode = { "n", "x" }, keys = "g" },
                { mode = { "n", "x" }, keys = "'" },
                { mode = { "n", "x" }, keys = "`" },
                { mode = { "n", "x" }, keys = '"' },
                { mode = { "i", "c" }, keys = "<C-r>" },
                { mode = "n", keys = "<C-w>" },
                { mode = { "n", "x" }, keys = "z" },
            },
            clues = {
                { mode = "n", keys = "<Leader>f", desc = "+Find" },
                { mode = "n", keys = "<Leader>h", desc = "+Git hunk" },
                { mode = "n", keys = "<Leader>l", desc = "+LSP / Format" },
                { mode = "n", keys = "<Leader>x", desc = "+Diagnostics" },
                clue.gen_clues.square_brackets(),
                clue.gen_clues.g(),
                clue.gen_clues.marks(),
                clue.gen_clues.registers(),
                clue.gen_clues.windows(),
                clue.gen_clues.z(),
            },
            window = {
                delay = 300,
                config = { width = "auto" },
            },
        })
    end),
})
