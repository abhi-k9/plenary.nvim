local vim = vim
local uv = vim.uv
local streams = require "plenary.job._streams"

local F = require "plenary.functional"

---@class Job
---@field command string Command to run
---@field args? string[] List of arguments to pass
---@field cwd? string Working directory for job
---@field env? table<string, string>|string[] Environment looking like: { ['VAR'] = 'VALUE' } or { 'VAR=VALUE' }
---@field interactive? boolean
---@field detached? boolean Spawn the child in a detached state making it a process group leader
---@field skip_validation? boolean Skip validating the arguments
---@field enable_handlers? boolean If set to false, disables all callbacks associated with output (default: true)
---@field enable_recording? boolean
---@field on_start? fun()
---@field on_stdout? fun(error: string?, data: string, self: Job)
---@field on_stderr? fun(error: string?, data: string, self: Job)
---@field on_exit? fun(self: Job, code: number, signal: number)
---@field maximum_results? integer Maximum delivered and recorded lines per output stream
---@field process_id? integer OS process ID after start
---@field writer? Job|table|string Job that writes to stdin of this job.
local Job = {}
Job.__index = Job

-- Each start creates a new set of libuv handles. The spawn callback captures that
-- run's handles so exit and pipe cleanup can finish together.
local function close_safely(j, key)
  local handle = j[key]

  if not handle then
    return
  end

  if not handle:is_closing() then
    handle:close()
  end
end

-- The exit notification and EOF on each pipe may arrive in any order.
-- Tie them to one run so callbacks from an old process cannot finish a restart.
local function completion(job)
  local run = { owner = job, pending = (job.stdout and 1 or 0) + (job.stderr and 1 or 0) }
  job._run = run
  local function finish()
    local owner = run.owner
    if owner and owner._run == run and run.code ~= nil and run.pending == 0 then
      owner:_shutdown(run.code, run.signal)
    end
  end

  local function exited(code, signal)
    -- Manual shutdown may have released the Job for a new run. The old
    -- process still needs its exit notification, but no more callbacks.
    if run.reaper then
      close_safely(run, "reaper")
      return
    end
    run.code, run.signal = code, signal
    finish()
  end

  local function drained()
    run.pending = run.pending - 1
    finish()
  end

  return exited, drained
end

local function expand(path)
  -- libuv takes a single cwd. Shell patterns, editor shortcuts and environment
  -- references inside a real directory name must reach it unchanged.
  if not uv.fs_stat(path) and (path == "~" or path:match "^~[/\\]") then
    return uv.os_homedir() .. path:sub(2)
  end
  return path
end

---@class Array
--- Numeric table

---@class Map
--- Map-like table

---Create a new job
---@param o Job
---@return Job
function Job:new(o)
  if not o then
    error(debug.traceback "Options are required for Job:new")
  end

  local command = o.command
  if not command then
    if o[1] then
      command = o[1]
    else
      error(debug.traceback "'command' is required for Job:new")
    end
  elseif o[1] then
    error(debug.traceback "Cannot pass both 'command' and array args")
  end

  local args = o.args
  if not args then
    if #o > 1 then
      args = { select(2, unpack(o)) }
    end
  end

  local ok, is_exe = pcall(vim.fn.executable, command)
  if not o.skip_validation and ok and 1 ~= is_exe then
    error(debug.traceback(command .. ": Executable not found"))
  end

  local obj = {}

  obj.command = command
  obj.args = args
  obj._raw_cwd = o.cwd
  -- libuv inherits the parent environment when env is absent. A supplied list
  -- replaces it, so preserve an explicitly empty table and convert maps to NAME=VALUE.
  if o.env then
    if type(o.env) ~= "table" then
      error "[plenary.job] env has to be a table"
    end

    local transform = {}
    for k, v in pairs(o.env) do
      if type(k) == "number" then
        table.insert(transform, v)
      elseif type(k) == "string" then
        table.insert(transform, k .. "=" .. tostring(v))
      end
    end
    obj.env = transform
  end
  if o.interactive == nil then
    obj.interactive = true
  else
    obj.interactive = o.interactive
  end

  if o.detached then
    obj.detached = true
  end

  -- Handlers attach readers to stdout and stderr. A caller streaming output
  -- through callbacks can disable recording to avoid retaining every line.
  obj.enable_handlers = F.if_nil(o.enable_handlers, true, o.enable_handlers)

  obj.enable_recording = o.enable_recording
  if obj.enable_recording == nil then
    obj.enable_recording = obj.enable_handlers
  end

  if not obj.enable_handlers and obj.enable_recording then
    error "[plenary.job] Cannot record items but disable handlers"
  end

  obj._user_on_start = o.on_start
  obj._user_on_stdout = o.on_stdout
  obj._user_on_stderr = o.on_stderr
  obj._user_on_exit = o.on_exit

  obj._additional_on_exit_callbacks = {}

  obj._maximum_results = o.maximum_results

  obj.user_data = {}

  obj.writer = o.writer

  self._reset(obj)

  return setmetatable(obj, self)
