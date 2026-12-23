local function setup()
    require("mini_nvim")({ icons = true })
    -- builtin の files と grep は rg の引数を変えられず、そのままでは .chezmoiscripts のような
    -- 隠しファイルを探さない。rg の設定ファイルなら、どちらにも同じ条件が効く
    vim.env.RIPGREP_CONFIG_PATH = vim.fs.joinpath(vim.fn.stdpath("config"), "ripgreprc")
    require("mini.pick").setup()
end

local function builtin(name)
    return function()
        if not package.loaded["mini.pick"] then
            setup()
        end
        MiniPick.builtin[name]()
    end
end

local function extra(name)
    return function()
        if not package.loaded["mini.pick"] then
            setup()
        end
        if not package.loaded["mini.extra"] then
            require("mini.extra").setup()
        end
        MiniExtra.pickers[name]()
    end
end

vim.keymap.set("n", "<leader>ff", builtin("files"), { desc = "Find files" })
vim.keymap.set("n", "<leader>fg", builtin("grep_live"), { desc = "Live grep" })
vim.keymap.set("n", "<leader>fb", builtin("buffers"), { desc = "Find buffers" })
vim.keymap.set("n", "<leader>fh", builtin("help"), { desc = "Find help" })
vim.keymap.set("n", "<leader>fk", extra("keymaps"), { desc = "Find keymaps" })
