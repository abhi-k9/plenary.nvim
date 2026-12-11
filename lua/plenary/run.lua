local floatwin = require "plenary.window.float"

local run = {}

--- Open the command in a floating terminal and return its buffer and window IDs.
run.with_displayed_output = function(title_text, cmd, opts)
  local views = floatwin.centered_with_top_win(title_text, opts)

  -- jobstart attaches the terminal to the current buffer before it returns.
  -- Polling for a running process would stall on commands that already exited.
  vim.fn.jobstart(cmd, { term = true })
  vim.cmd [[startinsert]]

  return views.bufnr, views.win_id
end

return run
