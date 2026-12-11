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
    "zig",
}

-- クエリはプラグインの版に合わせて書かれているので、プラグインを更新したらパーサーも揃え直す
vim.api.nvim_create_autocmd("PackChanged", {
    group = vim.api.nvim_create_augroup("__treesitter_update", { clear = true }),
    callback = function(event)
        if event.data.spec.name ~= "nvim-treesitter" or event.data.kind ~= "update" then
            return
        end
        if not event.data.active then
            vim.cmd.packadd("nvim-treesitter")
        end
        vim.cmd.TSUpdate()
    end,
})

-- 起動時に読み込むのは、sh を bash のパーサーで読むといった filetype の対応付けが plugin/ にあるため
vim.pack.add({ "https://github.com/nvim-treesitter/nvim-treesitter" })

local function start(buf)
    if vim.api.nvim_buf_is_valid(buf) and not vim.treesitter.highlighter.active[buf] then
        pcall(vim.treesitter.start, buf)
    end
end

vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("__treesitter_start", { clear = true }),
    callback = function(event)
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
    end,
})
