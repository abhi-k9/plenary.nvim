--- Run a callback with a resource and release it before propagating callback errors.
--- A coroutine manager yields the resource once and resumes for cleanup.
--- An object manager supplies enter() and exit() methods.

local context_manager = {}

function context_manager.with(obj, callable)
  -- A generator function follows the same acquire/yield/release protocol as a thread.
  if type(obj) == "function" then
    obj = coroutine.create(obj)
  end

  if type(obj) == "thread" then
    local ok, context = coroutine.resume(obj)
    assert(ok, "Should have yielded in coroutine.")

    local succeeded, result = pcall(callable, context)

    -- Resume past the resource yield even if callable failed. Its error can
    -- be raised after the generator has had a chance to release the resource.
    local done, _ = coroutine.resume(obj)
    assert(done, "Should be done")

    local no_other = not coroutine.resume(obj)
    assert(no_other, "Should not yield anymore, otherwise that would make things complicated")

    assert(succeeded, result)
    return result
  else
    assert(obj.enter)
    assert(obj.exit)

    -- TODO: Callable can be string for vimL function or a lua callable
    local context = obj:enter()
    local succeeded, result = pcall(callable, context)
    obj:exit()

    assert(succeeded, result)
    return result
  end
end

--- @param filename string|table -- If string, used as io.open(filename)
---                                 Else, should be a table with `filename` as an attribute
function context_manager.open(filename, mode)
  if type(filename) == "table" and filename.filename then
    filename = filename.filename
  end

  local file_io = assert(io.open(filename, mode))

  return coroutine.create(function()
    coroutine.yield(file_io)

    file_io:close()
  end)
end

return context_manager