end

function Job:_reset()
  self.is_shutdown = nil
  self._cancel_requested = nil
  self._callback_error = nil
  self.handle = nil

  self._run = nil
  self.process_id, self.code, self.signal = nil, nil, nil
  self.stdin = nil
  self.stdout = nil
  self.stderr = nil

  self._stdout_reader = nil
  self._stderr_reader = nil

  if self.enable_recording then
    self._stdout_results = {}
    self._stderr_results = {}
  else
    self._stdout_results = nil
    self._stderr_results = nil
  end
end

--- Stop a job and close all handles
function Job:_stop()
  if self.stdin ~= self.writer then
    close_safely(self, "stdin")
  end
  close_safely(self, "stderr")
  close_safely(self, "stdout")
  close_safely(self, "handle")
end

--- Send a signal to the running process. The exit callbacks run when it exits.
---@param signal? string|integer Defaults to "sigterm".
---@return boolean sent, string? error
function Job:cancel(signal)
  local force = signal == "sigkill" or signal == 9
  if self._cancel_requested and (not force or self._cancel_requested == "force") then
    return false
  end
  if not self._run or self._run.code ~= nil or self.is_shutdown or self.handle:is_closing() then
    return false
  end

  local ok, err = self.handle:kill(signal or "sigterm")
  if not ok then
    return false, err
  end
  self._cancel_requested = force and "force" or "sent"
  return true
end

--- Finish callbacks and close pipes without sending a signal to the process.
function Job:shutdown(code, signal)
  self:_shutdown(code, signal)
end

function Job:_shutdown(code, signal)
  if self.is_shutdown or self._shutting_down then
    return
  end

  self._shutting_down = true
  self.code = code
  self.signal = signal

  local run, continuation = self._run, self._continuation
  self._run, self._continuation = nil, nil
  -- A manual shutdown may precede EOF. Flush a pending partial line once.
  if self._stdout_reader then
    pcall(self._stdout_reader)
  end
  if self._stderr_reader then
    pcall(self._stderr_reader)
  end

  -- Run all exit callbacks and close the handles before rethrowing the first error.
  if self._user_on_exit then
    self:_notify(self._user_on_exit, self, code, signal)
  end

  for _, callback in ipairs(self._additional_on_exit_callbacks) do
    self:_notify(callback, self, code, signal)
  end

  if self.stdout then
    self.stdout:read_stop()
  end

  if self.stderr then
    self.stderr:read_stop()
  end

  if run then
    run.owner = nil
    -- Closing a live process handle prevents libuv from reaping the child
    -- on POSIX. Keep just the exit watcher, without holding the editor open.
    -- A user callback above may already have pumped the exit event.
    if run.code == nil and self.handle and not self.handle:is_closing() then
      run.reaper, self.handle = self.handle, nil
      run.reaper:unref()
    end
  end
  self:_stop()
  self.is_shutdown = true
  self._shutting_down = nil

  self._stdout_reader = nil
  self._stderr_reader = nil
  if continuation then
    continuation()
  end
  if self._callback_error and not self._waiting then
    error(self._callback_error[1], 0)
  end
end

