local function setup()
    require("mini_nvim")()
    require("mini.surround").setup({
        mappings = {
            add = "ys",
            delete = "ds",
            replace = "cs",
            find = "",
            find_left = "",
            highlight = "",
            suffix_last = "",
            suffix_next = "",
        },
        search_method = "cover_or_next",
    })
    -- 選択中の ys は y を待たせるので、囲むキーは S にする
    vim.keymap.del("x", "ys")
    vim.keymap.set("x", "S", [[:<C-u>lua MiniSurround.add("visual")<CR>]], { silent = true, desc = "Add surrounding" })
    vim.keymap.set("n", "yss", "ys_", { remap = true, desc = "Add surrounding to line" })
end

-- 読み込みに約1ms かかるので、最初にキーを押したときに読む。setup がこの割り当てを本来のものに置き換える
local lazy_mappings = {
    ys = { mode = "n", desc = "Add surrounding" },
    ds = { mode = "n", desc = "Delete surrounding" },
    cs = { mode = "n", desc = "Replace surrounding" },
    S = { mode = "x", desc = "Add surrounding" },
}
for lhs, spec in pairs(lazy_mappings) do
    vim.keymap.set(spec.mode, lhs, function()
        local count = vim.v.count > 0 and vim.v.count or ""
        setup()
        -- expr で同じキーを返すと、先頭の文字が再びマップされない（:h recursive_mapping）
        vim.api.nvim_feedkeys(count .. lhs, "im", false)
    end, { desc = spec.desc })
end
