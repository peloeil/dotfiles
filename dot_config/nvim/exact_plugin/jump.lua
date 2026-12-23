-- オペレーターの後の s は、よく使う d・c・y で surround の ds・cs・ys と重なるので割り当てない
vim.keymap.set({ "n", "x" }, "s", function()
    if not package.loaded["mini.jump2d"] then
        require("mini_nvim")()
        require("mini.jump2d").setup({ mappings = { start_jumping = "" } })
    end
    MiniJump2d.start(MiniJump2d.builtin_opts.single_character)
end, { desc = "Jump to character" })
