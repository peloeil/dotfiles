local api = vim.api
local kg = require("kitty_graphics")
local markdown = require("markdown_preview")
local ns = api.nvim_create_namespace("ipynb_viewer")
local next_id = 0x800000 + vim.fn.getpid() % 0x8000 * 128
local M = {}

local preamble = [[
#set page(paper: "a4", margin: 16mm, fill: white)
#set text(font: ("Liberation Sans", "IPAexGothic", "Libertinus Serif"), size: 10pt, fill: rgb("#1f2328"), lang: "ja")
#set par(leading: 0.65em)
#show heading.where(level: 1): set text(size: 1.7em)
#show heading.where(level: 2): set text(size: 1.35em)
#show heading.where(level: 3): set text(size: 1.15em)
#show raw: set text(font: ("DejaVu Sans Mono", "IPAexGothic"))
#show raw.where(block: false): it => box(fill: luma(246), radius: 2pt, inset: (x: 3pt, y: 1pt), it)
#show quote: it => block(stroke: (left: 3pt + luma(180)), inset: (left: 10pt), text(fill: luma(95), it.body))
#set table(stroke: 0.5pt + luma(200), fill: (_, y) => if y == 0 { luma(245) }, inset: 5pt)
#show figure: set block(breakable: true)
#let horizontalrule = line(length: 100%, stroke: 0.5pt + luma(200))
#let divider = if "divider" in std { divider } else { () => horizontalrule }
#let link(dest, ..args) = if dest == "" { args.pos().first() } else { std.link(dest, ..args) }
#let blue = rgb("#2b6cb0")
#let title(name, kernel, count) = block(width: 100%, fill: rgb("#edf4fc"), inset: 10pt, radius: 4pt)[
  #text(13pt, weight: "bold", fill: blue, name) #h(1fr) #kernel · #count cells
]
#let panel(label, body, accent: luma(170), bg: luma(251)) = block(
  width: 100%, stroke: (left: 2pt + accent), fill: bg, radius: 3pt, inset: 7pt, spacing: 4pt,
)[
  #show raw.where(block: true): it => it
  #if label != "" { block(sticky: true, below: 4pt, text(weight: "bold", fill: accent, label)) }
  #body
]
#let input(label, lang, code) = panel(label, raw(code, lang: lang, block: true), accent: blue, bg: luma(248))
#let failure(label, trace) = panel(label, raw(trace, block: true), accent: rgb("#c53030"), bg: rgb("#fff5f5"))
#let stream(body, err) = if err {
  panel("", body, accent: rgb("#c05621"), bg: rgb("#fffaf0"))
} else { panel("", body) }
#show raw.where(block: true): it => block(fill: luma(248), radius: 3pt, inset: 5pt, width: 100%, it)

]]

local function text(value)
    if type(value) == "table" then
        return table.concat(value)
    end
    return type(value) == "string" and value or ""
end

local function quote(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        return ("\\u{%x}"):format(c:byte())
    end) .. '"'
end

local function clean(s)
    s = s:gsub("\27%][^\7]*\7", ""):gsub("\27%[[0-?]*[ -/]*[@-~]", ""):gsub("\r\n", "\n")
    if s:find("\r") then
        s = s:gsub("[^\n]+", function(line)
            return line:gsub("^.*\r", "")
        end)
    end
    return s
end

