vim.g.everforest_background = "hard"
vim.g.everforest_transparent_background = 2
vim.g.everforest_better_performance = 1

-- transparent_background = 2 でもフロート、カーソル行、補完ポップアップ、タブラインには背景色が残る。
-- :colorscheme の直後に1回消すだけでは、読み直したときに戻るので autocmd にする
local function clear_backgrounds()
    -- mini.pick と mini.files の現在行は CursorLine にリンクしていて、背景を消すと見えなくなる。
    -- 文字色だけでも見づらいので、背景を消す前の PmenuSel（明るい背景に暗い文字）をそのまま使う
    local current = vim.api.nvim_get_hl(0, { name = "PmenuSel", link = false }) --[[@as vim.api.keyset.highlight]]
    for _, name in ipairs({ "MiniPickMatchCurrent", "MiniFilesCursorLine" }) do
        vim.api.nvim_set_hl(0, name, current)
    end

    -- PmenuThumb はスクロールバーのつまみを背景色だけで描くので、消すと見えなくなる
    local groups = {
        "NormalFloat",
        "FloatBorder",
        "FloatTitle",
        "CursorLine",
        "CursorLineNr",
        "Pmenu",
        "PmenuExtra",
        "PmenuKind",
        "PmenuSbar",
        "TabLine",
    }
    for _, name in ipairs(groups) do
        local hl = vim.api.nvim_get_hl(0, { name = name, link = false }) --[[@as vim.api.keyset.highlight]]
        hl.bg, hl.ctermbg = nil, nil
        vim.api.nvim_set_hl(0, name, hl)
    end

    -- 選択中の項目は明るい背景に暗い文字で示されるので、背景を消すだけでは文字が見えなくなる。
    -- 背景色を文字色に移して、選択中であることを色で残す
    for _, name in ipairs({ "PmenuSel", "PmenuExtraSel", "PmenuKindSel", "TabLineSel" }) do
        local hl = vim.api.nvim_get_hl(0, { name = name, link = false }) --[[@as vim.api.keyset.highlight]]
        if hl.bg then
            hl.fg, hl.ctermfg = hl.bg, hl.ctermbg
            hl.bg, hl.ctermbg = nil, nil
            vim.api.nvim_set_hl(0, name, hl)
        end
    end
end
local group = vim.api.nvim_create_augroup("__transparent_highlights", { clear = true })
vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    pattern = "everforest",
    callback = clear_backgrounds,
})

-- everforest の Vim script を読むと約2.3ms かかる。mini.colors で書き出した Lua は約1ms で読めるので、
-- 結果を書き出しておいて次から使う。この設定ファイルか Neovim の版が変われば名前が変わり、作り直される。
-- everforest の更新は名前に表れないので、PackChanged で消す
local colors_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "site", "colors")
local function remove_cached()
    for _, path in ipairs(vim.fn.glob(vim.fs.joinpath(colors_dir, "everforest-*.lua"), false, true)) do
        vim.fs.rm(path)
    end
end

vim.api.nvim_create_autocmd("PackChanged", {
    group = group,
    callback = function(event)
        if event.data.spec.name == "everforest" then
            remove_cached()
        end
    end,
})

vim.pack.add({ "https://github.com/sainnhe/everforest" }, { load = function() end })

-- 普段は書き出した Lua だけで足りるので、everforest は読み込まない。
-- :colorscheme everforest や 'background' の変更で本体が要るときだけ、直前に読み込む
vim.api.nvim_create_autocmd("ColorSchemePre", {
    group = group,
    pattern = "everforest",
    callback = function()
        vim.cmd.packadd("everforest")
    end,
})

-- 中身のハッシュ（vim.fn.sha256）や vim.version() はそれぞれ 1〜2ms かかるので、
-- 設定ファイルの更新時刻とサイズ、版ごとに別のディレクトリになる $VIMRUNTIME の inode で見分ける
local config = assert(vim.uv.fs_stat(debug.getinfo(1, "S").source:sub(2)))
local runtime = assert(vim.uv.fs_stat(vim.env.VIMRUNTIME))
local name = ("everforest-%d-%d-%d-%d"):format(config.mtime.sec, config.mtime.nsec, config.size, runtime.ino)

if vim.uv.fs_stat(vim.fs.joinpath(colors_dir, name .. ".lua")) then
    vim.cmd.colorscheme(name)
else
    vim.cmd.colorscheme("everforest")
    remove_cached()
    require("mini_nvim")()
    require("mini.colors").get_colorscheme():write({ directory = colors_dir, name = name })
end
