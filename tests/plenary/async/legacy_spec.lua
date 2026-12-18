local legacy = require "plenary.async_lib"
local async = require "plenary.async"
local eq = assert.are.same

describe("legacy async compatibility", function()
  it("keeps future and coroutine libuv calls independent", function()
    local future = legacy.uv.fs_stat "README.md"
    eq("function", type(future))
    local err, stat = legacy.util.block_on(future)
    eq(nil, err)
    eq("file", stat.type)
    eq(true, async.is_leaf_function(async.uv.fs_stat))
    eq(false, async.is_leaf_function(legacy.uv.fs_stat))
  end)

  it("resumes both APIs when libuv closes a handle", function()
    local closed = async.util.block_on(function()
      async.uv.close(vim.uv.new_timer())
      return true
    end)
    eq(true, closed)
    legacy.util.block_on(legacy.uv.close(vim.uv.new_timer()))
  end)

  it("retains the legacy deque import without sharing queue contents", function()
    local left = require("plenary.async_lib.structs").Deque.new()
    local right = require("plenary.async.structs").Deque.new()
    left:pushright "first"
    eq(true, right:is_empty())
    eq("first", left:popleft())
  end)

  it("propagates an exception after awaiting a future", function()
    local future = legacy.future(function()
      legacy.await(legacy.util.sleep(10))
      error "deferred exception"
    end)
    assert.has.error_match(function()
      legacy.util.block_on(future, 500)
    end, "deferred exception")
  end)
end)
