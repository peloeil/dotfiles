-- 読み込みに約0.5ms かかるので、起動時やファイルを開いたときではなく、最初に挿入モードに入ったときに読む
vim.api.nvim_create_autocmd("InsertEnter", {
    group = vim.api.nvim_create_augroup("__pairs_lazy", { clear = true }),
    once = true,
    callback = function()
        require("mini_nvim")()
        -- 既定では、単語の前で ( を打つと ()word になり、Rust の &'a や <'a では閉じる側の ' が余る
        local pair = { neigh_pattern = "[^\\][^%w.]$" }
        require("mini.pairs").setup({
            mappings = {
                ["("] = pair,
                ["["] = pair,
                ["{"] = pair,
                ['"'] = pair,
                ["`"] = pair,
                ["'"] = { neigh_pattern = "[^%w\\&<][^%w.]$" },
            },
        })
    end,
})
