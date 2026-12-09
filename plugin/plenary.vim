
" Forward the complete argument string so the Lua harness can split a path
" containing spaces from the optional trailing table of test options.
command! -nargs=+ -complete=file PlenaryBustedFile
      \ call luaeval("require('plenary.test_harness').test_file_command(_A)", <q-args>)

command! -nargs=+ -complete=dir PlenaryBustedDirectory
      \ call luaeval("require('plenary.test_harness').test_directory_command(_A)", <q-args>)

nnoremap <Plug>PlenaryTestFile :lua require('plenary.test_harness').test_file(vim.fn.expand("%:p"))<CR>
