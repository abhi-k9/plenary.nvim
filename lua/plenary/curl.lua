-- Curl wrapper originally by github.com/tami5. Arguments go straight to
-- the executable. See PlenaryCurlOptions and tests/plenary/curl_spec.lua.

local util, parse = {}, {}

-- Helpers --------------------------------------------------
-------------------------------------------------------------
local F = require "plenary.functional"
local J = require "plenary.job"
local P = require "plenary.path"
local compat = require "plenary.compat"
local uv = vim.uv

-- Utils ----------------------------------------------------
-------------------------------------------------------------

util.url_encode = function(str)
  if type(str) ~= "number" then
    str = str:gsub("\r?\n", "\r\n")
    str = str:gsub("([^%w%-%.%_%~ ])", function(c)
      return string.format("%%%02X", c:byte())
    end)
    str = str:gsub(" ", "+")
    return str
  else
    return str
  end
end

util.kv_to_list = function(kv, prefix, sep)
  return compat.flatten(F.kv_map(function(kvp)
    return { prefix, kvp[1] .. sep .. kvp[2] }
  end, kv))
end

util.kv_to_str = function(kv, sep, kvsep, encode_keys)
  return F.join(
    F.kv_map(function(kvp)
      local key = encode_keys and util.url_encode(kvp[1]) or kvp[1]
      return key .. kvsep .. util.url_encode(kvp[2])
    end, kv),
    sep
  )
end

-- Parsers ----------------------------------------------------
---------------------------------------------------------------

-- RFC 9110 tokens exclude whitespace, control characters and curl's @file
-- header syntax. Values may contain spaces but never a second header line.
local function token(s)
  return type(s) == "string" and s:match "^[%w!#$%%&'*+%.%^_`|~%-]+$"
end

