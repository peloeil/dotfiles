local function setup()
    vim.pack.add({ "https://github.com/stevearc/conform.nvim" })
    require("conform").setup({
        formatters_by_ft = {
            c = { "clang-format" },
            cpp = { "clang-format" },
            lua = { "stylua" },
            -- 整形より後に修正すると、消した import の後ろに整形で入れた空行が残る
            python = { "ruff_fix", "ruff_organize_imports", "ruff_format" },
            rust = { "rustfmt" },
            sh = { "shfmt" },
            zig = { "zigfmt" },
        },
        formatters = {
            -- stylua の既定はタブなので、.stylua.toml のないプロジェクトでもスペースにする
            stylua = { prepend_args = { "--indent-type", "Spaces" } },
        },
    })
end

vim.keymap.set("n", "<leader>lf", function()
    if not package.loaded["conform"] then
        setup()
    end
    require("conform").format()
end, { desc = "Format buffer" })
