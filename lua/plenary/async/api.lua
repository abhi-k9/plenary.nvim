local util = require "plenary.async.util"

return setmetatable({}, {
  __index = function(t, k)
    return function(...)
      -- Editor APIs may need the main loop after a libuv callback resumes us.
      if vim.in_fast_event() then
        util.scheduler()
      end

      return vim.api[k](...)
    end
  end,
})
