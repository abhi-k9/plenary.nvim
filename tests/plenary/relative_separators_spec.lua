local Path = require "plenary.path"

describe("relative path comparisons", function()
  it("leaves URI spelling intact", function()
    assert.are.equal("file:///tmp/source", Path:new("file:///tmp/source"):make_relative "/tmp")
  end)

  -- Exercise the host's path rules. A backslash can be part of a POSIX filename,
  -- while Windows accepts mixed separators in drive and network-share paths.
  if Path.path.sep == "/" then
    it("preserves literal backslashes on POSIX", function()
      assert.are.equal([[a\b]], Path:new([[/tmp/a\b]]):make_relative "/tmp")
    end)
  else
    it("matches drive and UNC roots across separator spellings", function()
      assert.are.equal([[src\a.lua]], Path:new([[C:\repo/src/a.lua]]):make_relative "C:/repo/")
      assert.are.equal(".", Path:new("C:/repo/"):make_relative [[C:\repo]])
      assert.are.equal("a", Path:new([[\\server\share/dir/a]]):make_relative "//server/share/dir")
    end)

    it("preserves unmatched paths and component boundaries", function()
      for _, name in ipairs { [[C:/repo-other/a]], [[\\server\share/a]], [[//server/share/file]] } do
        assert.are.equal(name, Path:new(name):make_relative [[C:\repo]])
      end
    end)
  end
end)
