local dirname = function(p)
  -- Error handlers may run in a libuv callback where vim.fn is unavailable.
  return p:match "^(.*)[/\\]"
end

-- Skip this helper, the xpcall error handler, and assertion library frames
-- so the traceback starts at the failing spec.
local function get_trace()
  local level = 3
  local thisdir = dirname(debug.getinfo(1, "Sl").source)
  local info = debug.getinfo(level, "Sl")
  while
    info
    and (
      info.what == "C"
      or info.short_src:match "luassert[/\\].*%.lua$"
      or (info.source:sub(1, 1) == "@" and thisdir == dirname(info.source))
    )
  do
    level = level + 1
    info = debug.getinfo(level, "Sl")
  end

  local trace = debug.traceback("", level)
  return trace:sub(1, trace:find "\n%s*%[C]" or #trace)
end

local is_headless = require("plenary.nvim_meta").is_headless

-- We are shadowing print so people can reliably print messages
print = function(...)
  for _, v in ipairs { ... } do
    io.stdout:write(tostring(v))
    io.stdout:write "\t"
  end

  io.stdout:write "\r\n"
end

local mod = {}

local results = { pass = {}, fail = {}, errs = {}, pending = {} }
local filter
-- The description stack doubles as the full test name and the scope for hooks.
-- Snapshot it for each result before leaving the current describe or it block.
local current_description = {}
local current_before_each = {}
local current_after_each = {}

local add_description = function(desc)
  table.insert(current_description, desc)

  return vim.deepcopy(current_description)
end

local pop_description = function()
  current_description[#current_description] = nil
end

local add_new_each = function()
  current_before_each[#current_description] = {}
  current_after_each[#current_description] = {}
end

local clear_last_each = function()
  current_before_each[#current_description] = nil
  current_after_each[#current_description] = nil
end

local function trace_error(msg)
  return tostring(msg) .. "\n" .. get_trace()
end

local call_inner = function(desc, func)
  local desc_stack = add_description(desc)
  add_new_each()
  local ok, msg = xpcall(func, trace_error)
  clear_last_each()
  pop_description()

  return ok, msg, desc_stack
end

local color_table = {
  yellow = 33,
  green = 32,
  red = 31,
}

local color_string = function(color, str)
  if not is_headless then
    return str
  end

  return string.format("%s[%sm%s%s[%sm", string.char(27), color_table[color] or 0, str, string.char(27), 0)
end

local SUCCESS = color_string("green", "Success")
local FAIL = color_string("red", "Fail")
local PENDING = color_string("yellow", "Pending")

local HEADER = string.rep("=", 40)

mod.format_results = function(res)
  print ""
  print(color_string("green", "Success: "), #res.pass)
  print(color_string("red", "Failed : "), #res.fail)
  print(color_string("red", "Errors : "), #res.errs)
  print(HEADER)
end

mod.describe = function(desc, func)
  describe = mod.inner_describe
  local ok, msg, desc_stack = call_inner(desc, func)
  describe = mod.describe

  if not ok then
    table.insert(results.errs, {
      descriptions = desc_stack,
      msg = msg,
    })
  end
end

mod.inner_describe = function(desc, func)
  local ok, msg, desc_stack = call_inner(desc, func)

  if not ok then
    table.insert(results.errs, {
      descriptions = desc_stack,
      msg = msg,
    })
  end
end

mod.before_each = function(fn)
  table.insert(current_before_each[#current_description], fn)
end

mod.after_each = function(fn)
  table.insert(current_after_each[#current_description], fn)
end

mod.clear = function()
  vim.api.nvim_buf_set_lines(0, 0, -1, false, {})
end

local indent = function(msg, spaces)
  if spaces == nil then
    spaces = 4
  end

  local prefix = string.rep(" ", spaces)
  return prefix .. msg:gsub("\n", "\n" .. prefix)
end

local run_each = function(tbl, errors, stop_on_error)
  for _, v in ipairs(tbl) do
    for _, w in ipairs(v) do
      if type(w) == "function" then
        local ok, msg = xpcall(w, trace_error)
        if not ok then
          table.insert(errors, msg)
          if stop_on_error then
            return
          end
        end
      end
    end
  end
end

local function matches(desc)
  if not filter then
    return true
  end
  return (table.concat(current_description, " ") .. " " .. desc):find(filter, 1, true) ~= nil
end

mod.it = function(desc, func)
  if not matches(desc) then
    return
  end
  -- Failed setup skips the body. Every teardown still gets a chance to
  -- release its resources, in the same declaration order as successful tests.
  local errors = {}
  run_each(current_before_each, errors, true)
  if #errors > 0 then
    func = function() end
  end
  local ok, msg, desc_stack = call_inner(desc, func)
  run_each(current_after_each, errors)
  local hook_error = #errors > 0
  if not ok then
    table.insert(errors, 1, msg)
  end

  local test_result = {
    descriptions = desc_stack,
    msg = nil,
  }

  local to_insert
  if #errors > 0 then
    to_insert = hook_error and results.errs or results.fail
    msg = table.concat(errors, "\n")
    test_result.msg = msg

    print(FAIL, "||", table.concat(test_result.descriptions, " "))
    print(indent(msg, 12))
  else
    to_insert = results.pass
    print(SUCCESS, "||", table.concat(test_result.descriptions, " "))
  end

  table.insert(to_insert, test_result)
end

mod.pending = function(desc)
  if not matches(desc) then
    return
  end
  local curr_stack = vim.deepcopy(current_description)
  table.insert(curr_stack, desc)
  table.insert(results.pending, { descriptions = curr_stack })
  print(PENDING, "||", table.concat(curr_stack, " "))
end

describe = mod.describe
it = mod.it
pending = mod.pending
before_each = mod.before_each
after_each = mod.after_each
clear = mod.clear
---@type Luassert
assert = require "luassert"

mod.run = function(file, opts)
  opts = opts or {}
  filter = opts.filter
  results = { pass = {}, fail = {}, errs = {}, pending = {} }

  print("\n" .. HEADER)
  print("Testing: ", file)

  local function finish(code)
    if vim.in_fast_event() then
      vim.schedule(function()
        finish(code)
      end)
      return
    end
    if opts.report then
      vim.fn.writefile({ vim.json.encode(results) }, opts.report)
    end
    if is_headless then
      return vim.cmd(code .. "cq")
    end
  end

  -- Neovim can continue to -c after an unreadable init, a Lua init error,
  -- or an uncaught Vimscript exception. Do not run against partial setup.
  if opts.check_init then
    local err = vim.v.errmsg
    if err:match "^E282:" or err:match "^E511[23]:" or err:match "^E605:" then
      results.errs[1] = { descriptions = { "Load init" }, msg = err }
      print(err)
      return finish(2)
    end
  end

  local loaded, msg = loadfile(file)
  if not loaded then
    print(HEADER)
    print "FAILED TO LOAD FILE"
    print(color_string("red", msg))
    print(HEADER)
    results.errs[1] = { descriptions = { "Load spec" }, msg = msg }
    return finish(2)
  end

  -- A spec can yield while waiting for an editor callback. Finish the report
  -- and set the child exit code only after the whole spec returns.
  coroutine.wrap(function()
    local ok, err = xpcall(loaded, function(problem)
      return debug.traceback(tostring(problem), 2)
    end)
    if not ok then
      table.insert(results.errs, { descriptions = { "Run spec" }, msg = err })
    end

    mod.format_results(results)
    if #results.errs ~= 0 then
      print("We had an unexpected error: ", vim.inspect(results.errs))
      return finish(2)
    elseif #results.fail > 0 then
      print "Tests Failed. Exit: 1"
      return finish(1)
    end
    return finish(0)
  end)()
end

return mod
