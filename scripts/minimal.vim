" The parent test runner starts with --noplugin. Load the checkout and its
" test commands explicitly so a separate Plenary installation is unnecessary.
set rtp+=.
runtime plugin/plenary.vim
