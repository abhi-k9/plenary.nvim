local Path = require "plenary.path"
local Job = require "plenary.job"

local log = require "plenary.log"
local win_float = require "plenary.window.float"
local uv = vim.uv

local headless = require("plenary.nvim_meta").is_headless

-- Derive the plugin's runtime path from this file. The working directory can
-- belong to a downstream plugin running its own specs.
local plenary_dir = vim.fn.fnamemodify(debug.getinfo(1).source:match "@?(.*[/\\])", ":p:h:h:h")

local harness = {}

local print_output = vim.schedule_wrap(function(_, ...)
  for _, v in ipairs { ... } do
    io.stdout:write(tostring(v))
    io.stdout:write "\n"
  end

  vim.cmd [[mode]]
end)

local get_nvim_output = function(job_id)
  return vim.schedule_wrap(function(bufnr, ...)
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    for _, v in ipairs { ... } do
      vim.api.nvim_chan_send(job_id, v .. "\r\n")
    end
  end)
end

local function command_args(command)
  -- Ex passes one string. Match the trailing Lua options table first so a path
  -- containing spaces stays intact. Expand editor shortcuts such as % on a miss.
  local pathname, options = command:match "^(.-)%s+({.*})%s*$"
  local opts = options and assert(loadstring("return " .. options))() or nil
  pathname = pathname or command
  if not uv.fs_stat(pathname) then
    pathname = vim.fn.expand(pathname)
  end
  return pathname, opts
end

local function error_suite(file, message)
  return {
    file = file,
    results = { errs = { { descriptions = { "Run spec" }, msg = message } } },
  }
end

local function finalize(opts, suites, failure, message)
  if message then
    print(message)
  end
  if opts.junit then
    local ok, err = pcall(require("plenary.test_report").write, opts.junit, suites)
    if not ok then
      print(err)
      failure = true
    end
  end
  if headless then
    return vim.cmd(failure and "1cq" or "0cq")
  end
end

local function test_paths(paths, opts)
  local minimal = not opts or not opts.init or opts.minimal or opts.minimal_init

  opts = vim.tbl_deep_extend("force", {
    nvim_cmd = vim.v.progpath,
    winopts = { winblend = 3 },
    sequential = false,
    keep_going = true,
    timeout = 50000,
  }, opts or {})

  assert(opts.filter == nil or type(opts.filter) == "string", "filter must be a string")
  assert(opts.junit == nil or type(opts.junit) == "string", "junit must be a path")
  if #paths == 0 then
    return finalize(opts, {}, not opts.allow_empty, "No *_spec.lua files found")
  end

  local res = {}
  if not headless then
    res = win_float.percentage_range_window(0.95, 0.70, opts.winopts)

    res.job_id = vim.api.nvim_open_term(res.bufnr, {})
    vim.api.nvim_buf_set_keymap(res.bufnr, "n", "q", ":q<CR>", {})

    local win = vim.wo[res.win_id][0]
    win.winhl = "Normal:Normal"
    win.conceallevel = 3
    win.concealcursor = "n"
    vim.wo[res.border_win_id][0].winhl = "Normal:Normal"
    vim.bo[res.bufnr].filetype = "PlenaryTestPopup"
    vim.cmd "mode"
  end

  local outputter = headless and print_output or get_nvim_output(res.job_id)
  -- For a filter or JUnit run, each child writes its own JSON results. The
  -- parent uses those files to count matches and assemble the combined report.
  local report_dir
  if opts.filter or opts.junit then
    report_dir = vim.fn.tempname()
    vim.fn.mkdir(report_dir, "p", 448)
  end

  local attempted = {}
  local failure = false
  local timer
  local finished = false
  local remaining = #paths

  local function finish()
    if finished then
      return
    end
    finished = true
    if timer then
      timer:close()
    end

    local suites = {}
    local matches = 0
    for _, job in ipairs(attempted) do
      local file = job.nvim_busted_path
      if job.test_error then
        table.insert(suites, error_suite(file, job.test_error))
      elseif report_dir then
        local ok, result = pcall(function()
          return vim.json.decode(table.concat(vim.fn.readfile(job.test_report), "\n"))
        end)
        if ok and type(result) == "table" then
          table.insert(suites, { file = file, results = result })
          matches = matches + #result.pass + #result.fail + #result.pending
        else
          local message = "No test results from " .. file
          table.insert(suites, error_suite(file, message))
          print(message)
          failure = true
        end
      end
    end
    if report_dir then
      vim.fn.delete(report_dir, "rf")
    end

    local message
    if not failure and opts.filter and matches == 0 and not opts.allow_empty then
      message = "No tests matched " .. vim.inspect(opts.filter)
      failure = true
    end
    return finalize(opts, suites, failure, message)
  end

  -- A timeout can mark a job done before its scheduled exit callback runs.
  -- Count each child once so both paths can share completion handling.
  local function complete(job, err)
    if job.test_done then
      return
    end
    job.test_done = true
    job.test_error = err
    remaining = remaining - 1
    failure = failure or err ~= nil or job.code ~= 0 or job.signal ~= 0
    if err then
      outputter(res.bufnr, err)
    end
  end

  local function stop_unfinished()
    for _, job in ipairs(attempted) do
      if not job.test_done then
        job:cancel "sigkill"
        complete(job, "Timed out running " .. job.nvim_busted_path)
      end
    end
  end

  log.debug "Running..."
  for i, p in ipairs(paths) do
    local args = {
      "--headless",
      "--cmd",
      "let $PLENARY_TEST_TIMEOUT = " .. vim.inspect(tostring(opts.timeout)),
      "-c",
      "lua vim.opt.runtimepath:append('.') vim.opt.runtimepath:append("
        .. vim.inspect(plenary_dir)
        .. ") vim.cmd('runtime plugin/plenary.vim')",
    }

    if minimal then
      table.insert(args, "--noplugin")
      if opts.minimal_init then
        table.insert(args, "-u")
        table.insert(args, opts.minimal_init)
      else
        -- --noplugin alone still runs the user's init. Start clean and add
        -- the checkout and Plenary to the runtime path with the command above.
        table.insert(args, "--clean")
      end
    elseif opts.init then
      table.insert(args, "-u")
      table.insert(args, opts.init)
    end

    local file = p:absolute()
    local child_report = report_dir and (report_dir .. "/" .. i .. ".json")
    table.insert(args, "-c")
    table.insert(
      args,
      string.format(
        'lua require("plenary.busted").run(%s, %s)',
        vim.inspect(file),
        vim.inspect({ filter = opts.filter, report = child_report }, { newline = " ", indent = "" })
      )
    )

    -- Stream a single spec live. For multiple specs, print each child's buffered
    -- output together on exit so concurrent test names and traces stay together.
    local function output_single(_, data)
      if #paths == 1 and data ~= nil then
        outputter(res.bufnr, data)
      end
    end

    local job = Job:new {
      command = opts.nvim_cmd,
      args = args,
      skip_validation = true,
      on_stdout = output_single,
      on_stderr = output_single,
      on_exit = vim.schedule_wrap(function(j)
        if #paths ~= 1 then
          for _, stream in ipairs { j:stderr_result(), j:result() } do
            for _, line in ipairs(stream) do
              outputter(res.bufnr, line)
            end
          end
        end
        complete(j)
        if not headless and not opts.sequential and remaining == 0 then
          finish()
        end
      end),
    }
    job.nvim_busted_path = file
    job.test_report = child_report
    table.insert(attempted, job)
    outputter(res.bufnr, "Scheduling: " .. file)

    local ok, err = pcall(job.start, job)
    if not ok then
      complete(job, tostring(err))
    elseif opts.sequential and not vim.wait(opts.timeout, function()
      return job.test_done
    end) then
      stop_unfinished()
    end
    if opts.sequential and failure and not opts.keep_going then
      break
    end
  end

  if not opts.sequential and remaining > 0 then
    if headless then
      if not vim.wait(opts.timeout, function()
        return remaining == 0
      end) then
        stop_unfinished()
      end
    else
      timer = vim.defer_fn(function()
        timer = nil
        stop_unfinished()
        finish()
      end, opts.timeout)
      return
    end
  end

  -- Flush output scheduled by the final child before exiting Neovim.
  if headless then
    local flushed = false
    vim.schedule(function()
      flushed = true
    end)
    vim.wait(100, function()
      return flushed
    end)
  end
  return finish()
