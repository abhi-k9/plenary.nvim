local once = require "plenary.async._once"
local a = require "plenary.async.async"
local vararg = require "plenary.vararg"
local control = require "plenary.async.control"
local channel = control.channel

local M = {}

local defer_swapped = function(timeout, callback)
  vim.defer_fn(callback, timeout)
end

---Sleep for milliseconds
---@param ms number
M.sleep = a.wrap(defer_swapped, 2)

--- Wait synchronously for an async function and return its values or raise its error.
--- Used by the test harness. vim.wait processes events that can resume the coroutine.
---@param async_function Future
---@param timeout number: Stop blocking if the timeout was surpassed. Default 2000.
M.block_on = function(async_function, timeout)
  async_function = M.protected(async_function)

  local stat, ret, count

  a.run(async_function, function(ok, ...)
    stat = ok
    ret = { ... }
    count = select("#", ...)
  end)

  local finished, reason = vim.wait(timeout or 2000, function()
    return stat ~= nil
  end, 20, false)

  if not finished then
    error(reason == -2 and "Blocking on future was interrupted" or "Blocking on future timed out")
  end
  if not stat then
    error(ret[1], 0)
  end

  return unpack(ret, 1, count)
end

---@see M.block_on
---@param async_function Future
---@param timeout number
M.will_block = function(async_function, timeout)
  return function()
    M.block_on(async_function, timeout)
  end
end

--- Start all functions and wait for every callback. Each result tuple is stored
--- at its input index, so completion order does not affect the returned list.
M.join = function(async_fns)
  local len = #async_fns
  local results = {}
  if len == 0 then
    return results
  end

  local done = 0

  local tx, rx = channel.oneshot()

  for i, async_fn in ipairs(async_fns) do
    assert(type(async_fn) == "function", "type error :: future must be function")

    -- A child can throw long after run returns. Send the first failure back
    -- to the waiting coroutine, and ignore late completions from its siblings.
    local cb = function(ok, ...)
      if done == len then
        return
      end
      if not ok then
        done = len
        return tx(false, ...)
      end
      results[i] = { ... }
      done = done + 1
      if done == len then
        tx(true)
      end
    end

    a.run(M.protected(async_fn), cb)
  end

  local ok, err = rx()
  if not ok then
    error(err, 0)
  end

  return results
end

--- Start the callback-style functions and resume with the first callback's values.
--- The remaining operations continue running.
---@param async_functions table: The futures that you want to select
---@return ...
M.run_first = a.wrap(function(async_functions, step)
  local ran = false

  for _, async_function in ipairs(async_functions) do
    assert(type(async_function) == "function", "type error :: future must be function")

    local callback = function(...)
      if not ran then
        ran = true
        step(...)
      end
    end

    async_function(callback)
  end
end, 2)

--- Run each coroutine and return the first result through run_first.
---@param funcs table: The async functions that you want to select
---@return ...
M.race = function(funcs)
  local async_functions = vim.tbl_map(function(func)
    return function(callback)
      a.run(M.protected(func), callback)
    end
  end, funcs)
  local function result(ok, ...)
    if not ok then
      error((...), 0)
    end
    return ...
  end
  return result(M.run_first(async_functions))
end

M.run_all = function(async_fns, callback)
  a.run(function()
    M.join(async_fns)
  end, callback)
end

-- A wrapped leaf can fail while starting the operation. Give it an explicit
-- callback inside pcall, then await the oneshot for the eventual result.
function M.apcall(async_fn, ...)
  local nargs = a.get_leaf_function_argc(async_fn)
  if nargs then
    local tx, rx = channel.oneshot()
    local stat, ret = pcall(async_fn, vararg.rotate(nargs, once(tx), ...))
    if not stat then
      return stat, ret
    else
      return stat, rx()
    end
  else
    return pcall(async_fn, ...)
  end
end

function M.protected(async_fn)
  return function()
    return M.apcall(async_fn)
  end
end

---An async function that when called will yield to the neovim scheduler to be able to call the api.
M.scheduler = a.wrap(vim.schedule, 1)

return M
