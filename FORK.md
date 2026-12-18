This maintenance fork starts at nvim-lua/plenary.nvim commit
`74b06c6c75e4eeb3108ec01852001636d85a932b`. It carries focused fixes for
downstream Neovim plugins and keeps the Plenary module names and test runner.

The fast-event string fallback fix addresses
[nvim-lua/plenary.nvim#682](https://github.com/nvim-lua/plenary.nvim/issues/682).

The curl tests use curl and a Python 3 standard-library server on an ephemeral
loopback port. The path comparison tests exercise native separator rules on
Windows and literal backslashes on POSIX.

Run `make test` with Neovim, curl, and Python 3 on your PATH. GitHub
Actions tests Neovim 0.12.0, 0.13.0, and nightly on Linux. macOS and
Windows run the suite on stable Neovim. The Windows runner also uses the Unix
command-line utilities included with Git for Windows for process tests.

## Compatibility and deprecation policy

The supported Neovim series are 0.12.x and 0.13.x. Nightly CI provides
early feedback about upcoming API changes. Neovim versions before 0.12
are outside the support window.

The public surface includes documented module names, functions, command
options, callback signatures and return values. Files and fields beginning
with an underscore are implementation details. New code should use
`plenary.async`. The future-based `plenary.async_lib` remains available for
existing plugins and has no scheduled removal.

When deprecating a public API, document its replacement and migration in
the README and here. Keep a compatibility adapter where the two behaviors
can coexist. Announce removals before dropping an API. Document corrections
that require a caller change alongside the fix and cover them in tests.

### Migration notes

- **Path formatting**. Use the return value of `normalize(cwd)` for display.
  It no longer changes the Path's filename. Use `make_relative(cwd)` for
  an in-place conversion. After a directory change, construct a new Path
  if you want to work from the new directory. Previously resolved relative
  Paths and their children keep their original base.

- **Job process IDs**. Previously a numeric field replaced the `pid` method
  after spawn. Change numeric reads from `job.pid` to `job:pid()` or
  `job.process_id`. Both return nil before the first start. Treat a PID as
  information only. Use `job:cancel()` while the calling code owns that run.
- **Manual shutdown**. A live child no longer loses its exit watcher when
  `job:shutdown()` closes the pipes. The Job clears `job.handle` in this case.
  The watcher only collects the old child. It cannot call handlers twice.
  Code that wants to stop a process should call `cancel()` before waiting.
- **Async file errors**. Handle `callback(nil, err)` when an asynchronous
  read fails. The callback now runs on open errors as well as success.
- **Test isolation**. A default child skips user configuration. If a spec
  relies on setup from an init file, pass `minimal_init` or `init` explicitly.
- **Async subscriptions**. Awaiting a listener resumes on the first event.
  Use an explicit recurring callback to consume later events. The caller
  still owns the libuv handle and must stop or close it.
- **Job reuse**. Wait for the previous run to finish before starting another
  on the same object. Close any pipe you pass as a writer. Handle errors
  raised by stream or exit callbacks around `sync()` or `wait()`.
- **Test completion**. Let Busted return normally. Quitting the child from
  an init or spec before the completion record is written fails the run.
- **Context managers**. A generator must yield exactly once. Acquisition and
  cleanup errors now include the original diagnostic. When both the callback
  and cleanup fail, the callback error appears first.
