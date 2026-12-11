local wrap_uv = require "plenary.async._uv"
local wrap = require("plenary.async_lib.async").wrap

-- Legacy callers await futures, so wrap libuv with the future-based adapter.
return wrap_uv(wrap)