-- A throwing reader must not discard the rest of its chunk. Keep the first
-- exception until shutdown, when a synchronous waiter can receive it directly.
function Job:_notify(callback, ...)
  local ok, err = pcall(callback, ...)
  if not ok and not self._callback_error then
    self._callback_error = { err }
  end
end

function Job:_create_uv_options()
  local options = {}

  options.command = self.command
  options.args = self.args
  options.stdio = { self.stdin, self.stdout, self.stderr }

  if self._raw_cwd then
    options.cwd = expand(self._raw_cwd)
  end
  if self.env then
    options.env = self.env
  end

  if self.detached then
    options.detached = true
  end

  return options
end

--- Execute job. Should be called only after preprocessing is done.
function Job:_execute(destination)
  local options = self:_create_uv_options()

  if self._user_on_start then
    self:_user_on_start()
  end

  local exited, drained = completion(self)
  local handle, pid = uv.spawn(options.command, options, exited)
  if not handle then
    self._run = nil
    self:_stop()
    error("Failed to spawn " .. self.command .. ": " .. tostring(pid))
  end
  self.handle, self.process_id = handle, pid

  if self.stdout then
    local callback = self.enable_handlers and self._user_on_stdout
    self._stdout_reader = streams.read(self, "stdout", callback, drained, destination)
  end
  if self.stderr then
    self._stderr_reader = streams.read(self, "stderr", self._user_on_stderr, drained)
  end
  if Job.is_job(self.writer) then
    -- Start the consumer first. Its stdin receives the producer's raw bytes.
    self.writer:_start(self.stdin)
  elseif self.writer then
    streams.write(self)
  end

  return self
end

function Job:_start(destination, continuation)
  assert(not self._run and not self._starting and not self._shutting_down, "Job is already running")
  self:_reset()
  self._starting = true
  local ok, err = pcall(function()
    streams.prepare(self, destination)
    self:_execute(destination)
  end)
  self._starting = nil
  if not ok then
    if self.handle then
      -- A producer can fail after its consumer spawned. Keep the process
      -- handle open so libuv can reap it and run the normal EOF callbacks.
      self:cancel "sigkill"
    else
      self._run = nil
      self:_stop()
    end
    error(err, 0)
  end
  self._continuation = continuation
end

--- Create fresh pipes and spawn the child. Results accumulate as the event loop runs.
function Job:start()
  self:_start()
end

--- Start the job and wait for completion. A timeout raises an error.
---@param timeout? number Maximum wait in milliseconds (default 5000).
---@param wait_interval? number Poll interval in milliseconds (default 10).
---@return string[]? stdout Recorded lines when recording is enabled.
---@return number code Process exit code.
function Job:sync(timeout, wait_interval)
  self:start()
  self:wait(timeout, wait_interval)

  return self.enable_recording and self:result() or nil, self.code
end

function Job:result()
  assert(self.enable_recording, "'enable_recording' is not enabled for this job.")
  return self._stdout_results
end

function Job:stderr_result()
  assert(self.enable_recording, "'enable_recording' is not enabled for this job.")
  return self._stderr_results
end

--- Return the last spawned process ID, or nil before the first start.
---@return integer?
function Job:pid()
  return self.process_id
end

-- Jobs can hold credentials in argv, environment variables and captured
-- streams. Only identify the executable in diagnostics generated here.
local function warn_unstarted(command)
  vim.schedule(function()
    vim.api.nvim_echo({ { "Cannot wait for an unstarted job: " .. command } }, true, { err = true })
  end)
end

function Job:wait(timeout, wait_interval, should_redraw)
  timeout = timeout or 5000
  wait_interval = wait_interval or 10

  if self.handle == nil and not self.is_shutdown then
    warn_unstarted(self.command)
    return
  end

  -- Drive the event loop until shutdown has run the callbacks and closed the handles.
  self._waiting = true
  local wait_result = vim.wait(timeout, function()
    if should_redraw then
      vim.cmd [[redraw!]]
    end

    if self.is_shutdown then
      assert(not self.handle or self.handle:is_closing(), "Job must be shutdown if it's closing")
    end

    return self.is_shutdown
  end, wait_interval, not should_redraw)

  self._waiting = nil
  if not wait_result then
    error(string.format("'%s' was unable to complete in %s ms", self.command, timeout))
  end

  if self._callback_error then
    error(self._callback_error[1], 0)
  end
  return self
