local a = require "plenary.async_lib.async"

local M = {}

--- buf_request can call back once per attached client. A wrapped request expects one
--- resumption, so use buf_request_all to await replies from multiple clients.
M.buf_request = a.wrap(vim.lsp.buf_request, 4)

-- Older clients may only provide the per-client callback.
if vim.lsp.buf_request_all ~= nil then
  M.buf_request_all = a.wrap(vim.lsp.buf_request_all, 4)
end

return M
