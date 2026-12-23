vim.pack.add({ "https://github.com/lewis6991/gitsigns.nvim" }, { load = function() end })

-- 起動時に setup すると、ファイルを開かない起動でも約0.9ms かかる。
-- setup は読み込み済みのバッファにも attach するので、最初にファイルを読んだときで足りる
vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufFilePost", "BufWritePost" }, {
    group = vim.api.nvim_create_augroup("__gitsigns_lazy", { clear = true }),
    once = true,
    -- 印は git の結果を待って後から出るので、読み込みを最初の描画の後に回しても見え方は変わらない
    callback = vim.schedule_wrap(function()
        vim.cmd.packadd("gitsigns.nvim")
        vim.api.nvim_set_hl(0, "GitSignsAddInline", { bg = "#003800" })
        vim.api.nvim_set_hl(0, "GitSignsChangeInline", { bg = "#404000" })
        vim.api.nvim_set_hl(0, "GitSignsDeleteInline", { bg = "#400000" })
        local signs = { add = { text = "┃+" }, change = { text = "┃~" } }
        require("gitsigns").setup({
            signs = signs,
            signs_staged = signs,
            word_diff = true,
            numhl = true,
            current_line_blame = true,
            -- 通常の変更行では word_diff が有用なので全体では切らず、再描画が数十ms 止まる長大行だけ外す。全行走査はしない
            on_attach = function(bufnr)
                if vim.api.nvim_buf_get_offset(bufnr, 1) > 100 * 1024 then
                    return false
                end
            end,
        })
    end),
})

vim.keymap.set("n", "<leader>hp", function()
    if package.loaded["gitsigns"] then
        require("gitsigns").preview_hunk()
    end
end, { desc = "Preview hunk" })
