local Path = require "plenary.path"
local uv = vim.uv
local eq = assert.are.same

describe("filesystem operations", function()
  local previous, root
  before_each(function()
    previous = uv.cwd()
    root = vim.fn.tempname()
    assert(uv.fs_mkdir(root, 448))
    assert(uv.chdir(root))
  end)
  after_each(function()
    assert(uv.chdir(previous))
    vim.fn.delete(root, "rf")
  end)

  it("keeps the original entry on failure and refreshes a cached path on rename", function()
    local file = Path:new "first"
    file:write("contents", "w")
    local old = file:absolute()
    local ok, err = file:rename { new_name = "missing/child" }
    eq(nil, ok)
    eq("string", type(err))
    eq("first", file.filename)
    eq(old, file:absolute())
    local opts = { new_name = "./second" }
    assert(file:rename(opts))
    eq("./second", opts.new_name)
    eq(uv.fs_realpath "second", file:absolute())
    eq("contents", file:read())
    assert(file:rm())
    eq(nil, uv.fs_stat "second")
  end)

  it("copies ./ destinations without modifying the caller's options", function()
    Path:new("from"):mkdir()
    Path:new("from", "file"):write("text", "w")
    local opts = { destination = "./report", recursive = true }
    Path:new("from"):copy(opts)
    eq({ destination = "./report", recursive = true }, opts)
    eq("text", Path:new("report", "file"):read())
    Path:new("report", "file"):copy { destination = "./result" }
    eq("text", Path:new("result"):read())
  end)

  if jit and jit.os == "Windows" then
    -- Creating real symlinks may require administrator privileges on Windows.
    pending "unlinks file and directory symlinks without following them"
  else
    it("unlinks file and directory symlinks without following them", function()
      Path:new("target"):mkdir()
      local original = Path:new("target", "keep")
      original:write("keep", "w")
      assert(uv.fs_symlink("target/keep", "file_link"))
      local link = Path:new "file_link"
      eq(original:absolute(), link:absolute())
      assert(link:rm())
      assert(uv.fs_symlink("target", "directory_link"))
      assert(Path:new("directory_link/"):rm { recursive = true })
      assert(uv.fs_mkdir("tree", 448))
      assert(uv.fs_symlink("../target", "tree/link"))
      assert(uv.fs_symlink("missing", "tree/dangling"))
      assert(Path:new("tree"):rm { recursive = true })
      for _, name in ipairs { "tree", "file_link", "directory_link" } do
        eq(nil, uv.fs_lstat(name))
      end
      eq("keep", original:read())
    end)
  end

  it("reads line boundaries across blocks with and without a final LF", function()
    local file = Path:new "lines"
    local long = string.rep("z", 8191) .. "🌿"
    for _, ending in ipairs { "", "\n" } do
      file:write("one\n" .. long .. ending, "w")
      eq(long, file:tail(1))
      eq("one\n" .. long, file:head(2))
      eq("one\n" .. long, file:tail(2))
    end
    for _, text in ipairs { "", "x", "abc", "🌿" } do
      file:write(text, "w")
      eq(text, file:tail(1))
    end
  end)

  it("closes a non-file descriptor before delivering the async result", function()
    -- Simulate a directory descriptor on every platform, even where open
    -- refuses directories. Restore the libuv functions before assertions.
    local stat, close = uv.fs_fstat, uv.fs_close
    local fd, closed, calls, data
    uv.fs_fstat = function(handle, callback)
      fd = handle
      return callback(nil, { type = "directory" })
    end
    uv.fs_close = function(handle, callback)
      if handle ~= fd then
        return close(handle, callback)
      end
      return close(handle, function(err)
        closed = not err
        callback(err)
      end)
    end
    local ok, err = pcall(function()
      Path:new("file"):touch()
      Path:new("file"):read(function(value)
        calls, data = (calls or 0) + 1, value
      end)
      assert(vim.wait(2000, function()
        return calls ~= nil
      end))
    end)
    uv.fs_fstat, uv.fs_close = stat, close
    assert(ok, err)
    eq(true, closed)
    eq(1, calls)
    eq("", data)
  end)

  it("reports a missing file exactly once through the async callback", function()
    local calls, message = 0
    Path:new("missing"):read(function(_, err)
      calls = calls + 1
      message = err
    end)
    assert(vim.wait(2000, function()
      return calls > 0
    end))
    eq(1, calls)
    eq("string", type(message))
  end)
end)
