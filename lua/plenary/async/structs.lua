local M = {}

local Deque = {}
Deque.__index = Deque

---@class Deque
---A double ended queue
---
---@return Deque
function Deque.new()
  -- first and last are inclusive. Starting one position apart gives length zero
  -- and lets a push at either end claim the adjacent slot without moving entries.
  return setmetatable({ first = 0, last = -1 }, Deque)
end

---push to the left of the deque
---@param value any
function Deque:pushleft(value)
  local first = self.first - 1
  self.first = first
  self[first] = value
end

---push to the right of the deque
---@param value any
function Deque:pushright(value)
  local last = self.last + 1
  self.last = last
  self[last] = value
end

---pop from the left of the deque
---@return any
function Deque:popleft()
  local first = self.first
  if first > self.last then
    return nil
  end
  local value = self[first]
  self[first] = nil -- to allow garbage collection
  self.first = first + 1
  return value
end

---pops from the right of the deque
---@return any
function Deque:popright()
  local last = self.last
  if self.first > last then
    return nil
  end
  local value = self[last]
  self[last] = nil -- to allow garbage collection
  self.last = last - 1
  return value
end

---checks if the deque is empty
---@return boolean
function Deque:is_empty()
  return self:len() == 0
end

---returns the number of elements of the deque
---@return number
function Deque:len()
  return self.last - self.first + 1
end

-- Bounds determine occupancy. A false or nil payload is still a slot.
function Deque:ipairs_left()
  local i = self.first
  return function()
    if i <= self.last then
      local index = i
      i = i + 1
      return index, self[index]
    end
  end
end

function Deque:ipairs_right()
  local i = self.last
  return function()
    if i >= self.first then
      local index = i
      i = i - 1
      return index, self[index]
    end
  end
end

function Deque:clear()
  for i = self.first, self.last do
    self[i] = nil
  end
  self.first = 0
  self.last = -1
end

M.Deque = Deque

return M
