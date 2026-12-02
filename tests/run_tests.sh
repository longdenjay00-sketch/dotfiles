#!/usr/bin/env bash
# ==============================================================================
#  MORPHEUS // DOTFILES BUILD TEST SUITE (tests/run_tests.sh)
#  Runs completely isolated inside mktemp directories; never modifies real $HOME.
# ==============================================================================

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_BASE="$(mktemp -d)"
trap 'rm -rf "$TMP_BASE"' EXIT
export TERMUX_HOME="${TMP_BASE}/nonexistent_termux_home"

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '[PASS] %s\n' "$*"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '[FAIL] %s\n' "$*" >&2
}

assert_file() {
    local path="$1"
    local label="$2"
    if [ -f "$path" ] && [ ! -L "$path" ]; then
        pass "$label"
    else
        fail "$label (missing regular file: $path)"
    fi
}

assert_dir() {
    local path="$1"
    local label="$2"
    if [ -d "$path" ]; then
        pass "$label"
    else
        fail "$label (missing directory: $path)"
    fi
}

echo "=== [1/6] Shell syntax & static analysis ==="
for script in setup.sh .bashrc .profile termux/.bashrc tests/run_tests.sh; do
    if bash -n "${REPO_DIR}/${script}"; then
        pass "bash -n ${script}"
    else
        fail "bash -n ${script}"
    fi
done

if command -v zsh >/dev/null 2>&1; then
    if zsh -n "${REPO_DIR}/.zshrc"; then
        pass "zsh -n .zshrc"
    else
        fail "zsh -n .zshrc"
    fi
else
    printf '[SKIP] zsh not installed; skipping zsh -n .zshrc\n'
fi

if command -v shellcheck >/dev/null 2>&1; then
    if shellcheck -S warning "${REPO_DIR}/setup.sh" "${REPO_DIR}/tests/run_tests.sh"; then
        pass "shellcheck setup.sh tests/run_tests.sh"
    else
        fail "shellcheck setup.sh tests/run_tests.sh"
    fi
else
    printf '[SKIP] shellcheck not installed; skipping static lint\n'
fi

echo "=== [2/6] Help & cheatsheet flags ==="
HELP_OUT="$(bash "${REPO_DIR}/setup.sh" --help)"
if printf '%s' "$HELP_OUT" | grep -q -- '--dry-run' \
    && printf '%s' "$HELP_OUT" | grep -q -- '--yes' \
    && printf '%s' "$HELP_OUT" | grep -q -- '--no-cheatsheet'; then
    pass "setup.sh --help documents core flags"
else
    fail "setup.sh --help missing expected flags"
fi

echo "=== [3/6] Dry-run & cheatsheet display (zero writes) ==="
DRY_HOME="${TMP_BASE}/dry_home"
mkdir -p "$DRY_HOME"
DRY_OUT="$(HOME="$DRY_HOME" bash "${REPO_DIR}/setup.sh" --guest --dry-run)"
if printf '%s' "$DRY_OUT" | grep -q 'DOTFILES CHEATSHEET'; then
    pass "setup.sh cats CHEATSHEET.txt before install"
else
    fail "setup.sh did not display CHEATSHEET.txt"
fi

if [ -z "$(ls -A "$DRY_HOME")" ]; then
    pass "--dry-run made zero filesystem writes"
else
    fail "--dry-run unexpectedly modified $DRY_HOME"
fi

NO_SHEET_OUT="$(HOME="$DRY_HOME" bash "${REPO_DIR}/setup.sh" --guest --dry-run --no-cheatsheet)"
if printf '%s' "$NO_SHEET_OUT" | grep -q 'DOTFILES CHEATSHEET'; then
    fail "--no-cheatsheet still printed CHEATSHEET.txt"
else
    pass "--no-cheatsheet suppresses cheatsheet output"
fi

echo "=== [4/6] Symlink preservation & backup guarantee ==="
SAFE_HOME="${TMP_BASE}/safe_home"
mkdir -p "$SAFE_HOME"
LINK_TARGET="${TMP_BASE}/external_bashrc"
printf '# external symlink target\n' > "$LINK_TARGET"
ln -s "$LINK_TARGET" "${SAFE_HOME}/.bashrc"
printf '# custom pre-existing zshrc\n' > "${SAFE_HOME}/.zshrc"

