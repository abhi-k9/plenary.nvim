local Path = require "plenary.path"
local names = require "plenary.path._paths"
local os_sep = Path.path.sep
local Deque = require("plenary.async.structs").Deque
local compat = require "plenary.compat"

local uv = vim.uv

local m = {}

-- Compile the subset of gitignore globs handled here into Lua patterns once per root.
-- A matching negated pattern can include a path excluded by an ignore pattern.
local make_gitignore = function(basepath)
  local patterns = {}
  local valid = false
  for _, v in ipairs(basepath) do
    local p = Path:new(v .. os_sep .. ".gitignore")
    if p:exists() then
      valid = true
      patterns[v] = { ignored = {}, negated = {} }
      for l in p:iter() do
        local prefix = l:sub(1, 1)
        local negated = prefix == "!"
        if negated then
          l = l:sub(2)
          prefix = l:sub(1, 1)
        end
        if not (prefix == "" or prefix == "#") then
          local el = vim.trim(l)
          el = el:gsub("%-", "%%-")
          el = el:gsub("%.", "%%.")
          el = el:gsub("/%*%*/", "/%%w+/")
          el = el:gsub("%*%*", "")
          el = el:gsub("%*", "%%w+")
          el = el:gsub("%?", "%%w")
          if el ~= "" then
            if prefix == "/" then
              el = "^" .. el
            end
            table.insert(negated and patterns[v].negated or patterns[v].ignored, el)
          end
        end
      end
    end
  end
  if not valid then
    return nil
  end
  return function(bp, entry)
    for _, v in ipairs(bp) do
      -- Only the rule is a pattern. A checkout name can contain %, [
      -- or words matched by its own ignore rules.
      local _, last = entry:find(v, 1, true)
      if patterns[v] and last then
        local candidate = entry:sub(last + 1)
        if os_sep == "\\" then
          candidate = candidate:gsub("\\", "/")
        end
        local negated = false
        for _, w in ipairs(patterns[v].ignored) do
          if not negated and candidate:match(w) then
            for _, inverse in ipairs(patterns[v].negated) do
              if not negated and candidate:match(inverse) then
                negated = true
              end
            end
            if not negated then
              -- Be conservative if a negation could include a descendant.
              return false, #patterns[v].negated > 0
            end
          end
        end
      end
    end
    return true
  end
end
-- exposed for testing
m.__make_gitignore = make_gitignore

local handle_depth = function(base_paths, entry, depth)
  for _, v in ipairs(base_paths) do
    if entry:find(v, 1, true) then
      local cut = entry:sub(#v + 1, -1)
      cut = cut:sub(1, 1) == os_sep and cut:sub(2, -1) or cut
      local _, count = cut:gsub(os_sep, "")
      if depth <= (count + 1) then
        return nil
      end
    end
  end
  return entry
end

local gen_search_pat = function(pattern)
  if type(pattern) == "string" then
    return function(entry)
      return entry:match(pattern)
    end
  elseif type(pattern) == "table" then
    return function(entry)
      for _, v in ipairs(pattern) do
        if entry:match(v) then
          return true
        end
      end
      return false
    end
  elseif type(pattern) == "function" then
    return pattern
  end
end

local function emit(opts, data, entry, typ)
  if data then
    table.insert(data, entry)
  end
  if opts.on_insert then
    opts.on_insert(entry, typ)
  end
end

-- Use a FIFO with constant-time removal. Removing index 1 from a Lua array
-- shifts all the remaining paths on every visit to a wide directory.
local function queue(roots)
  local pending = Deque.new()
  for _, root in ipairs(roots) do
    pending:pushright(root)
  end
  return pending
end

local function process_item(opts, name, typ, current_dir, pending, roots, data, gitignore, matches)
  if not opts.hidden and name:sub(1, 1) == "." then
    return
  end
  local entry = current_dir .. os_sep .. name
  local directory = typ == "directory"
  local visible, may_include = true, false
  if gitignore then
    visible, may_include = gitignore(roots, directory and entry .. "/" or entry)
  end

  -- A search filter selects results, never subtrees. Only prune ignored
  -- directories when the root has no rules that might re-include a child.
  if directory and (visible or may_include) and (not opts.depth or handle_depth(roots, entry, opts.depth)) then
    pending:pushright(entry)
  end
  if not visible or (directory and not (opts.add_dirs or opts.only_dirs)) or (not directory and opts.only_dirs) then
    return
  end
  if not matches or matches(entry) then
    emit(opts, data, entry, typ)
  end
end

---@class PlenaryScanOptions
---@field hidden? boolean
---@field depth? integer
---@field add_dirs? boolean
---@field only_dirs? boolean
---@field respect_gitignore? boolean
---@field search_pattern? string|string[]|fun(path: string): boolean
---@field silent? boolean
---@field collect? boolean
---@field on_insert? fun(path: string, kind: string)
---@field on_error? fun(err: string, path: string)
---@field on_exit? fun(paths: string[], cancelled: boolean)

--- Recursively scan one root or an array of roots and return matching paths.
--- Hidden entries are skipped unless hidden=true. Set add_dirs to include
--- directories or only_dirs to return directories alone. Depth 1 visits the
--- immediate children of each root. Set silent to suppress access messages.
--- respect_gitignore reads patterns from the .gitignore in each search root.
--- search_pattern accepts a Lua pattern, an array of patterns (any match),
--- or a predicate called with the entry path. on_insert(path, type) runs for
--- each match as it is added to the result.
---@param path string|string[]
---@param opts? PlenaryScanOptions
---@return string[]
m.scan_dir = function(path, opts)
  opts = opts or {}

  local data = {}
  local base_paths = compat.flatten { path }
  -- The queue and callbacks keep the caller's spelling. Anchor libuv
  -- calls separately because even a synchronous on_insert can change cwd.
  local cwd = uv.cwd()

  local gitignore = opts.respect_gitignore and make_gitignore(base_paths) or nil
  local match_search_pat = opts.search_pattern and gen_search_pat(opts.search_pattern) or nil

  for i = #base_paths, 1, -1 do
    if uv.fs_access(names.anchor(base_paths[i], cwd), "X") == false then
      if not opts.silent then
        print(string.format("%s is not accessible by the current user!", base_paths[i]))
      end
      table.remove(base_paths, i)
    end
  end
  if #base_paths == 0 then
    return {}
  end

  local next_dir = queue(base_paths)
  repeat
    local current_dir = next_dir:popleft()
    local fd = uv.fs_scandir(names.anchor(current_dir, cwd))
    if fd then
      while true do
        local name, typ = uv.fs_scandir_next(fd)
        if name == nil then
          break
        end
        process_item(opts, name, typ, current_dir, next_dir, base_paths, data, gitignore, match_search_pat)
      end
    end
  until next_dir:is_empty()
  return data
end

--- Scan directories asynchronously with the same filters as scan_dir.
--- on_insert(path, type) receives each match. With collect=false, matches are streamed only.
--- on_error(err, path) receives scan errors while traversal continues.
--- on_exit(results, cancelled) runs once, including after cancellation or an empty scan.
--- Returns a handle whose cancel() method stops delivery and further traversal.
---@param path string|string[]
---@param opts? PlenaryScanOptions
---@return {cancel: fun(): boolean}
m.scan_dir_async = function(path, opts)
  opts = opts or {}

  local data = {}
  local collected = opts.collect ~= false and data or nil
  local base_paths = compat.flatten { path }
  -- The queue and callbacks keep the caller's spelling. Anchor libuv
  -- calls separately because even a synchronous on_insert can change cwd.
  local cwd = uv.cwd()
  local gitignore = opts.respect_gitignore and make_gitignore(base_paths) or nil
  local match_search_pat = opts.search_pattern and gen_search_pat(opts.search_pattern) or nil
  local next_dir = queue(base_paths)
  local cancelled, finished = false, false

  local function finish()
    if finished then
      return
    end
    finished = true
    if opts.on_exit then
      opts.on_exit(data, cancelled)
    end
  end

  -- One directory read is in flight at a time. Cancellation sets a flag checked
  -- both on return from libuv and between entries (on_insert can cancel a scan).
  local function scan_next()
    local current_dir = next_dir:popleft()
    if cancelled or not current_dir then
      finish()
      return
    end

    uv.fs_scandir(names.anchor(current_dir, cwd), function(err, fd)
      if cancelled then
        finish()
        return
      end
      if err then
        if opts.on_error then
          opts.on_error(err, current_dir)
        elseif not opts.silent then
          print(string.format("%s: %s", current_dir, err))
        end
      else
        while not cancelled do
          local name, typ = uv.fs_scandir_next(fd)
          if not name then
            break
          end
          process_item(opts, name, typ, current_dir, next_dir, base_paths, collected, gitignore, match_search_pat)
        end
      end
      scan_next()
    end)
  end

  if next_dir:is_empty() then
    vim.schedule(finish)
  else
    scan_next()
  end

  return {
    cancel = function()
      if cancelled or finished then
        return false
      end
      cancelled = true
      return true
    end,
  }
end

local gen_permissions = (function()
  local conv_to_octal = function(nr)
    local octal, i = 0, 1

    while nr ~= 0 do
      octal = octal + (nr % 8) * i
      nr = math.floor(nr / 8)
      i = i * 10
    end

    return octal
  end

  local type_tbl = { [1] = "p", [2] = "c", [4] = "d", [6] = "b", [10] = ".", [12] = "l", [14] = "s" }
  local permissions_tbl = { [0] = "---", "--x", "-w-", "-wx", "r--", "r-x", "rw-", "rwx" }
  local bit_tbl = { 4, 2, 1 }

  return function(cache, mode)
    if cache[mode] then
      return cache[mode]
    end

    local octal = string.format("%6d", conv_to_octal(mode))
    local l4 = octal:sub(#octal - 3, -1)
    local bit = tonumber(l4:sub(1, 1))

    local result = type_tbl[tonumber(octal:sub(1, 2))] or "-"
    for i = 2, #l4 do
      result = result .. permissions_tbl[tonumber(l4:sub(i, i))]
      if bit - bit_tbl[i - 1] >= 0 then
        result = result:sub(1, -2) .. (bit_tbl[i - 1] == 1 and "T" or "S")
        bit = bit - bit_tbl[i - 1]
      end
    end

    cache[mode] = result
    return result
  end
end)()

local gen_size = (function()
  local size_types = { "", "K", "M", "G", "T", "P", "E", "Z" }

  return function(size)
    -- TODO(conni2461): If type directory we could just return 4.0K
    for _, v in ipairs(size_types) do
      if math.abs(size) < 1024.0 then
        if math.abs(size) > 9 then
          return string.format("%3d%s", size, v)
        else
          return string.format("%3.1f%s", size, v)
        end
      end
      size = size / 1024.0
    end
    return string.format("%.1f%s", size, "Y")
  end
end)()

local gen_date = (function()
  local current_year = os.date "%Y"
  return function(mtime)
    if current_year ~= os.date("%Y", mtime) then
      return os.date("%b %d  %Y", mtime)
    end
    return os.date("%b %d %H:%M", mtime)
  end
end)()

local get_username = (function()
  local fallback = function(tbl, id)
    if not tbl then
      return id
    end
    if tbl[id] then
      return tbl[id]
    end
    tbl[id] = tostring(id)
    return id
  end

  if jit and os_sep ~= "\\" then
    local ffi = require "ffi"
    ffi.cdef [[
      typedef unsigned int __uid_t;
      typedef __uid_t uid_t;
      typedef unsigned int __gid_t;
      typedef __gid_t gid_t;

      typedef struct {
        char *pw_name;
        char *pw_passwd;
        __uid_t pw_uid;
        __gid_t pw_gid;
        char *pw_gecos;
        char *pw_dir;
        char *pw_shell;
      } passwd;

      passwd *getpwuid(uid_t uid);
    ]]

    local ffi_func = function(tbl, id)
      if tbl[id] then
        return tbl[id]
      end
      local struct = ffi.C.getpwuid(id)
      local name
      if struct == nil then
        name = tostring(id)
      else
        name = ffi.string(struct.pw_name)
      end
      tbl[id] = name
      return name
    end

    local ok = pcall(ffi_func, {}, 1000)
    if ok then
      return ffi_func
    else
      return fallback
    end
  else
    return fallback
  end
end)()

local get_groupname = (function()
  local fallback = function(tbl, id)
    if not tbl then
      return id
    end
    if tbl[id] then
      return tbl[id]
    end
    tbl[id] = tostring(id)
    return id
  end

  if jit and os_sep ~= "\\" then
    local ffi = require "ffi"
    ffi.cdef [[
      typedef unsigned int __gid_t;
      typedef __gid_t gid_t;

      typedef struct {
        char *gr_name;
        char *gr_passwd;
        __gid_t gr_gid;
        char **gr_mem;
      } group;
      group *getgrgid(gid_t gid);
    ]]

    local ffi_func = function(tbl, id)
      if tbl[id] then
        return tbl[id]
      end
      local struct = ffi.C.getgrgid(id)
      local name
      if struct == nil then
        name = tostring(id)
      else
        name = ffi.string(struct.gr_name)
      end
      tbl[id] = name
      return name
    end
    local ok = pcall(ffi_func, {}, 1000)
    if ok then
      return ffi_func
    else
      return fallback
    end
  else
    return fallback
  end
end)()

local get_max_len = function(tbl)
  if not tbl then
    return 0
  end
  local max_len = 0
  for _, v in pairs(tbl) do
    if #v > max_len then
      max_len = #v
    end
  end
  return max_len
end

local gen_ls = function(data, path, opts, cwd)
  if not data or #data == 0 then
    return {}, {}
  end

  local check_link = function(per, file)
    if per:sub(1, 1) == "l" then
      local resolved = uv.fs_realpath(names.anchor(path .. os_sep .. file, cwd))
      if not resolved then
        return file
      end
      if resolved:sub(1, #path) == path then
        resolved = resolved:sub(#path + 2, -1)
      end
      return string.format("%s -> %s", file, resolved)
    end
    return file
  end

  -- The second return value gives column ranges for highlighting each formatted row.
  -- Keep the rows and ranges paired when grouping directories at the end.
  local results, sections = {}, {}

  local users_tbl = os_sep ~= "\\" and {} or nil
  local groups_tbl = os_sep ~= "\\" and {} or nil

  local stats, permissions_cache = {}, {}
  for _, v in ipairs(data) do
    local stat = uv.fs_lstat(names.anchor(v, cwd))
    if stat then
      stats[v] = stat
      get_username(users_tbl, stat.uid)
      get_groupname(groups_tbl, stat.gid)
    end
  end

  local insert_in_results = (function()
    if not users_tbl and not groups_tbl then
      local section_spacing_tbl = { [5] = 2, [6] = 0 }

      return function(...)
        local args = { ... }
        local section = {
          { start_index = 01, end_index = 11 }, -- permissions, hardcoded indexes
          { start_index = 12, end_index = 17 }, -- size, hardcoded indexes
        }
        local cur_index = 19
        for k = 5, 6 do
          local v = section_spacing_tbl[k]
          local end_index = cur_index + #args[k]
          table.insert(section, { start_index = cur_index, end_index = end_index })
          cur_index = end_index + v
        end
        table.insert(sections, section)
        table.insert(
          results,
          string.format("%10s %5s  %s  %s", args[1], args[2], args[5], check_link(args[1], args[6]))
        )
      end
    else
      local max_user_len = get_max_len(users_tbl)
      local max_group_len = get_max_len(groups_tbl)

      local section_spacing_tbl = {
        [3] = { max = max_user_len, add = 1 },
        [4] = { max = max_group_len, add = 2 },
        [5] = { add = 2 },
        [6] = { add = 0 },
      }
      local fmt_str = "%10s %5s %-" .. max_user_len .. "s %-" .. max_group_len .. "s  %s  %s"

      return function(...)
        local args = { ... }
        local section = {
          { start_index = 01, end_index = 11 }, -- permissions, hardcoded indexes
          { start_index = 12, end_index = 17 }, -- size, hardcoded indexes
        }
        local cur_index = 18
        for k = 3, 6 do
          local v = section_spacing_tbl[k]
          local end_index = cur_index + #args[k]
          table.insert(section, { start_index = cur_index, end_index = end_index })
          if v.max then
            cur_index = cur_index + v.max + v.add
          else
            cur_index = end_index + v.add
          end
        end
        table.insert(sections, section)
        table.insert(
          results,
          string.format(fmt_str, args[1], args[2], args[3], args[4], args[5], check_link(args[1], args[6]))
        )
      end
    end
  end)()

  for name, stat in pairs(stats) do
    insert_in_results(
      gen_permissions(permissions_cache, stat.mode),
      gen_size(stat.size),
      get_username(users_tbl, stat.uid),
      get_groupname(groups_tbl, stat.gid),
      gen_date(stat.mtime.sec),
      name:sub(#path + 2, -1)
    )
  end

  if opts and opts.group_directories_first then
    local sorted_results = {}
    local sorted_sections = {}
    for k, v in ipairs(results) do
      if v:sub(1, 1) == "d" then
        table.insert(sorted_results, v)
        table.insert(sorted_sections, sections[k])
      end
    end
    for k, v in ipairs(results) do
      if v:sub(1, 1) ~= "d" then
        table.insert(sorted_results, v)
        table.insert(sorted_sections, sections[k])
      end
    end
    return sorted_results, sorted_sections
  else
    return results, sections
  end
end

--- m.ls
-- List directory contents. Will always apply --long option.  Use scan_dir for without --long
-- @param path: string
--   string has to be a valid path
-- @param opts: table to change behavior
--   opts.hidden (bool):                  if true hidden files will be added
--   opts.add_dirs (bool):                if true dirs will also be added to the results, default: true
--   opts.respect_gitignore (bool):       if true will only add files that are not ignored by git
--   opts.depth (int):                    depth on how deep the search should go, default: 1
--   opts.group_directories_first (bool): same as real ls
-- @return array with formatted output
m.ls = function(path, opts)
  opts = opts or {}
  opts.depth = opts.depth or 1
  opts.add_dirs = opts.add_dirs or true
  local cwd = uv.cwd()
  local data = m.scan_dir(path, opts)

  return gen_ls(data, path, opts, cwd)
end

--- m.ls_async
-- List directory contents. Will always apply --long option. Use scan_dir for without --long
-- @param path: string
--   string has to be a valid path
-- @param opts: table to change behavior
--   opts.hidden (bool):                  if true hidden files will be added
--   opts.add_dirs (bool):                if true dirs will also be added to the results, default: true
--   opts.respect_gitignore (bool):       if true will only add files that are not ignored by git
--   opts.depth (int):                    depth on how deep the search should go, default: 1
--   opts.group_directories_first (bool): same as real ls
--   opts.on_exit function(results):      will be called at the end (required)
m.ls_async = function(path, opts)
  opts = opts or {}
  opts.depth = opts.depth or 1
  opts.add_dirs = opts.add_dirs or true

  local cwd = uv.cwd()
  local opts_copy = vim.deepcopy(opts)

  opts_copy.on_exit = function(data)
    if opts.on_exit then
      opts.on_exit(gen_ls(data, path, opts_copy, cwd))
    end
  end

  m.scan_dir_async(path, opts_copy)
end

return m
