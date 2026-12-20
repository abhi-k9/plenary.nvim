--- Path.lua
---
--- Goal: Create objects that are extremely similar to Python's `Path` Objects.
--- Reference: https://docs.python.org/3/library/pathlib.html

local uv = vim.uv

local names = require "plenary.path._paths"
local files = require "plenary.path._io"
local path = names.path
local clean = names.clean
local is_uri = names.is_uri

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

-- A relative name binds to its working directory on first use. Cache only
-- that base, never a resolved leaf. A link may be replaced between calls.
Path.__index = function(t, k)
  if k == "_cwd" then
    local cwd = names.working_directory(t.filename)
    t._cwd = cwd
    return cwd
  end
  return rawget(Path, k)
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
  local path_string, base
  if type(path_input) == "table" then
    sep = path_input.sep or path.sep
    if Path.is_path(path_input[1]) then
      base = rawget(path_input[1], "_cwd")
    end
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
    _cwd = base,

    _sep = sep,
  }

  setmetatable(obj, Path)

  return obj
end

function Path:_fs_filename()
  if names.is_absolute(self.filename, path.sep) then
    return names.native(self.filename)
  end
  return names.anchor(self.filename, self._cwd)
end

function Path:_stat()
  -- Stat each time so exists() and the type checks see later filesystem changes.
  return uv.fs_stat(self:_fs_filename()) or {}
end

function Path:joinpath(...)
  return Path:new(self, ...)
end

--- Existing relative names resolve their final link. For absolute names,
--- keep the final entry, even when a parent step crosses a directory link.
function Path:absolute()
  if self:is_absolute() then
    return names.absolute(self.filename, rawget(self, "_cwd"))
  end
  local name = self:_fs_filename()
  return uv.fs_realpath(name) or names.absolute(name, self._cwd)
end

function Path:exists()
  return not vim.tbl_isempty(self:_stat())
end

