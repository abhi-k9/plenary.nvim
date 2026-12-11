local utils = {}

utils.bounded = function(value, min, max)
  return math.min(math.max(value, min or 0), max or math.huge)
end

-- Copy the supplied options before filling absent keys. Explicit false values
-- matter for popup options such as posinvert.
utils.apply_defaults = function(original, defaults)
  if original == nil then
    original = {}
  end

  original = vim.deepcopy(original)

  for k, v in pairs(defaults) do
    if original[k] == nil then
      original[k] = v
    end
  end

  return original
end

return utils
