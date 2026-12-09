-- Accessing plenary.job loads plenary.job on demand. Cache successful lookups
-- on this table so later reads bypass the metatable.
local plenary = setmetatable({}, {
  __index = function(t, k)
    local ok, val = pcall(require, string.format("plenary.%s", k))

    if ok then
      rawset(t, k, val)
    end

    return val
  end,
})

return plenary
