-- 標準のステータスラインには Git ブランチが出ず、モードは画面の一番下にしか出ない。
-- lualine は読み込みに約5ms かかり、プラグインも1つ増えるので使わない
require("mini_nvim")()

local function set_highlights()
    local function get(name)
        return vim.api.nvim_get_hl(0, { name = name, link = false })
    end
    vim.api.nvim_set_hl(0, "StatusLineModified", { fg = get("Special").fg, bold = true })
    vim.api.nvim_set_hl(0, "StatusLineBranch", { fg = get("Constant").fg, bold = true })
    vim.api.nvim_set_hl(0, "StatusLineLsp", { fg = get("String").fg, bold = true })
    -- 背景がないと、線が全体のどの高さにあるのか分からない
    vim.api.nvim_set_hl(0, "StatusLineBar", { fg = get("Function").fg, bg = get("MiniStatuslineDevinfo").bg })
end
set_highlights()
vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("__statusline_highlights", { clear = true }),
    callback = set_highlights,
})

local function paint(highlight, text)
    return text == "" and "" or ("%%#%s#%s%%#StatusLine#"):format(highlight, text)
end

local function git_changes()
    local status = vim.b.gitsigns_status_dict or {}
    local parts = {}
    for _, item in ipairs({ { "+", "added", "Added" }, { "~", "changed", "Changed" }, { "-", "removed", "Removed" } }) do
        local sign, key, highlight = unpack(item)
        if (status[key] or 0) > 0 then
            table.insert(parts, paint(highlight, sign .. status[key]))
        end
    end
    return table.concat(parts, " ")
end

local function lsp_names()
    -- 起動時に vim.lsp を読み込まないよう、使われるまでは空にする。診断と進捗も同じ
    if not package.loaded["vim.lsp"] then
        return ""
    end
    local names = {}
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
        table.insert(names, client.name)
    end
    return #names > 0 and "[" .. table.concat(names, " ") .. "]" or ""
end

local bars = { "🭶", "🭷", "🭸", "🭹", "🭺", "🭻" }
local function scrollbar()
    local position = (vim.fn.line(".") - 1) / vim.fn.line("$")
    return "%#StatusLineBar#" .. bars[math.floor(position * #bars) + 1]:rep(2)
end

local host = vim.env.SSH_CONNECTION and "@" .. vim.fn.hostname() or ""

require("mini.statusline").setup({
    content = {
        active = function()
            local mode, mode_hl = MiniStatusline.section_mode({ trunc_width = math.huge })
            local diagnostics = package.loaded["vim.diagnostic"] and vim.diagnostic.status() or ""
            local progress = package.loaded["vim.ui"] and vim.ui.progress_status() or ""
            -- 左右に分割した幅では、ファイル名と診断を優先する
            local branch, changes, lsp = "", "", ""
            if not MiniStatusline.is_truncated(80) then
                -- ブランチ名の % は、そのままだとステータスラインの書式として解釈される
                branch = MiniStatusline.section_git({}):gsub("%%", "%%%%")
                changes, lsp = git_changes(), lsp_names()
            end
            return MiniStatusline.combine_groups({
                { hl = "StatusLineRemote", strings = { host } },
                { hl = mode_hl, strings = { mode } },
                "%<",
                {
                    hl = "StatusLine",
                    strings = {
                        paint(vim.bo.modified and "StatusLineModified" or "Directory", "%f") .. "%m%r",
                        paint("StatusLineBranch", branch),
                        changes,
                    },
                },
                "%=",
                { hl = "StatusLine", strings = { progress, diagnostics, paint("StatusLineLsp", lsp) } },
                scrollbar(),
            })
        end,
        inactive = function()
            return " %f%m%r"
        end,
    },
})