end

---@class PlenaryTestOptions
---@field nvim_cmd? string
---@field init? string
---@field minimal_init? string
---@field sequential? boolean
---@field keep_going? boolean
---@field timeout? integer Milliseconds per sequential spec or parallel batch
---@field filter? string Literal substring of a full test name
---@field junit? string
---@field allow_empty? boolean

---@param directory string
---@param opts? PlenaryTestOptions
function harness.test_directory(directory, opts)
  print "Starting..."
  local paths, err = harness._find_files_to_run(directory)
  if not paths then
    local message = string.format("Could not discover tests in %s: %s", directory, err)
    return finalize(opts or {}, { error_suite(directory, message) }, true, message)
  end
  return test_paths(paths, opts)
end

function harness.test_directory_command(command)
  return harness.test_directory(command_args(command))
end

---@param filepath string
---@param opts? PlenaryTestOptions
function harness.test_file(filepath, opts)
  return test_paths({ Path:new(filepath) }, opts)
end

function harness.test_file_command(command)
  return harness.test_file(command_args(command))
end

function harness._find_files_to_run(directory)
  local dirs, files = { directory }, {}
  local i = 1
  while i <= #dirs do
    local root = dirs[i]
    local prefix = root:sub(-1) == "/" and root or root .. "/"
    local entries, err = uv.fs_scandir(root)
    if not entries then
      return nil, err
    end
    while true do
      local name, kind = uv.fs_scandir_next(entries)
      if not name then
        break
      end
      local filename = prefix .. name
      if not kind then
        local stat, stat_err = uv.fs_lstat(filename)
        if not stat then
          return nil, stat_err
        end
        kind = stat.type
      end
      if kind == "directory" then
        table.insert(dirs, filename)
      elseif kind == "file" and name:sub(-9) == "_spec.lua" then
        table.insert(files, filename)
      end
    end
    i = i + 1
  end
  -- Filesystem enumeration order varies. Sorting makes sequential runs and
  -- the order of suites in a combined report reproducible.
  table.sort(files)
  return vim.tbl_map(Path.new, files)
end

return harness
