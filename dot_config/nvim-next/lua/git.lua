vim.pack.add({ "https://github.com/lewis6991/gitsigns.nvim" })
require("gitsigns").setup()

vim.keymap.set("n", "<leader>hp", function()
    require("gitsigns").preview_hunk()
end)
