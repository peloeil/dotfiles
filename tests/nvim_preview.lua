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
    local function pdf_pages(count)
        uploads(count)
        assert(vim.fn.getline(1):find("[" .. count .. "p]", 1, true))
        local ns = vim.api.nvim_get_namespaces().pdf_viewer
        local marks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
        assert(#marks == count and marks[1][2] == 1)
        local ids = {}
        for id in output:gmatch("a=t,f=100,i=(%d+)") do
            assert(tonumber(id) >= 0x10000 and tonumber(id) < 0x400000)
            assert(not vim.tbl_contains(ids, id))
            table.insert(ids, id)
            local mark = marks[#ids]
            assert(mark[4].hl_group == "KittyGraphicsId" .. id)
            assert(output:find("a=p,i=" .. id .. ",U=1,", 1, true))
            assert(vim.fn.getline(mark[2] + 1):sub(1, 6) == vim.fn.nr2char(0x10EEEE) .. vim.fn.nr2char(0x305))
            if #ids > 1 then
                assert(marks[#ids - 1][4].end_row == mark[2] - 1 and vim.fn.getline(mark[2]) == "")
            end
        end
        assert(#ids == count and marks[count][4].end_row == vim.fn.line("$"))
        return ids
    end
    vim.cmd.edit("test.pdf")
    assert(vim.bo.filetype == "pdf" and not vim.bo.modifiable)
    local ids = pdf_pages(2)
    assert(output:find("\27Ptmux;\27\27_Ga=t,", 1, true))
    assert(output:find("\27\27\\\27\\\27Ptmux;\27\27_Ga=p,", 1, true))
    assert(vim.deep_equal(renders, { 1, 2 }) and queries == 1)
    output = ""
    vim.cmd("normal G")
    local last = vim.fn.line("$")
    assert(vim.fn.line(".") == last)
    vim.cmd("doautocmd WinResized")
    assert(queries == 1)
    vim.cmd("doautocmd VimResized")
    assert(queries == 2 and output == "" and vim.fn.line(".") == last)
    vim.cmd("normal +")
    assert(vim.deep_equal(pdf_pages(2), ids))
    assert(vim.fn.line(".") == last and vim.fn.getline(1):find("110%%"))
    output = ""
    vim.cmd("normal -+")
    assert(vim.deep_equal(renders, { 1, 2, 1, 2 }) and not output:find("a=t,"))
    output = ""
    vim.cmd("normal r")
    released(ids)
    local reloaded = pdf_pages(2)
    output = ""
    vim.cmd.bwipeout()
    released(reloaded)

    vim.fn.writefile({ "#for i in range(6) { if i > 0 { pagebreak() }; [Page #i] }" }, "long.typ")
    assert(vim.system({ "typst", "compile", "long.typ" }):wait().code == 0)
    vim.o.columns = 40
    output = ""
    vim.cmd.edit("long.pdf")
    ids = pdf_pages(6)
    assert(not output:find("a=d,d=I,"))
    output = ""
    vim.cmd.bwipeout()
    released(ids)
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
    vim.cmd.TypstTermPreviewStop()
    local function image_ids()
        local result = {}
        -- Typst を閉じた後も送信待ちだったフレームが届く
        for id in output:gmatch("a=t,f=100,i=(%d+)") do
            if tonumber(id) >= 0x400000 then
                table.insert(result, id)
            end
        end
        return result
    end
    assert(vim.fn.exists(":MarkdownTermPreview") == 0)
    vim.fn.mkdir("docs")
    vim.fn.writefile({ "#set page(width: 450pt, height: 60pt)", "PNG" }, "image.typ")
    assert(vim.system({ "typst", "compile", "--format", "png", "image.typ", "docs/test.png" }):wait().code == 0)
    vim.fn.writefile({
        "# Preview",
        "",
        "- [ ] open",
        "  - [X] done",
        "",
        "**bold** _italic_ ~~strike~~ `code` [link](https://example.org) $\\alpha_i^2 \\to \\infty$",
        "",
        "> [!NOTE] note",
        "",
        "---",
        "",
        "| 名前 | 数 |",
        "| :---: | ---: |",
        "| A | 123 |",
        "```lua",
        "print('hello')",
        "![code](missing.png)",
        "```",
        "![local](test.png)",
        "",
        "$$",
        "\\frac{a}{b}",
        "$$",
        "",
        "```mermaid",
        "graph LR; A-->B",
        "```",
        "```mermaid",
        "graph LR; C-->D",
        "```",
        "```mermaid",
        "graph LR; A-->B",
        "```",
        "![remote](https://example.org/a.png)",
        "![empty]() ![cdn](//example.org/a.png) ![missing](missing.png)",
        "``![inline](missing.png)``",
        "`span",
        "![multiline](missing.png)`",
        "End",
    }, "docs/test.md")
    vim.cmd.edit("docs/test.md")
    assert(not package.loaded.markdown_preview)
    local calls, killed = {}, {}
    local markdown, failure, pending, workdir
    local ppi
    vim.system = function(args, opts, callback)
        calls[args[1]] = (calls[args[1]] or 0) + 1
        if args[1] == pending then
            workdir = opts.cwd
            return {
                kill = function(_, signal)
                    table.insert(killed, signal)
                    callback({ code = 1, signal = 15, stderr = "canceled" })
                end,
            }
        elseif args[1] == "typst" then
            ppi = tonumber(args[8])
            if failure == "typst" then
                opts.stdin = "#unknown_function()"
            end
        elseif args[1] == failure then
            error("missing " .. failure)
        elseif args[1] == "pandoc" then
            markdown = opts.stdin
        elseif args[1] == "mmdr" then
            assert(args[2] == "-i" and args[4] == "-o" and args[6] == "-e" and args[7] == "png")
            if vim.fn.readfile(args[3])[1] == "broken" then
                return system({ "false" }, opts, callback)
            end
            if vim.fn.executable("mmdr") == 0 then
                return system({ "cp", dir .. "/docs/test.png", args[5] }, opts, callback)
            end
        end
        return system(args, opts, callback)
    end
    output = ""
    vim.cmd.MarkdownTermPreview()
    assert(calls.mmdr == 2 and not calls.pandoc)
    assert(vim.api.nvim_get_current_win() == source)
    local win = vim.fn.win_getid(2)
    local buf = vim.api.nvim_win_get_buf(win)
    assert(vim.bo[buf].filetype == "markdown_preview" and not vim.bo[buf].modifiable)
    local function lines()
        return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    end
    local function pages()
        assert(
            vim.wait(10000, function()
                return #image_ids() > 0
            end),
            table.concat(lines(), "\n"):sub(1, 800)
        )
        local result = image_ids()
        assert(lines()[1]:find("test.md [" .. #result .. "p] 100%", 1, true))
        local marks = vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_get_namespaces().markdown_preview, 0, -1, {})
        assert(#marks == #result)
        for i, id in ipairs(result) do
            assert(tonumber(id) < 0x800000)
            assert(output:find("a=p,i=" .. id .. ",U=1,", 1, true))
            assert(lines()[marks[i][2] + 1]:sub(1, 4) == vim.fn.nr2char(0x10EEEE))
        end
        return result
    end
    ids = pages()
    assert(calls.pandoc == 1 and calls.typst == 1 and calls.mmdr == 2)
    assert(ppi == math.ceil(vim.api.nvim_win_get_width(win) * 9 * 25.4 / 210))
    local diagrams = {}
    for path in markdown:gmatch("!%[mermaid%]%(<(.-)>%)") do
        assert(vim.fn.filereadable(path) == 1)
        table.insert(diagrams, vim.fn.fnamemodify(path, ":t:r"))
    end
    local ab, cd = vim.fn.sha256("graph LR; A-->B"), vim.fn.sha256("graph LR; C-->D")
    assert(vim.deep_equal(diagrams, { ab, cd, ab }))
    for _, part in ipairs({
        "![local](<" .. dir .. "/docs/test.png>)",
        "![mermaid](</",
        "\n[remote](https://example.org/a.png)",
        "[empty]() [cdn](//example.org/a.png) `[Image not found: missing.png]`",
        "``![inline](missing.png)``",
        "`span\n![multiline](missing.png)`",
        "![code](missing.png)",
    }) do
        assert(markdown:find(part, 1, true), part .. "\n" .. markdown)
    end
    vim.cmd("doautocmd BufWritePost")
    vim.wait(300)
    assert(calls.pandoc == 1 and calls.typst == 1)
    vim.api.nvim_set_current_win(win)
    output = ""
    vim.cmd("normal -")
    assert(output:find("a=p,i=" .. ids[1] .. ",", 1, true))
    vim.wait(300)
    assert(#image_ids() == 0 and calls.pandoc == 1 and calls.typst == 1)
    output = ""
    vim.cmd("normal ++++")
    assert(lines()[1]:find("130%%") and output:find("a=p,") and calls.typst == 1)
    assert(vim.wait(5000, function()
        return #image_ids() > 0
    end))
    assert(calls.pandoc == 1 and calls.typst == 2 and calls.mmdr == 2)
    vim.cmd("normal 0")
    output = ""
    vim.api.nvim_win_set_width(win, 32)
    vim.cmd("doautocmd WinResized")
    assert(output:find("U=1,c=32,") and not vim.wo[win].wrap)
    vim.api.nvim_set_current_win(win)
    vim.cmd("normal +")
    assert(lines()[1]:find("110%%") and output:find("U=1,c=35,"))
    vim.cmd("normal --")
    assert(lines()[1]:find("90%%"))
    vim.cmd("normal 0")
    assert(lines()[1]:find("100%%"))
    vim.wait(300)
    assert(#image_ids() == 0 and calls.pandoc == 1 and calls.typst == 2)
    vim.api.nvim_set_current_win(source)
    output = ""
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "# Unsaved" })
    vim.cmd("doautocmd TextChanged")
    assert(vim.wait(5000, function()
        return image_ids()[1] == ids[1]
    end))
    assert(markdown:find("# Unsaved") and calls.mmdr == 2 and ppi == 72)
    vim.api.nvim_set_current_win(win)
    vim.cmd("normal r")
    assert(vim.wait(5000, function()
        return calls.mmdr == 4 and calls.pandoc == 3 and calls.typst == 4
    end))
    vim.api.nvim_set_current_win(source)
    pending = "pandoc"
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "# Pending" })
    vim.cmd.MarkdownTermPreview()
    pending = nil
    output = ""
    vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.fn["repeat"]({ "Paragraph", "" }, 80))
    vim.cmd("doautocmd TextChangedI")
    assert(vim.deep_equal(killed, { "sigterm" }) and vim.fn.isdirectory(workdir) == 0)
    vim.cmd("doautocmd TextChanged")
    ids = pages()
    assert(calls.pandoc == 5)
    assert(#ids >= 2 and ids[1] ~= ids[2])
    vim.api.nvim_win_set_cursor(source, { vim.api.nvim_buf_line_count(0), 0 })
    vim.cmd("doautocmd CursorMoved")
    assert(vim.api.nvim_win_get_cursor(win)[1] == #lines())
    output = ""
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "Different" })
    vim.cmd("doautocmd TextChanged")
    assert(vim.wait(5000, function()
        return #image_ids() > 0
    end))
    assert(vim.deep_equal(image_ids(), { ids[1] }))
    output = ""
    vim.cmd.MarkdownTermPreviewStop()
    released(ids)
    assert(not vim.api.nvim_buf_is_valid(buf))
    output = ""
    vim.cmd.MarkdownTermPreviewToggle()
    buf = vim.fn.winbufnr(2)
    ids = pages()
    failure = "mmdr"
    output = ""
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# Still visible", "~~~mermaid", "broken", "~~~" })
    vim.cmd("doautocmd TextChanged")
    local remaining = pages()
    assert(#remaining == 1 and remaining[1] == ids[1])
    released(vim.list_slice(ids, 2))
    assert(markdown:find("mmdr") and markdown:find("~~~mermaid\nbroken\n~~~", 1, true))
    failure = "pandoc"
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "# Pandoc unavailable" })
    vim.cmd.MarkdownTermPreview()
    assert(vim.wait(5000, function()
        return lines()[1]:find("pandoc")
    end))
    released(remaining)
    failure = "typst"
    output = ""
    local long = vim.fn["repeat"]({ "Paragraph", "" }, 80)
    vim.list_extend(long, { "```mermaid", "graph LR; A-->B", "```" })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, long)
    vim.cmd("doautocmd BufWritePost")
    assert(vim.wait(5000, function()
        return lines()[1]:find("typst:") and lines()[1]:find("error")
    end))
    failure = nil
    vim.api.nvim_set_current_win(vim.fn.win_getid(2))
    vim.cmd("normal r")
    ids = pages()
    assert(#ids >= 2)
    pending, killed = "mmdr", {}
    vim.api.nvim_buf_set_lines(
        vim.api.nvim_win_get_buf(source),
        -1,
        -1,
        false,
        { "```mermaid", "graph LR; C-->D", "```" }
    )
    vim.cmd("normal r")
    assert(vim.fn.isdirectory(workdir) == 1)
    output = ""
    vim.cmd("normal q")
    assert(vim.deep_equal(killed, { "sigterm", "sigterm" }) and vim.fn.isdirectory(workdir) == 0)
    released(ids)
    assert(not vim.api.nvim_buf_is_valid(buf))
    assert(not package.loaded.ipynb_preview)
    local png = vim.base64.encode(vim.fn.readblob("docs/test.png"))
    local notebook = {
        nbformat = 4,
        metadata = { kernelspec = { language = "python", display_name = "Python 3" } },
        cells = {
            {
                cell_type = "markdown",
                attachments = { ["att.png"] = { ["image/png"] = { png } } },
                source = {
                    "# Notebook $x^2$\n\n$$x+y$$\n\n",
                    "| A | B |\n|---|---|\n| 1 | 2 |\n\n",
                    "![local](test.png)\n![attached](attachment:att.png)\n",
                    "![missing](missing.png) ![remote](https://example.org/a.png)\n",
                    "`![inline](missing.png)`\n~~~text\n![code](missing.png)\n~~~\n",
                    "```mermaid\ngraph LR; A-->B\n```",
                },
            },
            {
                cell_type = "code",
                execution_count = 1,
                source = { 'print("```")\n', "print('hello')" },
                outputs = {
                    { output_type = "stream", name = "stdout", text = "old\r\27[32mhel" },
                    { output_type = "stream", name = "stdout", text = { "lo\27[0m" } },
                    { output_type = "stream", name = "stderr", text = "warning" },
                    { output_type = "display_data", data = { ["image/png"] = png, ["text/plain"] = "unused PNG" } },
                    {
                        output_type = "display_data",
                        data = {
                            ["image/svg+xml"] = '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="12"><rect width="40" height="10"/></svg>',
                        },
                    },
                    {
                        output_type = "execute_result",
                        execution_count = 1,
                        data = {
                            ["text/html"] = '<table class="dataframe"><thead><tr><th>Index</th></tr></thead><tbody><tr><td>42</td></tr></tbody></table>',
                            ["text/plain"] = "unused HTML",
                        },
                    },
                    { output_type = "display_data", data = { ["text/html"] = "", ["text/plain"] = "empty fallback" } },
                    { output_type = "display_data", data = { ["text/latex"] = "$\\alpha^2$" } },
                    { output_type = "display_data", data = { ["text/latex"] = "$\\beta$" } },
                    { output_type = "display_data", data = { ["text/markdown"] = "**result**" } },
                },
            },
            {
                cell_type = "code",
                source = "raise ValueError()",
                execution_count = vim.NIL,
                outputs = {
                    {
                        output_type = "error",
                        ename = "ValueError",
                        evalue = "bad",
                        traceback = { "\27[31mtrace\27[0m" },
                    },
                },
            },
            { cell_type = "raw", source = "literal #raw" },
            { cell_type = "markdown", source = "```mermaid\ngraph LR; A-->B\n```\n```python\nx = 1" },
            { cell_type = "markdown", source = "**next cell**" },
        },
    }
    local function save()
        vim.fn.writefile({ vim.json.encode(notebook) }, "docs/test.ipynb")
    end
    save()
    local wrapper, formats, document, cache = vim.system, {}
    calls, killed, pending, output = {}, {}, nil, ""
    vim.system = function(args, opts, callback)
        if args[1] == "pandoc" then
            assert(args[6] == "--sandbox")
            formats[args[3]] = opts.stdin
        elseif args[1] == "typst" then
            document, cache = opts.stdin, opts.cwd
        end
        return wrapper(args, opts, callback)
    end
    local function notebook_pages(zoom)
        assert(vim.wait(10000, function()
            return #image_ids() > 0 or vim.fn.getline(1):find("^ipynb:")
        end))
        local result = image_ids()
        local header = vim.fn.getline(1)
        assert(
            header:find(("test.ipynb [%dp] %d%%"):format(#result, zoom), 1, true),
            table.concat(lines(), "\n"):sub(1, 1200)
        )
        local ns = vim.api.nvim_get_namespaces().ipynb_viewer
        local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
        assert(#marks == #result)
        for i, id in ipairs(result) do
            assert(tonumber(id) >= 0x800000 and tonumber(id) < 0xc00000)
            assert(marks[i][4].hl_group == "KittyGraphicsId" .. id)
            assert(output:find("a=p,i=" .. id .. ",U=1,", 1, true))
            assert(vim.fn.getline(marks[i][2] + 1):sub(1, 4) == vim.fn.nr2char(0x10EEEE))
        end
        return result
    end
    vim.cmd.edit("docs/test.ipynb")
    buf = vim.api.nvim_get_current_buf()
    assert(vim.bo.filetype == "ipynb" and not vim.bo.modifiable and vim.bo.buftype == "nofile")
    assert(not vim.wo.wrap and not vim.wo.number and vim.wo.signcolumn == "no")
    ids = notebook_pages(100)
    assert(calls.pandoc == 3 and calls.typst == 1 and calls.mmdr == 1)
    local md = formats["gfm+tex_math_dollars"]
    assert(formats.html and formats.latex and md:find("**result**", 1, true))
    for _, part in ipairs({
        "![local](<" .. dir .. "/docs/test.png>)",
        "![attached](<" .. cache .. "/",
        "![mermaid](<" .. cache .. "/",
        "`[Image not found: missing.png]`",
        "[remote](https://example.org/a.png)",
        "`![inline](missing.png)`",
        "![code](missing.png)",
        "x = 1\n```\n\nIPYNBCELLMARKER",
    }) do
        assert(md:find(part, 1, true), part)
    end
    for _, part in ipairs({
        "Python 3",
        "In [1]:",
        "In [ ]:",
        "```",
        '"hello"',
        '"warning"',
        "Out[1]:",
        "Index",
        '.png"',
        '.svg"',
        "empty fallback",
        "ValueError: bad",
        '"trace"',
        "literal #raw",
    }) do
        assert(document:find(part, 1, true), part)
    end
    assert(not document:find("unused") and not document:find("IPYNBCELLMARKER"))
    local original = document
    output = ""
    vim.cmd("doautocmd WinResized")
    assert(output == "")
    vim.cmd("normal -")
    vim.wait(250)
    assert(output:find("a=p,") and calls.typst == 1 and #image_ids() == 0)
    output = ""
    vim.cmd("normal ++++")
    assert(output:find("a=p,") and calls.typst == 1)
    assert(vim.deep_equal(notebook_pages(130), ids))
    assert(document == original and calls.typst == 2 and calls.pandoc == 3 and calls.mmdr == 1)
    vim.cmd("normal 0")
    assert(vim.fn.getline(1):find("100%%"))
    notebook.cells[4].source = "changed on disk"
    save()
    output, failure = "", "mmdr"
    vim.cmd("normal r")
    released(ids)
    assert(vim.fn.isdirectory(cache) == 0)
    ids = notebook_pages(100)
    assert(calls.mmdr == 2 and calls.pandoc == 6 and document:find("changed on disk"))
    assert(formats["gfm+tex_math_dollars"]:find("Mermaid rendering failed"))
    output, failure = "", "typst"
    vim.cmd("normal +")
    assert(vim.wait(5000, function()
        return vim.fn.getline(1):find("typst:") and vim.fn.getline(1):find("error")
    end))
    released(ids)
    assert(vim.fn.isdirectory(cache) == 0)
    failure, output = nil, ""
    notebook = {
        worksheets = {
            {
                cells = {
                    {
                        cell_type = "code",
                        input = "v3",
                        outputs = {
                            {
                                output_type = "stream",
                                name = "stdout",
                                text = "first\n" .. ("line\n"):rep(405) .. "last",
                            },
                        },
                    },
                },
            },
        },
    }
    save()
    vim.cmd("normal r")
    ids = notebook_pages(110)
    assert(
        document:find("v3") and document:find("first") and document:find("7 lines omitted") and document:find("last")
    )
    output, pending = "", "typst"
    vim.cmd("normal +")
    assert(vim.wait(3000, function()
        return workdir == cache
    end))
    vim.cmd.bwipeout()
    released(ids)
    assert(vim.deep_equal(killed, { "sigterm" }) and vim.fn.isdirectory(workdir) == 0)
    vim.fn.writefile({ "{oops" }, "docs/bad.ipynb")
    vim.cmd.edit("docs/bad.ipynb")
    assert(vim.fn.getline(1):find("Invalid JSON") and not vim.bo.modifiable)
    vim.cmd.bwipeout()
    vim.system = system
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
