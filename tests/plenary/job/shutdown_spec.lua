local Job = require "plenary.job"
local python = vim.fn.executable "python3" == 1 and "python3" or "python"

describe("Job shutdown", function()
  it("reaps the old child without signalling it or finishing a replacement run", function()
    -- Both children wait for input. Shutdown sends EOF to the first and the
    -- second cannot finish until the test explicitly releases it.
    local marker = vim.fn.tempname()
    local exits = 0
    local job = Job:new {
      command = python,
      args = {
        "-c",
        [[
import pathlib, sys
print('ready', flush=True)
line = sys.stdin.readline()
if not line:
    pathlib.Path(sys.argv[1]).write_text('EOF')
    sys.exit(7)
print(line.strip())
]],
        marker,
      },
      on_exit = function()
        exits = exits + 1
      end,
    }
    local function start()
      job:start()
      assert.is_true(vim.wait(5000, function()
        return job:result()[1] == "ready"
      end))
    end

    start()
    local first, pid = job.handle, job:pid()
    job:shutdown()
    job:shutdown()
    assert.are.equal(job, job:wait())
    assert.is_false(job:cancel())
    start()
    local second = job.handle
    local reaped = vim.wait(5000, function()
      if not first:is_closing() or not vim.uv.fs_stat(marker) then
        return false
      end
      -- A closed handle alone doesn't prove that the OS collected the child.
      if vim.fn.has "win32" == 1 then
        return true
      end
      local _, _, code = vim.uv.kill(pid, 0)
      return code == "ESRCH"
    end)
    local before = { exits, job.is_shutdown == true, second:is_closing() }
    job:send "released\n"
    job:wait()
    assert.are.same({ "EOF" }, vim.fn.readfile(marker))
    vim.fn.delete(marker)
    assert.is_true(reaped, "the child that received EOF was not reaped")
    assert.are.same({ 1, false, false }, before)
    assert.are.same({ "ready", "released" }, job:result())
    assert.are.equal(2, exits)
    assert.are.equal(0, job.code)
  end)
end)
