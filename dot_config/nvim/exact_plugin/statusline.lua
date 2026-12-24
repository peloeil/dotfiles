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
    vim.api.nvim_set_hl(0, "StatusLineRemote", { fg = get("DiagnosticWarn").fg, bold = true })
    vim.api.nvim_set_hl(0, "StatusLineRecording", { fg = get("DiagnosticError").fg, bold = true })
    vim.api.nvim_set_hl(0, "StatusLineAlert", { fg = get("DiagnosticWarn").fg })
    vim.api.nvim_set_hl(0, "StatusLineDim", { fg = get("Comment").fg })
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

local function short_path()
    if vim.bo.buftype ~= "" or vim.fn.expand("%") == "" then
        return "%f"
    end
    return (vim.fn.pathshorten(vim.fn.expand("%:~:.")):gsub("%%", "%%%%"))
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

local function recording()
    local reg = vim.fn.reg_recording()
    return reg ~= "" and paint("StatusLineRecording", "● @" .. reg) or ""
end

vim.api.nvim_create_autocmd({ "RecordingEnter", "RecordingLeave" }, {
    group = vim.api.nvim_create_augroup("__statusline_recording", { clear = true }),
    callback = function()
        vim.schedule(vim.cmd.redrawstatus)
    end,
})

local function search_count()
    if vim.v.hlsearch ~= 1 then
        return ""
    end
    local maxcount = 999
    local ok, count = pcall(vim.fn.searchcount, { maxcount = maxcount, timeout = 50 })
    if not ok or (count.total or 0) <= 0 then
        return ""
    end
    local current = count.incomplete == 1 and "?" or count.current
    local total = count.total > maxcount and ">" .. maxcount or count.total
    return paint("StatusLineDim", ("[%s/%s]"):format(current, total))
end

local function file_alerts()
    if vim.bo.buftype ~= "" then
        return ""
    end
    local parts = {}
    if vim.bo.fileformat == "dos" then
        table.insert(parts, "CRLF")
    elseif vim.bo.fileformat == "mac" then
        table.insert(parts, "CR")
    end
    local encoding = vim.bo.fileencoding
    if encoding ~= "" and encoding ~= "utf-8" then
        table.insert(parts, encoding)
    end
    if vim.bo.bomb then
        table.insert(parts, "BOM")
    end
    if not vim.bo.expandtab then
        table.insert(parts, "TAB:" .. vim.bo.tabstop)
    else
        local width = vim.fn.shiftwidth()
        if width ~= 4 then
            table.insert(parts, "SP:" .. width)
        end
    end
    return paint("StatusLineAlert", table.concat(parts, " "))
end

local function diagnostics_status()
    if not package.loaded["vim.diagnostic"] then
        return ""
    end
    local counts = vim.diagnostic.count(0)
    local parts = {}
    for _, name in ipairs({ "Error", "Warn", "Info", "Hint" }) do
        local count = counts[vim.diagnostic.severity[name:upper()]] or 0
        if count > 0 then
            table.insert(parts, paint("Diagnostic" .. name, name:sub(1, 1) .. count))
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
    local position = math.max(0, vim.fn.line(".") - 1) / vim.fn.line("$")
    return "%#StatusLineBar#" .. bars[math.floor(position * #bars) + 1]:rep(2)
end

local host = vim.env.SSH_CONNECTION and "@" .. vim.fn.hostname() or ""

require("mini.statusline").setup({
    content = {
        active = function()
            local mode, mode_hl = MiniStatusline.section_mode({ trunc_width = math.huge })
            local progress = package.loaded["vim.ui"] and vim.ui.progress_status() or ""
            -- 左右に分割した幅では、ファイル名と診断を優先する
            local branch, changes, lsp, filetype, alerts = "", "", "", "", ""
            if not MiniStatusline.is_truncated(80) then
                -- ブランチ名の % は、そのままだとステータスラインの書式として解釈される
                branch = MiniStatusline.section_git({}):gsub("%%", "%%%%")
                changes, lsp = git_changes(), lsp_names()
                filetype, alerts = vim.bo.filetype, file_alerts()
            end
            return MiniStatusline.combine_groups({
                { hl = "StatusLineRemote", strings = { host } },
                { hl = mode_hl, strings = { mode } },
                "%<",
                {
                    hl = "StatusLine",
                    strings = {
                        paint(vim.bo.modified and "StatusLineModified" or "Directory", short_path() .. "%m%r"),
                        paint("StatusLineBranch", branch),
                        changes,
                        recording(),
                    },
                },
                "%=",
                {
                    hl = "StatusLine",
                    strings = {
                        search_count(),
                        alerts,
                        progress,
                        diagnostics_status(),
                        paint("StatusLineLsp", lsp),
                        paint("StatusLineDim", filetype),
                    },
                },
                scrollbar(),
            })
        end,
        inactive = function()
            return " " .. short_path() .. "%m%r"
        end,
    },
})
