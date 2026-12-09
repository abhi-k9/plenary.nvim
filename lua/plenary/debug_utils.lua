local debug_utils = {}

function debug_utils.sourced_filepath()
  -- Level 2 selects the direct caller. Lua prefixes a file-backed source with @.
  local str = debug.getinfo(2, "S").source:sub(2)
  return str
end

function debug_utils.sourced_filename()
  local str = debug_utils.sourced_filepath()
  return str:match "^.*/(.*).lua$" or str
end

return debug_utils
