local rotate = require("plenary.vararg").rotate

local eq = function(a, b)
  assert.is["true"](vim.deep_equal(a, b), true)
end

describe("rotate", function()
  it("should return as many values, as the first argument", function()
    local args = {}
    -- Cross the last generated arity (15) to exercise the packed fallback too.
    for _ = 0, 20 do
      local n = select("#", unpack(args))
      assert.is.equal(n, select("#", rotate(n, unpack(args))))
      args[#args + 1] = n
    end
  end)

  it("preserves nils and order across generated functions and the fallback", function()
    local pack = require("plenary.tbl").pack
    for n = 1, 32 do
      local args, expected = { n = n }, { n = n }
      for index = 2, n do
        if index % 3 ~= 0 then
          args[index], expected[index - 1] = index, index
        end
      end
      eq(expected, pack(rotate(n, unpack(args, 1, n))))
    end
  end)

  it("should rotate varargs", function()
    eq({ rotate(3, 1, 2, 3) }, { 2, 3, 1 })
    eq({ rotate(9, 1, 2, 3, 4, 5, 6, 7, 8, 9) }, { 2, 3, 4, 5, 6, 7, 8, 9, 1 })
  end)

  it("should rotate zero", function()
    assert.is.equal(0, select("#", rotate(0)))
  end)

  it("should rotate none", function()
    assert.is.equal(0, select("#", rotate()))
  end)

  it("should rotate one", function()
    eq({ rotate(1, 1) }, { 1 })
  end)
end)
