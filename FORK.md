This maintenance fork starts at nvim-lua/plenary.nvim commit
`74b06c6c75e4eeb3108ec01852001636d85a932b`. It carries focused fixes for
downstream Neovim plugins and keeps the Plenary module names and test runner.

The fast-event string fallback fix addresses
[nvim-lua/plenary.nvim#682](https://github.com/nvim-lua/plenary.nvim/issues/682).

The curl tests use curl and a Python 3 standard-library server on an ephemeral
loopback port. The path comparison tests exercise native separator rules on
Windows and literal backslashes on POSIX.

Run `make test` with Neovim, curl, and Python 3 on your PATH. The GitHub
Actions matrix includes the minimum supported Neovim on Linux and stable
Neovim on Linux, macOS, and Windows. The Windows runner also uses the Unix
command-line utilities included with Git for Windows for process tests.
