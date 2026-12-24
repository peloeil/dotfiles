-- 配置後に nvim --headless +'luafile tests/nvim_preview.lua' で実行する
local dir = vim.fn.tempname()
vim.fn.mkdir(dir)

local function test()
    vim.api.nvim_set_current_dir(dir)
    vim.o.columns = 160
    vim.o.lines = 55
    vim.fn.writefile({
        "#set page(width: 200pt, height: 200pt, margin: 20pt)",
        "#set text(size: 30pt)",
        "First",
        "#pagebreak()",
        "Second",
    }, "test.typ")
    local result = vim.system({ "typst", "compile", "test.typ" }):wait()
    assert(result.code == 0, result.stderr)

    -- 実端末がなくても、tmux に渡すバイト列と画像の配置まで確認する
    vim.env.TMUX = dir .. "/absent,0,0"
    local output = ""
    vim.api.nvim_ui_send = function(bytes)
        output = output .. bytes
    end
    local system = vim.system
    local renders, queries = {}, 0
    vim.system = function(args, ...)
        if args[1] == "pdftoppm" then
            renders[#renders + 1] = tonumber(args[#args - 1])
        elseif args[1] == "tmux" then
            queries = queries + 1
            return {
                wait = function()
                    return { code = 0, stdout = "9 18" }
                end,
            }
        end
        return system(args, ...)
    end
    local function uploads(count)
        assert(
            vim.wait(5000, function()
                return select(2, output:gsub("a=t,", "")) >= count
            end),
            "missing image upload"
        )
    end
    local function released(ids)
        for _, id in ipairs(ids) do
            assert(output:find("a=d,d=I,i=" .. id .. ",", 1, true), "leaked image " .. id)
        end
    end
    vim.cmd.edit("test.pdf")
    assert(vim.bo.filetype == "pdf" and not vim.bo.modifiable)
    assert(
        vim.wait(5000, function()
            return vim.fn.getline(1):find("[1/2]", 1, true)
        end),
        vim.fn.getline(1)
    )
    assert(output:find("\27Ptmux;\27\27_Ga=t,", 1, true))
    assert(output:find("\27\27\\\27\\\27Ptmux;\27\27_Ga=p,", 1, true))
    assert(vim.fn.getline(2):sub(1, 6) == vim.fn.nr2char(0x10EEEE) .. vim.fn.nr2char(0x305))
    uploads(2)
    local ids = {}
    for id in output:gmatch("a=t,f=100,i=(%d+)") do
        table.insert(ids, id)
    end
    assert(#ids == 2 and ids[1] ~= ids[2] and vim.deep_equal(renders, { 1, 2 }))
    output = ""
    vim.cmd("normal npn")
    assert(vim.fn.getline(1):find("[2/2]", 1, true))
    assert(output:find("a=p,i=" .. ids[2] .. ",", 1, true))
    assert(#renders == 2 and not output:find("a=t,") and queries == 1)
    vim.cmd("doautocmd VimResized")
    assert(queries == 2)
    vim.cmd("normal +")
    uploads(1)
    vim.cmd("normal -+")
    assert(#renders == 3 and renders[3] == 2)
    output = ""
    vim.cmd("normal r")
    released(ids)
    uploads(1)
    local reloaded = assert(output:match("a=t,f=100,i=(%d+)"))
    output = ""
    vim.cmd.bwipeout()
    released({ reloaded })

    vim.fn.writefile({ "#for i in range(6) { if i > 0 { pagebreak() }; [Page #i] }" }, "long.typ")
    assert(vim.system({ "typst", "compile", "long.typ" }):wait().code == 0)
    vim.o.columns = 40
    output = ""
    vim.cmd.edit("long.pdf")
    uploads(2)
    local oldest = assert(output:match("a=t,f=100,i=(%d+)"))
    for count = 3, 6 do
        vim.cmd("normal n")
        uploads(count)
    end
    released({ oldest })
    output = ""
    vim.cmd.bwipeout()
    assert(select(2, output:gsub("a=d,d=I,", "")) == 5)
    vim.system = system
    vim.o.columns = 160

    assert(vim.fn.exists(":TypstTermPreview") == 0)
    vim.cmd.edit("test.typ")
    local source = vim.api.nvim_get_current_win()
    local window = require("typst_term_preview.window")
    local server = require("typst_term_preview.server")
    -- 初回の送信待ちに同じフレームが届く状況を確実に再現する
    local receive = window.receive_frame
    window.receive_frame = function(...)
        receive(...)
        receive(...)
    end
    output = ""
    vim.cmd.TypstTermPreview()
    assert(
        vim.wait(10000, function()
            return output:find("a=p,i=1,") and output:find("a=p,i=2,")
        end),
        "missing page placement"
    )
    assert(vim.api.nvim_get_current_win() == source)
    window.receive_frame = receive
    output = ""
    vim.api.nvim_buf_set_lines(0, 4, 5, false, { "Second!" })
    vim.cmd("doautocmd TextChanged")
    uploads(1)
    assert(output:find("a=t,f=100,i=2,", 1, true) and not output:find("a=p,i=2,", 1, true))

    local target
    server.on("autoscroll", function(msg)
        target = msg.page_no
    end)
    vim.api.nvim_win_set_cursor(source, { 5, 2 })
    vim.cmd("doautocmd CursorMoved")
    assert(
        vim.wait(3000, function()
            return target == 2
        end),
        "source → preview"
    )

    vim.api.nvim_win_set_cursor(source, { 3, 1 })
    local page = window._pages[2]
    require("typst_term_preview.mouse").on_click({
        winid = window._winid,
        line = page.row_start + 1 + math.floor(page.p_rows * 0.17),
        wincol = math.floor(page.p_cols * 0.23),
    })
    assert(
        vim.wait(3000, function()
            return vim.api.nvim_win_get_cursor(source)[1] == 5
        end),
        "preview → source"
    )

    vim.api.nvim_buf_set_lines(0, 3, -1, false, {})
    vim.cmd("doautocmd TextChanged")
    assert(
        vim.wait(5000, function()
            return #window._pages == 1
        end),
        "unsaved page removal"
    )
end

local ok, err = xpcall(test, debug.traceback)
if vim.fn.exists(":TypstTermPreviewStop") == 2 then
    vim.cmd.TypstTermPreviewStop()
end
vim.fn.delete(dir, "rf")
if not ok then
    print(err)
    vim.cmd("cquit!")
end
vim.cmd("qa!")
