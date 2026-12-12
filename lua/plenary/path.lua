--- Path.lua
---
--- Goal: Create objects that are extremely similar to Python's `Path` Objects.
--- Reference: https://docs.python.org/3/library/pathlib.html

local uv = vim.uv

local F = require "plenary.functional"

local names = require "plenary.path._paths"
local files = require "plenary.path._io"
local path = names.path
local clean = names.clean
local is_uri = names.is_uri

local function concat_paths(...)
  return table.concat({ ... }, path.sep)
end

---@class Path
---@field filename string
---@field _sep string
local Path = {
  path = path,
}

local check_self = function(self)
  if type(self) == "string" then
    return Path:new(self)
  end

  return self
end

-- Resolve filesystem-dependent fields on first access. Path construction and
-- joining work even for a filename that has yet to be created.
Path.__index = function(t, k)
  local raw = rawget(Path, k)
  if raw then
    return raw
  end

  if k == "_cwd" then
    local cwd = uv.fs_realpath "."
    t._cwd = cwd
    return cwd
  end

  if k == "_absolute" then
    local absolute = uv.fs_realpath(t.filename)
    t._absolute = absolute
    return absolute
  end
end

Path.__div = function(self, other)
  assert(Path.is_path(self))
  assert(Path.is_path(other) or type(other) == "string")

  return self:joinpath(other)
end

Path.__tostring = function(self)
  return clean(self.filename)
end

Path.__concat = function(self, other)
  return self.filename .. other
end

Path.is_path = function(a)
  return getmetatable(a) == Path
end

function Path:new(...)
  local args = { ... }

  if type(self) == "string" then
    table.insert(args, 1, self)
  end

  local path_input
  if #args == 1 then
    path_input = args[1]
  else
    path_input = args
  end

  -- Passing an existing Path preserves its identity, including cached fields.
  if Path.is_path(path_input) then
    return path_input
  end

  local sep = path.sep
  local path_string
  if type(path_input) == "table" then
    sep = path_input.sep or path.sep
    local path_objs = {}
    for _, v in ipairs(path_input) do
      if Path.is_path(v) then
        table.insert(path_objs, v.filename)
      else
        assert(type(v) == "string")
        table.insert(path_objs, v)
      end
    end

    path_string = table.concat(path_objs, sep)
  else
    assert(type(path_input) == "string", vim.inspect(path_input))
    path_string = path_input
  end

  local obj = {
    filename = path_string,

    _sep = sep,
  }

  setmetatable(obj, Path)

  return obj
end

function Path:_fs_filename()
  return self:absolute() or self.filename
end

function Path:_stat()
  -- Stat each time so exists() and the type checks see later filesystem changes.
  return uv.fs_stat(self:_fs_filename()) or {}
end

function Path:joinpath(...)
  return Path:new(self.filename, ...)
end

--- Return a normalized absolute name. For a missing relative path, build it from the working directory.
function Path:absolute()
  if self:is_absolute() then
    return names.normalize(self.filename, self._cwd)
  else
    return names.normalize(self._absolute or table.concat({ self._cwd, self.filename }, self._sep), self._cwd)
  end
end

function Path:exists()
  return not vim.tbl_isempty(self:_stat())
end

function Path:expand()
  if is_uri(self.filename) then
    return self.filename
  end

  -- TODO support windows
  local expanded
  if string.find(self.filename, "~") then
    expanded = string.gsub(self.filename, "^~", uv.os_homedir())
  elseif string.find(self.filename, "^%.") then
    expanded = uv.fs_realpath(self.filename)
    if expanded == nil then
      expanded = vim.fn.fnamemodify(self.filename, ":p")
    end
  elseif string.find(self.filename, "%$") then
    local rep = string.match(self.filename, "([^%$][^/]*)")
    local val = os.getenv(rep)
    if val then
      expanded = string.gsub(string.gsub(self.filename, rep, val), "%$", "")
    else
      expanded = nil
    end
  else
    expanded = self.filename
  end
  return expanded and expanded or error "Path not valid"
end

local function relative_comparison_path(name)
  if path.sep == "\\" then
    local native = name:gsub("/", path.sep)
    -- clean collapses doubled separators. Retain the initial UNC pair.
    if native:sub(1, 2) == [[\\]] then
      return path.sep .. clean(native)
    end
    return clean(native)
  end
  return clean(name)
