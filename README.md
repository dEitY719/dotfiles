# Dotfiles

Opinionated Bash/Zsh dotfiles for reproducible terminal environments across WSL, Linux, and macOS.

## ⚡ 신규 WSL: 한 줄로 Claude Code 먼저 설치

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/dEitY719/dotfiles/main/bootstrap-claude.sh)"
```

`curl` 이 에러만 내고 아무것도 실행되지 않으면 URL, 프록시, TLS 설정을 확인한다.
`curl: command not found` 가 나오면 먼저 `sudo apt update && sudo apt install -y curl` 을 실행한다.

`curl: (60) ... unable to get local issuer certificate` 는 TLS 를 가로채는 프록시의 root CA 가 새 WSL 에
없어서 난다. 아래 절차는 **external company PC 에서만** 통한다(다른 PC 에는 적용되지 않는다).
`<CA>.crt` 는 프록시 CA 파일명으로, 1번의 `ls` 출력에서 확인한다.

1. CA 가 이미 설치된 기존 WSL 에서 인증서를 Windows 드라이브로 복사한다.

   ```bash
   ls /usr/local/share/ca-certificates/
   cp /usr/local/share/ca-certificates/<CA>.crt /mnt/c/Users/Public/
   ```

2. 새 WSL 에서 인증서를 설치한 뒤 한 줄 명령을 다시 실행한다.

   ```bash
   sudo cp /mnt/c/Users/Public/<CA>.crt /usr/local/share/ca-certificates/
   sudo update-ca-certificates
   bash -c "$(curl -fsSL https://raw.githubusercontent.com/dEitY719/dotfiles/main/bootstrap-claude.sh)"
   ```

`curl -k` 로 검증을 끄고 실행하지 않는다.

`git` 설치, `~/dotfiles` clone, Claude Code 설치 후 `claude` 를 실행한다. 이어서 다른 터미널에서
`cd ~/dotfiles && ./setup.sh` 를 실행한다. internal company PC 에서는 쓰지 않는다(사내 절차로 설치).
`claude` 로그인은 임시 설정 폴더(`~/.claude-bootstrap`)에 저장되므로 `setup.sh` 뒤에 다시 로그인한다.
다시 로그인한 뒤에는 임시 폴더에 인증 정보가 남지 않게 `rm -rf ~/.claude-bootstrap` 으로 지운다.

## ✨ Features

- **Environment-Specific Setup**: Automatic configuration for Home/Internal/External environments
- **Modular Configuration**: Organized shell configs by purpose (aliases, apps, env, utils)
- **Cross-Shell Support**: Unified config for Bash and Zsh with shared portable code
- **UX Library**: Beautiful logging with colored output and progress indicators
- **Code Quality**: Integrated linting tools (shellcheck, ruff, mypy)
- **Easy Installation**: Interactive setup script with environment detection

## 🚀 Quick Start

### Prerequisites

- Bash 4.0+ or Zsh 5.0+
- Git

### Installation

```bash
git clone https://github.com/dEitY719/dotfiles.git ~/dotfiles
cd ~/dotfiles
./setup.sh
```

If you install to a different location, use that path instead of `~/dotfiles`. Most scripts resolve paths via `DOTFILES_ROOT`/`SHELL_COMMON`.

The setup script runs seven phases and prints `[N/7]` as it goes (#2343):

1. **Mode and network** — ask for your environment (Public PC / Internal company PC / External company PC), then write the proxy/CA files
2. **Claude Code** — install it first, so you can work through the remaining steps with `claude` in another terminal
3. **Prerequisites** — `zsh`, `en_US.UTF-8`, `jq`, `gh`, `socat`, `mise`, `uv`, `sops`, `age`; missing apt packages (`zsh`, `jq`, `gh`, `socat`) and the locale are installed with `sudo` when you run it in a terminal, tools that need no sudo are installed automatically (internal PCs: only the command is printed), and whatever is still missing is printed at once with its install command
4. **Auth and keys** — `gh auth login`, age key
5. **Configuration** — shell symlinks (~/.bashrc, ~/.zshrc, ~/.gitconfig), git, claude, ssh, gh
6. **Skills and plugins** — clone the skill repos, restore Claude Code plugins (internal PCs: check only)
7. **Verification and summary**

A missing item in phases 2-4 never stops the run, on any kind of PC (#2736): it is shown as a notice, and the commands to run are listed after the final summary (the exit code is still 0). Run them, then run `./setup.sh` again (every step is idempotent, there is no state file). A failure in phase 1 or a required step of phases 5-7 still stops setup with its fix. See [docs/guide/setup.md](docs/guide/setup.md).

Other harnesses and convenience tools are a separate, optional script (#2656). Run it only on PCs that want them, and again after `git pull` to update them:

```bash
./setup-extras.sh
```

It installs obsidian, the herdr helper tools (then run `herdr-install` for herdr itself, its plugins and the Claude hook), hermes, agy, VS Code (on WSL: installed on Windows with its WSL extension), its settings and the Prettier config, the global uv and apt packages, mcporter, the Windows Terminal settings and Nerd Font, the skill links for Codex / OpenCode / Gemini / agy / Hermes, and the avatar watch list. It reuses the environment `./setup.sh` saved, so run `./setup.sh` first.

After setup, reload your shell:

```bash
exec bash  # or exec zsh
```

## 📚 Documentation

### For Initial Setup

→ See **[Setup Guide](docs/guide/setup.md)** for detailed installation instructions

### Detailed Documentation

- **[shell-common/README.md](shell-common/README.md)** - Shared shell configuration, module loading, and best practices
- **[bash/setup.sh](bash/setup.sh)** - Bash-specific setup and configuration
- **[zsh/setup.sh](zsh/setup.sh)** - Zsh-specific setup and configuration

### Directory Structure

```
dotfiles/
├── shell-common/          # Shared code (both bash & zsh)
│   ├── env/              # Environment variables & .local configs
│   ├── aliases/          # Command aliases
│   ├── functions/        # Portable functions
│   ├── tools/            # Utilities and tools
│   └── setup.sh          # Environment-specific setup
│
├── bash/                 # Bash-specific configuration
│   ├── env/             # Bash environment settings
│   ├── app/             # Application configurations
│   ├── main.bash        # Main entry point
│   └── setup.sh         # Bash setup
│
├── zsh/                 # Zsh-specific configuration
│   ├── env/             # Zsh environment settings
│   ├── app/             # Application configurations
│   ├── main.zsh         # Main entry point
│   └── setup.sh         # Zsh setup
│
├── git/                 # Git configuration
│   └── setup.sh         # Git setup
│
├── docs/                # Documentation
│   └── guide/setup.md   # Detailed setup instructions
│
├── setup.sh             # Required setup (shell, git, Claude Code)
├── setup-extras.sh      # Optional setup (other harnesses, convenience tools)
└── README.md            # This file
```

## 🔧 Configuration

### Environment-Specific Configs

The setup script creates `.local.sh` files based on your environment:

- **Public PC**: No company-specific settings
- **Internal Company PC**: Uses system CA bundle (Option 2)
- **External Company PC**: Uses custom certificate (Option 1); filled in for you when exactly one `.crt` is installed in `/usr/local/share/ca-certificates/`

These files are in `.gitignore` and won't be committed to the repository.

### Using Custom Configurations

To add your own settings:

```bash
# Home environment
cp shell-common/env/proxy.local.example shell-common/env/proxy.local.sh
# Edit the file to match your environment
```

### npm config (symlink)

`~/.npmrc` is managed as a symlink to `npm/npmrc.{environment}`. Configured automatically by `./setup.sh`.

## 🛠️ Development

### Code Quality

Task orchestration uses **mise** as the single source of truth
(issue [#722](https://github.com/dEitY719/dotfiles/issues/722)).
`mise.toml` at the repo root pins shellcheck / shfmt / uv versions and
defines all lint / test / fix tasks.

One-time bootstrap:

```bash
curl https://mise.run | sh   # or: brew install mise
mise install                  # installs pinned shellcheck / shfmt / uv
```

Daily use — `mise run <task>` (raw runner):

```bash
mise run lint     # ruff + mypy + shellcheck + shfmt -d  (read-only)
mise run lint-py  # Python only
mise run lint-sh  # Shell only
mise run test     # bats + pytest + golden rules
mise run fix      # ruff --fix + ruff format + shfmt -w  (mutating)
```

Or the higher-level wrapper — `devx <verb>` (user interface):

```bash
devx lint         # routes to mise run lint
devx fix          # routes to mise run fix
devx test         # routes to mise run test
devx help         # full sub-command list (devx stat, devx lint-helpfunc, ...)
```

Run `mise run lint && mise run test` (or `devx lint && devx test`)
before committing.

## 💡 Key Commands

After installation, you'll have access to:

```bash
# Shell management
zsh-help                # Zsh management commands
bash-switch            # Switch to Bash
zsh-switch            # Switch to Zsh

# Help system
my-help               # Show available help topics

# Git shortcuts
gb                    # Git branch
gst                   # Git status
```

## 🐛 Troubleshooting

If shell configuration isn't loading:

```bash
# Re-run setup
cd ~/dotfiles && ./setup.sh

# Reload shell
exec bash  # or exec zsh
```

For more help, see [Setup Guide](docs/guide/setup.md).

## 📋 Project Details

| Item         | Description        |
| ------------ | ------------------ |
| **Language** | Bash/Zsh/Python    |
| **Platform** | WSL2, Linux, macOS |
| **License**  | MIT                |
| **Author**   | BW-Yoon            |

## 📖 Additional Resources

- [Setup Guide](docs/guide/setup.md) - Detailed setup and configuration
- [Shell-Common Documentation](shell-common/README.md) - Shared code overview
- Configuration files in `pyproject.toml` and `mise.toml` (task SSOT — see #722)
