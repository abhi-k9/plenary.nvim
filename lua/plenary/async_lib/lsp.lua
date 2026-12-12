local a = require "plenary.async_lib.async"

local M = {}

--- buf_request can call back once per attached client. A wrapped request expects one
--- resumption, so use buf_request_all to await replies from multiple clients.
M.buf_request = a.wrap(vim.lsp.buf_request, 4, true)

M.buf_request_all = a.wrap(vim.lsp.buf_request_all, 4)

return M