parse.headers = function(opts)
  local args, seen = {}, {}
  local function add(name, value, literal)
    assert(token(name), "Invalid HTTP header name")
    assert(type(value) == "string" or type(value) == "number", "Invalid HTTP header value")
    value = tostring(value)
    assert(not value:find "[%z\r\n]", "Invalid HTTP header value")

    -- Keep the content_type shorthand for existing callers. Check the final
    -- case-insensitive field name before appending, so iteration order never
    -- decides which value survives.
    if not literal then
      name = (" " .. name:gsub("_", "-")):gsub("%W%l", string.upper):sub(2)
    end
    local key = name:lower()
    assert(not seen[key], "Duplicate HTTP header: " .. name)
    seen[key] = true

    -- curl suppresses a default header for "Name:" but sends an empty field
    -- for "Name;". Keep suppression for the legacy options.
    args[#args + 1] = "-H"
    args[#args + 1] = literal and value == "" and (name .. ";") or (name .. ": " .. value)
  end

  for name, value in pairs(opts.headers or {}) do
    add(name, value, false)
  end
  for name, value in pairs(opts.literal_headers or {}) do
    add(name, value, true)
  end
  if opts.accept then
    add("Accept", opts.accept, false)
  end
  return args
end

parse.data_body = function(t)
  if not t then
    return
  end
  return util.kv_to_list(t, "--data-raw", "=")
end

parse.raw_body = function(xs)
  if not xs then
    return
  end
  if type(xs) == "table" then
    return parse.data_body(xs)
  else
    return { "--data-raw", xs }
  end
end

parse.form = function(t)
  if not t then
    return
  end
  return util.kv_to_list(t, "-F", "=")
end

parse.curl_query = function(t)
  if not t then
    return
  end
  return util.kv_to_str(t, "&", "=", true)
end

parse.method = function(s)
  if not s then
    return
  end
  assert(token(s), "Invalid HTTP method")
  if s ~= "head" then
    return { "-X", string.upper(s) }
  else
    return { "-I" }
  end
end

parse.file = function(p)
  if not p then
    return
  end
  -- A Path may already belong to a different working directory. Pass
  -- its anchored name to curl without expanding its literal components.
  local name = P.is_path(p) and p:_fs_filename() or P:new(p):expand()
  return { "-d", "@" .. name }
end

parse.auth = function(xs)
  if not xs then
    return
  end
  -- -u takes a literal user:password pair. Query-string escaping would
  -- change characters such as spaces or plus signs in the supplied value.
  if type(xs) == "table" then
    local user, password
    if vim.islist(xs) then
      assert(#xs == 2, "auth expects a user and a password")
      user, password = xs[1], xs[2]
    else
      user, password = next(xs)
      assert(user and not next(xs, user), "auth expects one user and password pair")
    end
    xs = user .. ":" .. password
  end
  return { "-u", xs }
end

parse.url = function(xs, q)
  if not xs then
    return
  end
  q = parse.curl_query(q)
  if type(xs) == "string" then
    if not q or q == "" then
      return xs
    end
    local url, fragment = xs:match "^([^#]*)(.*)$"
    local sep = "?"
    if url:find("?", 1, true) then
      sep = url:match "[?&]$" and "" or "&"
    end
    return url .. sep .. q .. fragment
  elseif type(xs) == "table" then
    error "Low level URL definition is not supported."
  end
end

parse.http_version = function(s)
  if not s then
    return
  end
  if s == "HTTP/0.9" or s == "HTTP/1.0" or s == "HTTP/1.1" or s == "HTTP/2" or s == "HTTP/3" then
    s = s:lower()
    s = s:gsub("/", "")
    return { "--" .. s }
  else
    error "Unknown HTTP version."
  end
end

-- Parse Request -------------------------------------------
------------------------------------------------------------
parse.request = function(opts)
  if opts.body then
    local b = opts.body
    local silent_is_file = function()
      local status, result = pcall(P.is_file, P.new(b))
      return status and result
    end
    opts.body = nil
    if type(b) == "table" then
      opts.data = b
    elseif silent_is_file() then
      opts.in_file = b
    elseif type(b) == "string" then
      opts.raw_body = b
    end
  end
  -- Build an argv list for Job. Each header or body remains one argument even
  -- when it contains spaces. Job passes these arguments directly to curl.
  local result = { "-sSL", opts.dump }
  local append = function(v)
    if v then
      table.insert(result, v)
    end
  end

  if opts.insecure then
    table.insert(result, "--insecure")
  end
  if opts.proxy then
    table.insert(result, { "--proxy", opts.proxy })
  end
  if opts.compressed then
    table.insert(result, "--compressed")
  end
  append(parse.method(opts.method))
  append(parse.headers(opts))
  append(parse.raw_body(opts.raw_body))
  append(parse.data_body(opts.data))
  append(parse.form(opts.form))
  append(parse.file(opts.in_file))
  append(parse.auth(opts.auth))
  append(parse.http_version(opts.http_version))
  if opts.timeout then
    append { "--max-time", string.format("%.3f", math.ceil(opts.timeout) / 1000) }
  end
  append(opts.raw)
  -- An explicit opt-out also overrides --location from curlrc or raw.
  if opts.redirect == false then
    append { "--no-location" }
  end
  if opts.output then
    table.insert(result, { "-o", opts.output })
  end
  table.insert(result, "--")
  table.insert(result, parse.url(opts.url, opts.query))
  return compat.flatten(result), opts
end

-- Parse response ------------------------------------------
------------------------------------------------------------
parse.response = function(lines, dump_path, code)
  local headers = P.readlines(dump_path)
  local status = nil
  local processed_headers = {}

  -- Redirects can produce several HTTP header blocks. Keep the last status
  -- and collect header fields from every block in the order curl wrote them.
  for _, line in ipairs(headers) do
    local status_match = line:match "^HTTP/%S*%s+(%d+)"
    if status_match then
      status = tonumber(status_match)
    elseif line ~= "" then
      table.insert(processed_headers, line)
    end
  end

  local body = F.join(lines, "\n")

  return {
    status = status or 0,
    headers = processed_headers,
    body = body,
    exit = code,
  }
end

---@class PlenaryCurlResponse
---@field status integer
---@field headers string[]
---@field body string
---@field exit integer

---@class PlenaryCurlOptions
---@field url? string
---@field method? string
---@field headers? table<string,string|number> Legacy formatting, e.g. content_type becomes Content-Type.
---@field literal_headers? table<string,string|number> Exact field names. An empty string sends an empty field.
---@field query? table
---@field body? string|table A string naming an existing file uploads it.
---@field in_file? string|Path Upload from a filename or an anchored Path.
---@field raw_body? string Literal text, even when it names a local file.
---@field data? table
---@field form? table Trusted curl form expressions, including file references.
---@field raw? string[] Trusted extra arguments.
---@field dump? string[] Temporary header file flag and name, removed on completion.
---@field output? string
---@field accept? string
---@field http_version? string
---@field proxy? string
---@field insecure? boolean
---@field redirect? boolean Follow redirects by default. Set false to return the first response.
---@field timeout? number Milliseconds, or zero for no curl deadline
---@field auth? string|string[]|table<string,string>
---@field callback? fun(response: PlenaryCurlResponse)
---@field on_error? fun(err: {message: string, exit: integer?, signal: integer?, stderr: string?})
---@field stream? fun(err: string?, line: string, job: Job)
---@field dry_run? boolean

---@param specs PlenaryCurlOptions
---@return PlenaryCurlResponse|Job|string[]
local request = function(specs)
  vim.validate("redirect", specs.redirect, "boolean", true)
  local asynchronous = specs.callback or specs.stream
  local timeout = specs.timeout
  if timeout == nil and not asynchronous then
    timeout = 10000
  end
  if timeout ~= nil then
    assert(type(timeout) == "number" and timeout >= 0 and timeout < math.huge, "timeout must be milliseconds")
  end

  local opts = vim.tbl_extend("force", {
    compressed = package.config:sub(1, 1) ~= "\\",
    dry_run = false,
  }, specs)
  opts.timeout = timeout
  -- curl writes headers to a separate file so stdout can carry the response body.
  -- dry_run only builds argv and needs no file to clean up.
  local dump_path, temporary
  if not opts.dump then
    if opts.dry_run then
      opts.dump = { "-D", vim.fn.tempname() }
    else
      local template = assert(uv.os_tmpdir()) .. P.path.sep .. "plenary_curl_XXXXXX"
      local fd, path = uv.fs_mkstemp(template)
      assert(fd, path)
      dump_path, temporary = path, true
      uv.fs_close(fd)
      opts.dump = { "-D", path }
    end
  elseif not opts.dry_run then
    local dump = opts.dump
    assert(
      type(dump) == "table"
        and (dump[1] == "-D" or dump[1] == "--dump-header")
        and type(dump[2]) == "string"
        and dump[2] ~= ""
        and dump[2] ~= "-"
        and #dump == 2,
      "Expected a header dump flag and temporary filename"
    )
    -- Callers can mutate their table or change cwd before the job exits.
    dump_path = P:new(dump[2]):_fs_filename()
    opts.dump = { dump[1], dump_path }
  end

  local response, request_error = {}, nil
  local job
  local ok, result = pcall(function()
    local args = parse.request(opts)
    if opts.dry_run then
      return args
    end

    job = J:new {
      command = vim.g.plenary_curl_bin_path or "curl",
      args = args,
      on_stdout = opts.stream,
      on_exit = function(j, code, signal)
        local parsed, output
        -- A completed transfer can carry an HTTP error status such as 404.
        -- A curl process failure goes through on_error or the Lua error path.
        if code == 0 and signal == 0 then
          parsed, output = pcall(parse.response, j:result(), dump_path, code)
        else
          output = {
            -- Keep potentially sensitive response details out of uncaught errors.
            message = string.format("curl error exit_code=%s signal=%s", code, signal),
            stderr = opts.on_error and vim.inspect(j:stderr_result()) or nil,
            exit = code,
            signal = signal,
          }
        end
        uv.fs_unlink(dump_path)
        dump_path = nil
        if not parsed then
          local err = type(output) == "table" and output or { message = tostring(output), exit = code }
          if opts.on_error then
            opts.on_error(err)
          elseif asynchronous then
            error(err.message)
          else
            request_error = err.message
          end
        elseif opts.callback then
          opts.callback(output)
        else
          response = output
        end
      end,
    }

    if asynchronous then
      job:start()
      return job
    end

    -- curl enforces the transfer deadline. Give the process time to report its exit status.
    job:sync(timeout == 0 and 2147483647 or math.ceil(timeout) + 1000)
    if request_error then
      error(request_error, 0)
    end
    return response
  end)
  if not ok then
    if job then
      job:cancel "sigkill"
    end
    if temporary and dump_path then
      uv.fs_unlink(dump_path)
    end
    error(result, 0)
  end

  return result
end

-- Main ----------------------------------------------------
------------------------------------------------------------
return (function()
  local partial = function(method)
    return function(url, opts)
      local spec = {}
      if type(url) == "table" then
        opts = url
      else
        spec.url = url
      end
      if method ~= "request" then
        spec.method = method
      end
      opts = vim.tbl_extend("keep", opts or {}, spec)
      assert(type(opts.url) == "string", "A URL is required")
      return request(opts)
    end
  end
  return {
    get = partial "get",
    post = partial "post",
    put = partial "put",
    head = partial "head",
    patch = partial "patch",
    delete = partial "delete",
    request = partial "request",
  }
end)()
