-- Pipes belong to one process run. Keep the decoder separate from the
-- process lifecycle so EOF, shutdown and result limits share the same rules.
local uv = vim.uv
local M = {}

function M.prepare(job, destination)
  if job.writer and job.writer.write then
    job.stdin = job.writer
  elseif job.interactive or job.writer then
    job.stdin = uv.new_pipe(false)
  end

  -- libuv discards ignored stdio. A pipe without a reader would eventually
  -- fill up and block a verbose child before it could exit.
  if job.enable_handlers or destination then
    job.stdout = uv.new_pipe(false)
  end
  if job.enable_handlers then
    job.stderr = uv.new_pipe(false)
  end
end

function M.write(job)
  local writer, input = job.writer, job.stdin
  if writer.write then
    return -- Caller owns the input stream.
  end
  if type(writer) == "table" and vim.islist(writer) then
    -- An empty list still sends EOF so a command reading stdin can finish.
    writer = #writer == 0 and "" or table.concat(writer, "\n") .. "\n"
  end
  assert(type(writer) == "string", "Expected a Job, pipe, string or list as writer")
  local function close()
    if not input:is_closing() then
      input:close()
    end
  end
  if writer == "" then
    close()
  else
    input:write(writer, close)
  end
end

function M.read(job, stream, callback, drained, destination)
  local pipe = job[stream]
  local results = job["_" .. stream .. "_results"]
  local limit = job._maximum_results or math.huge
  local count, partial, finished = 0, nil, false

  local function emit(err, line)
    count = count + 1
    if results then
      results[count] = line
    end
    if callback then
      job:_notify(callback, err, line, job)
    end
  end

  local function finish(err)
    if finished then
      return
    end
    finished = true
    if destination and not destination:is_closing() then
      -- Queue EOF after all writes, including the final unterminated line.
      destination:shutdown(function()
        if not destination:is_closing() then
          destination:close()
        end
      end)
    end
    if partial then
      emit(err, partial)
    end
  end

  pipe:read_start(function(err, data)
    if finished or job[stream] ~= pipe then
      return
    end
    if not data then
      local ok, failure = pcall(finish, err)
      drained()
      if not ok then
        error(failure)
      end
      return
    end
    if destination and not destination:is_closing() then
      destination:write(data)
    end
    if not results and not callback then
      return
    end
    -- Continue draining after the cap. Neither a subsequent chunk nor EOF
    -- may deliver an extra line or resume an exhausted reader.
    if count >= limit then
      return
    end
    data = data:gsub("\r", "")
    local start = 1
    while start <= #data and count < limit and not finished do
      local newline = data:find("\n", start, true)
      local line = data:sub(start, newline and newline - 1 or -1)
      if partial then
        line = partial .. line
        partial = nil
      end
      if not newline then
        partial = line
        if results then
          results[count + 1] = partial
        end
        break
      end
      emit(err, line)
      start = newline + 1
    end
  end)
  return finish
end

return M