HOME="$SAFE_HOME" bash "${REPO_DIR}/setup.sh" --guest --yes --no-cheatsheet >/dev/null

if [ -L "${SAFE_HOME}/.bashrc" ] && [ "$(readlink "${SAFE_HOME}/.bashrc")" = "$LINK_TARGET" ]; then
    pass "existing symlink ~/.bashrc preserved untouched"
else
    fail "existing symlink ~/.bashrc was overwritten or broken"
fi

if find "${SAFE_HOME}/.dotfiles_backup" -maxdepth 2 -name '.zshrc' | grep -q '\.zshrc$'; then
    pass "existing differing ~/.zshrc backed up to ~/.dotfiles_backup"
else
    fail "existing differing ~/.zshrc was not backed up"
fi

echo "=== [5/6] Guest (--guest --init-jd) & Termux (--termux) installs ==="
GUEST_HOME="${TMP_BASE}/guest_home"
mkdir -p "$GUEST_HOME"
HOME="$GUEST_HOME" bash "${REPO_DIR}/setup.sh" --guest --init-jd --yes --no-cheatsheet >/dev/null

assert_file "${GUEST_HOME}/.zshrc" "guest installed .zshrc"
assert_file "${GUEST_HOME}/.bashrc" "guest installed .bashrc"
assert_file "${GUEST_HOME}/.profile" "guest installed .profile"
assert_file "${GUEST_HOME}/.gitconfig" "guest installed .gitconfig"
assert_file "${GUEST_HOME}/AGENTS.md" "guest installed AGENTS.md"
assert_file "${GUEST_HOME}/30_DOCS/MORPHEUS_CHEATSHEET.txt" "guest saved cheatsheet in 30_DOCS"
assert_dir "${GUEST_HOME}/55_INFRA" "guest initialized 55_INFRA"
assert_dir "${GUEST_HOME}/90_VAULT" "guest initialized 90_VAULT"

VAULT_MODE="$(stat -c '%a' "${GUEST_HOME}/90_VAULT" 2>/dev/null || stat -f '%Lp' "${GUEST_HOME}/90_VAULT")"
if [ "$VAULT_MODE" = "700" ]; then
    pass "90_VAULT permissions are 700"
else
    fail "90_VAULT permissions expected 700, got ${VAULT_MODE}"
fi

TERMUX_TEST_HOME="${TMP_BASE}/termux_home"
mkdir -p "$TERMUX_TEST_HOME"
HOME="$TERMUX_TEST_HOME" bash "${REPO_DIR}/setup.sh" --termux --yes --no-cheatsheet >/dev/null

assert_file "${TERMUX_TEST_HOME}/.termux/termux.properties" "termux installed termux.properties"
assert_file "${TERMUX_TEST_HOME}/.bashrc" "termux installed .bashrc"
assert_file "${TERMUX_TEST_HOME}/.gitconfig" "termux installed .gitconfig"
assert_file "${TERMUX_TEST_HOME}/AGENTS.md" "termux installed AGENTS.md"
assert_file "${TERMUX_TEST_HOME}/.config/morpheus/CHEATSHEET.txt" "termux saved cheatsheet in ~/.config/morpheus"

echo "=== [6/6] Zero-secrets repository hygiene ==="
if [ -d "${REPO_DIR}/.git" ] && command -v git >/dev/null 2>&1; then
    TRACKED_SECRETS="$(git -C "$REPO_DIR" ls-files | grep -E '(^\.env($|\.)|\.pem$|\.key$|^90_VAULT/|auth\.json$|\.termux_authinfo$)' || true)"
    if [ -z "$TRACKED_SECRETS" ]; then
        pass "no secret files tracked in git"
    else
        fail "secret-like files tracked in git: ${TRACKED_SECRETS}"
    fi
else
    printf '[SKIP] not a git checkout; skipping git secret check\n'
fi

echo ""
printf 'Test Summary: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