end

--- Strip a matching directory prefix in place and return the resulting filename.
--- Compare whole path components so a base named `src` cannot trim `src-old`.
function Path:make_relative(cwd)
  if is_uri(self.filename) then
    return self.filename
  end

  local filename = relative_comparison_path(self.filename)
  cwd = relative_comparison_path(F.if_nil(cwd, self._cwd, cwd))
  if filename == cwd then
    self.filename = "."
  else
    if cwd:sub(-1) ~= path.sep then
      cwd = cwd .. path.sep
    end
    if filename:sub(1, #cwd) == cwd then
      self.filename = filename:sub(#cwd + 1)
    elseif path.sep == "/" or not self.filename:find("/", 1, true) then
      self.filename = filename
    end
  end

  return self.filename
end

function Path:normalize(cwd)
  if is_uri(self.filename) then
    return self.filename
  end

  self:make_relative(cwd)

  -- Substitute home directory w/ "~"
  -- string.gsub is not useful here because usernames with dashes at the end
  -- will be seen as a regexp pattern rather than a raw string
  local home = path.home
  if string.sub(path.home, -1) ~= path.sep then
    home = home .. path.sep
  end
  local start, finish = string.find(self.filename, home, 1, true)
  if start == 1 then
    self.filename = "~" .. path.sep .. string.sub(self.filename, (finish + 1), -1)
  end

  return names.normalize(clean(self.filename), self._cwd)
end

local function shorten_len(filename, len, exclude)
  len = len or 1
  exclude = exclude or { -1 }
  local exc = {}

  -- get parts in a table
  local parts = {}
  local empty_pos = {}
  for m in (filename .. path.sep):gmatch("(.-)" .. path.sep) do
    if m ~= "" then
      parts[#parts + 1] = m
    else
      table.insert(empty_pos, #parts + 1)
    end
  end

  for _, v in pairs(exclude) do
    if v < 0 then
      exc[v + #parts + 1] = true
    else
      exc[v] = true
    end
  end

  local final_path_components = {}
  local count = 1
  for _, match in ipairs(parts) do
    if not exc[count] and #match > len then
      table.insert(final_path_components, string.sub(match, 1, len))
    else
      table.insert(final_path_components, match)
    end
    table.insert(final_path_components, path.sep)
    count = count + 1
  end

  local l = #final_path_components -- so that we don't need to keep calculating length
  table.remove(final_path_components, l) -- remove final slash

  -- add back empty positions
  for i = #empty_pos, 1, -1 do
    table.insert(final_path_components, empty_pos[i], path.sep)
  end

  return table.concat(final_path_components)
end

local shorten = (function()
  local fallback = function(filename)
    return shorten_len(filename, 1)
  end

  if jit and path.sep ~= "\\" then
    local ffi = require "ffi"
    ffi.cdef [[
    typedef unsigned char char_u;
    void shorten_dir(char_u *str);
    ]]
    local ffi_func = function(filename)
      if not filename or is_uri(filename) then
        return filename
      end

      local c_str = ffi.new("char[?]", #filename + 1)
      ffi.copy(c_str, filename)
      ffi.C.shorten_dir(c_str)
      return ffi.string(c_str)
    end
    local ok = pcall(ffi_func, "/tmp/path/file.lua")
    if ok then
      return ffi_func
    else
      return fallback
    end
  end
  return fallback
end)()

function Path:shorten(len, exclude)
  assert(len ~= 0, "len must be at least 1")
  if (len and len > 1) or exclude ~= nil then
    return shorten_len(self.filename, len, exclude)
  end
  return shorten(self.filename)
end

function Path:mkdir(opts)
  opts = opts or {}

  local mode = opts.mode or 448 -- 0700 -> decimal
  local parents = F.if_nil(opts.parents, false, opts.parents)
  local exists_ok = F.if_nil(opts.exists_ok, true, opts.exists_ok)

  local exists = self:exists()
  if not exists_ok and exists then
    error("FileExistsError:" .. self:absolute())
  end

  -- fs_mkdir returns nil if folder exists
  if not uv.fs_mkdir(self:_fs_filename(), mode) and not exists then
    if parents then
      local dirs = self:_split()
      local processed = ""
      for _, dir in ipairs(dirs) do
        if dir ~= "" then
          local joined = concat_paths(processed, dir)
          if processed == "" and self._sep == "\\" then
            joined = dir
          end
          local stat = uv.fs_stat(joined) or {}
          if stat.type == "file" then
            error(string.format("%s is a regular file so we can't mkdir it", joined))
          elseif stat.type == "directory" then
            processed = joined
          else
            if uv.fs_mkdir(joined, mode) then
              processed = joined
            else
              error("We couldn't mkdir: " .. joined)
            end
          end
        end
      end
    else
      error "FileNotFoundError"
    end
  end

  return true
end

-- Mutations act on the directory entry itself. Path:absolute() may have
-- cached the target of a relative symlink, so never use it for these operations.
local function entry_name(p)
  local name = p.filename
  if path.sep == "\\" then
    name = name:gsub("/", "\\")
  end
  if name == "" or name:match "^/+$" or name:match "^%a:[\\/]*$" then
    error "Expected a file or directory name"
  end
  name = name:gsub(path.sep .. "+$", "")
  local last = name:match("[^" .. path.sep .. "]+$")
  assert(last and last ~= "." and last ~= "..", "Expected a named directory entry")
  if not names.is_absolute(name, path.sep) then
    name = concat_paths(p._cwd, name)
  end
  return name
end

function Path:rmdir()
  return uv.fs_rmdir(entry_name(self))
end

--- Move this entry without following its final symlink. Only a successful
--- rename changes the object. libuv failures return nil and an error message.
---@param opts {new_name: string}
---@return boolean? success, string? err
function Path:rename(opts)
  assert(opts and type(opts.new_name) == "string" and opts.new_name ~= "", "Please provide the new name!")
  local dest = Path:new(opts.new_name)
  local target = entry_name(dest)
  if uv.fs_lstat(target) then
    error "File or directory already exists!"
  end

  local ok, err = uv.fs_rename(entry_name(self), target)
  if ok then
    self.filename, self._cwd, self._absolute = dest.filename, dest._cwd, nil
  end
  return ok, err
end

---@class PlenaryCopyOptions
---@field destination string|Path
---@field recursive? boolean
---@field override? boolean
---@field interactive? boolean
---@field respect_gitignore? boolean
---@field hidden? boolean
---@field parents? boolean
---@field exists_ok? boolean

--- Copy files or folders with defaults akin to GNU's `cp`.
---@param opts PlenaryCopyOptions
---@return table<Path, boolean|table> Results keyed by destination, nested for directories.
function Path:copy(opts)
  assert(opts.destination, "A copy destination is required")
  local dest = Path:new(opts.destination)
  -- success is true in case file is copied, false otherwise
  local success = {}
  if not self:is_dir() then
    if opts.interactive and dest:exists() then
      vim.ui.select(
        { "Yes", "No" },
        { prompt = string.format("Overwrite existing %s?", dest:absolute()) },
        function(_, idx)
          success[dest] = uv.fs_copyfile(self:absolute(), dest:absolute(), { excl = idx ~= 1 }) or false
        end
      )
    else
      -- nil: not overriden if `override = false`
      success[dest] = uv.fs_copyfile(self:absolute(), dest:absolute(), { excl = opts.override == false }) or false
    end
    return success
  end
  -- dir
  if opts.recursive then
    dest:mkdir {
      parents = F.if_nil(opts.parents, false, opts.parents),
      exists_ok = F.if_nil(opts.exists_ok, true, opts.exists_ok),
    }
    local scan = require "plenary.scandir"
    local data = scan.scan_dir(self.filename, {
      respect_gitignore = F.if_nil(opts.respect_gitignore, false, opts.respect_gitignore),
      hidden = F.if_nil(opts.hidden, true, opts.hidden),
      depth = 1,
      add_dirs = true,
    })
    for _, entry in ipairs(data) do
      local entry_path = Path:new(entry)
      -- Keep the spelling of the entry even if it names a link. A shallow
      -- options copy keeps the caller's destination and Path caches intact.
      local suffix = entry:match("[^" .. path.sep .. "]+$")
      local new_dest = dest:joinpath(suffix)
      local new_opts = vim.tbl_extend("force", opts, { destination = new_dest })
      success[new_dest] = entry_path:copy(new_opts) or false
    end
    return success
  else
    error(string.format("Warning: %s was not copied as `recursive=false`", self:absolute()))
  end
end

function Path:touch(opts)
  opts = opts or {}

  local mode = opts.mode or 420
  local parents = F.if_nil(opts.parents, false, opts.parents)

  if self:exists() then
    local new_time = os.time()
    uv.fs_utime(self:_fs_filename(), new_time, new_time)
    return
  end

  if parents then
    Path:new(self:parent()):mkdir { parents = true }
  end

  local fd = uv.fs_open(self:_fs_filename(), "w", mode)
  if not fd then
    error("Could not create file: " .. self:_fs_filename())
  end
  uv.fs_close(fd)

  return true
end

--- Remove the named entry. Recursive removal visits a directory once,
--- unlinks symlinks as leaves and stops at the first filesystem error.
---@param opts? {recursive?: boolean}
---@return boolean? success, string? err
function Path:rm(opts)
  return files.remove(entry_name(self), opts and opts.recursive)
end

-- Path:is_* {{{
function Path:is_dir()
  return self:_stat().type == "directory"
end

function Path:is_absolute()
  return names.is_absolute(self.filename, self._sep)
end
-- }}}

function Path:_split()
  return vim.split(self:absolute(), self._sep)
end

local _get_parent = (function()
  local formatted = string.format("^(.+)%s[^%s]+", path.sep, path.sep)
  return function(abs_path)
    local parent = abs_path:match(formatted)
    if parent ~= nil and not parent:find(path.sep) then
      return parent .. path.sep
    end
    return parent
  end
end)()

function Path:parent()
  return Path:new(_get_parent(self:absolute()) or path.root(self:absolute()))
end

function Path:parents()
  local results = {}
  local cur = self:absolute()
  repeat
    cur = _get_parent(cur)
    table.insert(results, cur)
  until not cur
  table.insert(results, path.root(self:absolute()))
  return results
end

function Path:is_file()
  return self:_stat().type == "file" and true or nil
end

-- Legacy no-ops. Each read or write manages its own file descriptor.
function Path:open() end

function Path:close() end

function Path:write(txt, flag, mode)
  assert(flag, [[Path:write requires a flag! For example 'w' or 'a']])
  files.write(self:_fs_filename(), txt, flag, mode or 438)
end

function Path:_read()
  return files.read(check_self(self):_fs_filename())
end

function Path:_read_async(callback)
  return files.read_async(self:_fs_filename(), callback)
end

--- Read synchronously or pass a callback to receive the contents once.
--- Async failures call callback(nil, err) after releasing any open descriptor.
---@param callback? fun(data: string?, err: string?)
---@return string? contents
function Path:read(callback)
  if callback then
    return self:_read_async(callback)
  end
  return self:_read()
end

--- Return the first lines without a final line feed.
---@param lines? integer
---@return string?
function Path:head(lines)
  return files.lines(check_self(self):_fs_filename(), lines or 10, false)
end

--- Return the last lines, including an unterminated last line.
---@param lines? integer
---@return string?
function Path:tail(lines)
  return files.lines(check_self(self):_fs_filename(), lines or 10, true)
end

function Path:readlines()
  self = check_self(self)

  local data = self:read()

  data = data:gsub("\r", "")
  return vim.split(data, "\n")
end

function Path:iter()
  local data = self:readlines()
  local i = 0
  local n = #data
  return function()
    i = i + 1
    if i <= n then
      return data[i]
    end
  end
end

--- Read up to length bytes. A negative offset counts back from the end of the file.
---@param offset integer
---@param length integer
---@return string?
function Path:readbyterange(offset, length)
  return files.range(check_self(self):_fs_filename(), offset, length)
end

function Path:find_upwards(filename)
  local folder = Path:new(self)
  local root = path.root(folder:absolute())

  while true do
    local p = folder:joinpath(filename)
    if p:exists() then
      return p
    end
    if folder:absolute() == root then
      break
    end
    folder = folder:parent()
  end
  return nil
end

return Path
