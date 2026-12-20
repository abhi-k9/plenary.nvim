--- Run a callback with a resource and release it before propagating callback errors.
--- A coroutine manager yields the resource once and resumes for cleanup.
--- An object manager supplies enter() and exit() methods.

local tbl = require "plenary.tbl"
local context_manager = {}

function context_manager.with(obj, callable)
  -- A generator function follows the same acquire/yield/release protocol as a thread.
  if type(obj) == "function" then
    obj = coroutine.create(obj)
  end

  local context, release
  if type(obj) == "thread" then
    local ok
    ok, context = coroutine.resume(obj)
    if not ok then
      error("Should have yielded in coroutine. " .. tostring(context), 0)
    end
    assert(coroutine.status(obj) == "suspended", "Should have yielded in coroutine.")
    release = function()
      local done, err = coroutine.resume(obj)
      if not done then
        error("Should be done. " .. tostring(err), 0)
      end
      -- Inspect the state without running any code after an invalid second yield.
      assert(coroutine.status(obj) == "dead", "Should not yield anymore, otherwise that would make things complicated")
    end
  else
    assert(obj.enter)
    assert(obj.exit)
    context = obj:enter()
    release = function()
      obj:exit()
    end
  end

  -- Release exactly once after acquisition. Keep both diagnostics if releasing
  -- the resource fails while unwinding an error from the callback.
  local results = tbl.pack(pcall(callable, context))
  local succeeded, result = results[1], results[2]
  local released, err = pcall(release)
  if not succeeded and not released then
    error(tostring(result) .. "\nCleanup failed: " .. tostring(err), 0)
  elseif not succeeded then
    error(result, 0)
  elseif not released then
    error(err, 0)
  end
  return tbl.unpack(results, 2)
end

--- @param filename string|table -- If string, used as io.open(filename)
---                                 Else, should be a table with `filename` as an attribute
function context_manager.open(filename, mode)
  if type(filename) == "table" and filename.filename then
    -- Path carries the base of an already resolved relative name.
    filename = type(filename._fs_filename) == "function" and filename:_fs_filename() or filename.filename
  end

  local file_io = assert(io.open(filename, mode))

  return coroutine.create(function()
    coroutine.yield(file_io)

    assert(file_io:close())
  end)
end

return context_manager