function Path:expand()
  if is_uri(self.filename) then
    return self.filename
  end

  local name = self.filename
  if name:sub(1, 1) == "." then
    return uv.fs_realpath(self:_fs_filename()) or vim.fn.fnamemodify(self:_fs_filename(), ":p")
  end
  if self:exists() then
    return name
  end
  if name == "~" or name:match "^~[/\\]" then
    return uv.os_homedir() .. name:sub(2)
  end
  -- Only a leading variable is a shortcut. Neither the remaining filename
  -- nor the replacement is a Lua pattern or replacement string.
  local variable = name:match "^%$([%a_][%w_]*)"
  if variable then
    return assert(os.getenv(variable), "Path not valid") .. name:sub(#variable + 2)
  end
  return name
end

local function relative_name(name, cwd)
  if is_uri(name) then
    return name
  end
  local filename = clean(names.native(name))
  cwd = clean(names.native(cwd))
  if filename == cwd then
    return "."
  end
  if cwd:sub(-1) ~= path.sep then
    cwd = cwd .. path.sep
  end
  if filename:sub(1, #cwd) == cwd then
    return filename:sub(#cwd + 1)
  end
  if path.sep == "\\" and name:find("/", 1, true) then
    return name
  end
  return filename
end

--- Strip a matching directory prefix in place. Compare whole components so
--- a base named 'src' cannot trim 'src-old'.
function Path:make_relative(cwd)
  self.filename = relative_name(self.filename, cwd or self._cwd)
  return self.filename
end

--- Format a display string without changing the name used by later I/O.
function Path:normalize(cwd)
  if is_uri(self.filename) then
    return self.filename
  end
  local filename = relative_name(self.filename, cwd or self._cwd)

  -- Substitute home directory w/ "~"
  -- string.gsub is not useful here because usernames with dashes at the end
  -- will be seen as a regexp pattern rather than a raw string
  local home = path.home
  if string.sub(path.home, -1) ~= path.sep then
    home = home .. path.sep
  end
  local start, finish = string.find(filename, home, 1, true)
  if start == 1 then
    filename = "~" .. path.sep .. string.sub(filename, (finish + 1), -1)
  end

  return names.normalize(clean(filename), self._cwd)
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
  return files.mkdir(self:_fs_filename(), opts.mode or 448, opts.parents, opts.exists_ok ~= false)
end

-- Remove trailing separators so a final directory link remains a link for
-- lstat/unlink. Validate the entry before adding the cwd prefix.
local function entry_name(p)
  local name = names.native(p.filename)
  assert(name ~= "" and not names.is_root(name), "Expected a named directory entry")
  local entry = p:_fs_filename():gsub(path.sep .. "+$", "")
  local last = entry:match("[^" .. path.sep .. "]+$")
  assert(last and last ~= "." and last ~= "..", "Expected a named directory entry")
  return entry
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
    self.filename, self._cwd = dest.filename, rawget(dest, "_cwd")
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

-- Canonical names are comparison keys only. Keep the original names for
-- system calls and the original Path objects for delayed prompt results.
local function directory_key(name)
  local resolved, err, code = uv.fs_realpath(name)
  if not resolved and code == "ENOENT" then
    return nil
  end
  assert(resolved, err)
  return path.sep == "\\" and resolved:lower() or resolved
end

local function inside(name, root)
  local prefix = root:sub(-1) == path.sep and root or root .. path.sep
  return name == root or name:sub(1, #prefix) == prefix
end

local function copy(self, dest, opts, traversal)
  local source, target = self:_fs_filename(), dest:_fs_filename()
  local success = {}
  if not self:is_dir() then
    if opts.interactive and dest:exists() then
      -- The selector may answer after a chdir or a Path mutation. Capture
      -- both names now and consume the first answer, including cancellation.
      local answered = false
      vim.ui.select({ "Yes", "No" }, { prompt = string.format("Overwrite existing %s?", target) }, function(item, idx)
        if answered then
          return
        end
        answered = true
        success[dest] = item == "Yes" and idx == 1 and uv.fs_copyfile(source, target) or false
      end)
    else
      success[dest] = uv.fs_copyfile(source, target, { excl = opts.override == false }) or false
    end
    return success
  end
  if not opts.recursive then
    error(string.format("Warning: %s was not copied as `recursive=false`", self:absolute()))
  end

  local key = assert(directory_key(source))
  if not traversal then
    -- A missing destination can still have a parent symlink into the source.
    local ancestor, resolved = target, directory_key(target)
    while not resolved do
      ancestor = assert(names.parent(ancestor))
      resolved = directory_key(ancestor)
    end
    assert(not inside(resolved, key), "Cannot copy a directory inside itself")
    traversal = { active = {} }
  else
    assert(not traversal.active[key], "Recursive copy encountered a directory cycle")
    assert(not inside(key, traversal.output), "Cannot copy from inside the destination")
  end
  dest:mkdir { parents = opts.parents, exists_ok = opts.exists_ok ~= false }
  traversal.output = traversal.output or assert(directory_key(target))
  traversal.active[key] = true
  local entries = require("plenary.scandir").scan_dir(source, {
    respect_gitignore = opts.respect_gitignore,
    hidden = opts.hidden ~= false,
    depth = 1,
    add_dirs = true,
    on_error = function(err)
      error(err, 0)
    end,
  })
  for _, entry in ipairs(entries) do
    local child = dest:joinpath(entry:match("[^" .. path.sep .. "]+$"))
    success[child] = copy(Path:new(entry), child, opts, traversal)
  end
  -- A sibling link to the same directory is a valid independent copy.
  traversal.active[key] = nil
  return success
end

--- Copy files or folders with defaults akin to GNU's `cp`.
---@param opts PlenaryCopyOptions
---@return table<Path, boolean|table> Results keyed by destination, nested for directories.
function Path:copy(opts)
  assert(opts.destination, "A copy destination is required")
  return copy(self, Path:new(opts.destination), opts)
end

function Path:touch(opts)
  opts = opts or {}

  local name = self:_fs_filename()
  if self:exists() then
    local new_time = os.time()
    assert(uv.fs_utime(name, new_time, new_time))
    return
  end

  if opts.parents then
    local parent = names.parent(name)
    if parent then
      files.mkdir(parent, 448, true, true)
    end
  end

  -- If another writer created the file after stat, never truncate it.
  local fd = assert(uv.fs_open(name, "a", opts.mode or 420))
  assert(uv.fs_close(fd))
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

function Path:parent()
  local name = self:absolute()
  return Path:new(names.parent(name) or path.root(name))
end

function Path:parents()
  local results = {}
  local cur = self:absolute()
  repeat
    cur = names.parent(cur)
    if cur then
      table.insert(results, cur)
    end
  until not cur
  if #results == 0 then
    results[1] = path.root(self:absolute())
  end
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
  local folder = self
  while folder do
    local candidate = folder:joinpath(filename)
    if candidate:exists() then
      return candidate
    end
    local name = folder:_fs_filename()
    -- Walk real ancestors where possible, including through alias/.. .
    -- A missing starting leaf can still have an existing parent.
    local resolved = uv.fs_realpath(name) or name
    if resolved == path.root(resolved) then
      break
    end
    local parent = names.parent(resolved)
    folder = parent and Path:new(parent)
  end
  return nil
end

return Path
