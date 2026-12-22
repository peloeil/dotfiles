vim.loader.enable()

-- ここで読むのは順番に意味があるものだけ。独立した機能は plugin/ に置き、Neovim に読ませる。
-- chezmoi はソースから消したファイルを配置先に残すので、消した機能が動き続けないよう、plugin/ のソースには exact_ を付ける
require("spawn")
require("options")
require("colorscheme")
