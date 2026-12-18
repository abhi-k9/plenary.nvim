" Native -complete=file and -complete=dir also expand %, # and wildcards
" during execution. Keep filename completion separate from argument parsing.
function! s:CompleteFile(lead, line, pos) abort
  return getcompletion(a:lead, 'file')
endfunction
function! s:CompleteDir(lead, line, pos) abort
  return getcompletion(a:lead, 'dir')
endfunction


" Forward the complete argument string so the Lua harness can split a path
" containing spaces from the optional trailing table of test options.
command! -nargs=+ -complete=customlist,<SID>CompleteFile PlenaryBustedFile
      \ call luaeval("require('plenary.test_harness').test_file_command(_A)", <q-args>)

command! -nargs=+ -complete=customlist,<SID>CompleteDir PlenaryBustedDirectory
      \ call luaeval("require('plenary.test_harness').test_directory_command(_A)", <q-args>)

nnoremap <Plug>PlenaryTestFile :lua require('plenary.test_harness').test_file(vim.fn.expand("%:p"))<CR>
