# nvim-bean

The bits of my old Neovim setup I actually use, without LazyVim.

## Install on Linux or macOS

You need Neovim 0.12+ and Git. For file and text search, also install `fd`, `fzf`, `ripgrep` (`rg`) and Python 3.13+.

```sh
git clone https://github.com/meanybeany420/bean-nvim.git "${XDG_CONFIG_HOME:-$HOME/.config}/nvim-bean" &&
NVIM_APPNAME=nvim-bean nvim
```

Bean installs its plugins on first launch. Use `NVIM_APPNAME=nvim-bean nvim` to
open Bean again. Your normal Neovim config stays as it is.

If you already have Bean set up on Windows, launch it from PowerShell with `$env:NVIM_APPNAME = 'nvim-bean'; nvim`.

For language servers and formatters, run `:BeanToolsInstall` inside Bean. For file icons, use a Nerd Font.

## Keys

- `Space e`: browse files with Oil
- `Space f`: find a file
- `Space /`: grep text
- `Space r`: open a recent file

[Bean theme licence](licenses/bean-theme-LICENCE)
