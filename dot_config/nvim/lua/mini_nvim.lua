-- どの機能が先に使われても同じ状態になるよう、読み込みをここにまとめる。
-- アイコンの準備には 0.5ms 以上かかる。起動時に読む statusline では使わないので、必要な側だけが頼む
return function(opts)
    vim.pack.add({ { src = "https://github.com/nvim-mini/mini.nvim", version = "stable" } })
    if opts and opts.icons and not package.loaded["mini.icons"] then
        require("mini.icons").setup()
    end
end
