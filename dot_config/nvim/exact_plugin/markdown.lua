vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("__markdown_preview_lazy", { clear = true }),
    pattern = "markdown",
    callback = function(event)
        for _, suffix in ipairs({ "", "Stop", "Toggle" }) do
            vim.api.nvim_buf_create_user_command(event.buf, "MarkdownTermPreview" .. suffix, function()
                require("markdown_preview").command(event.buf, suffix)
            end, {})
        end
    end,
})
