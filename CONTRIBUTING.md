# Working on Plenary

## Run a spec from your checkout

You can develop Plenary with a clean Neovim installation. The checkout is a
Neovim runtime directory, so the test runner can load your local changes
without a plugin manager.

1. Install Neovim 0.12.x or 0.13.x and Git. The full suite also uses Make, curl,
   Python 3, Bash, and common Unix utilities. On Windows, run these commands
   from Git Bash with its Unix utilities on PATH. [Test environment](FORK.md)
2. Clone the fork and enter its root. The minimal test configuration adds the
   current directory to Neovim's runtime path.

   ```sh
   git clone https://github.com/abhi-k9/plenary.nvim.git
   cd plenary.nvim
   ```

3. Run the spec for `plenary.functional.partial`. A successful run prints the
   test name and exits with status 0.

   ```sh
   nvim --headless --noplugin -u scripts/minimal.vim \
     -c "PlenaryBustedFile tests/plenary/functional_spec.lua { minimal_init = 'tests/minimal_init.vim' }"
   ```

   Open [the spec](tests/plenary/functional_spec.lua) beside
   [the implementation](lua/plenary/functional.lua). The spec binds first
   zero, then one, then more arguments to the same function. In `bind_n`,
   each closure holds one argument until the final call supplies the rest.
   To rerun a spec interactively, start `nvim --noplugin -u scripts/minimal.vim`
   from this directory, open the spec, and run `:PlenaryBustedFile %`.

4. Run `make test` for the full suite in `tests/plenary/`. Use `make lint`
   with Luacheck installed and `stylua --check .` with StyLua installed for
   the same static checks as CI. For filters, async specs, and reports, see
   the [testing guide](TESTS_README.md).

## Check the development rock

The fork provides an SCM rockspec for local builds. No workflow publishes
tagged rocks. Run `luarocks lint plenary.nvim-scm-1.rockspec` to validate the
metadata and `luarocks make plenary.nvim-scm-1.rockspec` in a disposable LuaRocks
tree to test the checkout. The source URL selects the maintained fork when
LuaRocks fetches the development version.

## Find the implementation and its tests

| If you are changing | Start here | Follow it in |
| --- | --- | --- |
| Process execution and HTTP | [job.lua](lua/plenary/job.lua) tracks child exit and stream completion. [_streams.lua](lua/plenary/job/_streams.lua) handles pipes, line boundaries and limits. [curl.lua](lua/plenary/curl.lua) builds curl arguments and turns its output into a response. | [Job specs](tests/plenary/job_spec.lua) and [curl specs](tests/plenary/curl_spec.lua), which start a loopback [HTTP fixture](tests/fixtures/http_echo.py). |
| Coroutines | [async.lua](lua/plenary/async/async.lua) connects a libuv callback to the next coroutine resume. [_control.lua](lua/plenary/async/_control.lua) builds channels, condition variables and semaphores for both async APIs. Older plugins use the separate [future-based API](lua/plenary/async_lib/init.lua). | [Async specs](tests/plenary/async), grouped by primitive. |
| Paths and directory traversal | [path.lua](lua/plenary/path.lua) exposes Path methods. [_paths.lua](lua/plenary/path/_paths.lua) normalizes names and [_io.lua](lua/plenary/path/_io.lua) owns descriptors and removal. Both entry points in [scandir.lua](lua/plenary/scandir.lua) share the same entry filters. | [Path specs](tests/plenary/path_spec.lua), [I/O regressions](tests/plenary/path_io_spec.lua), [separator cases](tests/plenary/relative_separators_spec.lua), and [scanner specs](tests/plenary/scandir_spec.lua). |
| Text and filetypes | [strings.lua](lua/plenary/strings.lua) works with UTF-8 bytes, characters, and screen columns. [filetype.lua](lua/plenary/filetype.lua) combines name and content lookups. | [String specs](tests/plenary/strings_spec.lua) and [filetype specs](tests/plenary/filetype_spec.lua). |
| Collections | [iterators.lua](lua/plenary/iterators.lua) wraps Lua's generator, parameter, and state. [py_list.lua](lua/plenary/collections/py_list.lua) supplies list operations and iterators. | [Iterator specs](tests/plenary/iterators_spec.lua) and [list specs](tests/plenary/py_list_spec.lua). |
| Popup positioning and borders | [popup.create](lua/plenary/popup/init.lua) coordinates [layout](lua/plenary/popup/_layout.lua) and [selection](lua/plenary/popup/_selection.lua). [border.lua](lua/plenary/window/border.lua) draws the decoration in a second Neovim window. | [Popup specs](tests/plenary/popup_spec.lua) and [supported options](POPUP.md). |
| The test runner | [plenary.vim](plugin/plenary.vim) registers the commands. [test_harness.lua](lua/plenary/test_harness.lua) starts a headless Neovim per spec. Inside the child, [busted.lua](lua/plenary/busted.lua) installs the test globals and runs the file. | [Harness specs](tests/plenary/test_harness_spec.lua) for exit codes and reports, [Busted specs](tests/plenary/simple_busted_spec.lua) for hooks and nesting. |

