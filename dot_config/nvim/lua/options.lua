vim.g.mapleader = " "

-- provider は Python などで書かれた remote plugin を動かす仕組みで、使っていない。
-- has('python3') などが呼ばれるたびに、ホストになれる実行ファイルを起動して探し、終わるまで止まる。
-- python の ftplugin が呼ぶので、そのセッションで最初に .py を開くと約44ms 止まっていた
vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_node_provider = 0
-- remote plugin の一覧を探す処理と、ディレクトリを開く自動コマンドを登録する netrw で、起動のたびに約0.4ms かかる。
-- ディレクトリの表示は本体の nvim.dir が受け持つので netrw は要らず、gzip、tar、zip は圧縮ファイルを開くときに要る
vim.g.loaded_remote_plugins = 1
vim.g.loaded_netrwPlugin = 1

-- 既定では .h を C++ と判定する。vim.filetype.add は vim.filetype を読み込み、
-- ファイルを開かない起動でも約1ms かかるので、判定が参照する変数で指定する
vim.g.filetype_h = "c"

vim.opt.ignorecase = true
vim.opt.smartcase = true

vim.opt.expandtab = true
vim.opt.tabstop = 4
vim.opt.shiftwidth = 4
vim.opt.softtabstop = -1
vim.opt.shiftround = true

vim.opt.number = true
-- 既定の auto では、Git の印や診断が出入りするたびに本文が横に2桁ずれる
vim.opt.signcolumn = "yes"
vim.opt.cursorline = true
vim.opt.wrap = false
vim.opt.scrolloff = 5
vim.opt.sidescrolloff = 10
vim.opt.list = true
vim.opt.listchars = { tab = "|->", trail = "-" }
vim.opt.fillchars:append({ eob = " " })
-- フロートの背景を消しているので、枠がないと LSP のホバーなどが周りと見分けられない
vim.opt.winborder = "single"
vim.opt.winblend = 20
vim.opt.pumblend = 20

vim.opt.undofile = true
-- on のままだと、:w のたびに btrfs の fsync で約6ms 待つ。
-- off で失いうるのは、電源断や OS の異常終了の直前の書き込みだけ
vim.opt.fsync = false
-- マーク、ファイル・コマンド・検索の履歴、レジスタを次の起動に持ち越さない。
-- どれも使っておらず、起動時の読み込みに約1ms、終了時に書き込みがかかる
vim.opt.shada = ""
vim.opt.wildignorecase = true
