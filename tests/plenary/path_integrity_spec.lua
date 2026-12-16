local Path = require "plenary.path"
local scan = require "plenary.scandir"
local uv = vim.uv
local sep = Path.path.sep
local eq = assert.are.same

-- Keep the oracle independent of Path and of any normalization by vim.fs.
local function put(name, contents)
  local file = assert(io.open(name, "wb"))
  assert(file:write(contents))
  assert(file:close())
end

local function get(name)
  local file = assert(io.open(name, "rb"))
  local contents = file:read "*a"
  assert(file:close())
  return contents
end

local function mkdir(name)
  assert(uv.fs_mkdir(name, 448))
end

describe("filesystem path identity", function()
  local cwd, root, original_select
  before_each(function()
    cwd, original_select = uv.cwd(), vim.ui.select
    root = vim.fn.tempname()
    mkdir(root)
    assert(uv.chdir(root))
    root = uv.cwd()
  end)

  after_each(function()
    vim.ui.select = original_select
    assert(uv.chdir(cwd))
    vim.fn.delete(root, "rf")
  end)

  local function two_trees()
    for _, dir in ipairs { "A", "B" } do
      mkdir(dir)
      mkdir(dir .. "/source")
      mkdir(dir .. "/destination")
      put(dir .. "/source/name", dir)
      put(dir .. "/destination/name", "keep " .. dir)
    end
    assert(uv.chdir "A")
  end

  it("scans and creates children under both previously resolved copy roots", function()
    two_trees()
    local src, dest = Path:new "source", Path:new "destination"
    src:absolute()
    dest:absolute()
    assert(uv.chdir "../B")
    local results = src:copy { destination = dest, recursive = true }
    eq("keep B", get "destination/name")
    eq("A", get "../A/destination/name")
    local key, nested = next(results)
    eq("destination" .. sep .. "name", key.filename)
    eq(true, nested[key])
    eq("A", key:read())
  end)

  it("keeps missing leaves and joined names anchored after a failed operation", function()
    two_trees()
    local folder, file = Path:new "destination", Path:new "new/child"
    folder:absolute()
    file:absolute()
    assert(uv.chdir "../B")
    assert.has_error(function()
      file:write("no parent", "w")
    end)
    file:touch { parents = true }
    file:write("created", "w")
    eq("created", get "../A/new/child")
    assert.is_nil((uv.fs_stat "new"))
    eq("keep A", folder:joinpath("name"):read())
    eq("keep B", Path:new("destination/name"):read())
  end)

  for _, choice in ipairs { "cancel", "No" } do
    it("does no I/O on " .. choice .. " even after the destination disappears", function()
      put("source", "source")
      put("dest", "old")
      local reply
      vim.ui.select = function(_, _, callback)
        reply = callback
      end
      local dest = Path:new "dest"
      local result = Path:new("source"):copy { destination = dest, interactive = true }
      eq(nil, result[dest])
      assert(uv.fs_unlink "dest")
      if choice == "No" then
        reply("No", 2)
      else
        reply(nil, nil)
      end
      assert.is_nil((uv.fs_stat "dest"))
      eq(false, result[dest])
      reply("Yes", 1)
      assert.is_nil((uv.fs_stat "dest"))
      eq(false, result[dest])
    end)
  end

  it("uses the prompted names once even if paths and cwd change before Yes", function()
    two_trees()
    local src, dest = Path:new "source/name", Path:new "destination/name"
    local reply
    vim.ui.select = function(_, _, callback)
      reply = callback
    end
    local result = src:copy { destination = dest, interactive = true }
    assert(uv.chdir "../B")
    src.filename, dest.filename = "destination/name", "source/name"
    reply("Yes", 1)
    eq(true, result[dest])
    eq("A", get "../A/destination/name")
    put("../A/destination/name", "later")
    reply("Yes", 1)
    eq("later", get "../A/destination/name")
    eq("keep B", get "destination/name")
    eq("B", get "source/name")
  end)

  it("records a failed Yes once and allows a fresh copy to retry", function()
    put("source", "source")
    put("dest", "old")
    local reply
    vim.ui.select = function(_, _, callback)
      reply = callback
    end
    local src, dest = Path:new "source", Path:new "dest"
    local opts = { destination = dest, interactive = true }
    local result = src:copy(opts)
    assert(uv.fs_unlink "source")
    reply("Yes", 1)
    eq(false, result[dest])
    put("source", "new")
    reply("Yes", 1)
    eq("old", get "dest")
    local retry = src:copy(opts)
    reply("Yes", 1)
    eq(true, retry[dest])
    eq("new", get "dest")
  end)

  it("keeps recursive prompts independent across a directory change", function()
    two_trees()
    put("source/second", "second")
    put("destination/second", "old")
    local replies = {}
    vim.ui.select = function(_, opts, callback)
      local name = opts.prompt:match "([^/\\]+)%?$"
      replies[name] = callback
    end
    local result = Path:new("source"):copy { destination = "destination", recursive = true, interactive = true }
    assert(uv.chdir "../B")
    replies.second(nil, nil)
    replies.name("Yes", 1)
    eq("A", get "../A/destination/name")
    eq("old", get "../A/destination/second")
    eq("keep B", get "destination/name")
    for dest, nested in pairs(result) do
      eq(dest.filename == "destination" .. sep .. "name", nested[dest])
    end
  end)

  it("keeps formatting separate from later reads", function()
    two_trees()
    local name = root .. sep .. "A" .. sep .. "source" .. sep .. "name"
    local file = Path:new(name)
    assert(uv.chdir "../B")
    eq("source" .. sep .. "name", file:normalize(root .. sep .. "A"))
    eq(name, file.filename)
    eq("A", file:read())
  end)

  for _, async in ipairs { false, true } do
    it("anchors pending " .. (async and "async" or "sync") .. " scans while returning relative names", function()
      two_trees()
      mkdir "source/sub"
      put("source/sub/only-A", "A")
      local results
      local opts = {
        add_dirs = true,
        on_insert = function(_, kind)
          if kind == "directory" then
            assert(uv.chdir(root .. "/B"))
          end
        end,
        on_exit = function(data)
          results = data
        end,
      }
      if async then
        scan.scan_dir_async("source", opts)
        assert(vim.wait(3000, function()
          return results ~= nil
        end))
      else
        results = scan.scan_dir("source", opts)
      end
      assert(vim.tbl_contains(results, table.concat({ "source", "sub", "only-A" }, sep)))
    end)
  end

  it("treats punctuation in a root literally when reading anchored ignore rules", function()
    local dir = "a%[1]+$"
    mkdir(dir)
    put(dir .. "/.gitignore", "/skip\n")
    put(dir .. "/skip", "ignored")
    put(dir .. "/keep", "kept")
    eq({ dir .. sep .. "keep" }, scan.scan_dir(dir, { respect_gitignore = true }))
  end)

  if sep == "\\" then
    it("preserves drive, rooted and UNC names without contacting a network share", function()
      local drive = root:sub(1, 2)
      eq(drive .. [[\dir\..\file]], Path:new([[\dir\..\file]]):_fs_filename())
      eq(root .. [[\leaf]], Path:new(drive .. "leaf"):_fs_filename())
      eq([[D:\dir\..\file]], Path:new("D:/dir/../file"):_fs_filename())
      local share = [[\\server\share\]]
      local unc = Path:new(share .. [[dir\..\file]])
      assert(unc:is_absolute())
      eq(unc.filename, unc:_fs_filename())
      eq(share .. "file", unc:absolute())
      eq(share, unc:parent().filename)
      eq(share .. "file", tostring(Path:new(share .. "file")))
      assert(require("plenary.path._paths").is_root(share))
      eq(share .. "file", Path:new("//server/share/file"):_fs_filename())
    end)
    return
  end

  -- POSIX resolves .. after following a symlink and rejects missing or
  -- non-directory intermediate components. Win32 applies different rules.
  local function alias_tree()
    mkdir "src"
    mkdir "other"
    mkdir "other/build"
    mkdir "other/src"
    put("src/demo", "wrong")
    put("other/src/demo", "right")
    assert(uv.fs_symlink("other/build", "alias"))
    return root .. "/alias/../src"
  end

  it("reads and writes the kernel-selected file through an absolute alias/..", function()
    local dir = alias_tree()
    local file = Path:new(dir, "demo")
    eq(uv.fs_realpath "other/src/demo", uv.fs_realpath(file.filename))
    eq("right", Path:new("alias/../src/demo"):read())
    eq("right", file:read())
    eq("right", file:head())
    eq("right", file:tail())
    eq("igh", file:readbyterange(1, 3))
    local data
    file:read(function(value)
      data = value
    end)
    assert(vim.wait(3000, function()
      return data ~= nil
    end))
    eq("right", data)
    file:write("changed", "w")
    eq("wrong", get "src/demo")
    eq("changed", get "other/src/demo")
  end)

  it("keeps the last link and missing leaves in names handed to callers", function()
    local dir = alias_tree()
    assert(uv.fs_symlink("demo", "other/src/final"))
    local file = Path:new(dir, "final")
    eq(root .. "/other/src/final", file:absolute())
    eq(root .. "/other/src/missing", Path:new(dir, "missing"):absolute())
    eq("right", file:read())
    assert(file:rename { new_name = dir .. "/moved" })
    eq("link", uv.fs_lstat("other/src/moved").type)
    assert(file:rm())
    eq("right", get "other/src/demo")
    eq("wrong", get "src/demo")
  end)

  it("loads ignore rules and searches ancestors from the directory it scans", function()
    local dir = alias_tree()
    put("src/.gitignore", "/demo\n")
    put("other/src/.gitignore", "/skip\n")
    put("other/src/skip", "skip")
    put("other/marker", "right")
    put("marker", "wrong")
    eq({ dir .. "/demo" }, scan.scan_dir(dir, { respect_gitignore = true }))
    eq("right", Path:new(dir, "demo"):find_upwards("marker"):read())
  end)

  it("creates missing leaves, parents and copies through the same alias", function()
    local dir = alias_tree()
    local leaf = Path:new(dir, "literal%$[x]\\file")
    leaf:write("literal", "w")
    eq("literal", get "other/src/literal%$[x]\\file")
    Path:new(dir, "nested/deeper/file"):touch { parents = true }
    eq("", get "other/src/nested/deeper/file")
    assert.is_nil((uv.fs_stat "src/nested"))
    Path:new(dir, "demo"):copy { destination = Path:new(dir, "copy") }
    eq("right", get "other/src/copy")
    assert.is_nil((uv.fs_stat "src/copy"))
    Path:new(dir):copy { destination = "out", recursive = true }
    eq("right", get "out/demo")
    eq("literal", get "out/literal%$[x]\\file")
  end)

  it("does not bypass missing components and recovers when they appear", function()
    mkdir "src"
    put("src/demo", "safe")
    for _, prefix in ipairs { "", root .. "/" } do
      local file = Path:new(prefix .. "missing/../src/demo")
      file:absolute()
      assert.is_false(file:exists())
      eq(nil, file:readbyterange(0, 3))
      assert.has_error(function()
        file:write("wrong", "w")
      end)
      eq("safe", get "src/demo")
      mkdir "missing"
      eq("safe", file:read())
      assert(uv.fs_rmdir "missing")
    end
    assert.is_false(Path:new("src/demo/../demo"):exists())
  end)

  it("follows a replaced final link for I/O but renames and removes the link itself", function()
    put("one", "keep")
    put("two", "new")
    assert(uv.fs_symlink("one", "link"))
    local file = Path:new "link"
    eq(uv.fs_realpath "one", file:absolute())
    assert(uv.fs_unlink "link")
    assert(uv.fs_symlink("two", "link"))
    file:write("changed", "w")
    eq("keep", get "one")
    eq("changed", get "two")
    assert(file:rename { new_name = "renamed" })
    eq("link", uv.fs_lstat("renamed").type)
    assert(file:rm())
    eq("changed", get "two")
  end)
end)
