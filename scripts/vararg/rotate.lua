---@brief [[
---Generated from scripts/vararg/rotate.lua by scripts/update_vararg.py.
---Fixed-arity functions move the first argument to the end without packing a table.
---For larger argument lists, rotate_n uses an explicit count to preserve nils.
---@brief ]]

local tbl = require('plenary.tbl')

local rotate_lookup = {}

{% for n in range(1, amount) %}
  rotate_lookup[{{n}}] = function ({% for n in range(n) %} A{{n}} {{ ", " if not loop.last else "" }} {% endfor %})
    return {% for n in range(1, n) %} A{{n}}, {% endfor %} A0
  end
{% endfor %}

local function rotate_n(first, ...)
  local n = select("#", ...) + 1
  local args = tbl.pack(...)
  args[n] = first
  return tbl.unpack(args, 1, n)
end

local function rotate(nargs, ...)
  if nargs == nil or nargs < 1 then
    return
  end
  return (rotate_lookup[nargs] or rotate_n)(...)
end

return rotate
