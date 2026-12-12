local uv = vim.uv

-- Both async APIs use the same libuv callback positions, but each wrap
-- function implements its own calling convention. Build separate wrappers.
return function(wrap)
  local methods = {}
  local function add(name, argc, repeating)
    local success, method = pcall(wrap, uv[name], argc, repeating)
    if not success then
      error("Failed to wrap " .. name .. ": " .. tostring(method))
    end
    methods[name] = method
  end

  add("close", 2) -- handle, callback

  -- filesystem operations
  add("fs_open", 4)
  add("fs_read", 4)
  add("fs_close", 2)
  add("fs_unlink", 2)
  add("fs_write", 4)
  add("fs_mkdir", 3)
  add("fs_mkdtemp", 2)
  add("fs_rmdir", 2)
  add("fs_scandir", 2)
  add("fs_stat", 2)
  add("fs_fstat", 2)
  add("fs_lstat", 2)
  add("fs_rename", 3)
  add("fs_fsync", 2)
  add("fs_fdatasync", 2)
  add("fs_ftruncate", 3)
  add("fs_sendfile", 5)
  add("fs_access", 3)
  add("fs_chmod", 3)
  add("fs_fchmod", 3)
  add("fs_utime", 4)
  add("fs_futime", 4)
  add("fs_link", 3)
  add("fs_symlink", 4)
  add("fs_readlink", 2)
  add("fs_realpath", 2)
  add("fs_chown", 4)
  add("fs_fchown", 4)
  add("fs_copyfile", 4)
  add("fs_readdir", 2)
  add("fs_closedir", 2)

  -- stream
  add("shutdown", 2)
  -- Awaiting a subscription consumes the first event. An explicit callback receives every event.
  add("listen", 3, true)
  -- read_start can invoke its callback repeatedly, so it cannot be awaited once.
  add("write", 3)
  add("write2", 4)

  -- tcp
  add("tcp_connect", 4)

  -- pipe
  add("pipe_connect", 3)

  -- udp
  add("udp_send", 5)
  add("udp_recv_start", 2, true)

  -- dns
  add("getaddrinfo", 4)
  add("getnameinfo", 2)

  return methods
end
