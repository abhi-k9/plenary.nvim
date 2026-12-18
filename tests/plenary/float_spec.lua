local float = require "plenary.window.float"

describe("float lifecycle", function()
  it("disposes only its own centered buffer", function()
    local owned = float.centered()
    vim.api.nvim_win_close(owned.win_id, true)
    assert.is_false(vim.api.nvim_buf_is_valid(owned.bufnr))
    local buf = vim.api.nvim_create_buf(false, true)
    local reused = float.centered { bufnr = buf }
    vim.api.nvim_win_close(reused.win_id, true)
    assert.is_true(vim.api.nvim_buf_is_valid(buf))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("releases scratch buffers and associated listeners after repeated close", function()
    local events = { event = { "WinLeave", "BufLeave", "BufDelete", "WinClosed" } }
    local count = #vim.api.nvim_get_autocmds(events)
    for _ = 1, 4 do
      local window = float.percentage_range_window(0.95, 0.7)
      vim.api.nvim_win_close(window.win_id, true)
      assert.is_false(vim.api.nvim_buf_is_valid(window.bufnr))
      assert.is_false(vim.api.nvim_buf_is_valid(window.border_bufnr))
    end
    assert.are.equal(count, #vim.api.nvim_get_autocmds(events))
  end)

  it("clears both content buffers in a two-window float", function()
    local window = float.centered_with_top_win { "title" }
    float.clear(window.bufnr)
    assert.is_false(vim.api.nvim_buf_is_valid(window.bufnr))
    assert.is_false(vim.api.nvim_buf_is_valid(window.minor_bufnr))
  end)

  it("detaches listeners from a reusable caller-owned buffer", function()
    local buf = vim.api.nvim_create_buf(false, true)
    for _ = 1, 4 do
      local window = float.percentage_range_window(0.95, 0.7, { bufnr = buf })
      vim.api.nvim_win_close(window.win_id, true)
      assert.is_true(vim.api.nvim_buf_is_valid(buf))
      assert.are.equal(0, #vim.api.nvim_get_autocmds { buffer = buf })
    end
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)
