local a = require "plenary.async_lib.async"
local async, await = a.async, a.await

return setmetatable({}, {
  __index = function(t, k)
    return async(function(...)
      -- Resume on the editor loop before calling an API restricted to that loop.
      if vim.in_fast_event() then
        await(a.scheduler())
      end

      vim.api[k](...)
    end)
  end,
})
