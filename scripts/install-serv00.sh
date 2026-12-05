#!/bin/bash
# ============================================================================
# Hermes Agent — FreeBSD / serv00.net Installer
# ============================================================================
# Installs Hermes Agent on serv00.net's FreeBSD shared hosting (no root,
# no Rust toolchain, no binary wheels for many Python extensions).
#
# Strategy:
#   1. Use the system Python 3.11 + stdlib venv (no uv — no FreeBSD builds)
#   2. Install the pure-Python `jiter` shim from packaging/freebsd/jiter_shim
#   3. Install openai/anthropic SDKs with --no-deps, then their pure-Python
#      dependencies explicitly (pydantic 1.x instead of pydantic 2.x+core)
#   4. Install hermes-agent in editable mode with a curated extra set
#   5. Wire up `hermes gateway install` (nohup + cron keepalive)
#
# Requirements:
#   - A serv00 account with "Run your own applications" enabled:
#       devil binexec on
#   - Python 3.11+ (serv00 ships it): python3.11
#   - git (serv00 ships it)
#
# Usage (SSH into serv00 first):
#   git clone https://github.com/gaolaoT/hermes-agent-freebsd.git ~/hermes-agent
#   bash ~/hermes-agent/scripts/install-serv00.sh
#
# Or directly:
#   fetch -o - https://raw.githubusercontent.com/gaolaoT/hermes-agent-freebsd/main/scripts/install-serv00.sh | sh
# ============================================================================

set -e

# ── Colors ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
log_info()    { echo -e "${CYAN}→${NC} $1"; }
log_success() { echo -e "${GREEN}✓${NC} $1"; }
log_warn()    { echo -e "${YELLOW}⚠${NC} $1"; }
log_error()   { echo -e "${RED}✗${NC} $1"; }

# ── Configuration ────────────────────────────────────────────────────────────
HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
INSTALL_DIR="${HERMES_INSTALL_DIR:-$HOME/hermes-agent}"
SKIP_SETUP="${HERMES_SKIP_SETUP:-}"
CLONE_URL="${HERMES_REPO_URL:-https://github.com/gaolaoT/hermes-agent-freebsd.git}"

print_banner() {
    echo ""
    echo -e "${CYAN}${BOLD}"
    echo "┌─────────────────────────────────────────────────────────┐"
    echo "│      ⚕ Hermes Agent — FreeBSD / serv00 Installer        │"
    echo "└─────────────────────────────────────────────────────────┘"
    echo -e "${NC}"
}

# ── Pre-flight checks ───────────────────────────────────────────────────────

check_freebsd() {
    case "$(uname -s)" in
        FreeBSD*) log_success "FreeBSD detected: $(uname -r)" ;;
        *)
            log_error "This installer targets FreeBSD (serv00.net)."
            log_info "For Linux/macOS use: scripts/install.sh"
            exit 1
            ;;
    esac
}

check_binexec() {
    # serv00 blocks executing custom binaries until "Run your own applications"
    # is enabled. Detect the common failure mode early.
    if ! command -v python3.11 >/dev/null 2>&1 && ! command -v python3 >/dev/null 2>&1; then
        log_error "No python3 on PATH."
        log_info "On serv00: enable 'Run your own applications' in the DevilWEB panel,"
        log_info "or run: devil binexec on"
        exit 1
    fi
}

find_python() {
    for candidate in python3.11 python3.12 python3 python; do
        if command -v "$candidate" >/dev/null 2>&1; then
            if "$candidate" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null; then
                PYTHON_PATH="$(command -v "$candidate")"
                log_success "Python found: $("$PYTHON_PATH" --version 2>&1) ($PYTHON_PATH)"
                return 0
            fi
        fi
    done
    log_error "Python >= 3.11 not found."
    log_info "serv00 ships Python 3.11 as python3.11 — if missing, contact support."
    exit 1
}

check_git() {
    if command -v git >/dev/null 2>&1; then
        log_success "Git $(git --version | awk '{print $3}') found"
    else
        log_error "Git not found (serv00 ships git — is your PATH intact?)."
        exit 1
    fi
}

get_repo() {
    if [ -f "$INSTALL_DIR/pyproject.toml" ]; then
        log_info "Existing checkout found at $INSTALL_DIR — using it."
        return 0
    fi
    log_info "Cloning Hermes Agent to $INSTALL_DIR ..."
    if ! git clone --depth 1 "$CLONE_URL" "$INSTALL_DIR"; then
        log_error "Clone failed."
        log_info "If GitHub is slow from your host, set HERMES_REPO_URL to a mirror, e.g.:"
        log_info "  export HERMES_REPO_URL=https://gh-proxy.com/https://github.com/gaolaoT/hermes-agent-freebsd.git"
        exit 1
    fi
}

