-- Keep lexical formatting, cwd anchoring and resolution for callers of
-- absolute() separate. Only the anchored spelling goes to filesystem calls.
local uv = vim.uv
local path = {}
path.home = uv.os_homedir()

path.sep = (function()
  if jit then
    local os = string.lower(jit.os)
    if os ~= "windows" then
      return "/"
    else
      return "\\"
    end
  else
    return package.config:sub(1, 1)
  end
end)()

local function native(name)
  if path.sep == "\\" then
    return (name:gsub("/", "\\"))
  end
  return name
end

local function volume_root(base)
  if path.sep == "/" then
    return "/"
  end
  base = native(base or uv.cwd())
  -- A share is a volume. Never climb into the server name or treat the
  -- leading separator pair as a redundant slash.
  local volume = base:match "^\\\\[^\\]+\\[^\\]+" or base:match "^%a:"
  return (volume or "") .. "\\"
end

path.root = volume_root

-- Retain the exported mode constants for callers. Internally libuv already
-- reports the file type, including on platforms with different mode bits.
path.S_IF = { DIR = 0x4000, REG = 0x8000 }

local function is_root(name)
  if path.sep == "/" then
    return name:match "^/+$" ~= nil
  end
  name = native(name)
  return name:gsub("\\+$", "") .. "\\" == volume_root(name)
end

local _split_by_separator = (function()
  local formatted = string.format("([^%s]+)", path.sep)
  return function(filepath)
    local t = {}
    for str in string.gmatch(filepath, formatted) do
      table.insert(t, str)
    end
    return t
  end
end)()

local is_uri = function(filename)
  return string.match(filename, "^%a[%w+-.]*://") ~= nil
end

local is_absolute = function(filename, sep)
  if sep == "\\" then
    return filename:match "^%a:[\\/]" ~= nil or filename:match "^[\\/][\\/]" ~= nil
  end
  return string.sub(filename, 1, 1) == sep
end

local function working_directory(name, cwd)
  cwd = cwd or assert(uv.cwd())
  if path.sep == "\\" then
    -- D:file is relative to the working directory on D, unlike D:\file.
    local drive = name:match "^(%a:)[^\\/]" or name:match "^%a:$"
    if drive and drive:lower() ~= cwd:sub(1, 2):lower() then
      return assert(uv.fs_realpath(drive .. "."))
    end
  end
  return cwd
end

-- Prefix relative names without interpreting a single component. In
-- particular, "link/.." depends on the link target and "missing/.." may
-- fail. realpath of the whole name would also require the leaf to exist.
local function anchor(name, cwd)
  name = native(name)
  if is_absolute(name, path.sep) then
    return name
  end
  cwd = working_directory(name, cwd)
  if path.sep == "\\" then
    if name:sub(1, 1) == "\\" then
      return volume_root(cwd) .. name:sub(2)
    end
    name = name:gsub("^%a:", "")
  end
  return cwd .. (cwd:sub(-1) == path.sep and "" or path.sep) .. name
end

-- Return the parent spelling of an anchored name, keeping intermediate
-- dots and links for the OS. Stop at a POSIX, drive or UNC share root.
local function parent(name)
  name = native(name)
  if is_root(name) then
    return nil
  end
  local base = name:gsub(path.sep .. "+$", ""):match("^(.*)" .. path.sep)
  if base then
    return (base == "" or is_root(base)) and volume_root(name) or base
  end
end

local function _normalize_path(filename, cwd)
  if is_uri(filename) then
    return filename
  end

  -- handles redundant `./` in the middle
  local redundant = path.sep .. "%." .. path.sep
  if filename:match(redundant) then
    filename = filename:gsub(redundant, path.sep)
  end

  local out_file = filename

  local has = string.find(filename, path.sep .. "..", 1, true) or string.find(filename, ".." .. path.sep, 1, true)

  if has then
    local is_abs = is_absolute(filename, path.sep)
    local split_without_disk_name = function(filename_local)
      if path.sep == "\\" and is_absolute(filename_local, path.sep) then
        filename_local = native(filename_local):sub(#volume_root(filename_local) + 1)
      end
      return _split_by_separator(filename_local)
    end

    local parts = split_without_disk_name(filename)
    local idx = 1
    -- Cancel each .. against the preceding component. Count leading .. steps
    -- separately so a relative path that climbs to the root can regain its prefix.
    local initial_up_count = 0

    repeat
      if parts[idx] == ".." then
        if idx == 1 then
          initial_up_count = initial_up_count + 1
        end
        table.remove(parts, idx)
        table.remove(parts, idx - 1)
        if idx > 1 then
          idx = idx - 2
        else
          idx = idx - 1
        end
      end
      idx = idx + 1
    until idx > #parts

    local prefix = ""
    if is_abs or #split_without_disk_name(cwd) == initial_up_count then
      prefix = volume_root(is_abs and filename or cwd)
    end

    out_file = prefix .. table.concat(parts, path.sep)
  end

  return out_file
end

-- Consumers such as Telescope open the result of absolute(). Resolve only
-- through the last parent step, keeping a missing leaf or final link intact.
-- If a step fails, preserve the failing spelling instead of inventing a path.
local function absolute(name, cwd)
  if path.sep == "/" and name:find("/..", 1, true) then
    if name:sub(-3) == "/.." then
      return uv.fs_realpath(name) or name
    end
    local prefix, rest = name:match "^(.*/%.%.)(/.*)$"
    if prefix then
      local base = uv.fs_realpath(prefix)
      if not base then
        return name
      end
      name = (base == "/" and "" or base) .. rest
    end
  end
  return _normalize_path(name, cwd)
end

local clean = function(pathname)
  if is_uri(pathname) then
    return pathname
  end

  local unc = path.sep == "\\" and pathname:sub(1, 2) == [[\\]]
  pathname = pathname:gsub(path.sep .. "+", path.sep)
  if unc then
    pathname = path.sep .. pathname
  end

  -- Remove trailing path sep if not root
  if not is_root(pathname) and pathname:sub(-1) == path.sep then
    return pathname:sub(1, -2)
  end
  return pathname
end

return {
  path = path,
  native = native,
  anchor = anchor,
  absolute = absolute,
  working_directory = working_directory,
  parent = parent,
  is_root = is_root,
  clean = clean,
  normalize = _normalize_path,
  is_absolute = is_absolute,
  is_uri = is_uri,
}
