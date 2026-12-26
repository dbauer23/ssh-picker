# SSH Host Picker

A small interactive SSH host picker for Zsh and Bash, powered by fzf. It lists hosts from your SSH config, shows tags and metadata plus an `ssh -G` preview, and can connect, edit the command, edit the host config, open a split, or copy the hostname.

![SSH Host Picker showing the host list and preview](assets/image.png)

## Requirements

- Interactive Zsh, or Bash 4.0 or newer. macOS ships Bash 3.2; use Zsh or install a newer Bash.
- fzf, OpenSSH `ssh` with `ssh -G`, and `awk`, `sort`, `grep`, and `tr`.
- Optional: `jq` for colorized JSON metadata (used by the default metadata formatter).
- Copy: `base64`, `sed`, `tr`, `/dev/tty`, and an OSC 52-capable terminal.
- Splits: tmux.

## Installation

Clone or copy this repository, then source the script for your shell from its startup file:

```zsh
# zsh
echo "source /path/to/ssh-picker/src/ssh-picker.zsh" >> ~/.zshrc
source ~/.zshrc
```

```bash
# bash
echo "source /path/to/ssh-picker/src/ssh-picker.bash" >> ~/.bashrc
source ~/.bashrc
```

The default activation key is **Ctrl+O**. Loading the script replaces any existing binding for the configured activation key; Bash also binds **Ctrl+X Ctrl+P** internally.

### Using a dotfile manager (chezmoi example)

Keep the repository as a git clone instead of copying the scripts into your dotfiles, so updates come from upstream. For example, with [chezmoi](https://www.chezmoi.io/) add a `git-repo` external to `.chezmoiexternal.toml` in your chezmoi source:

```toml
[".local/share/ssh-picker"]
    type = "git-repo"
    url = "git@github.com:dbauer23/ssh-picker.git"
    refreshPeriod = "168h"
```
Then source the script from the clone in your startup file. Guard the `source` so shells still start before the first `chezmoi apply`:

```zsh
if [[ -r $HOME/.local/share/ssh-picker/src/ssh-picker.zsh ]]; then
  source $HOME/.local/share/ssh-picker/src/ssh-picker.zsh
fi
```

```bash
if [ -r "$HOME/.local/share/ssh-picker/src/ssh-picker.bash" ]; then
  source "$HOME/.local/share/ssh-picker/src/ssh-picker.bash"
fi
```

Set any `SSH_PICKER_*` variables before the `source` line, as described under [Configuration](#configuration).

## Configuration

Set optional `SSH_PICKER_*` variables before sourcing the script, either in your shell startup file or exported from a shared dotfiles file. The defaults are:

```sh
SSH_PICKER_EDITOR=vim
SSH_PICKER_CONFIG_DIR=~/.ssh/config.d
SSH_PICKER_METADATA_FORMATTER="jq -C ."
SSH_PICKER_ACTIVATION_KEY=ctrl-o
SSH_PICKER_EDIT_COMMAND=tab
SSH_PICKER_EDIT_CONFIG=ctrl-e
SSH_PICKER_SPLIT_SIDE_BY_SIDE=ctrl-s
SSH_PICKER_SPLIT_BELOW=ctrl-x
SSH_PICKER_COPY_HOSTNAME=ctrl-y
SSH_PICKER_SSH_G_FIELDS="hostname user port proxyjump"
```

Unset or empty values use the defaults. Re-source the script after changing settings. `SSH_PICKER_EDITOR` is a single executable name or path, invoked as `<editor> +<line> <file>`. `SSH_PICKER_CONFIG_DIR` is the directory scanned for additional host config files in addition to `~/.ssh/config`; it is used only if it is an existing directory, otherwise the default is kept. `SSH_PICKER_METADATA_FORMATTER` is a shell command run for each preview with the raw metadata on stdin; its output replaces the metadata display, and a nonzero exit falls back to the raw metadata. Empty or whitespace-only values keep the default `jq -C .`. `SSH_PICKER_SSH_G_FIELDS` is a comma- or space-separated list of lowercase `ssh -G` keys to show in the preview; invalid fields warn and use the default list.

Bindings accept lowercase `ctrl-a` through `ctrl-z`, and actions also accept `tab`. Invalid or reserved keys warn and use the default; duplicate action keys warn and reset all action bindings to defaults. Enter and Esc are fixed.

## Usage

| Default key | Action |
| --- | --- |
| Enter | Run `ssh <host>` for the selected alias. |
| Tab | Edit the command: in Zsh it is placed on the command line; in Bash it is added to history (press Up to edit). |
| Ctrl+E | Open the selected host's config declaration in the configured editor at its line number. |
| Ctrl+S | Open SSH in a side-by-side split. |
| Ctrl+X | Open SSH in a split below. |
| Ctrl+Y | Copy the configured `HostName` using OSC 52. |
| Esc | Cancel without connecting or opening an editor or split. |

Any command-line text is saved to history before the picker opens; canceling does not restore it automatically.

## SSH config

Hosts are read from `~/.ssh/config` and non-hidden regular files directly inside the directory configured by `SSH_PICKER_CONFIG_DIR` (default `~/.ssh/config.d/`). Discovery does not follow `Include` directives, so the intended way to manage hosts is one file per host or source inside the config directory rather than a single large `~/.ssh/config`. To let OpenSSH use those files as well, include the directory from `~/.ssh/config`, for example `Include config.d/*`.

This layout also works when a script generates the SSH config, such as syncing hosts from a CMDB. The generator can write one or more non-hidden regular files into the config directory, including `# tags:` and `# meta:` annotations. New files are picked up the next time the picker opens. Edits made with the edit-config action change the generated file and may be overwritten on the next run of the script, so update the generator or its source data instead. Hidden files (dotfiles) and subdirectories are ignored.

```sshconfig
# tags: production database
# meta: {"owner":"platform","environment":"production"}
Host = example
  HostName = "192.0.2.10" # inline comment
  User admin
```

Place `# tags:` and `# meta:` annotations before a `Host` declaration. Metadata may be JSON or plain text, and is formatted by `SSH_PICKER_METADATA_FORMATTER` in the preview. Keywords accept whitespace or an optional `=` separator (`HostName=value`, `HostName = value`). Values may be single- or double-quoted. `#` starts an inline comment after whitespace; a `#` inside a token or quoted value is preserved. Host patterns containing `*`, `?`, or `!` are skipped and do not contribute `HostName` or annotations. Tabs in `# tags:` and `# meta:` values are replaced with spaces so they cannot shift the picker's row fields. The preview shows metadata and the `ssh -G` fields selected by `SSH_PICKER_SSH_G_FIELDS`.

## Splits and copying

Side-by-side and below splits require tmux. Copying uses OSC 52, copies the configured `HostName` rather than the resolved `ssh -G` value, and requires a terminal that permits OSC 52.

## Notes

- In Bash, if no SSH config files are found, the activation key accepts any existing command line instead of opening the picker. Keep the line empty in that case.
- For a repeated host alias, annotations and the edit-config target come from the first declaration, and the configured `HostName` uses the first value found across declarations.
- Editor command arguments and editor-specific line-number syntax are not supported yet.
