local a = require "plenary.async_lib.async"
local await = a.await
local async = a.async
local build = require "plenary.async._control"
local tbl = require "plenary.tbl"
local uv = vim.uv

local M = build(a)

---Sleep for milliseconds
---@param ms number
M.sleep = a.wrap(function(ms, callback)
  local timer = uv.new_timer()
  uv.timer_start(timer, ms, 0, function()
    uv.timer_stop(timer)
    uv.close(timer)
    callback()
  end)
end, 2)

---Takes a future and a millisecond as the timeout.
---If the time is reached and the future hasn't completed yet, it will short circuit the future
---NOTE: the future will still be running in libuv, we are just not waiting for it to complete
---thats why you should call this on a leaf future only to avoid unexpected results
---@param future Future
---@param ms number
M.timeout = a.wrap(function(future, ms, callback)
  -- make sure that the callback isn't called twice, or else the coroutine can be dead
  local done = false

  local timeout_callback = function(...)
    if not done then
      done = true
      callback(false, ...) -- false because it has run normally
    end
  end

  vim.defer_fn(function()
    if not done then
      done = true
      callback(true) -- true because it has timed out
    end
  end, ms)

  a.run(future, timeout_callback)
end, 3)

---create an async function timer
---@param ms number
M.timer = function(ms)
  return async(function()
    await(M.sleep(ms))
  end)
end

---id function that can be awaited
---@param nil ...
---@return ...
M.id = async(function(...)
  return ...
end)

---Running this function will yield now and do nothing else
M.yield_now = async(function()
  await(M.id())
end)

local pcall_wrap = function(func)
  return function(...)
    return pcall(func, ...)
  end
end

---Makes a future protected. It is like pcall but for futures.
---Only works for non-leaf futures
M.protected_non_leaf = async(function(future)
  return await(pcall_wrap(future))
end)

---Makes a future protected. It is like pcall but for futures.
---@param future Future
---@return Future
M.protected = async(function(future)
  if a._is_coroutine(future) then
    -- LuaJIT keeps this pcall active across yields, including timer callbacks.
    return pcall(await, future)
  end
  local tx, rx = M.channel.oneshot()

  local stat, ret = pcall(future, tx)

  if stat == true then
    return stat, await(rx())
  else
    return stat, ret
  end
end)

--- Wait synchronously for a legacy future. vim.wait processes the callbacks
--- that can complete it while the calling function waits.
---@param future Future
---@param timeout number: Stop blocking if the timeout was surpassed. Default 2000.
M.block_on = function(future, timeout)
  future = M.protected(future)

  local stat, ret
  a.run(future, function(ok, ...)
    stat = ok
    ret = tbl.pack(...)
  end)

  local function check()
    return stat ~= nil
  end

  if not vim.wait(timeout or 2000, check, 20, false) then
    error "Blocking on future timed out or was interrupted"
  end

  if not stat then
    error("Blocking on future failed " .. tostring(ret[1]), 0)
  end
  return tbl.unpack(ret)
end

---Returns a new future that WILL BLOCK
---@param future Future
---@return Future
M.will_block = async(function(future)
  return M.block_on(future)
end)

return M
