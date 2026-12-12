-- A subscription can produce many events. Release the suspended coroutine
-- before resuming it, including when a callback triggers another event.
return function(callback)
  return function(...)
    if callback then
      local resume = callback
      callback = nil
      return resume(...)
    end
  end
end
