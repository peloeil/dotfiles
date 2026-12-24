-- nvim-lspconfig の lsp/*.lua と同じ filetype を並べる。そこから読み取ると、
-- 遅らせたい vim.lsp を起動時に読むことになる
local servers = {
    clangd = { "c", "c.doxygen", "cpp", "cpp.doxygen", "objc", "objcpp", "cuda" },
    lua_ls = { "lua" },
    ruff = { "python" },
    rust_analyzer = { "rust" },
    tinymist = { "typst" },
    ty = { "python" },
    zls = { "zig", "zir" },
}

local function setup()
    vim.diagnostic.config({
        virtual_text = true,
        signs = {
            text = {
                [vim.diagnostic.severity.ERROR] = "",
                [vim.diagnostic.severity.WARN] = "",
                [vim.diagnostic.severity.INFO] = "󰋇",
                [vim.diagnostic.severity.HINT] = "󰌵",
            },
        },
    })

    vim.pack.add({ "https://github.com/neovim/nvim-lspconfig" })

    vim.lsp.config("rust_analyzer", {
        settings = {
            ["rust-analyzer"] = {
                check = {
                    command = "clippy",
                },
            },
        },
    })

    -- PEP 723 のスクリプトは、uv で依存を入れた専用の環境で解析させる
    vim.lsp.config("ty", {
        init_options = {
            experimental = {
                useUv = "scripts",
            },
        },
    })

    -- LSP の進捗は標準では進捗メッセージにならず、ステータスラインの進捗表示にも出ない
    vim.api.nvim_create_autocmd("LspProgress", {
        group = vim.api.nvim_create_augroup("__lsp_progress", { clear = true }),
        callback = function(event)
            local value = event.data.params.value
            local client = vim.lsp.get_client_by_id(event.data.client_id)
            vim.api.nvim_echo({ { value.message or "done" } }, false, {
                id = ("lsp.%d.%s"):format(event.data.client_id, event.data.params.token),
                kind = "progress",
                source = client and client.name or "vim.lsp",
                title = value.title,
                status = value.kind == "end" and "success" or "running",
                percent = value.percentage,
            })
        end,
    })

    -- 開いているバッファには vim.lsp.enable が FileType を送り直すので、きっかけになったバッファでもサーバーが起動する
    vim.lsp.enable(vim.tbl_keys(servers))
end

local filetypes = {}
for _, server_filetypes in pairs(servers) do
    vim.list_extend(filetypes, server_filetypes)
end
vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("__lsp_lazy", { clear = true }),
    pattern = filetypes,
    once = true,
    callback = function()
        -- 準備には5〜8ms かかるので、先にファイルを描画させる。
        -- 起動が済む前に vim.lsp.enable を呼ぶと、開いてあるバッファのサーバーが起動しない
        if vim.v.vim_did_enter == 1 then
            vim.schedule(setup)
        else
            vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = vim.schedule_wrap(setup) })
        end
    end,
})

vim.keymap.set("n", "<leader>xx", function()
    if vim.fn.getloclist(0, { winid = 0 }).winid ~= 0 then
        vim.cmd.lclose()
    else
        vim.diagnostic.setloclist()
    end
end, { desc = "Toggle diagnostics" })
