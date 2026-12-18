local Job = require "plenary.job"
local eq = assert.are.same
local python = vim.fn.executable "python3" == 1 and "python3" or "python"

describe("process streams", function()
  it("discards large output from both streams with handlers disabled", function()
    local job = Job:new {
      command = python,
      args = { "-c", "import sys; sys.stdout.write('a'*1048576); sys.stderr.write('b'*1048576)" },
      enable_handlers = false,
    }
    local lines, code = job:sync()
    eq(nil, lines)
    eq(0, code)
  end)

  it("closes empty input and keeps the process ID accessor callable", function()
    local job = Job:new { command = "cat", writer = {} }
    eq(nil, job:pid())
    local lines, code = job:sync()
    eq(0, code)
    eq({}, lines)
    eq("number", type(job:pid()))
    eq(job.process_id, job:pid())
  end)

  it("caps recording and callbacks before delivering excess lines", function()
    for _, cap in ipairs { 0, 1, 2 } do
      local lines = {}
      local job = Job:new {
        command = "cat",
        writer = "one\ntwo\nthree",
        maximum_results = cap,
        on_stdout = function(_, line)
          table.insert(lines, line)
        end,
      }
      local output = job:sync()
      eq(cap, #output)
      eq(output, lines)
    end
  end)

  it("delivers the last line of a producer before closing the consumer's stdin", function()
    local source = Job:new { command = "cat", writer = "first\nlast" }
    local sink = Job:new { command = "cat", writer = source }
    local output, code = sink:sync()
    eq(0, code)
    eq({ "first", "last" }, output)
    source:wait()
    eq(output, source:result())
  end)

  it("finishes draining after a handler error and raises it to the waiter", function()
    local exits = 0
    local job = Job:new {
      command = "cat",
      writer = "first\nlast\n",
      on_stdout = function(_, line)
        if line == "first" then
          error "reader error"
        end
      end,
      on_exit = function()
        exits = exits + 1
      end,
    }
    assert.has.error_match(function()
      job:sync()
    end, "reader error")
    eq({ "first", "last" }, job:result())
    eq(1, exits)
    assert.is_true(job.handle:is_closing())
  end)

  it("runs the remaining exit callbacks when the first one raises", function()
    local exits = 0
    local job = Job:new {
      command = "cat",
      writer = {},
      on_exit = function()
        error "exit error"
      end,
    }
    job:after(function()
      exits = exits + 1
    end)
    assert.has.error_match(function()
      job:sync()
    end, "exit error")
    eq(1, exits)
    assert.is_true(job.handle:is_closing())
  end)

  it("allows escalation if a child ignores SIGTERM", function()
    if vim.fn.has "win32" == 1 then
      return
    end
    local job = Job:new {
      command = python,
      args = {
        "-c",
        [[import signal, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
print('ready', flush=True)
time.sleep(3)]],
      },
    }
    job:start()
    assert.is_true(vim.wait(1500, function()
      return job:result()[1] == "ready"
    end))
    assert.is_true(job:cancel())
    assert.is_true(job:cancel "sigkill")
    job:wait(1500)
    eq(9, job.signal)
  end)
end)
