# plenary.nvim

This maintenance fork provides compatibility fixes and new tools for Neovim
plugins that depend on the `plenary.*` modules. It supports Neovim 0.12.x and
0.13.x. See [FORK.md](FORK.md) for the upstream base and test dependencies.

All the lua functions I don't want to write twice.

> plenary:
>
>     full; complete; entire; absolute; unqualified.

To work on the fork, run a spec from a clean checkout and find the source and
matching tests in the [contributor guide](CONTRIBUTING.md).

## Installation

Use `abhi-k9/plenary.nvim` as the plugin repository, including in dependency
declarations for plugins that use Plenary.

With [lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{ "abhi-k9/plenary.nvim" }
```

With [vim-plug](https://github.com/junegunn/vim-plug)

```vim
Plug 'abhi-k9/plenary.nvim'
```

Once Plenary is on Neovim's runtime path, load the module you need with
`require`. There is no setup call. Try this from Neovim to print the absolute
path of the current directory:

```vim
:lua print(require("plenary.path"):new("."):absolute())
```

## Modules

- [plenary.async](#plenaryasync)
- [plenary.async_lib](#plenaryasync_lib)
- [plenary.job](#plenaryjob)
- [plenary.curl](#plenarycurl)
- [plenary.path](#plenarypath)
- [plenary.scandir](#plenaryscandir)
- [plenary.context_manager](#plenarycontext_manager)
- [plenary.test_harness](#plenarytest_harness)
- [plenary.filetype](#plenaryfiletype)
- [plenary.strings](#plenarystrings)
- [plenary.profile](#plenaryprofile)
- [plenary.popup](#plenarypopup)
- [plenary.window](#plenarywindow)
- [plenary.collections](#plenarycollections)

### plenary.async

Use `async.run` to start a coroutine from ordinary Lua. Inside it, a wrapped
libuv call yields until its callback fires, then returns the callback
arguments in order. For example, this reads the size of the current directory's
README. After a libuv callback, `async.util.scheduler()` resumes the coroutine
on Neovim's main loop so it can call editor APIs.

```lua
local async = require("plenary.async")

async.run(function()
  local err, stat = async.uv.fs_stat("README.md")
  async.util.scheduler()
  if err then
    vim.notify(err, vim.log.levels.ERROR)
    return
  end
  vim.notify(("README.md is %d bytes"):format(stat.size))
end)
```

#### Plugins using this

- [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim)
- [vgit.nvim](https://github.com/tanvirtin/vgit.nvim)
- [neogit](https://github.com/TimUntersberger/neogit)
- [neo-tree.nvim](https://github.com/nvim-neo-tree/neo-tree.nvim)

### plenary.async_lib

Please use `plenary.async` instead. This was version 1 and is just here for compatibility reasons.

### plenary.async.control.channel.oneshot

Use a oneshot channel to pass one result from a callback to a coroutine.
The receiver can start waiting before the sender has a value.

```lua
local async = require("plenary.async")
local send, receive = async.control.channel.oneshot()

async.run(function()
  print(receive())
end)
vim.defer_fn(function() send("ready") end, 10)
```

### plenary.async.control.channel.mpsc

Multiple producers can send to the same channel. A single consumer calls
`recv()` inside a coroutine to read messages in send order. An empty channel
waits for the next send, so the consumer needs to know when to stop.

```lua
local async = require("plenary.async")
local sender, receiver = async.control.channel.mpsc()

async.run(function()
  for _ = 1, 2 do
    print(receiver.recv())
  end
end)
sender.send("first")
sender.send("second")
```

### plenary.job

Pass the executable as `command` and each argument as a separate entry in
`args`. The child inherits Neovim's environment when you omit `env`. Supplying
`env` replaces the child environment. To override one variable while keeping
the others, get a copy with `vim.fn.environ()` and change that table.

```lua
local Job = require("plenary.job")
local job = Job:new({ command = "git", args = { "status", "--short" } })
local lines, code = job:sync()
if code == 0 then
  print(table.concat(lines, "\n"))
else
  print(table.concat(job:stderr_result(), "\n"))
end
```

`sync()` waits for completion and returns recorded stdout lines and the exit
code. Use `job:start()` to keep the editor responsive. Set
`on_stdout(err, line, job)` to consume lines as they arrive or
`on_exit(job, code, signal)` to act on completion. Wrap callbacks that use
main-loop-only editor APIs in `vim.schedule_wrap`.

Call `job:cancel()` to send SIGTERM to a running process. Pass a signal name or
number to use a different signal. It returns true when the signal is sent.
The regular `on_exit(job, code, signal)` callback runs once the child exits.

### plenary.curl

Use `plenary.curl` to make HTTP requests with the `curl` executable. A
synchronous request returns a table with the HTTP status, header lines and
body. Check `status` to handle HTTP errors such as 404. A transfer failure,
such as a connection timeout, raises a Lua error by default.

```lua
local curl = require("plenary.curl")
local response = curl.get("https://example.com/", { timeout = 3000 })
print(response.status, response.body)
```

Timeouts are in milliseconds. Supply `callback = function(response) ... end`
to start the request asynchronously and receive the result later. In that
mode the call returns a running Job. Use `on_error = function(err) ... end`
to handle transfer failures and read the diagnostic from `err.message`.

### plenary.path

Use a `Path` to join components with the platform's path separator. Building
a path does not create the file. For example, from the Plenary checkout:

```lua
local Path = require("plenary.path")
local help_file = Path:new("doc"):joinpath("plenary-test.txt")
if help_file:is_file() then
  print(help_file:absolute())
  print(help_file:read()) -- Synchronously read the entire file as a string.
end
```

### plenary.scandir

`plenary.scandir` is fast recursive file operations. It is similar to unix `find` or `fd` in that it can do recursive scans over a given directory, or a set of directories.

Both `scan_dir` and `scan_dir_async` accept depth, hidden-file, and search
filters. The async scanner calls `on_exit(results, cancelled)` once when it
finishes. If a directory cannot be scanned, it continues with the remaining
directories and reports the error via `on_error(err, path)` when supplied.

```lua
local scan = require "plenary.scandir"
local handle = scan.scan_dir_async(".", {
  depth = 2,
  collect = false,
  on_insert = function(path, kind)
    -- Consume each match. With collect=false, on_exit receives an empty list.
  end,
})
-- Call handle:cancel() when the scan is no longer needed.
```

Async scanner callbacks can run in the libuv context. Use `vim.schedule_wrap` for
callbacks that need Neovim APIs restricted to the main loop.

### plenary.context_manager

Use `with` to close a file after the callback returns or raises an error.
This example reads the first line from the Plenary checkout:

```lua
local context_manager = require("plenary.context_manager")
local with = context_manager.with
local open = context_manager.open

local result = with(open("README.md"), function(reader)
  return reader:read()
end)

assert(result == "# plenary.nvim")
```


### plenary.test_harness

Plenary runs Busted-style `*_spec.lua` files in separate Neovim processes.
Run `:PlenaryBustedFile %` for the current spec, or
`:PlenaryBustedDirectory tests` to discover specs recursively. To bind the
current-file runner to a key:

```vim
nmap <leader>t <Plug>PlenaryTestFile
```

In the Plenary checkout, run `make test` for the full suite. For a first spec,
examples of stubs and asynchronous tests, and headless commands, see the
[testing guide](TESTS_README.md). The command options, including name filters,
timeouts and JUnit output, are documented in `:help plenary-test-usage`.

### plenary.filetype

Detection checks the filename first, then its extension. For an existing file
with an unknown extension, it also checks the shebang. A modeline can supply
the type for an unknown or plain-text file. Pass `{ fs_access = false }` to
classify a path using only its name and extension.

- `require'plenary.filetype'.detect(filepath, opts)` applies these rules
- `require'plenary.filetype'.detect_from_extension(filepath)`
- `require'plenary.filetype'.detect_from_name(filepath)`
- `require'plenary.filetype'.detect_from_modeline(filepath)`
- `require'plenary.filetype'.detect_from_shebang(filepath)`

Add filetypes by creating a new file named `~/.config/nvim/data/plenary/filetypes/foo.lua` and register that file with
`:lua require'plenary.filetype'.add_file('foo')`. Content of the file should look like that:
```lua
return {
  extension = {
    -- extension = filetype
    -- example:
    ['jl'] = 'julia',
  },
  file_name = {
    -- special filenames, likes .bashrc
    -- we provide a decent amount
    -- name = filetype
    -- example:
    ['.bashrc'] = 'bash',
  },
  shebang = {
    -- Shebangs are supported as well. Currently we provide
    -- sh, bash, zsh, python, perl with different prefixes like
    -- /usr/bin, /bin/, /usr/bin/env, /bin/env
    -- shebang = filetype
    -- example:
    ['/usr/bin/node'] = 'javascript',
  }
}
```

### plenary.strings

Re-implement VimL funcs to use them in Lua loop.

* `strings.strdisplaywidth`
* `strings.strcharpart`

And some other funcs are here to deal with common problems.

* `strings.truncate`
* `strings.align_str`
* `strings.dedent`

### plenary.profile

Thin wrapper around LuaJIT's [`jit.p` profiler](https://blast.hk/moonloader/luajit/ext_profiler.html).

```lua
require'plenary.profile'.start("profile.log")

-- code to be profiled

require'plenary.profile'.stop()
```

You can use `start("profile.log", {flame = true})` to output the log in a
flamegraph-compatible format. A flamegraph can be created from this using
https://github.com/jonhoo/inferno via
```
inferno-flamegraph profile.log > flame.svg
```
The resulting interactive SVG file can be viewed in any browser.

Status: WIP

### plenary.popup

See [popup documentation](./POPUP.md) for both progress tracking and implemented APIs.

### plenary.window

Window helper functions to wrap some of the more difficult cases. Particularly for floating windows.

Status: WIP

### plenary.collections

Contains pure lua implementations for various standard collections.

```lua
local List = require 'plenary.collections.py_list'

local myList = List { 9, 14, 32, 5 }

for i, v in myList:iter() do
    print(i, v)
end

```

Status: WIP

### Troubleshooting

If you're having trouble / things are hanging / other problems:

```
$ export DEBUG_PLENARY=true
```

This will enable debugging for the plugin.

### plenary.neorocks

DELETED: Please use packer.nvim or other lua-rocks wrapper instead. This no longer exists.

### FAQ

1. Error: Too many open files

- \*nix systems have a setting to configure the maximum amount of open file
  handles. It can occur that the default value is pretty low and that you end up
  getting this error after opening a couple of files. On Linux you can see the
  current limit with `ulimit -n` and set it with `ulimit -n 4096`. If you're on
  macOS the command is `sudo launchctl limit maxfiles 4096 4096`.
