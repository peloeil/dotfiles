local api = vim.api
local kg = require("kitty_graphics")
local ns = api.nvim_create_namespace("markdown_preview")
local sessions = {}
local next_id = 0x400000 + vim.fn.getpid() % 0x8000 * 128
local M = {}

local preamble = [[
#set page(paper: "a4", margin: 18mm, fill: white)
#set text(font: ("Liberation Sans", "IPAexGothic", "Libertinus Serif"), size: 10.5pt, fill: rgb("#1f2328"), lang: "ja")
#set par(leading: 0.7em)
#show heading.where(level: 1): set text(size: 1.8em, weight: "bold")
#show heading.where(level: 2): set text(size: 1.45em, weight: "bold")
#show heading.where(level: 3): set text(size: 1.2em, weight: "bold")
#show heading.where(level: 4): set text(size: 1.05em, weight: "bold")
#show heading.where(level: 1): set block(width: 100%, inset: (bottom: 5pt), stroke: (bottom: 1pt + luma(210)))
#show heading.where(level: 2): set block(width: 100%, inset: (bottom: 4pt), stroke: (bottom: 0.5pt + luma(225)))
#show raw: set text(font: ("DejaVu Sans Mono", "IPAexGothic"))
#show raw.where(block: true): it => block(fill: luma(246), radius: 4pt, inset: 8pt, width: 100%, it)
#show raw.where(block: false): it => box(fill: luma(246), radius: 2pt, inset: (x: 3pt, y: 1pt), it)
#show quote: set text(fill: rgb("#59636e"))
#show quote: it => block(stroke: (left: 3pt + luma(180)), inset: (left: 10pt), it.body)
#set table(stroke: 0.5pt + luma(200), fill: (_, y) => if y == 0 { luma(245) }, inset: 6pt)
#let horizontalrule = line(length: 100%, stroke: 0.5pt + luma(200))
#let divider = if "divider" in std { divider } else { () => horizontalrule }
#let link(dest, ..args) = if dest == "" { args.pos().first() } else { std.link(dest, ..args) }

]]

local function image(base, alt, dest, attachment)
    local path = vim.trim(dest:sub(2, -2))
    path = path:match("^<(.-)>") or path:match("^(.-)%s+['\"]") or path
    if path == "" or path:lower():match("^https?://") or path:match("^//") then
        return alt .. dest
    end
    path = vim.uri_decode(path)
    local absolute
    if attachment and vim.startswith(path, "attachment:") then
        absolute = attachment(path:sub(12))
    else
        absolute = path:sub(1, 1) == "/" and path or vim.fs.abspath(vim.fs.joinpath(base, path))
    end
    if not absolute or vim.fn.filereadable(absolute) == 0 then
        return "`[Image not found: " .. path:gsub("`", "'") .. "]`"
    end
    return "!" .. alt .. "(<" .. absolute .. ">)"
end

