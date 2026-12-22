-- 既定では .tmpl の filetype が中身によらず template になり、元の言語の色分けが効かない。
-- vim.filetype.add は、ファイルを開かない起動でも約1ms かかるので使わない。
-- FileType で直すと、.sh などの判定が「判定済み」とみなして何も返さない。
-- この autocmd は標準の判定より先に登録されるので、ここで setf すれば標準の setf は何もしない
vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
    group = vim.api.nvim_create_augroup("__chezmoi_template", { clear = true }),
    pattern = "*.tmpl",
    callback = function(event)
        local path = vim.api.nvim_buf_get_name(event.buf):gsub("%.tmpl$", "")
        path = path:gsub("/private_", "/"):gsub("/dot_", "/.")
        local filetype, on_detect = vim.filetype.match({ filename = path, buf = event.buf })
        if not filetype then
            return
        end
        if on_detect then
            on_detect(event.buf)
        end
        vim.cmd.setfiletype(filetype)
    end,
})
