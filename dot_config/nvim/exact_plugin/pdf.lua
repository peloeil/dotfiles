local ns = vim.api.nvim_create_namespace("pdf_viewer")
local capacity = 5

local function open_pdf(event)
    local kg = require("kitty_graphics")
    local buf = event.buf
    local path = vim.api.nvim_buf_get_name(buf)
    local name = vim.fn.fnamemodify(path, ":t"):gsub("[\r\n]", " ")
    -- Typst のページ番号や他の tmux ペインの PDF と画像 ID が重ならないようにする
    local base = 0x10000 + (vim.fn.getpid() * 257 + buf) % math.floor(0xff0000 / capacity) * capacity
    local page, total, zoom = 1, nil, 100
    local job, loading, requested, reset_cursor
    local cache = {}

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

    local function layout(image, width, cols, cw, ch)
        local ratio = image.aspect * cw / ch
        -- 行番号の結合文字が尽きると下端が欠けるので、幅も合わせて縮める
        cols = math.max(1, math.min(cols, math.floor(kg.max_rows / ratio)))
        local rows = math.min(kg.max_rows, math.ceil(cols * ratio))
        if image.cols ~= cols or image.rows ~= rows then
            kg.emit(kg.place_unicode(image.id, cols, rows))
            image.cols, image.rows = cols, rows
        end
        local lines = kg.placeholder_lines(cols, rows, cols > width)
        table.insert(
            lines,
            1,
            ("%s [%d/%d] %d%%  n/p: page  gp: goto  +/-/0: zoom  r: reload"):format(name, page, total, zoom)
        )
        set_lines(lines)
        vim.api.nvim_buf_set_extmark(buf, ns, 1, 0, { end_row = #lines, hl_group = kg.hl_group(image.id) })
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
        for _, image in ipairs(cache) do
            kg.emit(kg.delete_image(image.id))
        end
        cache = {}
    end

    local function run(args, target, pixels, callback)
        cancel()
        local function fail(message)
            if not target or target == page then
                set_lines({ args[1] .. ": " .. vim.trim(message):gsub("[\r\n]+", " ") })
            end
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

    local function find(target)
        for i, image in ipairs(cache) do
            if image.page == target then
                return image, i
            end
        end
    end

    local refresh
    local function load(target, pixels)
        -- 先読み中にそのページへ移動したら、同じ変換の完了を待つ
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
            local old, index = find(target)
            if old or #cache == capacity then
                old = table.remove(cache, index or 1)
                kg.emit(kg.delete_image(old.id))
            end
            local id = old and old.id or base + #cache
            kg.emit(kg.transmit_png(id, png))
            table.insert(cache, { id = id, page = target, pixels = pixels, aspect = dimension(21) / dimension(17) })
            if page == target then
                refresh()
            end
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
        local image, index = find(page)
        if image then
            table.insert(cache, table.remove(cache, index))
            layout(image, width, cols, cw, ch)
            if reset_cursor then
                for _, view in ipairs(vim.fn.win_findbuf(buf)) do
                    vim.api.nvim_win_set_cursor(view, { 1, 0 })
                end
                reset_cursor = false
            end
        end
        if not image or image.pixels < pixels then
            load(page, pixels)
        elseif page < total and not find(page + 1) then
            load(page + 1, pixels)
        else
            cancel()
        end
    end

    local function render(target)
        if not total or not vim.api.nvim_buf_is_loaded(buf) then
            return
        end
        page = math.max(1, math.min(total, target))
        reset_cursor = true
        refresh()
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
            render(page)
        end)
    end

    local function map(keys, callback)
        for _, key in ipairs(keys) do
            vim.keymap.set("n", key, callback, { buffer = buf, nowait = true })
        end
    end
    map({ "n", "<PageDown>" }, function()
        render(page + 1)
    end)
    map({ "p", "<PageUp>" }, function()
        render(page - 1)
    end)
    map({ "gg" }, function()
        render(1)
    end)
    map({ "G" }, function()
        render(total)
    end)
    map({ "gp" }, function()
        vim.ui.input({ prompt = "Page: " }, function(input)
            if input and input:match("^%d+$") then
                render(tonumber(input))
            end
        end)
    end)
    map({ "r" }, reload)
    for key, delta in pairs({ ["+"] = 10, ["="] = 10, ["-"] = -10, ["0"] = 0 }) do
        map({ key }, function()
            zoom = delta == 0 and 100 or math.max(40, math.min(200, zoom + delta))
            refresh()
        end)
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