local function images(text, base, attachment)
    local result, pos = {}, 1
    local function append(chunk)
        local normalized = chunk:gsub("!(%b[])(%b())", function(alt, dest)
            return image(base, alt, dest, attachment)
        end)
        table.insert(result, normalized)
    end
    for first, ticks in text:gmatch("()(`+)") do
        if first >= pos then
            local _, last = text:find("%f[`]" .. ticks .. "%f[^`]", first + #ticks)
            if last then
                append(text:sub(pos, first - 1))
                table.insert(result, text:sub(first, last))
                pos = last + 1
            end
        end
    end
    append(text:sub(pos))
    return table.concat(result)
end

function M.preprocess(lines, base, cache, attachment)
    local chunks, blocks = {}, {}
    local fence, mermaid
    local start = 1
    local function flush(last)
        if last >= start then
            local text = table.concat(lines, "\n", start, last)
            table.insert(chunks, fence and text or images(text, base, attachment))
            start = last + 1
        end
    end
    for i, line in ipairs(lines) do
        local mark, info = line:match("^%s*(```+)%s*(.-)%s*$")
        if not mark then
            mark, info = line:match("^%s*(~~~+)%s*(.-)%s*$")
        end
        if fence then
            if mark and info == "" and vim.startswith(mark, fence) then
                if mermaid then
                    local code = vim.list_slice(lines, start + 1, i - 1)
                    local hash = vim.fn.sha256(table.concat(code, "\n"))
                    local png = cache .. "/" .. hash .. ".png"
                    blocks[png] = blocks[png] or { code = code, indices = {} }
                    table.insert(blocks[png].indices, #chunks + 1)
                end
                flush(i)
                fence = nil
            end
        elseif mark and not (mark:sub(1, 1) == "`" and info:find("`")) then
            flush(i - 1)
            fence, mermaid = mark, info:lower() == "mermaid"
        elseif line == "" then
            flush(i)
        end
    end
    flush(#lines)
    return chunks, blocks, fence
end

local function open(buf)
    local source = api.nvim_get_current_win()
    vim.cmd("botright vsplit")
    local win = api.nvim_get_current_win()
    local preview = api.nvim_create_buf(false, true)
    api.nvim_win_set_buf(win, preview)
    local bo, wo = vim.bo[preview], vim.wo[win]
    bo.buftype, bo.bufhidden, bo.swapfile, bo.modifiable, bo.filetype =
        "nofile", "wipe", false, false, "markdown_preview"
    wo.number, wo.relativenumber, wo.cursorline, wo.signcolumn = false, false, false, "no"
    wo.wrap, wo.list, wo.foldcolumn = false, false, "0"
    api.nvim_set_current_win(source)

    local group = api.nvim_create_augroup("MarkdownTermPreview" .. buf, { clear = true })
    local cache = vim.fn.tempname()
    vim.fn.mkdir(cache)
    local pages, zoom = {}, 100
    local jobs = {}
    local dir, timer, resize_timer, ppi, pending_ppi, win_width
    local last_md_hash, last_typst, rendered_tick

    local function set_lines(lines)
        bo.modifiable = true
        api.nvim_buf_set_lines(preview, 0, -1, false, lines)
        bo.modifiable = false
        api.nvim_buf_clear_namespace(preview, ns, 0, -1)
    end

    local function follow()
        if
            #pages == 0
            or not api.nvim_win_is_valid(win)
            or not api.nvim_win_is_valid(source)
            or api.nvim_win_get_buf(source) ~= buf
        then
            return
        end
        local ratio = (api.nvim_win_get_cursor(source)[1] - 1) / math.max(1, api.nvim_buf_line_count(buf) - 1)
        local row = 2 + math.floor(ratio * (api.nvim_buf_line_count(preview) - 2))
        if api.nvim_win_get_cursor(win)[1] ~= row then
            api.nvim_win_set_cursor(win, { row, 0 })
        end
    end

    local function geometry()
        local cw, ch = kg.cell_pixel_size()
        cw, ch = cw or 9, ch or 18
        local width = api.nvim_win_get_width(win)
        local ratio = 297 / 210 * cw / ch
        local cols =
            math.max(1, math.floor(math.min(width * zoom / 100, math.max(width, kg.max_rows), kg.max_rows / ratio)))
        return math.max(72, math.ceil(cols * cw * 25.4 / 210)),
            cols,
            math.min(kg.max_rows, math.ceil(cols * ratio)),
            width
    end

    local function layout()
        local resolution, cols, rows, width = geometry()
        win_width = width
        if #pages == 0 then
            return resolution
        end
        local name = vim.fn.fnamemodify(api.nvim_buf_get_name(buf), ":t"):gsub("[\r\n]", " ")
        local lines = { ("%s [%dp] %d%%  +/-/0: zoom  r: reload  q: quit"):format(name, #pages, zoom) }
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
            api.nvim_buf_set_extmark(preview, ns, page.start, 0, {
                end_row = page.start + rows,
                hl_group = kg.hl_group(page.id),
            })
        end
        follow()
        return resolution
    end

    local function trim(count)
        while #pages > count do
            kg.emit(kg.delete_image(table.remove(pages).id))
        end
    end

    local function upload(dir)
        local files = vim.fn.readdir(dir, [[v:val =~ '^page-\d\+\.png$']])
        table.sort(files)
        trim(#files)
        for i, file in ipairs(files) do
            local png = vim.fn.readblob(dir .. "/" .. file)
            local hash = vim.fn.sha256(png)
            local page = pages[i]
            if not page then
                page = { id = next_id }
                next_id = 0x400000 + (next_id + 1) % 0x400000
                pages[i] = page
            end
            if page.hash ~= hash then
                kg.emit(kg.transmit_png(page.id, png))
                page.hash, page.cols = hash, nil
            end
        end
        layout()
    end

    local function cleanup()
        if dir then
            vim.fn.delete(dir, "rf")
            dir, pending_ppi = nil, nil
        end
    end

    local function cancel_resize()
        if resize_timer then
            vim.fn.timer_stop(resize_timer)
            resize_timer = nil
        end
    end

    local function cancel()
        cancel_resize()
        if timer then
            vim.fn.timer_stop(timer)
            timer = nil
        end
        for job in pairs(jobs) do
            job:kill("sigterm")
            jobs[job] = nil
        end
        cleanup()
    end

    local function render()
        cancel()
        -- 終了待ちのプロセスや前回の余剰ページを次の出力に混ぜない。
        dir = vim.fn.tempname()
        vim.fn.mkdir(dir)
        pending_ppi = geometry()
        local tick = vim.b[buf].changedtick
        local base = vim.fs.dirname(api.nvim_buf_get_name(buf)) or vim.fn.getcwd()
        local chunks, blocks = M.preprocess(api.nvim_buf_get_lines(buf, 0, -1, false), base, cache)

        local function run(args, stdin, done)
            local ok, proc
            local function finish(res)
                if proc and not jobs[proc] then
                    return
                end
                if proc then
                    jobs[proc] = nil
                end
                if res.code == 0 and res.signal == 0 then
                    done(res.stdout)
                elseif args[1] == "mmdr" then
                    done(nil)
                else
                    trim(0)
                    set_lines(vim.split(args[1] .. ": " .. vim.trim(res.stderr), "\n"))
                    cleanup()
                end
            end
            ok, proc = pcall(vim.system, args, { stdin = stdin, cwd = dir }, vim.schedule_wrap(finish))
            if ok then
                jobs[proc] = true
            else
                local message = tostring(proc)
                proc = nil
                finish({ code = 1, stderr = message })
            end
        end

        local function compile(typst)
            local args = {
                "typst",
                "compile",
                "--root",
                "/",
                "--format",
                "png",
                "--ppi",
                tostring(pending_ppi),
                "-",
                dir .. "/page-{0p}.png",
            }
            run(args, preamble .. typst, function()
                upload(dir)
                ppi, rendered_tick = pending_ppi, tick
                cleanup()
            end)
        end

        local function convert()
            local md = table.concat(chunks, "\n")
            local hash = vim.fn.sha256(md)
            if hash == last_md_hash then
                return compile(last_typst)
            end
            local args = { "pandoc", "-f", "gfm+tex_math_dollars", "-t", "typst", "--sandbox" }
            run(args, md, function(typst)
                last_md_hash, last_typst = hash, typst
                compile(typst)
            end)
        end
        -- 起動失敗時は同期的に完了するため、先に総数を確定する。
        local remaining = vim.tbl_count(blocks)
        if remaining == 0 then
            return convert()
        end
        for png, block in pairs(blocks) do
            local function replace(ok)
                for _, index in ipairs(block.indices) do
                    chunks[index] = ok and "![mermaid](<" .. png .. ">)"
                        or "**mmdr: Mermaid rendering failed**\n\n" .. chunks[index]
                end
                remaining = remaining - 1
                if remaining == 0 then
                    convert()
                end
            end
            if vim.fn.filereadable(png) == 1 then
                replace(true)
            else
                local idx = block.indices[1]
                local input, output = dir .. "/in-" .. idx .. ".mmd", dir .. "/out-" .. idx .. ".png"
                vim.fn.writefile(block.code, input)
                run({ "mmdr", "-i", input, "-o", output, "-e", "png" }, nil, function(result)
                    replace(result and vim.fn.rename(output, png) == 0)
                end)
            end
        end
    end

    local function refresh(event)
        if event and event.event == "WinResized" and win_width == api.nvim_win_get_width(win) then
            return
        end
        local resolution = layout()
        cancel_resize()
        if not timer and resolution > (pending_ppi or ppi or 0) then
            resize_timer = vim.fn.timer_start(120, render)
        end
    end

    local function stop(unloading)
        sessions[buf] = nil
        api.nvim_del_augroup_by_id(group)
        cancel()
        trim(0)
        vim.fn.delete(cache, "rf")
        if not unloading then
            api.nvim_buf_delete(preview, { force = true })
        end
    end

    sessions[buf] = { render = render, stop = stop }
    api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufWritePost" }, {
        group = group,
        buffer = buf,
        callback = function(event)
            if event.event == "BufWritePost" and vim.b[buf].changedtick == rendered_tick then
                return
            end
            cancel()
            timer = vim.fn.timer_start(120, render)
        end,
    })
    api.nvim_create_autocmd("CursorMoved", {
        group = group,
        buffer = buf,
        callback = function()
            source = api.nvim_get_current_win()
            follow()
        end,
    })
    api.nvim_create_autocmd({ "VimResized", "WinResized" }, { group = group, callback = refresh })
    for _, target in ipairs({ buf, preview }) do
        api.nvim_create_autocmd("BufUnload", {
            group = group,
            buffer = target,
            callback = function(event)
                stop(event.buf == preview)
            end,
        })
    end
    for key, delta in pairs({ ["+"] = 10, ["="] = 10, ["-"] = -10, ["0"] = 0 }) do
        vim.keymap.set("n", key, function()
            zoom = delta == 0 and 100 or math.max(40, math.min(200, zoom + delta))
            refresh()
        end, { buffer = preview, nowait = true })
    end
    vim.keymap.set("n", "q", stop, { buffer = preview })
    vim.keymap.set("n", "r", function()
        vim.fn.delete(cache, "rf")
        vim.fn.mkdir(cache)
        last_md_hash, last_typst, rendered_tick, ppi = nil, nil, nil, nil
        render()
    end, { buffer = preview })
    set_lines({ "Loading Markdown..." })
    render()
end

function M.command(buf, action)
    local session = sessions[buf]
    if session then
        if action == "" then
            session.render()
        else
            session.stop()
        end
    elseif action ~= "Stop" then
        open(buf)
    end
end

return M
