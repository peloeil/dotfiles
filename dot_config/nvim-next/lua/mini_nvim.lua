-- filer と picker のどちらが先に使われても同じ状態になるよう、読み込みをここにまとめる
return function()
    vim.pack.add({ { src = "https://github.com/nvim-mini/mini.nvim", version = "stable" } })
    if not package.loaded["mini.icons"] then
        require("mini.icons").setup()
    end
end
