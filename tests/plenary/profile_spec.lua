describe("profilers", function()
  local path

  before_each(function()
    path = vim.fn.tempname()
  end)

  after_each(function()
    vim.fn.delete(path)
  end)

  -- Stop before the first sample deterministically. Use real output files
  -- and keep the profiler's state local to this test, including its GC hook.
  local function idle_sampler()
    local stops, output = 0, nil
    local chunk = assert(loadfile "lua/plenary/profile/p.lua")
    setfenv(
      chunk,
      setmetatable({
        require = function(name)
          if name == "jit.profile" then
            return {
              start = function() end,
              stop = function()
                stops = stops + 1
              end,
            }
          end
          return require(name)
        end,
        io = {
          stdout = io.stdout,
          open = function(...)
            output = assert(io.open(...))
            return output
          end,
        },
      }, { __index = _G })
    )
    return chunk(), function()
      return stops, io.type(output)
    end
  end

  it("closes empty ordinary and flamegraph reports exactly once, including on reuse", function()
    local sampler, status = idle_sampler()
    for i, mode in ipairs { "f", "G", "f" } do
      sampler.start(mode, path)
      collectgarbage "collect" -- a previous run must not finalize this one
      local previous, active = status()
      assert.are.equal(i - 1, previous)
      assert.are.equal("file", active)
      sampler.stop()
      sampler.stop()
      local stops, handle = status()
      assert.are.equal(i, stops)
      assert.are.equal("closed file", handle)
      assert.are.same(mode == "G" and {} or { "[No samples collected]" }, vim.fn.readfile(path))
    end
  end)

  it("excludes its own functions and retains other modules named lua_profiler.lua", function()
    local profiler = require "plenary.profile.lua_profiler"
    local measured = assert(loadstring("return 42", "@example/lua_profiler.lua"))
    profiler.start()
    measured()
    profiler.stop()
    profiler.report(path)
    local report = table.concat(vim.fn.readfile(path), "\n")
    assert.is_truthy(report:find("example/lua_profiler", 1, true))
    assert.is_nil(report:find(": stop ", 1, true))
    assert.is_nil(report:find("[C]", 1, true))
  end)
end)
