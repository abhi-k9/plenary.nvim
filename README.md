# plenary.nvim

This maintained fork provides Lua utilities and a test runner for Neovim
0.12.x and 0.13.x. See the [compatibility policy and migration notes](FORK.md)
for supported APIs. The [contributor guide](CONTRIBUTING.md) maps each
module to its tests and shows how to run a single spec.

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
- [plenary.log](#plenarylog)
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

A coroutine awaiting `async.uv.listen` or `async.uv.udp_recv_start` receives
only the first event. Pass an explicit callback as the last argument for
repeated events. Stop or close the handle when finished. For requests to
multiple language servers, use `async.lsp.buf_request_all` to collect replies.

### plenary.async_lib

Existing plugins can keep using this future-based API. New plugins should use
`plenary.async`, where calling a wrapped function inside a coroutine waits for
its result without an explicit `await`.

### plenary.async.control.channel.oneshot

Use a oneshot channel to pass one result from a callback to a coroutine.
The receiver can start waiting before the sender has a value. Each endpoint
can be used once. A second receiver raises an error even while the first waits.
The channel preserves the count and order of values, including trailing nils.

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
waits for the next send, so the consumer needs to know when to stop. Use
`receiver.last()` to consume the backlog and return only the newest tuple.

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

Use `job:pid()` or `job.process_id` for the numeric ID after spawning.
On this fork `job.pid` is a method, so a field read gives a function.
The number describes the last spawn, even after completion. Never signal
a saved PID after shutdown. The OS can already have reassigned it.

| Option | Behavior |
| --- | --- |
| `enable_recording = false` | Deliver callbacks without retaining output lines. |
| `enable_handlers = false` | Discard both output streams. Recording must also be off, which is the default in this mode. |
| `maximum_results = n` | Record and deliver up to n lines **per stream**. The child can finish writing excess output without blocking. |
| `writer` | Supply a string, a list of newline-terminated input lines, a pipe, or another Job. An empty list sends EOF immediately. |
| `detached = true` | On POSIX the child starts a new session and process group. The caller owns cleanup. See [Detached test helpers](TESTS_README.md#detached-test-helpers). |

A synchronous timeout reports the executable and deadline. Keep the Job
object private because it can contain arguments, environment variables and
captured output. To stop a timed-out process, cancel it and wait for exit.
Call `job:cancel()` to send SIGTERM to a running process. Pass a signal name or
number to use a different signal. It returns true when the signal is sent.
The regular `on_exit(job, code, signal)` callback runs after child exit and
stream completion. A terminating signal counts as failure even if the exit
code is zero. If a process ignores SIGTERM, `job:cancel("sigkill")` can
escalate. Cancellation targets the current run. If a callback can outlive
that run, capture `local handle = job.handle` after starting it and check
`job.handle == handle` immediately before calling `job:cancel()`.

`job:shutdown()` finishes callbacks and closes pipes without signalling the
process. A child can continue working. If it is still running, the Job releases
its handle to an unreferenced exit watcher. This lets libuv reap the child
without keeping the editor open or completing a later run of the same Job.
After manual shutdown, `wait()` reports Job completion. The child may still be running.
To stop work, use `cancel()` followed by `wait()` instead.

Wait for completion before reusing a Job. A second start while the process
is active raises an error. `Job.chain(...)` installs one continuation per
run. Explicit callbacks added with `job:after(fn)` persist across runs.
A synchronous waiter receives callback exceptions after cleanup. If you
supply an existing stdin pipe as `writer`, you own its closure.

### plenary.log

A logger can write to a file, the console and the quickfix list. By default,
files go to `stdpath("log")` with the plugin name and a `.log` suffix.

```lua
local log = require("plenary.log").new({ plugin = "example", level = "info" })
log.info("Started")
log.lazy_debug(function() return vim.inspect(vim.api.nvim_list_bufs()) end)
log.file_info("Saved to the log only")
```

The lazy function runs only when its level is enabled. A file-only call
respects `use_file` and leaves later console and quickfix settings intact.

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

The `headers` option keeps its shorthand. For example, `content_type`
becomes `Content-Type`. Use `literal_headers` when underscores or spelling
matter. Plenary passes each field directly to curl as one argument.

```lua
local response = curl.get(url, {
  headers = { content_type = "text/plain" },
  literal_headers = { X_TEST = "one", ["X-TEST"] = "two", ["x-Count"] = 0 },
  accept = "application/json",
})
```

Names must be unique ignoring case across both tables and `accept` after
shorthand expansion. A collision raises an error before curl starts.
An empty string in `literal_headers` sends an empty field. In `headers`
or `accept` it keeps curl's default-field suppression behavior. Protocols
such as HTTP/2 can lowercase field names on the wire. Curl follows
redirects by default and can forward custom headers. Set `redirect = false`
to receive the first 3xx response and inspect its `Location` before
deciding whether to send another request.

To upload a file after changing directories, pass a resolved
`plenary.path` object as `in_file`. For example, call `file:is_file()` in
the original directory, then use `curl.post(url, { in_file = file })`.
Use `raw_body` for text that might also be a filename.

Timeouts are in milliseconds. Supply `callback = function(response) ... end`
to start the request asynchronously and receive the result later. In that
mode the call returns a running Job. Use `on_error = function(err) ... end`
to handle transfer failures and read the diagnostic from `err.message`.

For HTTP basic authentication, `auth` accepts a literal `"user:password"`
string, a two-element `{ user, password }` list, or a single-entry map.
Keep secrets out of logs and source files. Prefer the default temporary
header file. An explicit `dump = { "-D", path }` is also temporary and
Plenary deletes that file when the transfer finishes. Choose a fresh path.

Treat `err.stderr`, `dry_run` arguments and raw curl options as sensitive.
A string in `body` can select a local file. Use `raw_body` for literal text.
Only pass trusted curl expressions in `form` and `raw`. Header names must be
HTTP tokens and values must fit on one line.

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

### Which path does an operation use?

A relative Path binds to the working directory on first resolution or I/O.
Children joined to a resolved Path inherit that base. A fresh relative Path
uses the working directory in effect when you first resolve it.

Filesystem calls pass components such as `link/..` to the OS in order. On
POSIX the parent is reached **after** following the link. A missing middle
directory can fail even if removing it and the following `..` would produce
an existing name. Missing leaves still work for creation.

- `p:normalize(cwd)` returns a lexical display string and leaves `p` intact.
  `p:make_relative(cwd)` explicitly rewrites the name in place.
- `p:absolute()` resolves existing relative paths, including their final
  symlink. Absolute paths keep the final link. On POSIX an intermediate
  `..` resolves through the preceding components when possible.
- Use the original Path for `rename` and `rm` to act on the link itself.
  Reads and writes follow the current target each time.

### File operations and errors

| Call | Contract |
| --- | --- |
| `p:read()` and `p:write(text, "w")` | Synchronous operations raise on I/O failures. Use `pcall` where the caller can recover. |
| `p:read(callback)` | The callback receives the data or `nil, err` after cleanup. On platforms that open directories, a non-file descriptor yields an empty string. |
| `p:head(n)`, `p:tail(n)` | Read up to n lines, default 10, omitting one final line feed. A missing last newline preserves the final byte. |
| `p:readbyterange(offset, length)` | Read at most length bytes. Negative offsets count from the end. Range and line queries return nil for missing files and directories. |
| `p:rename { new_name = name }` | Move the entry. Invalid names and existing destinations raise. A failed filesystem operation returns `nil, err` and preserves the original Path. |
| `p:copy { destination = dest, recursive = true }` | Return results keyed by destination Path. Subdirectories contain nested results. Use `override = false` to skip existing files. |
| `p:rm { recursive = true }` | Remove the named tree. Symlinks, including a link at the root, are unlinked as leaves. A filesystem failure returns `nil, err` and may leave a partially removed tree. |

For `copy { destination = dest, interactive = true }`, an existing file
prompts for confirmation. Its result is absent while the prompt is open.
Only the first answer counts. **Yes** attempts a copy using the names
captured at the prompt and the contents at confirmation time. **No** and
cancellation record `false` without touching the destination, even if it
has since disappeared.

Recursive copy rejects a destination inside the source and reports directory
cycles and unreadable subtrees. Earlier copies can remain if a later step
fails. Inspect the result for individual file failures.

The async callback can run during a fast event. To use editor APIs, schedule
the callback on the main loop.

```lua
local Path = require("plenary.path")
Path:new("README.md"):read(vim.schedule_wrap(function(data, err)
  if err then
    vim.notify(err, vim.log.levels.ERROR)
    return
  end
  vim.notify(("Read %d bytes"):format(#data))
end))
```

### plenary.scandir

Pass one root or a list of roots to scan directories in breadth-first order.
`respect_gitignore = true` uses a subset of patterns from each root's
`.gitignore`. The scanner skips ignored subtrees when no negated pattern
can bring a descendant back. Search filters apply to individual results.

Both `scan_dir` and `scan_dir_async` apply depth and ignore rules separately
to each root. Overlapping roots can return a file more than once. Relative roots stay anchored to the starting directory even if a
callback changes the working directory. Results and callbacks retain the
caller's relative spelling. The async scanner calls `on_exit(results, cancelled)` once when it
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
It preserves all callback results, including nil values. Pass a Path to
`open` to keep its resolved base across working directory changes.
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

**Processes deliberately detached from their owning process tree require
explicit cleanup by their creator.** Keep test helpers attached by default.
A hard timeout can stop the test editor before `after_each` runs. See
`:help plenary-test-processes` for cleanup options.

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

Create `data/plenary/filetypes/custom.lua` under a trusted runtime directory,
such as `vim.fn.stdpath("config")`. Register it with
`require("plenary.filetype").add_file("custom")`. The file returns a table.

```lua
return {
  extension = { jl = "julia" },
  file_name = { [".bashrc"] = "bash" },
  shebang = { ["/usr/bin/node"] = "javascript" },
}
```

### plenary.strings

Use `strdisplaywidth` and `strcharpart` for display widths and character
slices. The module also provides `truncate`, `align_str` and `dedent`.
See the [string examples](tests/plenary/strings_spec.lua) for Unicode cases.

### plenary.profile

Plenary bundles a [LuaJIT sampling profiler](lua/plenary/profile/p.lua) so the
same options work across distributions. Call `stop()` before reading the file.
If the run ends before the first sample, a text report says
`[No samples collected]` and a flamegraph file stays empty.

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

### plenary.popup

Use `popup.create` to show text or an existing buffer. The [popup guide](POPUP.md)
covers selection, temporary messages, positioning and border options.

### plenary.window

Use `require("plenary.window.float").centered()` for a centered scratch
window. It returns a table containing `win_id` and `bufnr`. The window's
leave handler deletes the buffer when focus moves away.

### plenary.collections

Use `plenary.collections.py_list` for a list with Python-style methods.

```lua
local List = require("plenary.collections.py_list")
for i, value in List({ 9, 14, 32, 5 }):iter() do
  print(i, value)
end
```

### Troubleshooting

Set `DEBUG_PLENARY=true` before starting Neovim to enable debug-level
logging in `plenary.log`. Unset it after reproducing the problem. Review
the output for private paths and request data before sharing it.

For “Too many open files”, check for unfinished Jobs, pipes or watchers.
Close handles owned by your plugin and limit concurrent work. On Unix,
`ulimit -n` shows the current shell's file descriptor limit.
