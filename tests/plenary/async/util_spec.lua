-- luacheck: read globals a
require("plenary.async").tests.add_to_env()
local block_on = a.util.block_on
local eq = assert.are.same

describe("async await util", function()
  describe("block_on", function()
    a.it("should block_on", function()
      local fn = function()
        a.util.sleep(100)
        return "hello"
      end

      local res = fn()
      eq(res, "hello")
    end)

    a.it("should work even when failing", function()
      local nonleaf = function()
        eq(true, false)
      end

      local stat = pcall(block_on, nonleaf)
      eq(stat, false)
    end)
  end)

  describe("protect", function()
    a.it("should be able to protect a non-leaf future", function()
      local nonleaf = function()
        error "This should error"
        return "return"
      end

      local stat, ret = pcall(nonleaf)
      eq(false, stat)
      assert(ret:match "This should error")
    end)

    a.it("should be able to protect a non-leaf future that does not fail", function()
      local nonleaf = function()
        return "did not fail"
      end

      local stat, ret = pcall(nonleaf)
      eq(stat, true)
      eq(ret, "did not fail")
    end)
  end)

  -- Return the delay from each racer so its result identifies which one finished first.
  local function sleep(msec)
    return function()
      a.util.sleep(msec)
      return msec
    end
  end

  describe("race", function()
    a.it("should return the first result", function()
      local funcs = vim.tbl_map(sleep, { 300, 400, 100, 200 })
      local result = a.util.race(funcs)
      eq(result, 100)
    end)
  end)

  describe("run_first", function()
    a.it("should return the first result", function()
      local async_functions = vim.tbl_map(function(num)
        return function(callback)
          return a.run(sleep(num), callback)
        end
      end, { 300, 400, 100, 200 })
      local result = a.util.run_first(async_functions)
      eq(result, 100)
    end)
  end)
end)

describe("async block_on", function()
  local util = require "plenary.async.util"

  it("reports a timeout", function()
    local ok, err = pcall(util.block_on, function()
      util.sleep(50)
    end, 5)
    assert.is_false(ok)
    assert.is_truthy(err:find("timed out", 1, true))
  end)

  it("preserves errors and trailing nil results", function()
    local ok, err = pcall(util.block_on, function()
      error "future failed"
    end)
    assert.is_false(ok)
    assert.is_truthy(err:find("future failed", 1, true))
    assert.are.equal(
      3,
      select(
        "#",
        util.block_on(function()
          return 1, nil, nil
        end)
      )
    )
  end)
end)

describe("async failures", function()
  for _, name in ipairs { "join", "race" } do
    it("returns the original deferred " .. name .. " error to block_on", function()
      local err = {}
      local ok, result = pcall(block_on, function()
        a.util[name] {
          function()
            a.util.sleep(5)
            error(err, 0)
          end,
        }
      end, 500)
      assert.is_false(ok)
      assert.are.equal(err, result)
    end)
  end
end)
