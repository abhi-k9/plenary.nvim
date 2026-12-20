local context_manager = require "plenary.context_manager"
local debug_utils = require "plenary.debug_utils"
local Path = require "plenary.path"

local with = context_manager.with
local open = context_manager.open

-- Locate the fixture relative to the spec itself so it works from another cwd.
local README_STR_PATH = vim.fn.fnamemodify(debug_utils.sourced_filepath(), ":h:h:h") .. "/README.md"
local README_FIRST_LINE = "# plenary.nvim"

describe("context_manager", function()
  it("preserves multiple results and nil values through cleanup", function()
    local manager = { enter = function() end, exit = function() end }
    local packed = require("plenary.tbl").pack(with(manager, function()
      return nil, false, "value", nil
    end))
    assert.are.same({ n = 4, [2] = false, [3] = "value" }, packed)
  end)

  it("works with objects", function()
    local obj_manager = {
      enter = function(self)
        self.result = 10
        return self.result
      end,

      exit = function() end,
    }

    local result = with(obj_manager, function(obj)
      return obj
    end)

    assert.are.same(10, result)
    assert.are.same(obj_manager.result, result)
  end)

  it("works with coroutine", function()
    local co = function()
      coroutine.yield(10)
    end

    local result = with(co, function(obj)
      return obj
    end)

    assert.are.same(10, result)
  end)

  it("does not work with coroutine with extra yields", function()
    local co = function()
      coroutine.yield(10)

      -- Can't yield twice. That'd be bad and wouldn't make any sense.
      coroutine.yield(10)
    end

    assert.has.error_match(function()
      with(co, function(obj)
        return obj
      end)
    end, "Should not yield anymore, otherwise that would make things complicated")
  end)

  it("reads from files with open", function()
    local result = with(open(README_STR_PATH), function(reader)
      return reader:read()
    end)

    assert.are.same(result, README_FIRST_LINE)
  end)

  it("reads from Paths with open", function()
    local p = Path:new(README_STR_PATH)

    local result = with(open(p), function(reader)
      return reader:read()
    end)

    assert.are.same(result, README_FIRST_LINE)
  end)

  it("calls exit on error with objects", function()
    local entered = false
    local exited = false
    local obj_manager = {
      enter = function(self)
        entered = true
      end,

      exit = function(self)
        exited = true
      end,
    }

    assert.has.error_match(function()
      with(obj_manager, function(obj)
        assert(false, "failed in callback")
      end)
    end, "failed in callback")

    assert.is["true"](entered)
    assert.is["true"](exited)
  end)

  it("calls exit on error with coroutines", function()
    local entered = false
    local exited = false
    local co = function()
      entered = true
      coroutine.yield(nil)

      exited = true
    end

    assert.has.error_match(function()
      with(co, function(obj)
        assert(false, "failed in callback")
      end)
    end, "failed in callback")

    assert.is["true"](entered)
    assert.is["true"](exited)
  end)

  it("fails from enter error with objects", function()
    local exited = false
    local obj_manager = {
      enter = function(self)
        assert(false, "failed in enter")
      end,

      exit = function(self)
        exited = true
      end,
    }

    local ran_callback = false
    assert.has.error_match(function()
      with(obj_manager, function(obj)
        ran_callback = true
      end)
    end, "failed in enter")

    assert.is["false"](ran_callback)
    assert.is["false"](exited)
  end)

  it("fails from enter error with coroutines", function()
    local exited = false
    local co = function()
      assert(false, "failed in enter")
      coroutine.yield(nil)

      exited = true
    end

    local ran_callback = false
    assert.has.error_match(function()
      with(co, function(obj)
        ran_callback = true
      end)
    end, "failed in enter")

    assert.is["false"](ran_callback)
    assert.is["false"](exited)
  end)

  it("fails from exit error with objects", function()
    local entered = false
    local obj_manager = {
      enter = function(self)
        entered = true
      end,

      exit = function(self)
        assert(false, "failed in exit")
      end,
    }

    local ran_callback = false
    assert.has.error_match(function()
      with(obj_manager, function(obj)
        ran_callback = true
      end)
    end, "failed in exit")

    assert.is["true"](entered)
    assert.is["true"](ran_callback)
  end)

  it("fails from exit error with coroutines", function()
    local entered = false
    local co = function()
      entered = true
      coroutine.yield(nil)

      assert(false, "failed in exit")
    end

    local ran_callback = false
    assert.has.error_match(function()
      with(co, function(obj)
        ran_callback = true
      end)
    end, "failed in exit")

    assert.is["true"](entered)
    assert.is["true"](ran_callback)
  end)
end)

describe("context manager protocol", function()
  it("rejects a return without a yield before using the resource", function()
    local used = false
    local ok = pcall(with, function()
      return "not acquired"
    end, function()
      used = true
    end)
    assert.is_false(ok)
    assert.is_false(used)
  end)

  it("does not resume past a second yield", function()
    local resumed = false
    local ok = pcall(with, function()
      coroutine.yield()
      coroutine.yield()
      resumed = true
    end, function() end)
    assert.is_false(ok)
    assert.is_false(resumed)
  end)

  it("keeps acquisition and release errors visible", function()
    assert.has.error_match(function()
      with(function()
        error "acquire failed"
      end, function() end)
    end, "acquire failed")
    for _, manager in ipairs {
      function()
        coroutine.yield()
        error "release failed"
      end,
      {
        enter = function() end,
        exit = function()
          error "release failed"
        end,
      },
    } do
      local ok, err = pcall(with, manager, function()
        error "body failed"
      end)
      assert.is_false(ok)
      assert.is_truthy(err:find("body failed", 1, true))
      assert.is_truthy(err:find("release failed", 1, true))
    end
  end)
end)
