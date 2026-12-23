-- mini.indentscope は今いる階層にしか線を引かず、listchars の leadmultispace は空行で線が途切れる。
-- indentmini はカーソル移動の描画が約7倍重く、Neovim の内部関数を直接呼ぶので更新で壊れやすい
vim.pack.add({ "https://github.com/saghen/blink.indent" }, { load = function() end })

-- 読み込みに1〜2ms かかるので、字下げの線を表示するファイルを開くまで待つ
local blocked = { include_defaults = true, "markdown", "text" }
local lazy_group = vim.api.nvim_create_augroup("__indent_lazy", { clear = true })
vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufFilePost", "BufWritePost" }, {
    group = lazy_group,
    callback = function(event)
        local bo = vim.bo[event.buf]
        if bo.buftype ~= "" or vim.list_contains(blocked, bo.filetype) then
            return
        end
        -- 既定のキーは plugin/ が読まれた時点で登録され、後から setup しても消えないので、setup を先に済ませる
        vim.cmd.packadd({ "blink.indent", bang = true })
        require("blink.indent").setup({
            -- 字下げが構造を表さない文書では線を引かない
            blocked = { filetypes = blocked },
            static = { char = "▏" },
            -- 既定では階層ごとに違う色になる。今いる階層だけを、現在行の行番号と同じ色で示す
            scope = { char = "▏", highlights = { "CursorLineNr" } },
            -- 表示だけに使う。既定の [i と ]i は標準のキーを上書きする
            mappings = { object_scope = "", object_scope_with_border = "", goto_top = "", goto_bottom = "" },
        })
        vim.cmd.packadd("blink.indent")
        -- blink.indent 2.3.0 は、横にスクロールして元の位置に戻ると線を引き直さない。上流が直ったら消す
        vim.api.nvim_create_autocmd("WinScrolled", {
            group = vim.api.nvim_create_augroup("__indent_redraw", { clear = true }),
            callback = function()
                for win, change in pairs(vim.v.event) do
                    if win ~= "all" and change.leftcol ~= 0 then
                        require("blink.indent").draw_all(true)
                        return
                    end
                end
            end,
        })
        vim.api.nvim_del_augroup_by_id(lazy_group)
    end,
})
