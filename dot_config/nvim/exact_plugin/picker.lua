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

vim.keymap.set("n", "<leader>ff", builtin("files"))
vim.keymap.set("n", "<leader>fg", builtin("grep_live"))
vim.keymap.set("n", "<leader>fb", builtin("buffers"))
vim.keymap.set("n", "<leader>fh", builtin("help"))
