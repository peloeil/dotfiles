-- Typst を開くまで tinymist-kitty.nvim を読まず、起動時間への影響をなくす
vim.pack.add({ "https://github.com/Y-jiji/tinymist-kitty.nvim" }, { load = function() end })

local function load_typst_preview(event)
    vim.cmd.packadd("tinymist-kitty.nvim")

    local kg = require("kitty_graphics")
    local window = require("typst_term_preview.window")

    -- 上流の emit_kitty は素の APC を直接書き出すため、tmux 経由で通るよう差し替える
    window.emit_kitty = function(bytes)
        if window._disable_emit then
            return
        end
        kg.emit(bytes)
    end

    -- 初回送信前に同じページが更新されると、保留中の配置命令も上書きされる
    local receive = window.receive_frame
    window.receive_frame = function(id, page, ...)
        local pending = window._pending_emit[page]
        if pending and pending:find("a=p,", 1, true) then
            window._last_placement[id] = nil
        end
        receive(id, page, ...)
    end

    -- プレビューを開いた直後のカーソル位置は編集元のウィンドウから取得させる
    local open = window.open
    window.open = function()
        local source = vim.api.nvim_get_current_win()
        local preview = open()
        window._last_placement = {}
        window._last_geom_hash = nil
        vim.api.nvim_set_current_win(source)
        return preview
    end

    if vim.env.TMUX and vim.env.TMUX ~= "" then
        -- tmux 内で /dev/tty の応答を直接読むと、編集中のキー入力まで消費する
        window._query_cell_pixel_size = kg.cell_pixel_size
    end

    -- 上流のマウス処理はスクロール位置を無視して常に1ページ目を指定する
    local mouse = require("typst_term_preview.mouse")
    mouse.on_click = function(pos)
        if pos.winid ~= window._winid then
            return
        end
        for number, page in pairs(window._pages) do
            local row = pos.line - 1 - page.row_start
            if row >= 0 and row < page.p_rows and pos.wincol <= page.p_cols then
                require("typst_term_preview.server").send({
                    event = "previewClick",
                    page_no = number,
                    x = (pos.wincol - 0.5) / page.p_cols,
                    y = (row + 0.5) / page.p_rows,
                })
                return
            end
        end
    end

    require("typst_term_preview").setup({
        emit_debounce_ms = 100,
        binary = vim.fn.stdpath("data") .. "/site/pack/core/opt/tinymist-kitty.nvim/target/release/typst-term-preview",
    })
    -- packadd の時点では最初の FileType が発火済み
    vim.api.nvim_exec_autocmds("FileType", { group = "TypstTermPreview", buffer = event.buf })
end

vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("__typst_preview_lazy", { clear = true }),
    pattern = "typst",
    once = true,
    callback = load_typst_preview,
})
