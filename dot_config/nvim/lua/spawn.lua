-- libuv はコマンド名を子プロセスの側で PATH から探し、exec が済むまで Neovim を待たせる。
-- mise がツールごとに足すので PATH は40以上あり、後ろにある /usr/bin の git を起動するだけで約2.7ms 止まる。
-- 先に絶対パスにすれば約0.1ms で済む。vim.system も Windows では同じく exepath() で絶対パスにしている
local uv = vim.uv
local spawn = uv.spawn

-- vim.fn.exepath() は libuv のコールバックの中（fast event）では呼べないので、Lua で探す。
-- 結果を保存しないのは、起動中に PATH やツールの場所が変わっても古いパスを使わないため。探すのは 0.1ms 程度
local function resolve(name)
    for dir in (vim.env.PATH or ""):gmatch("[^:]+") do
        local path = dir .. "/" .. name
        if uv.fs_access(path, "X") then
            local stat = uv.fs_stat(path)
            if stat and stat.type == "file" then
                return path
            end
        end
    end
end

uv.spawn = function(path, options, on_exit)
    if not path:find("/", 1, true) then
        path = resolve(path) or path
    end
    return spawn(path, options, on_exit)
end
