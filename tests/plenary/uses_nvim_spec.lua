-- Smoke-test the child environment by executing an editor command from a spec.
describe("simple nvim test", function()
  it("exposes Neovim's bit operations through the Plenary import", function()
    local bit = require "plenary.bit"
    assert.are.equal(2, bit.band(3, 6))
    assert.are.equal(-1, bit.tobit(0xffffffff))
  end)

  it("should work", function()
    vim.cmd "let g:val = v:true"
  end)
end)
