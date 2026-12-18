local profile = {}

-- Keep flamegraph output available even when the system LuaJIT package
-- omits jit.p or ships an older version without the G format.
local p = require'plenary.profile.p'

---start profiling using LuaJIT profiler
---@param out name and path of log file
---@param opts table of options
---            flame (bool, default false) write log in flamegraph format
--                   (see https://github.com/jonhoo/inferno)
function profile.start(out, opts)
    out = out or "profile.log"
    opts = opts or {}
    local popts = "10,i1,s,m0"
    if opts.flame then popts = popts .. ",G" end
    p.start(popts, out)
end

---stop profiling
profile.stop = p.stop

--- Return elapsed seconds for all iterations combined, measured with libuv's monotonic clock.
function profile.benchmark(iterations, f, ...)
  local start_time = vim.uv.hrtime()
  for _ = 1, iterations do
    f(...)
  end
  return (vim.uv.hrtime() - start_time) / 1E9
end

return profile
