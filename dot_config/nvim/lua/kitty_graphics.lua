-- Kitty Graphics Protocol (インライン転送 + Unicode placeholder) と tmux passthrough の共通処理

local M = {}

local PLACEHOLDER = "\xF4\x8E\xBB\xAE" -- U+10EEEE

-- Kitty unicode-placeholder 仕様の行ダイアクリティクス (combining class 230)
local DIACRITICS = {
    "\xCC\x85",
    "\xCC\x8D",
    "\xCC\x8E",
    "\xCC\x90",
    "\xCC\x92",
    "\xCC\xBD",
    "\xCC\xBE",
    "\xCC\xBF",
    "\xCD\x86",
    "\xCD\x8A",
    "\xCD\x8B",
    "\xCD\x8C",
    "\xCD\x90",
    "\xCD\x91",
    "\xCD\x92",
    "\xCD\x97",
    "\xCD\x9B",
    "\xCD\xA3",
    "\xCD\xA4",
    "\xCD\xA5",
    "\xCD\xA6",
    "\xCD\xA7",
    "\xCD\xA8",
    "\xCD\xA9",
    "\xCD\xAA",
    "\xCD\xAB",
    "\xCD\xAC",
    "\xCD\xAD",
    "\xCD\xAE",
    "\xCD\xAF",
    "\xD2\x83",
    "\xD2\x84",
    "\xD2\x85",
    "\xD2\x86",
    "\xD2\x87",
    "\xD6\x92",
    "\xD6\x93",
    "\xD6\x94",
    "\xD6\x95",
    "\xD6\x97",
    "\xD6\x98",
    "\xD6\x99",
    "\xD6\x9C",
    "\xD6\x9D",
    "\xD6\x9E",
    "\xD6\x9F",
    "\xD6\xA0",
    "\xD6\xA1",
    "\xD6\xA8",
    "\xD6\xA9",
    "\xD6\xAB",
    "\xD6\xAC",
    "\xD6\xAF",
    "\xD7\x84",
    "\xD8\x90",
    "\xD8\x91",
    "\xD8\x92",
    "\xD8\x93",
    "\xD8\x94",
    "\xD8\x95",
    "\xD8\x96",
    "\xD8\x97",
    "\xD9\x97",
    "\xD9\x98",
    "\xD9\x99",
    "\xD9\x9A",
    "\xD9\x9B",
    "\xD9\x9D",
    "\xD9\x9E",
    "\xDB\x96",
    "\xDB\x97",
    "\xDB\x98",
    "\xDB\x99",
    "\xDB\x9A",
    "\xDB\x9B",
    "\xDB\x9C",
    "\xDB\x9F",
    "\xDB\xA0",
    "\xDB\xA1",
    "\xDB\xA2",
    "\xDB\xA4",
    "\xDB\xA7",
    "\xDB\xA8",
    "\xDB\xAB",
    "\xDB\xAC",
    "\xDC\xB0",
    "\xDC\xB2",
    "\xDC\xB3",
    "\xDC\xB5",
    "\xDC\xB6",
    "\xDC\xBA",
    "\xDC\xBD",
    "\xDC\xBF",
    "\xDD\x80",
    "\xDD\x81",
    "\xDD\x83",
    "\xDD\x85",
    "\xDD\x87",
    "\xDD\x89",
    "\xDD\x8A",
    "\xDF\xAB",
    "\xDF\xAC",
    "\xDF\xAD",
    "\xDF\xAE",
    "\xDF\xAF",
    "\xDF\xB0",
    "\xDF\xB1",
    "\xDF\xB3",
    "\xE0\xA0\x96",
    "\xE0\xA0\x97",
    "\xE0\xA0\x98",
    "\xE0\xA0\x99",
    "\xE0\xA0\x9B",
    "\xE0\xA0\x9C",
    "\xE0\xA0\x9D",
    "\xE0\xA0\x9E",
    "\xE0\xA0\x9F",
    "\xE0\xA0\xA0",
    "\xE0\xA0\xA1",
    "\xE0\xA0\xA2",
    "\xE0\xA0\xA3",
    "\xE0\xA0\xA5",
    "\xE0\xA0\xA6",
    "\xE0\xA0\xA7",
    "\xE0\xA0\xA9",
    "\xE0\xA0\xAA",
    "\xE0\xA0\xAB",
    "\xE0\xA0\xAC",
    "\xE0\xA0\xAD",
    "\xE0\xA5\x91",
    "\xE0\xA5\x93",
    "\xE0\xA5\x94",
    "\xE0\xBE\x82",
    "\xE0\xBE\x83",
    "\xE0\xBE\x86",
    "\xE0\xBE\x87",
    "\xE1\x8D\x9D",
    "\xE1\x8D\x9E",
    "\xE1\x8D\x9F",
    "\xE1\x9F\x9D",
    "\xE1\xA4\xBA",
    "\xE1\xA8\x97",
    "\xE1\xA9\xB5",
    "\xE1\xA9\xB6",
    "\xE1\xA9\xB7",
    "\xE1\xA9\xB8",
    "\xE1\xA9\xB9",
    "\xE1\xA9\xBA",
    "\xE1\xA9\xBB",
    "\xE1\xA9\xBC",
    "\xE1\xAD\xAB",
    "\xE1\xAD\xAD",
    "\xE1\xAD\xAE",
    "\xE1\xAD\xAF",
    "\xE1\xAD\xB0",
    "\xE1\xAD\xB1",
    "\xE1\xAD\xB2",
    "\xE1\xAD\xB3",
    "\xE1\xB3\x90",
    "\xE1\xB3\x91",
    "\xE1\xB3\x92",
    "\xE1\xB3\x9A",
    "\xE1\xB3\x9B",
    "\xE1\xB3\xA0",
    "\xE1\xB7\x80",
    "\xE1\xB7\x81",
    "\xE1\xB7\x83",
    "\xE1\xB7\x84",
    "\xE1\xB7\x85",
    "\xE1\xB7\x86",
    "\xE1\xB7\x87",
    "\xE1\xB7\x88",
    "\xE1\xB7\x89",
    "\xE1\xB7\x8B",
    "\xE1\xB7\x8C",
    "\xE1\xB7\x91",
    "\xE1\xB7\x92",
    "\xE1\xB7\x93",
    "\xE1\xB7\x94",
    "\xE1\xB7\x95",
    "\xE1\xB7\x96",
    "\xE1\xB7\x97",
    "\xE1\xB7\x98",
    "\xE1\xB7\x99",
    "\xE1\xB7\x9A",
    "\xE1\xB7\x9B",
    "\xE1\xB7\x9C",
    "\xE1\xB7\x9D",
    "\xE1\xB7\x9E",
    "\xE1\xB7\x9F",
    "\xE1\xB7\xA0",
    "\xE1\xB7\xA1",
    "\xE1\xB7\xA2",
    "\xE1\xB7\xA3",
    "\xE1\xB7\xA4",
    "\xE1\xB7\xA5",
    "\xE1\xB7\xA6",
    "\xE1\xB7\xBE",
    "\xE2\x83\x90",
    "\xE2\x83\x91",
    "\xE2\x83\x94",
    "\xE2\x83\x95",
    "\xE2\x83\x96",
    "\xE2\x83\x97",
    "\xE2\x83\x9B",
    "\xE2\x83\x9C",
    "\xE2\x83\xA1",
    "\xE2\x83\xA7",
    "\xE2\x83\xA9",
    "\xE2\x83\xB0",
    "\xE2\xB3\xAF",
    "\xE2\xB3\xB0",
    "\xE2\xB3\xB1",
    "\xE2\xB7\xA0",
    "\xE2\xB7\xA1",
    "\xE2\xB7\xA2",
    "\xE2\xB7\xA3",
    "\xE2\xB7\xA4",
    "\xE2\xB7\xA5",
    "\xE2\xB7\xA6",
    "\xE2\xB7\xA7",
    "\xE2\xB7\xA8",
    "\xE2\xB7\xA9",
    "\xE2\xB7\xAA",
    "\xE2\xB7\xAB",
    "\xE2\xB7\xAC",
    "\xE2\xB7\xAD",
    "\xE2\xB7\xAE",
    "\xE2\xB7\xAF",
    "\xE2\xB7\xB0",
    "\xE2\xB7\xB1",
    "\xE2\xB7\xB2",
    "\xE2\xB7\xB3",
    "\xE2\xB7\xB4",
    "\xE2\xB7\xB5",
    "\xE2\xB7\xB6",
    "\xE2\xB7\xB7",
    "\xE2\xB7\xB8",
    "\xE2\xB7\xB9",
    "\xE2\xB7\xBA",
    "\xE2\xB7\xBB",
    "\xE2\xB7\xBC",
    "\xE2\xB7\xBD",
    "\xE2\xB7\xBE",
    "\xE2\xB7\xBF",
    "\xEA\x99\xAF",
    "\xEA\x99\xBC",
    "\xEA\x99\xBD",
    "\xEA\x9B\xB0",
    "\xEA\x9B\xB1",
    "\xEA\xA3\xA0",
    "\xEA\xA3\xA1",
    "\xEA\xA3\xA2",
    "\xEA\xA3\xA3",
    "\xEA\xA3\xA4",
    "\xEA\xA3\xA5",
}

