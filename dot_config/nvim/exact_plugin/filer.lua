local namespace = vim.api.nvim_create_namespace("__filer_git")

-- 記号に置き換えず git status -s と同じ2文字を出す。対応表を覚えずに済み、サインの列の幅にも収まる
local function git_highlight(status)
    if status:find("U") or status == "AA" or status == "DD" then
        return "DiagnosticError"
    end
    if status:find("D") then
        return "Removed"
    end
    if status == "??" or status:find("A") then
        return "Added"
    end
    return "Changed"
end

local function parse_statuses(root, output)
    local statuses = {}
    local records = vim.split(output, "\0", { plain = true })
    local index = 1
    while index <= #records do
        local record = records[index]
        if record ~= "" then
            local status = record:sub(1, 2)
            local path = vim.fs.joinpath(root, record:sub(4))
            statuses[path] = status
            -- 列表示ではディレクトリに入るまで中身が見えないので、変更を含むディレクトリにも印を付ける
            for parent in vim.fs.parents(path) do
                if #parent <= #root then
                    break
                end
                statuses[parent] = " *"
            end
            -- -z では名前の変更とコピーの移動先の次に元のパスが続く
            if status:find("[RC]") then
                index = index + 1
            end
        end
        index = index + 1
    end
    return statuses
end

-- 結果は保存しない。保存すると、ファイラーの操作や外の変更のたびに捨てる場所を考えることになる。
-- git status は非同期なので、表示のたびに呼んでも操作は止まらない
local function show_git_status(buf)
    local dir = vim.api.nvim_buf_get_name(buf):match("^minifiles://%d+/(.+)$")
    if not dir or vim.fn.isdirectory(dir) == 0 then
        return
    end
    local root = vim.fs.root(dir, ".git")
    if not root then
        return
    end
    -- 既定の -unormal では未追跡のディレクトリが1行にまとまり、中に入ったときファイルに印が出ない
    local command = { "git", "-C", root, "status", "--porcelain=v1", "-z", "--untracked-files=all" }
    vim.system(command, { text = true }, function(result)
        if result.code ~= 0 then
            return
        end
        local statuses = parse_statuses(root, result.stdout)
        vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(buf) then
                return
            end
            vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
            for line = 1, vim.api.nvim_buf_line_count(buf) do
                local entry = MiniFiles.get_fs_entry(buf, line)
                local status = entry and statuses[entry.path]
                if status then
                    vim.api.nvim_buf_set_extmark(buf, namespace, line - 1, 0, {
                        sign_text = status,
                        sign_hl_group = git_highlight(status),
                    })
                end
            end
        end)
    end)
end

local function setup()
    require("mini_nvim")({ icons = true })
    require("mini.files").setup({ mappings = { go_in = "L", go_in_plus = "l" } })

    local group = vim.api.nvim_create_augroup("__filer", { clear = true })
    -- 印を名前の前に差し込むと、名前を書き換えるときに印の位置がずれる。サインの列なら本文に触れない
    vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "MiniFilesWindowOpen",
        callback = function(event)
            vim.wo[event.data.win_id].signcolumn = "yes"
        end,
    })
    -- mappings の設定は1つの動作に1つのキーしか割り当てられないので、<CR> はバッファごとに足す
    vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "MiniFilesBufferCreate",
        callback = function(event)
            vim.keymap.set("n", "<CR>", function()
                MiniFiles.go_in({ close_on_file = true })
            end, { buffer = event.data.buf_id, desc = "Go in entry plus" })
        end,
    })
    vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "MiniFilesBufferUpdate",
        callback = function(event)
            show_git_status(event.data.buf_id)
        end,
    })
end

vim.keymap.set("n", "<leader>e", function()
    if not package.loaded["mini.files"] then
        setup()
    end
    if MiniFiles.close() == nil then
        local path = vim.api.nvim_buf_get_name(0)
        MiniFiles.open(vim.uv.fs_stat(path) and path or nil)
    end
end, { desc = "Toggle filer" })
