-- Neovim 本体に入っている c、lua、markdown、vim、vimdoc、query は除く
local languages = {
    "bash",
    "cpp",
    "diff",
    "dockerfile",
    "git_config",
    "git_rebase",
    "gitignore",
    "json",
    "json5",
    "make",
    "python",
    "rust",
    "ssh_config",
    "typescript",
    "typst",
    "zig",
}

-- クエリはプラグインの版に合わせて書かれているので、プラグインを更新したらパーサーも揃え直す
vim.api.nvim_create_autocmd("PackChanged", {
    group = vim.api.nvim_create_augroup("__treesitter_update", { clear = true }),
    callback = function(event)
        if event.data.spec.name ~= "nvim-treesitter" or event.data.kind ~= "update" then
            return
        end
        -- 読み込みを最初の FileType まで遅らせているので、event.data.active でも読み込まれていないことがある
        vim.cmd.packadd("nvim-treesitter")
        vim.cmd.TSUpdate()
    end,
})

-- パーサーとクエリは site/ にあるので、ハイライトだけならプラグインを読み込まなくてよい。
-- sh を bash のパーサーで読むといった filetype の対応付けは plugin/ にあるので、最初の FileType で読み込む
vim.pack.add({ "https://github.com/nvim-treesitter/nvim-treesitter" }, { load = function() end })

-- matchparen はカーソルが括弧の上にあると、文字列の中かをこの関数で調べる。この関数は構文木がなければ
-- ファイル全体を同期で解析するので、非同期の最初の解析が終わる前に呼ばれると、大きいファイルでは数秒止まる。
-- 先頭が { の JSON は開いた直後に呼ばれる。最初の解析が終わるまでは空を返し、その間の括弧の強調の正確さを諦める。
-- 構文木ができた後の解析は変わった所だけなので、そのまま呼ぶ
-- 起動時に vim.treesitter を読み込まないよう、最初の FileType で差し替える
local function guard_get_captures_at_cursor()
    local get_captures_at_cursor = vim.treesitter.get_captures_at_cursor
    vim.treesitter.get_captures_at_cursor = function(win)
        local highlighter = vim.treesitter.highlighter.active[vim.api.nvim_win_get_buf(win or 0)]
        if highlighter and next(highlighter.tree:trees()) == nil then
            return {}
        end
        return get_captures_at_cursor(win)
    end
end

local function start(buf)
    if vim.api.nvim_buf_is_valid(buf) and not vim.treesitter.highlighter.active[buf] then
        pcall(vim.treesitter.start, buf)
    end
end

vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("__treesitter_start", { clear = true }),
    callback = function(event)
        if not vim.g.loaded_nvim_treesitter then
            vim.cmd.packadd("nvim-treesitter")
            guard_get_captures_at_cursor()
        end
        -- クエリのコンパイルに python で約24ms、rust で約40ms かかる。色のない状態で先に描画させ、後から色を付ける
        vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(event.buf) then
                return
            end
            start(event.buf)
            if vim.treesitter.highlighter.active[event.buf] or vim.bo[event.buf].buftype ~= "" then
                return
            end
            local lang = vim.treesitter.language.get_lang(event.match)
            if vim.list_contains(languages, lang) then
                require("nvim-treesitter").install(lang):await(vim.schedule_wrap(function()
                    start(event.buf)
                end))
            end
        end)
    end,
})