end

function Job:co_wait(wait_time)
  wait_time = wait_time or 5

  if self.handle == nil and not self.is_shutdown then
    warn_unstarted(self.command)
    return
  end

  while not vim.wait(wait_time, function()
    return self.is_shutdown
  end) do
    coroutine.yield()
  end

  return self
end

--- Wait for all jobs to complete
function Job.join(...)
  local jobs_to_wait = { ... }
  local num_jobs = table.getn(jobs_to_wait)

  -- last entry can be timeout
  local timeout
  if type(jobs_to_wait[num_jobs]) == "number" then
    timeout = table.remove(jobs_to_wait, num_jobs)
    num_jobs = num_jobs - 1
  end

  local completed = 0

  return vim.wait(timeout or 10000, function()
    for index, current_job in pairs(jobs_to_wait) do
      if current_job.is_shutdown then
        jobs_to_wait[index] = nil
        completed = completed + 1
      end
    end

    return num_jobs == completed
  end)
end

local _request_id = 0
local pending = {}

local function succeeded(code, signal)
  return code == 0 and (not signal or signal == 0)
end

function Job:and_then(next_job)
  self:add_on_exit_callback(function()
    next_job:start()
  end)
end

function Job:and_then_wrap(next_job)
  self:add_on_exit_callback(vim.schedule_wrap(function()
    next_job:start()
  end))
end

function Job:after(fn)
  self:add_on_exit_callback(fn)
  return self
end

function Job:and_then_on_success(next_job)
  self:add_on_exit_callback(function(_, code, signal)
    if succeeded(code, signal) then
      next_job:start()
    end
  end)
end

function Job:and_then_on_success_wrap(next_job)
  self:add_on_exit_callback(vim.schedule_wrap(function(_, code, signal)
    if succeeded(code, signal) then
      next_job:start()
    end
  end))
end

function Job:after_success(fn)
  self:add_on_exit_callback(function(j, code, signal)
    if succeeded(code, signal) then
      fn(j, code, signal)
    end
  end)
end

function Job:and_then_on_failure(next_job)
  self:add_on_exit_callback(function(_, code, signal)
    if not succeeded(code, signal) then
      next_job:start()
    end
  end)
end

function Job:and_then_on_failure_wrap(next_job)
  self:add_on_exit_callback(vim.schedule_wrap(function(_, code, signal)
    if not succeeded(code, signal) then
      next_job:start()
    end
  end))
end

function Job:after_failure(fn)
  self:add_on_exit_callback(function(j, code, signal)
    if not succeeded(code, signal) then
      fn(j, code, signal)
    end
  end)
end

function Job.chain(...)
  _request_id = _request_id + 1
  local id = _request_id
  pending[id] = true
  local jobs = { ... }

  -- A continuation belongs to one run. Reusing a Job must not replay earlier
  -- chains or retain their listeners. Only unfinished IDs need storage.
  local function start(index)
    local function advance()
      if index == #jobs then
        pending[id] = nil
      else
        vim.schedule(function()
          start(index + 1)
        end)
      end
    end
    local ok, err = pcall(Job._start, jobs[index], nil, advance)
    if not ok then
      pending[id] = nil
      error(err, 0)
    end
  end

  start(1)
  return id
end

function Job.chain_status(id)
  if type(id) == "number" and id >= 1 and id <= _request_id and id % 1 == 0 then
    return not pending[id]
  end
end

function Job.is_job(item)
  if type(item) ~= "table" then
    return false
  end

  return getmetatable(item) == Job
end

function Job:add_on_exit_callback(cb)
  table.insert(self._additional_on_exit_callbacks, cb)
end

--- Send data to a job.
function Job:send(data)
  if not self.stdin then
    error "job has no 'stdin'. Have you run `job:start()` yet?"
  end

  self.stdin:write(data)
end

return Job
