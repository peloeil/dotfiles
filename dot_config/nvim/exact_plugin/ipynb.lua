vim.api.nvim_create_autocmd("BufReadCmd", {
    group = vim.api.nvim_create_augroup("__ipynb_viewer", { clear = true }),
    pattern = "*.ipynb",
    callback = function(event)
        require("ipynb_preview").open(event.buf)
    end,
})