# ── Installation ─────────────────────────────────────────────────────────────

make_venv() {
    cd "$INSTALL_DIR"
    if [ -x "venv/bin/python" ] && [ ! "${HERMES_RECREATE_VENV:-}" = "1" ]; then
        log_info "Reusing existing venv at $INSTALL_DIR/venv"
        return 0
    fi
    rm -rf venv
    log_info "Creating virtual environment..."
    "$PYTHON_PATH" -m venv venv
    log_success "Virtual environment ready ($(venv/bin/python --version 2>&1))"
    # FreeBSD venv pip may be old — upgrade the packaging basics first.
    ./venv/bin/python -m pip install --quiet --upgrade pip setuptools wheel
    log_success "pip/setuptools/wheel upgraded"
}

install_jiter_shim() {
    cd "$INSTALL_DIR"
    log_info "Installing pure-Python jiter shim (replaces Rust jiter)..."
    ./venv/bin/python -m pip install --quiet ./packaging/freebsd/jiter_shim
    log_success "jiter shim installed"
}

install_sdks() {
    cd "$INSTALL_DIR"
    VPIP="./venv/bin/python -m pip"

    # openai + anthropic pull in jiter (now shimmed) and pydantic.
    # Install them with --no-deps, then add the pure-Python dependency set
    # explicitly — using pydantic 1.x (pure) instead of 2.x (needs Rust core).
    log_info "Installing openai / anthropic SDKs (no-deps)..."
    $VPIP install --quiet --no-deps "openai>=2.21.0,<3" "anthropic>=0.39.0,<1"

    log_info "Installing pure-Python SDK dependencies (pydantic 1.x, httpx, ...)..."
    $VPIP install --quiet \
        "pydantic>=1.10.27,<2" \
        "anyio>=3.5.0,<5" \
        "distro>=1.7.0,<2" \
        "docstring-parser<1,>=0.15" \
        "httpx[socks]>=0.28.1,<1" \
        "sniffio" \
        "tqdm>4" \
        "typing-extensions<5,>=4.11"

    # aiohttp 3.14.4+ ships a pure-Python wheel (needed by Telegram adapter).
    log_info "Installing aiohttp (pure wheel, >=3.14.4)..."
    $VPIP install --quiet "aiohttp>=3.14.4,<4"

    # python-telegram-bot is required by gateway/platforms/telegram.py.
    # Plain package (no [webhooks] extra): the gateway defaults to long
    # polling on serv00, which needs no inbound HTTP. Only add [webhooks]
    # if TELEGRAM_WEBHOOK_URL is used.
    log_info "Installing python-telegram-bot (Telegram gateway)..."
    $VPIP install --quiet "python-telegram-bot>=22.6,<23"

    # PyJWT without [crypto] — cryptography is Rust, unavailable here.
    log_info "Installing PyJWT (pure)..."
    $VPIP install --quiet "PyJWT>=2.12.0,<3"

    log_success "SDK dependency set installed"
}

install_hermes() {
    cd "$INSTALL_DIR"
    VPIP="./venv/bin/python -m pip"

    # Install the package itself without letting pip resolve the full tree
    # (firecrawl-py/exa-py/parallel-web require pydantic>=2 and fal-client etc.
    # may pull C extensions). Core runtime deps are installed explicitly below.
    log_info "Installing hermes-agent core deps (pure-Python set)..."
    $VPIP install --quiet \
        "python-dotenv>=1.2.1,<2" \
        "fire>=0.7.1,<1" \
        "rich>=14.3.3,<15" \
        "tenacity>=9.1.4,<10" \
        "pyyaml>=6.0.2,<7" \
        "requests>=2.33.0,<3" \
        "jinja2>=3.1.5,<4" \
        "prompt_toolkit>=3.0.52,<4" \
        "edge-tts>=7.2.7,<8" \
        "croniter>=6.0.0,<7" \
        "simple-term-menu>=1.0,<2" \
        "ptyprocess>=0.7.0,<1"

    log_info "Installing hermes-agent (editable, no-deps)..."
    if ! $VPIP install --quiet --no-deps -e .; then
        log_error "Editable install failed."
        exit 1
    fi
    log_success "hermes-agent installed"
}

