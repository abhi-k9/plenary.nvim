This maintenance fork starts at nvim-lua/plenary.nvim commit
`74b06c6c75e4eeb3108ec01852001636d85a932b`. It carries focused fixes for
downstream Neovim plugins and keeps the Plenary module names and test runner.

See the [contributor guide](CONTRIBUTING.md) for test dependencies, local
commands and [verification jobs](.github/workflows/default.yml).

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
- **HTTP errors**. Read `err.exit` and `err.signal` in `on_error`. The
  diagnostic message omits URLs and raw stderr. Use `err.stderr` privately
  when more detail is needed.
- **Redirects**. The optional `redirect = false` setting adapts
  [arielherself’s #592](https://github.com/nvim-lua/plenary.nvim/pull/592).
  It explicitly disables curl's location handling even with a local curlrc.
  The default still follows redirects. Exercise both paths with the
  loopback server in `tests/plenary/curl_spec.lua`.
- **HTTP headers**. Keep `headers` for legacy formatting or move exact names
  to [`literal_headers`](README.md#plenarycurl). Duplicate final names now
  fail before spawn. This covers [#675](https://github.com/nvim-lua/plenary.nvim/issues/675)
  while retaining the shorthand discussed in [#628](https://github.com/nvim-lua/plenary.nvim/pull/628).
  Verify both tables against the loopback echo fixture in `curl_spec.lua`
  on Windows and POSIX. Check the received fields, including empty values,
  since argv alone cannot show whether curl suppressed a field.
