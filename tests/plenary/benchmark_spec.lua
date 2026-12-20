describe("benchmark", function()
  it("handles a single sample and clocks with insufficient resolution", function()
    local chunk = assert(loadfile "lua/plenary/benchmark/init.lua")
    local output
    setfenv(
      chunk,
      setmetatable({
        vim = {
          validate = vim.validate,
          uv = {
            hrtime = function()
              return 42
            end,
          },
        },
        print = function(value)
          output = value
        end,
      }, { __index = _G })
    )
    local bench = chunk()
    local noop = function() end
    local result = bench("clock", { runs = 1, warmup = 0, fun = { { "one", noop }, { "two", noop } } })
    assert.are.equal(0, result[1].stats.std)
    assert.is_nil(output:find "Summary")
  end)

  it("rejects invalid counts before invoking callbacks", function()
    local bench = require "plenary.benchmark"
    local called = false
    for _, opts in ipairs { { runs = 0 }, { runs = 1.5 }, { warmup = -1 } } do
      opts.fun = { {
        "callback",
        function()
          called = true
        end,
      } }
      assert.has_error(function()
        bench("bad", opts)
      end)
    end
    assert.is_false(called)
  end)
end)