setup_config() {
    log_info "Setting up ~/.hermes configuration..."
    mkdir -p "$HERMES_HOME"/{cron,sessions,logs,pairing,hooks,image_cache,audio_cache,memories,skills}

    if [ ! -f "$HERMES_HOME/.env" ]; then
        if [ -f "$INSTALL_DIR/.env.example" ]; then
            cp "$INSTALL_DIR/.env.example" "$HERMES_HOME/.env"
        else
            touch "$HERMES_HOME/.env"
        fi
        log_success "Created ~/.hermes/.env"
    fi

    if [ ! -f "$HERMES_HOME/config.yaml" ]; then
        if [ -f "$INSTALL_DIR/cli-config.yaml.example" ]; then
            cp "$INSTALL_DIR/cli-config.yaml.example" "$HERMES_HOME/config.yaml"
        fi
    fi

    # Seed bundled skills
    if [ -f "$INSTALL_DIR/tools/skills_sync.py" ]; then
        "$INSTALL_DIR/venv/bin/python" "$INSTALL_DIR/tools/skills_sync.py" >/dev/null 2>&1 || true
    fi
    log_success "Configuration ready at ~/.hermes/"
}

setup_path() {
    mkdir -p "$HOME/.local/bin"
    ln -sf "$INSTALL_DIR/venv/bin/hermes" "$HOME/.local/bin/hermes"

    # Add ~/.local/bin to PATH in .bashrc (serv00's default shell is csh but
    # most guides use bash; cover both).
    if [ -f "$HOME/.bashrc" ]; then
        if ! grep -q 'HOME/.local/bin' "$HOME/.bashrc" 2>/dev/null; then
            printf '\n# Hermes Agent\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$HOME/.bashrc"
            log_success "Added ~/.local/bin to PATH in ~/.bashrc"
        fi
    fi
    # csh login shell (serv00 default)
    if [ -f "$HOME/.cshrc" ]; then
        if ! grep -q '.local/bin' "$HOME/.cshrc" 2>/dev/null; then
            printf '\n# Hermes Agent\nsetenv PATH "$HOME/.local/bin:$PATH"\n' >> "$HOME/.cshrc"
            log_success "Added ~/.local/bin to PATH in ~/.cshrc"
        fi
    fi
    export PATH="$HOME/.local/bin:$PATH"
    log_success "hermes command linked to ~/.local/bin/hermes"
}

smoke_test() {
    log_info "Running smoke test (hermes --version)..."
    if "$INSTALL_DIR/venv/bin/hermes" --version >/dev/null 2>&1; then
        log_success "Smoke test passed: $("$INSTALL_DIR/venv/bin/hermes" --version 2>&1 | head -1)"
    elif "$INSTALL_DIR/venv/bin/python" -c "import run_agent" >/dev/null 2>&1; then
        log_warn "CLI entry reported an issue, but core imports work."
        log_info "Try: $INSTALL_DIR/venv/bin/hermes doctor"
    else
        log_warn "Smoke test failed — run diagnostics:"
        log_info "  $INSTALL_DIR/venv/bin/hermes doctor"
    fi
}

print_success() {
    echo ""
    echo -e "${GREEN}${BOLD}"
    echo "┌─────────────────────────────────────────────────────────┐"
    echo "│              ✓ Installation Complete!                   │"
    echo "└─────────────────────────────────────────────────────────┘"
    echo -e "${NC}"
    echo -e "Next steps:"
    echo ""
    echo -e "  1. Configure your API key:"
    echo -e "     ${CYAN}~/hermes-agent/venv/bin/hermes setup${NC}"
    echo -e "     (or edit ~/.hermes/.env directly)"
    echo ""
    echo -e "  2. For a Telegram bot gateway (recommended on serv00):"
    echo -e "     ${CYAN}~/hermes-agent/venv/bin/hermes gateway setup${NC}"
    echo -e "     ${CYAN}~/hermes-agent/venv/bin/hermes gateway install${NC}"
    echo -e "     (starts in background + cron keepalive every 5 min)"
    echo ""
    echo -e "  3. Remember: log in via SSH or the panel at least every 90 days"
    echo -e "     or serv00 will reclaim the account."
    echo ""
    echo -e "  Full guide: docs/SERV00.md in the repository."
    echo ""
}

main() {
    print_banner
    check_freebsd
    check_binexec
    find_python
    check_git
    get_repo
    make_venv
    install_jiter_shim
    install_sdks
    install_hermes
    setup_config
    setup_path
    smoke_test
    print_success
}

main "$@"
