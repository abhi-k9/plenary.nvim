local wrap_uv = require "plenary.async._uv"
local wrap = require("plenary.async.async").wrap
local methods = wrap_uv(wrap)

-- The coroutine API accepts the entry count before the callback. libuv
-- expects the callback first, followed by the optional entry count.
methods.fs_opendir = wrap(function(path, entries, callback)
  return vim.uv.fs_opendir(path, callback, entries)
end, 3)

return methods