When debugging a callback, check which event loop context runs it. A libuv
callback can run during a Neovim fast event, where many editor APIs are
unavailable. In a Plenary coroutine, `async.util.scheduler()` resumes on the
editor loop. For an ordinary callback, `vim.schedule_wrap(fn)` schedules
`fn` there. The [async API adapter](lua/plenary/async/api.lua) and the
[test harness](lua/plenary/test_harness.lua) show both patterns.

## Changing a public API

Review the [compatibility policy](FORK.md#compatibility-and-deprecation-policy).
Add a regression spec for the caller-visible result, including the failure
path. Keep LuaLS parameter and return annotations, callback examples and
the migration notes in sync. Use temporary directories for filesystem tests.
Restore stubs, mappings and buffers before another spec can observe them.

## Generated and bundled code

| File | Where to make a change |
| --- | --- |
| [Base filetypes](data/plenary/filetypes/base.lua) | The [Linguist importer](scripts/update_filetypes_from_github.lua) matches GitHub languages to filetypes known to Neovim. Put a hand-maintained mapping in [builtin.lua](data/plenary/filetypes/builtin.lua), which loads afterward. |
| [Vararg rotations](lua/plenary/vararg/rotate.lua) | Edit the [Jinja template](scripts/vararg/rotate.lua). From `scripts/`, run `python3 update_vararg.py` with Jinja2 and `lua-format` installed. The [rotation spec](tests/plenary/rotate_spec.lua) covers generated arities and the general fallback. |
| [Assertion types](lua/plenary/_meta/_luassert.lua) | The [type generator](scripts/generate_luassert_types.lua) reads luassert's registered names to produce editor annotations. Runtime assertions live in the [bundled luassert](lua/luassert/init.lua), with messages provided by [say.lua](lua/say.lua). |

For performance investigations, [plenary.benchmark](lua/plenary/benchmark/init.lua)
times repeated calls and [plenary.profile](lua/plenary/profile.lua) exposes the
bundled LuaJIT sampling profiler. The [large-job experiment](tests/manual/large_job_spec.lua)
runs separately from the automated suite. From the checkout, give it a positive
line count and an optional timeout in milliseconds (default 30000).

```sh
nvim -u NONE -i NONE -l tests/manual/large_job_spec.lua 100000 30000
```

A clean child emits numbered lines. The parent checks their order and count,
discards each line after delivery, and prints elapsed time and lines per
second. A bad argument, timeout, or incomplete output fails the command.
The measurement includes editor startup. Use the same Neovim build, machine,
and line count when comparing runs.

## Interpreting static analysis

Run `make lint` for maintained Plenary sources, specs, manual checks and
executable Lua generators. The rotation template contains Jinja directives.
Lint the generated Lua and run the rotation spec, which checks the order and
count of results with nil arguments on both sides of the arity boundary.

The wider audit command is `luacheck --no-cache lua/ tests/`. The baseline
at `e3f7cfa` produced 165 warnings and zero errors with Luacheck 1.2.0.

| Category | Count | Assessment |
| --- | ---: | --- |
| Genuine defects | 2 | Both W311 assignments hid missing checks. The iterator spec checked the input and discarded the expected result. The benchmark overwrote its completion flag and swallowed failures. Both now check actual output. |
| Obsolete compatibility paths | 0 | No warning justified removing support code. The legacy future API is exercised separately. |
| Intentional test globals | 86 | W113 referred to `a` installed by `add_to_env()`. Only the six specs that call it declare the read-only global. |
| Generator and fixture exceptions | 0 | The template is outside this scan. The generated module and the fixture code need no new exclusions. |
| Style in tests | 18 | Seven unused locals, one unused loop index, seven shadowed locals, one empty branch and two negated equality expressions were simplified. |
| Style in bundled code | 59 | The remaining advisories in luassert and say are 29 long lines, 28 shadowed names and two unused loop indices. The inner bindings are local to their scopes. Keep this code in sync with its upstream sources. |

The broad scan still reports those 59 bundled advisories. Review new findings
separately. The existing profiler exclusions and warning rules are unchanged.

## Fork automation

[Verification](.github/workflows/default.yml) runs on PRs, pushes to `master`
and manual dispatch. It uses read-only repository permissions and uploads
a JUnit report per platform and Neovim version. CI runs `make lint` without
root privileges using Luacheck 1.2.0 and checks formatting with StyLua 2.6.0.
Validate workflow edits with `actionlint`. The fork does not upload the
upstream package to LuaRocks.