local function log(s)
    local lines = vim.split(clean(s), "\n")
    if #lines > 400 then
        return table.concat(lines, "\n", 1, 200)
            .. ("\n... (%d lines omitted) ...\n"):format(#lines - 400)
            .. table.concat(lines, "\n", #lines - 199)
    end
    return table.concat(lines, "\n")
end

local function raw(s)
    return "raw(" .. quote(s) .. ", block: true)"
end

local function count(n)
    return tonumber(n) and tostring(n) or " "
end

local function parse(source)
    local nb = source
    if type(source) == "string" then
        local ok, decoded = pcall(vim.json.decode, source)
        assert(ok, "Invalid JSON: " .. tostring(decoded))
        nb = decoded
    end
    assert(type(nb) == "table", "Invalid notebook")
    local cells = nb.cells or vim.tbl_get(nb, "worksheets", 1, "cells")
    assert(type(cells) == "table" and vim.islist(cells), "Missing notebook cells")
    local meta = nb.metadata or {}
    local kernel = meta.kernelspec or {}
    local lang = kernel.language or vim.tbl_get(meta, "language_info", "name") or "python"
    return cells, lang, kernel.display_name or lang
end

local function image(data, dir)
    for _, pair in ipairs({ { "image/png", "png" }, { "image/jpeg", "jpg" }, { "image/svg+xml", "svg" } }) do
        local mime, ext = unpack(pair)
        if data[mime] then
            local value = text(data[mime])
            local path = dir .. "/img-" .. vim.fn.sha256(value) .. "." .. ext
            if vim.fn.filereadable(path) == 1 then
                return path
            end
            if ext ~= "svg" then
                local ok, bytes = pcall(vim.base64.decode, (value:gsub("%s", "")))
                value = ok and bytes or ""
            end
            if value ~= "" then
                local file = assert(io.open(path, "wb"))
                local written, err = file:write(value)
                file:close()
                assert(written, err)
                return path
            end
        end
    end
end

local gfm = "gfm+tex_math_dollars"

local function convert(format, fragments, run, done)
    local marker = ("IPYNBCELLMARKER%.0f"):format(vim.uv.hrtime())
    local input = {}
    for i, part in ipairs(fragments) do
        if i > 1 then
            local sep = marker .. i .. "END"
            table.insert(input, format == "html" and "<p>" .. sep .. "</p>" or sep)
        end
        table.insert(input, table.concat(part.chunks, "\n"))
    end
    run({ "pandoc", "-f", format, "-t", "typst", "--sandbox" }, table.concat(input, "\n\n"), function(result)
        if result then
            local pieces = vim.split(result, marker .. "%d+END")
            -- 閉じ忘れたフェンスなどで境界が消えたら、別のセルに出力を移さない。
            if #pieces == #fragments then
                for i, piece in ipairs(pieces) do
                    piece = vim.trim(piece)
                    if piece ~= "" and not piece:match("^#block%[%s*%]$") then
                        fragments[i].body = piece
                    end
                end
            end
        end
        done()
    end)
end

local function document(source, path, dir, run, ready)
    local cells, lang, kernel = parse(source)
    local base, name = vim.fs.dirname(path), vim.fs.basename(path)
    local parts = { preamble, ("#title(%s, %s, %d)"):format(quote(name), quote(kernel), #cells) }
    local batches, diagrams = {}, {}
    local function add(part)
        table.insert(parts, part)
    end
    local function fragment(format, value, plain, attachments)
        local part = { chunks = { value }, body = "#" .. raw(log(plain or value)) }
        if format == gfm then
            local blocks, fence
            part.chunks, blocks, fence = markdown.preprocess(vim.split(value, "\n"), base, dir, function(key)
                return attachments and attachments[key] and image(attachments[key], dir)
            end)
            -- 単独ならセル末尾で閉じるフェンスに、後続セルを巻き込ませない。
            if fence then
                table.insert(part.chunks, fence)
            end
            for png, block in pairs(blocks) do
                diagrams[png] = diagrams[png] or { code = block.code, refs = {} }
                table.insert(diagrams[png].refs, { chunks = part.chunks, indices = block.indices })
            end
        end
        batches[format] = batches[format] or {}
        table.insert(batches[format], part)
        add(part)
    end
    local function display(data)
        local png = image(data, dir)
        if png then
            return add("#image(" .. quote(png) .. ")")
        end
        local plain = data["text/plain"] and text(data["text/plain"])
        for _, format in ipairs({ "html", "latex", "markdown" }) do
            local value = data["text/" .. format]
            if value then
                return fragment(format == "markdown" and gfm or format, text(value), plain)
            end
        end
        add("#" .. raw(log(plain or "")))
    end
    local function code(cell)
        local n = cell.execution_count or cell.prompt_number
        local source = text(cell.source or cell.input)
        add(('#input("In [%s]:", %s, %s)'):format(count(n), quote(cell.language or lang), quote(source)))
        local outputs, i = cell.outputs or {}, 1
        while i <= #outputs do
            local out = outputs[i]
            local kind = out.output_type
            i = i + 1
            if kind == "stream" then
                local chunks = { text(out.text) }
                while outputs[i] and outputs[i].output_type == kind and outputs[i].name == out.name do
                    table.insert(chunks, text(outputs[i].text))
                    i = i + 1
                end
                add(("#stream(%s, %s)"):format(raw(log(table.concat(chunks))), tostring(out.name == "stderr")))
            elseif kind == "error" or kind == "pyerr" then
                local label = clean(text(out.ename) .. ": " .. text(out.evalue))
                local trace = out.traceback or {}
                add(
                    ("#failure(%s, %s)"):format(
                        quote(label),
                        quote(log(type(trace) == "table" and table.concat(trace, "\n") or trace))
                    )
                )
            elseif kind == "display_data" or kind == "execute_result" or kind == "pyout" then
                local label = kind == "display_data" and "" or "Out[" .. count(out.execution_count or n) .. "]:"
                add("#panel(" .. quote(label) .. ', accent: rgb("#97512c"))[')
                display(out.data or { ["text/plain"] = out.text })
                add("]")
            end
        end
    end
    for _, cell in ipairs(cells) do
        if cell.cell_type == "markdown" then
            fragment(gfm, text(cell.source), nil, cell.attachments)
        elseif cell.cell_type == "code" then
            code(cell)
        else
            add('#panel("Raw", ' .. raw(text(cell.source)) .. ")")
        end
    end

    local function assemble()
        for i, part in ipairs(parts) do
            if type(part) == "table" then
                parts[i] = part.body
            end
        end
        ready(table.concat(parts, "\n\n"))
    end
    local function batches_ready()
        local remaining = vim.tbl_count(batches)
        if remaining == 0 then
            return assemble()
        end
        for format, fragments in pairs(batches) do
            convert(format, fragments, run, function()
                remaining = remaining - 1
                if remaining == 0 then
                    assemble()
                end
            end)
        end
    end
    local remaining = vim.tbl_count(diagrams)
    if remaining == 0 then
        return batches_ready()
    end
    for png, diagram in pairs(diagrams) do
        local input = png .. ".mmd"
        vim.fn.writefile(diagram.code, input)
        run({ "mmdr", "-i", input, "-o", png, "-e", "png" }, nil, function(result)
            for _, ref in ipairs(diagram.refs) do
                for _, i in ipairs(ref.indices) do
                    ref.chunks[i] = result and vim.fn.filereadable(png) == 1 and "![mermaid](<" .. png .. ">)"
                        or "**mmdr: Mermaid rendering failed**\n\n" .. ref.chunks[i]
                end
            end
            remaining = remaining - 1
            if remaining == 0 then
                batches_ready()
            end
        end)
    end
end

function M.open(buf)
    local path = api.nvim_buf_get_name(buf)
    local name = vim.fs.basename(path):gsub("[\r\n]", " ")
    local bo = vim.bo[buf]
    bo.buftype, bo.bufhidden, bo.swapfile, bo.modifiable, bo.filetype = "nofile", "wipe", false, false, "ipynb"
    local pages, jobs, zoom = {}, {}, 100
    local dir, typst, timer, ppi, pending, width

    local function set_lines(lines)
        bo.modifiable = true
        api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        bo.modifiable = false
        api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end

    local function layout()
        local win = vim.fn.bufwinid(buf)
        width = win == -1 and (width or vim.o.columns) or api.nvim_win_get_width(win)
        local cw, ch = kg.cell_pixel_size()
        cw, ch = cw or 9, ch or 18
        local ratio = 297 / 210 * cw / ch
        local cols =
            math.max(1, math.floor(math.min(width * zoom / 100, math.max(width, kg.max_rows), kg.max_rows / ratio)))
        local target = math.max(72, math.ceil(cols * cw * 25.4 / 210))
        if #pages == 0 then
            return target
        end
        local rows = math.min(kg.max_rows, math.ceil(cols * ratio))
        local lines = { ("%s [%dp] %d%%  +/-/0: zoom  r: reload"):format(name, #pages, zoom) }
        local placeholders = kg.placeholder_lines(cols, rows, cols > width)
        for i, page in ipairs(pages) do
            if i > 1 then
                table.insert(lines, "")
            end
            if page.cols ~= cols or page.rows ~= rows then
                kg.emit(kg.place_unicode(page.id, cols, rows))
                page.cols, page.rows = cols, rows
            end
            page.start = #lines
            vim.list_extend(lines, placeholders)
        end
        set_lines(lines)
        for _, page in ipairs(pages) do
            api.nvim_buf_set_extmark(buf, ns, page.start, 0, {
                end_row = page.start + rows,
                hl_group = kg.hl_group(page.id),
            })
        end
        return target
    end

    local function stop_timer()
        if timer then
            vim.fn.timer_stop(timer)
            timer = nil
        end
    end

    local function clear()
        stop_timer()
        for job in pairs(jobs) do
            job:kill("sigterm")
            jobs[job] = nil
        end
        for _, page in ipairs(pages) do
            kg.emit(kg.delete_image(page.id))
        end
        if dir then
            vim.fn.delete(dir, "rf")
        end
        pages, dir, typst, ppi, pending = {}, nil, nil, nil, nil
    end
    local function fail(message)
        clear()
        set_lines(vim.split("ipynb: " .. vim.trim(tostring(message)), "\n"))
    end

    local function run(args, stdin, done)
        local ok, proc
        local function finish(res)
            if proc and not jobs[proc] then
                return
            end
            if proc then
                jobs[proc] = nil
            end
            local success = res.code == 0 and res.signal == 0
            if not success and args[1] == "typst" then
                return fail("typst: " .. vim.trim(res.stderr))
            end
            local completed, err = pcall(done, success and res.stdout or nil)
            if not completed then
                fail(err)
            end
        end
        ok, proc = pcall(vim.system, args, { cwd = dir, stdin = stdin }, vim.schedule_wrap(finish))
        if ok then
            jobs[proc] = true
        else
            local message = tostring(proc)
            proc = nil
            finish({ code = 1, stderr = message })
        end
    end

    local refresh
    local function compile(target)
        pending = target
        local args = {
            "typst",
            "compile",
            "--root",
            "/",
            "--format",
            "png",
            "--ppi",
            tostring(target),
            "-",
            dir .. "/page-{0p}.png",
        }
        run(args, typst, function()
            local files = vim.fn.readdir(dir, [[v:val =~ '^page-\d\+\.png$']])
            assert(#files > 0, "typst: no pages")
            table.sort(files)
            while #pages > #files do
                kg.emit(kg.delete_image(table.remove(pages).id))
            end
            for i, file in ipairs(files) do
                local png = vim.fn.readblob(dir .. "/" .. file)
                vim.fn.delete(dir .. "/" .. file)
                if not pages[i] then
                    pages[i] = { id = next_id }
                    next_id = 0x800000 + (next_id + 1) % 0x400000
                end
                kg.emit(kg.transmit_png(pages[i].id, png))
                pages[i].cols = nil
            end
            ppi, pending = target, nil
            refresh()
        end)
    end

    refresh = function(event)
        if event and event.event == "WinResized" then
            local win = vim.fn.bufwinid(buf)
            if win == -1 or width == api.nvim_win_get_width(win) then
                return
            end
        end
        local target = layout()
        stop_timer()
        -- 同じ出力先への並行書き込みを避け、完了時にも必要な解像度を見直す。
        if typst and not pending and target > (ppi or 0) then
            timer = vim.fn.timer_start(120, function()
                timer = nil
                compile(target)
            end)
        end
    end

    local function reload()
        clear()
        set_lines({ "Loading notebook: " .. name })
        local file, err = io.open(path, "rb")
        if not file then
            return fail(err)
        end
        local source, read_err = file:read("*a")
        file:close()
        if not source then
            return fail(read_err)
        end
        dir = vim.fn.tempname()
        vim.fn.mkdir(dir)
        local ok, message = pcall(document, source, path, dir, run, function(result)
            typst = result
            compile(layout())
        end)
        if not ok then
            fail(message)
        end
    end

    local opts = { buffer = buf, nowait = true }
    vim.keymap.set("n", "r", reload, opts)
    for key, delta in pairs({ ["+"] = 10, ["="] = 10, ["-"] = -10, ["0"] = 0 }) do
        vim.keymap.set("n", key, function()
            zoom = delta == 0 and 100 or math.max(40, math.min(200, zoom + delta))
            refresh()
        end, opts)
    end
    local group = api.nvim_create_augroup("IpynbViewer" .. buf, { clear = true })
    api.nvim_create_autocmd("BufWinEnter", {
        group = group,
        buffer = buf,
        callback = function()
            local wo = vim.wo
            wo.number, wo.relativenumber, wo.cursorline, wo.signcolumn = false, false, false, "no"
            wo.wrap, wo.list, wo.foldcolumn = false, false, "0"
            refresh()
        end,
    })
    api.nvim_create_autocmd({ "WinResized", "VimResized" }, { group = group, callback = refresh })
    api.nvim_create_autocmd("BufUnload", {
        group = group,
        buffer = buf,
        callback = function()
            clear()
            api.nvim_del_augroup_by_id(group)
        end,
    })
    reload()
end

return M
