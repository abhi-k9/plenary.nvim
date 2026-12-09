" make test passes this init to each child Neovim that executes a spec.
set rtp+=.
runtime plugin/plenary.vim

nnoremap ,,x :luafile %<CR>
