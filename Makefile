.PHONY: test generate_filetypes generate_luassert_types lint
# Start a parent Neovim from this directory. The harness gives each spec its own child and init file.
test:
	nvim --headless --noplugin -u scripts/minimal.vim -c "PlenaryBustedDirectory tests/plenary/ {minimal_init = 'tests/minimal_init.vim', sequential = true}"

generate_filetypes:
	nvim --headless -c 'luafile scripts/update_filetypes_from_github.lua' -c 'qa!'

generate_luassert_types:
	nvim --headless -c 'luafile scripts/generate_luassert_types.lua' -c 'qa!'

lint:
	luacheck lua/plenary tests scripts/generate_luassert_types.lua scripts/update_filetypes_from_github.lua
