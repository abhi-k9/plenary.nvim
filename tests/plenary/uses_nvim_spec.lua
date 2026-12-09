-- Smoke-test the child environment by executing an editor command from a spec.
describe("simple nvim test", function()
  it("should work", function()
    vim.cmd "let g:val = v:true"
  end)
end)
