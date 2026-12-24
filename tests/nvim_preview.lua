-- 配置後に nvim --headless +'luafile tests/nvim_preview.lua' で実行する
local dir = vim.fn.tempname()
vim.fn.mkdir(dir)

local function test()
    vim.api.nvim_set_current_dir(dir)
    vim.o.columns = 160
    vim.o.lines = 55
    local function write_pdf(path, count)
        local pdf = "%PDF-1.4\n"
        local offsets, kids = {}, {}
        local function object(body)
            offsets[#offsets + 1] = ("%010d 00000 n \n"):format(#pdf)
            pdf = pdf .. #offsets .. " 0 obj\n<< " .. body .. " >>\nendobj\n"
        end
        object("/Type /Catalog /Pages 2 0 R")
        for i = 1, count do
            kids[i] = (i + 2) .. " 0 R"
        end
        object(("/Type /Pages /Count %d /Kids [%s]"):format(count, table.concat(kids, " ")))
        for _ = 1, count do
            object("/Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << >>")
        end
        local size = #offsets + 1
        local xref = ("xref\n0 %d\n0000000000 65535 f \n"):format(size) .. table.concat(offsets)
        local trailer = ("trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n"):format(size, #pdf)
        vim.fn.writefile(vim.split(pdf .. xref .. trailer, "\n"), path, "b")
    end
    write_pdf("test.pdf", 2)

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

    write_pdf("long.pdf", 6)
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
end

local ok, err = xpcall(test, debug.traceback)
vim.fn.delete(dir, "rf")
if not ok then
    print(err)
    vim.cmd("cquit!")
end
vim.cmd("qa!")
