local ns = vim.api.nvim_create_namespace("pdf_viewer")
-- 下位は Typst のページ番号、0x400000 からは Markdown、0x800000 からは ipynb が使う
local offset = vim.fn.getpid() * 257 % 0x3f0000

local function next_id()
    local id = 0x10000 + offset
    offset = (offset + 1) % 0x3f0000
    return id
end

local function open_pdf(event)
    local kg = require("kitty_graphics")
    local buf = event.buf
    local path = vim.api.nvim_buf_get_name(buf)
    local name = vim.fn.fnamemodify(path, ":t"):gsub("[\r\n]", " ")
    local pages, total, zoom = {}, nil, 100
    local job, loading, requested

    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "pdf"

    local function set_lines(lines)
        vim.bo[buf].modifiable = true
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        vim.bo[buf].modifiable = false
        vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end

    local function layout(width, target_cols, cw, ch)
        local count = #pages == total and total or ("%d/%d"):format(#pages, total)
        local lines = { ("%s [%sp] %d%%  +/-/0: zoom  r: reload"):format(name, count, zoom) }
        for i, page in ipairs(pages) do
            if i > 1 then
                table.insert(lines, "")
            end
            local ratio = page.aspect * cw / ch
            -- 行番号の結合文字が尽きると下端が欠けるので、幅も合わせて縮める
            local cols = math.max(1, math.min(target_cols, math.floor(kg.max_rows / ratio)))
            local rows = math.min(kg.max_rows, math.ceil(cols * ratio))
            if page.cols ~= cols or page.rows ~= rows then
                kg.emit(kg.place_unicode(page.id, cols, rows))
                page.cols, page.rows = cols, rows
            end
            page.start = #lines
            vim.list_extend(lines, kg.placeholder_lines(cols, rows, cols > width))
        end
        set_lines(lines)
        for _, page in ipairs(pages) do
            vim.api.nvim_buf_set_extmark(buf, ns, page.start, 0, {
                end_row = page.start + page.rows,
                hl_group = kg.hl_group(page.id),
            })
        end
    end

    local function cancel()
        loading = nil
        if job then
            job:kill("sigterm")
            job = nil
        end
    end

    local function clear()
        cancel()
        for _, page in ipairs(pages) do
            kg.emit(kg.delete_image(page.id))
        end
        pages = {}
    end

    local function run(args, target, pixels, callback)
        cancel()
        local function fail(message)
            set_lines({ args[1] .. ": " .. vim.trim(message):gsub("[\r\n]+", " ") })
        end
        local ok, proc
        ok, proc = pcall(
            vim.system,
            args,
            { env = { LC_ALL = "C" } },
            vim.schedule_wrap(function(res)
                if job ~= proc then
                    return
                end
                job, loading = nil, nil
                if res.code ~= 0 or res.signal ~= 0 then
                    fail(res.stderr)
                    return
                end
                callback(res.stdout, fail)
            end)
        )
        if ok then
            job, loading, requested = proc, target, pixels
        else
            fail(tostring(proc))
        end
    end

    local refresh
    local function load(target, pixels)
        if loading == target and requested >= pixels then
            return
        end
        local args = {
            "pdftoppm",
            "-png",
            "-scale-to-x",
            tostring(pixels),
            "-scale-to-y",
            "-1",
            "-singlefile",
            "-f",
            tostring(target),
            path,
        }
        run(args, target, pixels, function(png, fail)
            if #png < 24 or png:sub(1, 8) ~= "\x89PNG\r\n\x1a\n" then
                fail("invalid PNG")
                return
            end
            local function dimension(i)
                local a, b, c, d = png:byte(i, i + 3)
                return ((a * 256 + b) * 256 + c) * 256 + d
            end
            local id = pages[target] and pages[target].id or next_id()
            kg.emit(kg.transmit_png(id, png))
            pages[target] = { id = id, pixels = pixels, aspect = dimension(21) / dimension(17) }
            refresh()
        end)
    end

    refresh = function()
        local win = vim.fn.bufwinid(buf)
        if not total or win == -1 then
            return
        end
        local cw, ch = kg.cell_pixel_size()
        cw, ch = cw or 9, ch or 18
        local width = vim.api.nvim_win_get_width(win)
        local cols = math.max(1, math.floor(math.min(width * zoom / 100, math.max(width, kg.max_rows))))
        -- 幅に合わせて縦にスクロールするので、高さは PDF の縦横比に任せる
        local pixels = cols * cw
        layout(width, cols, cw, ch)
        for target = 1, total do
            local page = pages[target]
            if not page or page.pixels < pixels then
                load(target, pixels)
                return
            end
        end
        cancel()
    end

    local function reload()
        clear()
        total = nil
        set_lines({ "Loading PDF: " .. name })
        run({ "pdfinfo", path }, nil, nil, function(info)
            total = tonumber(info:match("\nPages:%s*(%d+)"))
            if not total or total < 1 then
                total = nil
                set_lines({ "pdfinfo: missing page count" })
                return
            end
            refresh()
        end)
    end

    local opts = { buffer = buf, nowait = true }
    vim.keymap.set("n", "r", reload, opts)
    for key, delta in pairs({ ["+"] = 10, ["="] = 10, ["-"] = -10, ["0"] = 0 }) do
        vim.keymap.set("n", key, function()
            zoom = delta == 0 and 100 or math.max(40, math.min(200, zoom + delta))
            refresh()
        end, opts)
    end

    local group = vim.api.nvim_create_augroup("PdfViewer" .. buf, { clear = true })
    vim.api.nvim_create_autocmd("BufWinEnter", {
        group = group,
        buffer = buf,
        callback = function()
            vim.wo.number = false
            vim.wo.relativenumber = false
            vim.wo.cursorline = false
            vim.wo.signcolumn = "no"
            vim.wo.wrap = false
            refresh()
        end,
    })
    vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, { group = group, callback = refresh })
    vim.api.nvim_create_autocmd("BufUnload", {
        group = group,
        buffer = buf,
        callback = function()
            clear()
            vim.api.nvim_del_augroup_by_id(group)
        end,
    })
    reload()
end

vim.api.nvim_create_autocmd("BufReadCmd", {
    group = vim.api.nvim_create_augroup("__pdf_viewer", { clear = true }),
    pattern = "*.pdf",
    callback = open_pdf,
})
