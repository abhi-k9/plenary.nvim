local Deque = require("plenary.async.structs").Deque
local tbl = require "plenary.tbl"

-- Both APIs use the same queues and permit accounting. Legacy receivers
-- construct futures and explicitly await a wait, while coroutines yield directly.
return function(api)
  local M = { channel = {} }
  local async = api.async or function(fn)
    return fn
  end

  local Condvar = {}
  Condvar.__index = Condvar

  ---@class Condvar
  ---@return Condvar
  function Condvar.new()
    return setmetatable({ handles = {} }, Condvar)
  end

  Condvar.wait = api.wrap(function(self, callback)
    table.insert(self.handles, callback)
  end, 2)

  local function wait(condvar)
    if api.await then
      api.await(condvar:wait())
    else
      condvar:wait()
    end
  end

  function Condvar:notify_all()
    -- A woken coroutine may immediately wait again. Detach this generation
    -- first so new waiters survive until the next notification.
    local ready = self.handles
    self.handles = {}
    for _, callback in ipairs(ready) do
      callback()
    end
  end

  function Condvar:notify_one()
    if #self.handles > 0 then
      local callback = table.remove(self.handles, math.random(#self.handles))
      callback()
    end
  end

  M.Condvar = Condvar

  local Semaphore = {}
  Semaphore.__index = Semaphore

  ---@class Semaphore
  ---@param initial_permits integer
  ---@return Semaphore
  function Semaphore.new(initial_permits)
    vim.validate("initial_permits", initial_permits, function(n)
      return type(n) == "number" and n > 0 and n % 1 == 0
    end, "positive integer")
    return setmetatable({ permits = initial_permits, handles = Deque.new() }, Semaphore)
  end

  --- Acquire a permit. Call permit:forget() once when the resource is free.
  Semaphore.acquire = api.wrap(function(self, callback)
    local function grant()
      local released = false
      callback {
        forget = function()
          assert(not released, "Permit already released")
          released = true
          local waiter = self.handles:popleft()
          if waiter then
            waiter()
          else
            self.permits = self.permits + 1
          end
        end,
      }
    end
    if self.permits > 0 then
      self.permits = self.permits - 1
      grant()
    else
      self.handles:pushright(grant)
    end
  end, 2)

  M.Semaphore = Semaphore

  --- Transfer one tuple, including zero values or trailing nils.
  ---@return function send, function receive
  function M.channel.oneshot()
    local sent, received = false, false
    local values, waiter
    local function send(...)
      assert(not sent, "Oneshot channel can only send once")
      sent = true
      if waiter then
        local deliver = waiter
        waiter = nil
        return deliver(...)
      end
      values = tbl.pack(...)
    end

    local receive = api.wrap(function(callback)
      -- Reserve the receiver before waiting so nobody can replace it.
      assert(not received, "Oneshot channel can only receive once")
      received = true
      if sent then
        local ready = values
        values = nil
        return callback(tbl.unpack(ready))
      end
      waiter = callback
    end, 1)
    return send, receive
  end

  --- Count notifications. recv consumes one and last clears the backlog.
  ---@return table sender, table receiver
  function M.channel.counter()
    local counter = 0
    local condvar = Condvar.new()
    local function send()
      counter = counter + 1
      condvar:notify_one()
    end
    local function consume(all)
      while counter == 0 do
        wait(condvar)
      end
      counter = all and 0 or counter - 1
    end
    return { send = send }, {
      recv = async(function()
        consume(false)
      end),
      last = async(function()
        consume(true)
      end),
    }
  end

  --- Multiple producers share one FIFO queue. last consumes the backlog
  --- and returns the newest tuple. A single consumer owns both operations.
  ---@return table sender, table receiver
  function M.channel.mpsc()
    local deque = Deque.new()
    local condvar = Condvar.new()
    local function send(...)
      deque:pushleft(tbl.pack(...))
      condvar:notify_one()
    end
    local function take(latest)
      if deque:is_empty() then
        wait(condvar)
      end
      if latest then
        local value = deque:popleft()
        deque:clear()
        return tbl.unpack(value)
      end
      return tbl.unpack(deque:popright())
    end
    return { send = send }, {
      recv = async(function()
        return take(false)
      end),
      last = async(function()
        return take(true)
      end),
    }
  end

  return M
end
