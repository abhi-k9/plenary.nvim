local m = {}

function m.flatten(t)
  return vim.iter(t):flatten():totable()
end

m.islist = vim.islist

return m
