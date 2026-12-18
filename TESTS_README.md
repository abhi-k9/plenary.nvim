# Testing with Plenary

Plenary provides Busted-style assertions and runs each spec file in its own
Neovim process. Examples in this guide assume the current directory is the
root of your plugin and Plenary is installed.

## Write and run a spec

Save the following as `tests/counter_spec.lua`. The harness discovers files
ending in `_spec.lua`. Each `it` defines one test, and `before_each` sets up
fresh state for each test in the block.

```lua
describe("counter", function()
  local counter

  before_each(function()
    counter = { value = 0 }
  end)

  it("increments the value", function()
    counter.value = counter.value + 1
    assert.equals(1, counter.value)
  end)

  it("starts at zero", function()
    assert.equals(0, counter.value)
  end)
end)
```

In Neovim, open the spec and run `:PlenaryBustedFile %`. From your plugin
root, run the directory headlessly or select one test by its full name:

```sh
nvim --headless -c 'PlenaryBustedDirectory tests'
nvim --headless -c 'PlenaryBustedFile tests/counter_spec.lua { filter = "counter starts at zero" }'
```

The filter is a case-sensitive literal substring and includes the enclosing
`describe` names. A headless run exits with status 0 on success and 1 on
failure. See `:help plenary-test-usage` for child-process configuration,
parallel and sequential execution, timeouts, and JUnit reports.

To test **Plenary itself**, run `make test` from its checkout. This loads the
repository's minimal configuration. For requirements, see [FORK.md](FORK.md).

## Isolate a failure and inspect the report

Children start with `--clean --noplugin` by default. To load a specific setup
without automatic plugin loading, pass `minimal_init`. Use `init` for a full
init file with normal plugin loading. Each child shares its current working
directory with the parent. The harness gives each child a private temporary
directory and disables ShaDa. It inherits the rest of the environment, so
use a disposable HOME and XDG profile for specs that write configuration or
state. To use a worktree as a dependency, add it to the runtime path in both
the parent and the child init. Check the source of the loaded module with
`debug.getinfo(require("plenary.busted").run, "S").source`.

Discovery sorts regular `*_spec.lua` files and skips directory symlinks.
Use a literal path, including spaces and brackets, or `%` for the current
buffer. The optional trailing table is evaluated as Lua. Use trusted options.

In sequential mode, `timeout` applies to each child and `keep_going = false`
stops at the first failure. Parallel mode shares one deadline across the batch.
The harness sends SIGKILL to the timed-out child's private process group on
POSIX. On Windows it uses `taskkill /T /F` for the live process tree, with a
direct kill fallback. It waits briefly for exit and pipe closure before
removing its temporary files.

A zero exit before Busted writes its completion record fails the suite, even
without JUnit. A failed setup skips the test body. Teardowns still run in
declaration order, and a failing teardown does not suppress later cleanups
or the original failure.

From the Plenary checkout, run just the harness tests and inspect the report
with the Python standard library.

```sh
nvim --headless --noplugin -u scripts/minimal.vim \
  -c "PlenaryBustedFile tests/plenary/test_harness_spec.lua { junit = 'results.xml' }"
python3 -c "import xml.etree.ElementTree as ET; print(ET.parse('results.xml').getroot().attrib)"
```

The report records pending cases as skipped tests. An assertion failure
includes its traceback. Spec loading errors and timeouts appear as errors.
When changing report formatting, exercise a failing spec and parse the
actual file. Neovim's line reader can hide invalid bytes in multiline text.

## Detached test helpers

Keep helpers attached unless the test needs to exercise detachment. On POSIX,
passing `detached = true` to `Job:new()` starts the helper in a new session
outside the spec's process group. On Windows, the harness can only target
descendants it can still identify in the live process tree. A helper that
leaves either scope can outlive a failed run. Its creator is responsible
for stopping it.

- **Normal completion or assertion failure.** Keep the Job handle. In
  `after_each`, call `job:cancel()` on a running helper and use a bounded wait
  such as `job:wait(2000)` to confirm exit. A wait timeout raises an error.
  Neither a wait timeout nor `job:shutdown()` terminates the process.
- **Hard timeout.** The harness can kill the spec's Neovim process before
  any teardown runs. Give the detached helper its own time limit or arrange
  for a supervisor outside the spec to stop it. If the helper launches more
  processes, it must also manage their lifetime.

## Test editor interactions

Suppose `lua/example/module.lua` creates a scratch buffer and displays it in
a split:

```lua
local M = {}

function M.open_scratch()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_command("sbuffer " .. buf)
  return buf
end

return M
```

These specs can live in `tests/module_spec.lua`. The first uses a real split
and checks which buffer it displays. The second uses a luassert stub to
capture the command while leaving the editor layout alone. Each test cleans
up its resources in `after_each`, including when an assertion fails.

```lua
local example = require("example.module")
local stub = require("luassert.stub")

describe("open_scratch", function()
  local buf, original_win, command

  before_each(function()
    original_win = vim.api.nvim_get_current_win()
  end)

  after_each(function()
    if command then
      command:revert()
      command = nil
    end
    local win = vim.api.nvim_get_current_win()
    if win ~= original_win then
      vim.api.nvim_win_close(win, true)
    end
    if buf and vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    buf = nil
  end)

  it("displays the scratch buffer in a new window", function()
    buf = example.open_scratch()
    assert.are_not.equal(original_win, vim.api.nvim_get_current_win())
    assert.equals(buf, vim.api.nvim_get_current_buf())
  end)

  it("requests a split for the new buffer", function()
    command = stub(vim.api, "nvim_command")
    buf = example.open_scratch()
    assert.stub(command).was_called_with("sbuffer " .. buf)
    assert.equals(original_win, vim.api.nvim_get_current_win())
  end)
end)
```

## Wait for a callback

A spec runs in a coroutine. When testing an API that calls back later, save
the running coroutine before starting the operation. Yield until the callback
resumes it, then assert on the result inside the test.

```lua
describe("deferred callback", function()
  it("receives the callback value", function()
    local thread = coroutine.running()
    vim.defer_fn(function()
      coroutine.resume(thread, "ready")
    end, 10)
    assert.equals("ready", coroutine.yield())
  end)
end)
```
