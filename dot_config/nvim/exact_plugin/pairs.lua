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

-- 長大行で括弧を探す間は入力が止まる。全行走査を避け、先頭行のバイト数だけで判定する
vim.api.nvim_create_autocmd("BufReadPost", {
    group = vim.api.nvim_create_augroup("__matchparen_timeout", { clear = true }),
    callback = function(event)
        if vim.api.nvim_buf_get_offset(event.buf, 1) > 100 * 1024 then
            vim.b[event.buf].matchparen_timeout = 5
            vim.b[event.buf].matchparen_insert_timeout = 5
        end
    end,
})