local CHUNK_SIZE = 4096
M.max_rows = #DIACRITICS

-- tmux の passthrough バッファ上限を避けるため、1 つの APC フレームごとに個別に包む
function M.wrap_tmux(bytes)
    if not vim.env.TMUX or vim.env.TMUX == "" then
        return bytes
    end
    -- APC の本体は制御パラメータと Base64 だけなので、ESC は両端にしかない
    local out, pos = {}, 1
    while true do
        local start = bytes:find("\x1b_G", pos, true)
        local stop = start and bytes:find("\x1b\\", start + 3, true)
        if not stop then
            out[#out + 1] = bytes:sub(pos)
            return table.concat(out)
        end
        out[#out + 1] = bytes:sub(pos, start - 1) .. "\x1bPtmux;\x1b" .. bytes:sub(start, stop) .. "\x1b\\\x1b\\"
        pos = stop + 2
    end
end

function M.emit(bytes)
    if not bytes or bytes == "" then
        return
    end
    vim.api.nvim_ui_send(M.wrap_tmux(bytes))
end

function M.apc(body)
    return "\x1b_G" .. body .. "\x1b\\"
end

function M.transmit_png(image_id, png_bytes)
    local encoded = vim.base64.encode(png_bytes)
    local out = {}
    local prefix = string.format("a=t,f=100,i=%d,q=2,", image_id)
    for offset = 1, #encoded, CHUNK_SIZE do
        local last = offset + CHUNK_SIZE - 1
        local more = last < #encoded and "m=1;" or "m=0;"
        out[#out + 1] = M.apc(prefix .. more .. encoded:sub(offset, last))
        prefix = ""
    end
    return table.concat(out)
end

function M.place_unicode(image_id, cols, rows)
    return M.apc(string.format("a=p,i=%d,U=1,c=%d,r=%d,q=2,m=0;", image_id, cols, rows))
end

function M.delete_image(image_id)
    return M.apc(string.format("a=d,d=I,i=%d,q=2,m=0;", image_id))
end

function M.placeholder_lines(cols, rows, scrollable)
    local lines = {}
    local tail = cols > 1 and string.rep(PLACEHOLDER, cols - 1) or ""
    local max_rows = math.min(rows, #DIACRITICS)
    for r = 1, max_rows do
        local first = PLACEHOLDER .. DIACRITICS[r]
        if scrollable then
            -- 横スクロールで先頭セルが隠れると、行・列を前のセルから推定できない
            local cells = {}
            for c = 1, cols do
                cells[c] = first .. DIACRITICS[c]
            end
            lines[r] = table.concat(cells)
        else
            lines[r] = first .. tail
        end
    end
    return lines
end

function M.hl_group(image_id)
    local name = string.format("KittyGraphicsId%d", image_id)
    vim.api.nvim_set_hl(0, name, { fg = bit.band(image_id, 0xFFFFFF) })
    return name
end

local cell
vim.api.nvim_create_autocmd({ "VimResized", "UIEnter" }, {
    callback = function()
        cell = nil
    end,
})

function M.cell_pixel_size()
    if vim.env.TMUX and vim.env.TMUX ~= "" then
        if cell then
            return cell[1], cell[2]
        end
        local ok, res = pcall(function()
            return vim.system({
                "tmux",
                "display-message",
                "-p",
                "#{client_cell_width} #{client_cell_height} #{window_cell_width} #{window_cell_height}",
            }, { text = true }):wait(200)
        end)
        if ok and res and res.code == 0 and res.stdout then
            for cw, ch in res.stdout:gmatch("(%d+)%s+(%d+)") do
                if tonumber(cw) > 0 and tonumber(ch) > 0 then
                    cell = { tonumber(cw), tonumber(ch) }
                    return cell[1], cell[2]
                end
            end
        end
        cell = {}
    end
    return nil, nil
end

return M
