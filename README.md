# nvim-bean



Set `NVIM_APPNAME` to `nvim-bean` before launching Neovim. On macOS or Linux, run `NVIM_APPNAME=nvim-bean nvim`. In Windows PowerShell, run `$env:NVIM_APPNAME = 'nvim-bean'; nvim`.
Bean Refined is the default. Use `:colorscheme bean_theme` for the original palette.

Clean startup was tested with Neovim 0.12.7 on Linux x64, macOS ARM64 and native Windows x64. Desktop integrations and external tools were not part of those checks.

- Bean theme, the same statusline and command-line styling
- Oil and file icons (`Space e`), also opens on an empty launch
- scoped file search (`Space f`) and recent files (`Space r` / `:recent`)
- `Space /` searches text. `Tab` cycles Project → Global → Document. `Ctrl-o` picks a Global folder.
- In pickers `Ctrl-j/k` moves, `Ctrl-d/u` scrolls the preview and `Ctrl-p/n` recalls searches. Enter jumps, Esc closes. `:FindResume` and `:SearchResume` resume file and text searches.
- `Space p` / `:Problems` searches diagnostics and current quickfix locations. It doesn't replace the list.
- `Tab` / `Shift-Tab` selects a suggestion without inserting it. `Enter` accepts a selection, otherwise it starts a line. `Alt-k` toggles docs for the selected item. tmux keeps `Ctrl-Space` for copy mode.
- `:ghost` turns completion off; run it again to restore it. Diagnostics stay on.
- Harpoon: `Space a` adds a file, `Space h` opens the menu, `Space 1`–`4` jumps
- no inline index/type labels
- LSP, diagnostics, formatting and Tree-sitter

## Getting around

- `Ctrl-w` then `h/j/k/l` moves between splits. `grr` finds references.
- `[d` / `]d` visits diagnostics. `Ctrl-w d` shows details. `Space cf` formats even without a language server.
- `:copen` / `:cclose` shows or hides quickfix. `[q` / `]q` visits results, `:colder` recalls an earlier list.
- `Space g` toggles Relaxed, `Space gg` toggles Heritage. Esc in a picker returns to your original view, including Oil.

## Files

`init.lua` wires together the small modules in `lua/bean/`.
`lua/config/` contains the file views and completion toggle.
`packages.json` pins the explicit plugins; Neovim manages them with `vim.pack`.
`nvim-pack-lock.json` belongs in Git too.
The Bean theme is included here, with its licence in `licenses/`.

Bean has separate plugin, cache, undo and state directories. Desktop hooks under `~/.local/share/` (`pdf-reader`, `nvim-thinkpad`, `nvim-window-close`) are optional. Without the close hook `Space qq` uses Neovim's normal quit confirmation.

## Requirements

Neovim with `vim.pack` (0.12+), Git, `fd`, `fzf`, `rg`, Python 3.13+, a C compiler,
`make`, `curl`, `tar`, Node/npm and Go.
For JDT LS, set `JDTLS_JAVA_HOME` to a supported JDK. It defaults to `/usr/lib/jvm/java-27-openjdk` here. If the chosen JDK is missing, JDT LS uses its normal Java lookup. The system default stays unchanged.
Use `:BeanToolsStatus` to check Mason tools and `:BeanToolsInstall` for interactive installation. StyLua runs through Conform, not a second Lua server.
A Nerd Font is needed for the same icons as Oil.

## Tests

From this directory, with dependencies installed in a disposable test home:

```sh
(
export NVIM_APPNAME=nvim-bean
nvim --headless -n -u NONE -i NONE -l tests/core.lua || exit 1
file=$(mktemp "${TMPDIR:?}/bean.XXXXXX") || exit 1
trap 'rm -- "$file"' EXIT
for test in workflow problems theme_refined file_finder_fzf file_finder_oil; do
  nvim --headless -n -i NONE "$file" "+lua vim.schedule(function() dofile('tests/$test.lua') end)" || exit 1
done
)
```

Plugin updates are deliberate: change a pinned revision in `packages.json`,
restart, then use `:lua vim.pack.update()` and review the changes.
