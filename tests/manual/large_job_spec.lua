-- From the checkout, run nvim -u NONE -i NONE -l tests/manual/large_job_spec.lua 100000 [timeout-ms]
-- Directory discovery should never start a benchmark.
if rawget(_G, "describe") then
  return
end

local function positive_integer(value, name)
  local n = tonumber(value)
  assert(n and n > 0 and n % 1 == 0, name .. " must be a positive integer")
  return n
end

local count = positive_integer(arg[1], "line count")
local timeout = positive_integer(arg[2] or "30000", "timeout in ms")
assert(not arg[3], "expected line count and optional timeout in ms")
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local Job = require "plenary.job"

-- Stream numbered records directly from a clean child. No filesystem scan,
-- persistent report, or retained copy of the output is needed.
local seen = 0
local job = Job:new {
  command = vim.v.progpath,
  args = {
    "--headless",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "-c",
    string.format([[lua for i = 1, %d do io.write(i, "\n") end]], count),
    "-c",
    "qa!",
  },
  enable_recording = false,
  on_stdout = function(_, line)
    seen = seen + 1
    assert(tonumber(line) == seen, "unexpected output at line " .. seen)
  end,
}

local start = vim.uv.hrtime()
local ok, err = pcall(job.sync, job, timeout)
if not ok then
  if job:cancel "sigkill" then
    job:wait(2000)
  end
  error(err, 0)
end
assert(job.code == 0 and job.signal == 0, "producer failed")
assert(seen == count, "expected " .. count .. " lines, got " .. seen)
local seconds = (vim.uv.hrtime() - start) / 1e9
print(string.format("%d lines in %.3f s (%.0f lines/s)", seen, seconds, seen / seconds))
