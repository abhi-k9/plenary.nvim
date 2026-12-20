-- Descriptor ownership stays inside this module. Public Path methods choose
-- the name to operate on and never need to coordinate close calls.
local uv = vim.uv
local names = require "plenary.path._paths"
local sep = names.path.sep
local M = {}

-- Only create parents on a missing component. Walk the original spelling
-- so an intermediate link followed by ".." retains its filesystem meaning.
function M.mkdir(name, mode, parents, exists_ok)
  local ok, err, code = uv.fs_mkdir(name, mode)
  if not ok and parents and code == "ENOENT" then
    local parent = names.parent(name)
    if parent then
      M.mkdir(parent, mode, true, true)
      ok, err, code = uv.fs_mkdir(name, mode)
    end
  end
  if not ok and exists_ok and code == "EEXIST" then
    local stat = uv.fs_stat(name)
    if stat and stat.type == "directory" then
      return true
    end
  end
  assert(ok, err)
  return true
end

function M.remove(name, recursive)
  if not recursive then
    return uv.fs_unlink(name)
  end
  local stat, err = uv.fs_lstat(name)
  if not stat then
    return nil, err
  end
  if stat.type ~= "directory" then
    return uv.fs_unlink(name)
  end

  -- Post-order traversal avoids a second scan and a list of every path.
  local entries, scan_err = uv.fs_scandir(name)
  if not entries then
    return nil, scan_err
  end
  for child, kind in uv.fs_scandir_next, entries do
    local ok, child_err = M.remove(name .. sep .. child, kind == nil or kind == "directory")
    if not ok then
      return nil, child_err
    end
  end
  return uv.fs_rmdir(name)
end

-- Range and line queries return nil for missing files and directories. Whole
-- file reads and writes retain their throwing API. Close before propagating errors.
local function with_file(name, flag, mode, optional, operation)
  local fd, err = uv.fs_open(name, flag, mode)
  if not fd and optional then
    return nil
  end
  assert(fd, err)
  local ok, result = pcall(operation, fd)
  local closed, close_err = uv.fs_close(fd)
  if not ok then
    error(result, 0)
  end
  assert(closed, close_err)
  return result
end

function M.write(name, data, flag, mode)
  with_file(name, flag, mode, false, function(fd)
    -- Keep libuv's scatter/gather fast path. Only materialize a suffix
    -- when a successful write consumes fewer bytes than requested.
    local length = #data
    if type(data) == "table" then
      length = 0
      for _, chunk in ipairs(data) do
        length = length + #chunk
      end
    end
    local offset = 0
    while true do
      local chunk = offset == 0 and data or data:sub(offset + 1)
      local written = assert(uv.fs_write(fd, chunk, -1))
      offset = offset + written
      if offset >= length then
        return
      end
      assert(written > 0, "File write made no progress")
      if type(data) == "table" then
        data = table.concat(data)
      end
    end
  end)
end

local function read_bytes(fd, offset, length)
  local chunks = {}
  while length > 0 do
    local chunk = assert(uv.fs_read(fd, math.min(length, 65536), offset))
    if #chunk == 0 then
      break
    end
    chunks[#chunks + 1] = chunk
    length = length - #chunk
    offset = offset + #chunk
  end
  return table.concat(chunks)
end

function M.read(name)
  return with_file(name, "r", 438, false, function(fd)
    local stat = assert(uv.fs_fstat(fd))
    return read_bytes(fd, 0, stat.size)
  end)
end

function M.range(name, offset, length)
  return with_file(name, "r", 438, true, function(fd)
    local stat = assert(uv.fs_fstat(fd))
    if stat.type ~= "file" then
      return nil
    end
    if offset < 0 then
      offset = math.max(0, stat.size + offset)
    end
    return read_bytes(fd, offset, length)
  end)
end

function M.read_async(name, callback)
  uv.fs_open(name, "r", 438, function(open_err, fd)
    if open_err then
      return callback(nil, open_err)
    end
    local function finish(err, data)
      uv.fs_close(fd, function(close_err)
        if err or close_err then
          return callback(nil, err or close_err)
        end
        callback(data)
      end)
    end
    uv.fs_fstat(fd, function(stat_err, stat)
      if stat_err then
        return finish(stat_err)
      end
      if stat.type ~= "file" then
        return finish(nil, "")
      end
      uv.fs_read(fd, stat.size, 0, finish)
    end)
  end)
end

-- Search only as many blocks as needed. A trailing LF terminates the last
-- line, so skip it when counting backwards. Keep every other byte intact.
function M.lines(name, limit, backwards)
  return with_file(name, "r", 438, true, function(fd)
    local stat = assert(uv.fs_fstat(fd))
    if stat.type ~= "file" then
      return nil
    end
    local chunks, remaining = {}, stat.size
    while remaining > 0 and limit > 0 do
      local length = math.min(4096, remaining)
      local offset = backwards and remaining - length or stat.size - remaining
      local chunk = read_bytes(fd, offset, length)
      if #chunk == 0 then
        break
      end
      remaining = remaining - #chunk
      local first, last = 1, #chunk
      if backwards and #chunks == 0 and chunk:sub(-1) == "\n" then
        last = last - 1
      end
      local start, stop, step = first, last, 1
      if backwards then
        start, stop, step = last, first, -1
      end
      for i = start, stop, step do
        if chunk:byte(i) == 10 then
          limit = limit - 1
          if limit == 0 then
            if backwards then
              first = i + 1
            else
              last = i - 1
            end
            break
          end
        end
      end
      chunks[#chunks + 1] = chunk:sub(first, last)
    end
    if backwards then
      for i = 1, math.floor(#chunks / 2) do
        local j = #chunks - i + 1
        chunks[i], chunks[j] = chunks[j], chunks[i]
      end
    end
    local result = table.concat(chunks)
    if not backwards and limit > 0 and result:sub(-1) == "\n" then
      return result:sub(1, -2)
    end
    return result
  end)
end

return M
