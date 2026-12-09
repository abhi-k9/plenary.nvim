local window = {}

-- Closing a content window can trigger cleanup for its border as well. A
-- second close from a nested autocommand may therefore see an invalid window ID.
window.try_close = function(win_id, force)
  if force == nil then
    force = true
  end

  pcall(vim.api.nvim_win_close, win_id, force)
end

window.close_related_win = function(parent_win_id, child_win_id)
  window.try_close(parent_win_id, true)
  window.try_close(child_win_id, true)
end

return window
