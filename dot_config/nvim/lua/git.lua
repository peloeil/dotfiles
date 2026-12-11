vim.pack.add({ "https://github.com/lewis6991/gitsigns.nvim" }, { load = function() end })

-- 起動時に setup すると、ファイルを開かない起動でも約0.9ms かかる。
-- setup は読み込み済みのバッファにも attach するので、最初にファイルを読んだときで足りる
vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufFilePost", "BufWritePost" }, {
    group = vim.api.nvim_create_augroup("__gitsigns_lazy", { clear = true }),
    once = true,
    callback = function()
        vim.cmd.packadd("gitsigns.nvim")
        require("gitsigns").setup()
    end,
})

vim.keymap.set("n", "<leader>hp", function()
    if package.loaded["gitsigns"] then
        require("gitsigns").preview_hunk()
    end
end)
