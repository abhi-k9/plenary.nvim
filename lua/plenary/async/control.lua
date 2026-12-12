local build = require "plenary.async._control"

-- Coroutine methods suspend the current thread directly.
return build(require "plenary.async.async")
