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
end)
