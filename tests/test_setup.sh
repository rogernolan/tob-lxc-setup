#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
SETUP_SCRIPT="$SCRIPT_DIR/setup.sh"
ROG_TEST_KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA rog@test'
JANE_TEST_KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA jane@test'

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

assert_file_exists() {
    [[ -e "$1" ]] || fail "expected file: $1"
}

assert_file_not_exists() {
    [[ ! -e "$1" ]] || fail "did not expect file: $1"
}

assert_contains() {
    grep -Fq -- "$1" "$2" || fail "expected '$1' in $2"
}

assert_not_contains() {
    if grep -Fq -- "$1" "$2"; then
        fail "did not expect '$1' in $2"
    fi
}

assert_count() {
    local expected=$1 pattern=$2 file=$3 actual
    actual=$(grep -Fc -- "$pattern" "$file" || true)
    [[ "$actual" -eq "$expected" ]] || fail "expected $expected occurrences of '$pattern' in $file, got $actual"
}

make_fixture() {
    FIXTURE=$(mktemp -d)
    ROOT="$FIXTURE/root"
    BIN="$FIXTURE/bin"
    mkdir -p "$ROOT/etc/ssh/sshd_config.d" "$ROOT/home" "$ROOT/tmp" "$ROOT/var/lib" "$BIN"
    cat > "$ROOT/etc/os-release" <<'EOF'
ID=debian
NAME="Debian GNU/Linux"
EOF
    : > "$ROOT/etc/passwd"
    printf 'sudo:x:27:\n' > "$ROOT/etc/group"
    printf '# en_GB.UTF-8 UTF-8\n' > "$ROOT/etc/locale.gen"
    : > "$FIXTURE/calls"

    cat > "$BIN/apt-get" <<'EOF'
#!/usr/bin/env bash
printf 'apt-get %s\n' "$*" >> "$TEST_CALLS"
if [[ "$*" == 'install -y --no-install-recommends npm' ]]; then
    cat > "$TEST_BIN/npm" <<'NPM'
#!/usr/bin/env bash
printf 'npm %s\n' "$*" >> "$TEST_CALLS"
pkg="${!#}"
case "$pkg" in
    @openai/codex)
        cat > "$TEST_BIN/codex" <<'CODEX'
#!/usr/bin/env bash
printf 'codex-cli test-version\n'
CODEX
        chmod +x "$TEST_BIN/codex"
        ;;
    opencode-ai)
        cat > "$TEST_BIN/opencode" <<'OPENCODE'
#!/usr/bin/env bash
printf 'opencode test-version\n'
OPENCODE
        chmod +x "$TEST_BIN/opencode"
        ;;
esac
NPM
    chmod +x "$TEST_BIN/npm"
fi
EOF
    cat > "$BIN/npm" <<'EOF'
#!/usr/bin/env bash
printf 'npm %s\n' "$*" >> "$TEST_CALLS"
pkg="${!#}"
case "$pkg" in
    @openai/codex)
        cat > "$TEST_BIN/codex" <<'CODEX'
#!/usr/bin/env bash
printf 'codex-cli test-version\n'
CODEX
        chmod +x "$TEST_BIN/codex"
        ;;
    opencode-ai)
        cat > "$TEST_BIN/opencode" <<'OPENCODE'
#!/usr/bin/env bash
printf 'opencode test-version\n'
OPENCODE
        chmod +x "$TEST_BIN/opencode"
        ;;
esac
EOF
    cat > "$BIN/useradd" <<'EOF'
#!/usr/bin/env bash
printf 'useradd %s\n' "$*" >> "$TEST_CALLS"
user=${!#}
uid=$((1000 + $(wc -l < "$TEST_ROOT/etc/passwd")))
printf '%s:x:%s:%s::/home/%s:/bin/bash\n' "$user" "$uid" "$uid" "$user" >> "$TEST_ROOT/etc/passwd"
mkdir -p "$TEST_ROOT/home/$user"
EOF
    cat > "$BIN/usermod" <<'EOF'
#!/usr/bin/env bash
printf 'usermod %s\n' "$*" >> "$TEST_CALLS"
awk -F: -v user="${!#}" 'BEGIN { OFS = ":" }
    $1 == "sudo" { $4 = ($4 ? $4 "," : "") user }
    { print }' "$TEST_ROOT/etc/group" > "$TEST_ROOT/etc/group.tmp"
mv "$TEST_ROOT/etc/group.tmp" "$TEST_ROOT/etc/group"
EOF
    cat > "$BIN/visudo" <<'EOF'
#!/usr/bin/env bash
printf 'visudo %s\n' "$*" >> "$TEST_CALLS"
exit 0
EOF
    cat > "$BIN/sshd" <<'EOF'
#!/usr/bin/env bash
printf 'sshd %s\n' "$*" >> "$TEST_CALLS"
exit 0
EOF
    cat > "$BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$TEST_CALLS"
EOF
    cat > "$BIN/locale-gen" <<'EOF'
#!/usr/bin/env bash
printf 'locale-gen %s\n' "$*" >> "$TEST_CALLS"
EOF
    cat > "$BIN/tic" <<'EOF'
#!/usr/bin/env bash
printf 'tic %s\n' "$*" >> "$TEST_CALLS"
output_dir=
source_file=
while (($#)); do
    case "$1" in
        -o)
            output_dir=$2
            shift 2
            ;;
        -x)
            shift
            ;;
        *)
            source_file=$1
            shift
            ;;
    esac
done
mkdir -p "$output_dir/x"
cp "$source_file" "$output_dir/x/xterm-ghostty"
EOF
    cat > "$BIN/infocmp" <<'EOF'
#!/usr/bin/env bash
printf 'infocmp %s\n' "$*" >> "$TEST_CALLS"
printf '#\tReconstructed via infocmp\n'
printf 'ghostty|Ghostty,\n'
printf '\tam, bce,\n'
EOF
    cat > "$BIN/sed" <<'EOF'
#!/usr/bin/env bash
printf 'sed %s\n' "$*" >> "$TEST_CALLS"
replacement=
for arg in "$@"; do
    case "$arg" in
        2c\\*)
            replacement=${arg#2c\\}
            ;;
    esac
done
awk -v replacement="$replacement" 'NR == 2 && replacement != "" { print replacement; next } { print }'
EOF
    cat > "$BIN/chown" <<'EOF'
#!/usr/bin/env bash
printf 'chown %s\n' "$*" >> "$TEST_CALLS"
EOF
    cat > "$BIN/chmod" <<'EOF'
#!/usr/bin/env bash
printf 'chmod %s\n' "$*" >> "$TEST_CALLS"
/bin/chmod "$@"
EOF
    cat > "$BIN/install" <<'EOF'
#!/usr/bin/env bash
printf 'install %s\n' "$*" >> "$TEST_CALLS"
/usr/bin/install "$@"
EOF
    cat > "$BIN/curl" <<'EOF'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >> "$TEST_CALLS"
if [[ "$*" == *'github.com/JaneSales.keys' ]]; then
    printf '%s\n' "$TEST_JANE_KEYS"
elif [[ "$*" == *'.keys'* ]]; then
    printf '%s\n' "$TEST_KEYS"
elif [[ "$*" == *'ghostty.terminfo'* ]]; then
    cat "$TEST_TERMINFO"
else
    cat "$TEST_GUIDANCE"
fi
EOF
    cat > "$BIN/id" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "-u" ]]; then
    printf '0\n'
else
    exit 0
fi
EOF
    chmod +x "$BIN"/*
}

run_setup() {
    TEST_ROOT="$ROOT" TEST_BIN="$BIN" TEST_CALLS="$FIXTURE/calls" TEST_KEYS="${KEYS-$ROG_TEST_KEY}" TEST_JANE_KEYS="${JANE_KEYS-$JANE_TEST_KEY}" \
        TEST_GUIDANCE="$SCRIPT_DIR/files/rog/AGENTS.md" TEST_TERMINFO="$SCRIPT_DIR/files/terminfo/ghostty.terminfo" \
        PATH="$BIN:$PATH" SETUP_PATH_UNUSED=1 SETUP_ROOT="$ROOT" SETUP_TEST_MODE=1 SETUP_TEST_PATH="$BIN" \
        SETUP_PAYLOAD_DIR="${TEST_PAYLOAD_DIR:-$SCRIPT_DIR/files}" "$SETUP_SCRIPT" "$@" >"$FIXTURE/output" 2>&1
}

test_help() {
    "$SETUP_SCRIPT" --help >/dev/null
}

test_rejects_unsupported_os() {
    make_fixture
    printf 'ID=alpine\n' > "$ROOT/etc/os-release"
    if TEST_ROOT="$ROOT" TEST_BIN="$BIN" TEST_CALLS="$FIXTURE/calls" PATH="$BIN:$PATH" SETUP_ROOT="$ROOT" SETUP_TEST_MODE=1 SETUP_TEST_PATH="$BIN" "$SETUP_SCRIPT" --dry-run; then
        fail 'unsupported OS was accepted'
    fi
    assert_file_not_exists "$ROOT/etc/sudoers.d/rog"
    [[ ! -s "$FIXTURE/calls" ]] || fail 'commands ran before OS rejection'
    rm -rf "$FIXTURE"
}

test_dry_run_is_non_mutating() {
    make_fixture
    run_setup --dry-run
    assert_file_not_exists "$ROOT/etc/sudoers.d/rog"
    assert_file_not_exists "$ROOT/etc/sudoers.d/rog-nopasswd"
    assert_file_not_exists "$ROOT/etc/sudoers.d/jane"
    assert_file_not_exists "$ROOT/etc/sudoers.d/jane-nopasswd"
    assert_file_not_exists "$ROOT/home/jane"
    assert_contains 'would install SSH keys for jane' "$FIXTURE/output"
    assert_file_not_exists "$ROOT/home/rog/.terminfo/x/xterm-ghostty"
    assert_file_not_exists "$ROOT/home/rog/AGENTS.md"
    [[ ! -s "$FIXTURE/calls" ]] || fail 'dry-run executed mutating commands'
    rm -rf "$FIXTURE"
}

test_setup_is_idempotent() {
    make_fixture
    key_file="$FIXTURE/rog.pub"
    printf '%s\n%s\n' "$ROG_TEST_KEY" "$ROG_TEST_KEY" > "$key_file"

    run_setup --ssh-public-key-file "$key_file"
    printf '# Existing Jane configuration\n' >> "$ROOT/home/jane/.ssh/authorized_keys"
    run_setup --ssh-public-key-file "$key_file"

    assert_file_exists "$ROOT/etc/sudoers.d/rog"
    assert_contains 'rog ALL=(ALL:ALL) ALL' "$ROOT/etc/sudoers.d/rog"
    assert_file_exists "$ROOT/etc/sudoers.d/rog-nopasswd"
    assert_count 1 'rog ALL=(ALL:ALL) NOPASSWD: /usr/bin/systemctl start *, /usr/bin/systemctl stop *, /usr/bin/systemctl restart *, /usr/bin/systemctl status *, /usr/bin/journalctl, /usr/bin/pvesh get *, /usr/sbin/pct list, /usr/sbin/qm list' "$ROOT/etc/sudoers.d/rog-nopasswd"
    assert_contains 'jane ALL=(ALL:ALL) ALL' "$ROOT/etc/sudoers.d/jane"
    assert_count 1 'jane ALL=(ALL:ALL) NOPASSWD: /usr/bin/systemctl start *, /usr/bin/systemctl stop *, /usr/bin/systemctl restart *, /usr/bin/systemctl status *, /usr/bin/journalctl, /usr/bin/pvesh get *, /usr/sbin/pct list, /usr/sbin/qm list' "$ROOT/etc/sudoers.d/jane-nopasswd"
    assert_contains "visudo -cf $ROOT/tmp/tob-lxc-setup.sudoers." "$FIXTURE/calls"
    assert_contains "chown root:root $ROOT/etc/sudoers.d/jane" "$FIXTURE/calls"
    assert_file_exists "$ROOT/home/rog/.terminfo/x/xterm-ghostty"
    assert_contains 'xterm-ghostty|ghostty|Ghostty terminal emulator,' "$ROOT/home/rog/.terminfo/x/xterm-ghostty"
    assert_count 4 'infocmp -x ghostty' "$FIXTURE/calls"
    assert_count 2 "tic -x -o $ROOT/tmp/tob-lxc-setup.terminfo-dir." "$FIXTURE/calls"
    assert_count 2 "install -m 0644 $ROOT/tmp/tob-lxc-setup.terminfo-dir." "$FIXTURE/calls"
    assert_file_exists "$ROOT/home/rog/.ssh/authorized_keys"
    assert_count 1 "$ROG_TEST_KEY" "$ROOT/home/rog/.ssh/authorized_keys"
    assert_count 1 "$JANE_TEST_KEY" "$ROOT/home/jane/.ssh/authorized_keys"
    assert_contains "chmod 0600 $ROOT/home/jane/.ssh/authorized_keys" "$FIXTURE/calls"
    assert_contains '# Existing Jane configuration' "$ROOT/home/jane/.ssh/authorized_keys"
    assert_not_contains 'rog@test' "$ROOT/home/jane/.ssh/authorized_keys"
    assert_not_contains 'jane@test' "$ROOT/home/rog/.ssh/authorized_keys"
    assert_count 2 'https://github.com/JaneSales.keys' "$FIXTURE/calls"
    assert_not_contains 'https://github.com/rogernolan.keys' "$FIXTURE/calls"
    assert_contains 'PubkeyAuthentication yes' "$ROOT/etc/ssh/sshd_config.d/99-tob-lxc-setup.conf"
    assert_contains 'PasswordAuthentication no' "$ROOT/etc/ssh/sshd_config.d/99-tob-lxc-setup.conf"
    assert_contains 'KbdInteractiveAuthentication no' "$ROOT/etc/ssh/sshd_config.d/99-tob-lxc-setup.conf"
    assert_contains 'ChallengeResponseAuthentication no' "$ROOT/etc/ssh/sshd_config.d/99-tob-lxc-setup.conf"
    assert_contains 'GSSAPIAuthentication no' "$ROOT/etc/ssh/sshd_config.d/99-tob-lxc-setup.conf"
    assert_contains 'PermitEmptyPasswords no' "$ROOT/etc/ssh/sshd_config.d/99-tob-lxc-setup.conf"
    assert_contains 'WARNING' "$FIXTURE/output"
    assert_contains 'password authentication' "$FIXTURE/output"
    assert_contains 'sshd -t' "$FIXTURE/calls"
    assert_file_exists "$ROOT/home/rog/AGENTS.md"
    assert_contains 'practical homelab sysadmin assistant' "$ROOT/home/rog/AGENTS.md"
    assert_file_exists "$ROOT/usr/share/terminfo/x/xterm-ghostty"
    assert_contains 'xterm-ghostty|ghostty|Ghostty' "$ROOT/usr/share/terminfo/x/xterm-ghostty"
    assert_count 2 "tic -x -o $ROOT/usr/share/terminfo" "$FIXTURE/calls"
    assert_contains 'apt-get update' "$FIXTURE/calls"
    assert_contains 'apt-get install -y --no-install-recommends ca-certificates curl git jq locales openssh-client' "$FIXTURE/calls"
    assert_contains 'ncurses-bin' "$FIXTURE/calls"
    assert_contains 'mosh' "$FIXTURE/calls"
    assert_not_contains 'apt-get install -y --no-install-recommends ca-certificates curl git jq locales nodejs' "$FIXTURE/calls"
    assert_contains 'locale-gen en_GB.UTF-8' "$FIXTURE/calls"
    assert_contains 'en_GB.UTF-8 UTF-8' "$ROOT/etc/locale.gen"
    assert_contains 'npm install --global @openai/codex' "$FIXTURE/calls"
    assert_contains 'npm install --global opencode-ai' "$FIXTURE/calls"
    assert_count 1 'usermod --append --groups sudo rog' "$FIXTURE/calls"
    assert_count 1 'usermod --append --groups sudo jane' "$FIXTURE/calls"
    assert_contains 'sudo:x:27:rog,jane' "$ROOT/etc/group"
    assert_contains 'ACTION REQUIRED: set a password for jane with: passwd jane' "$FIXTURE/output"
    assert_contains 'ACTION REQUIRED: set a password for rog with: passwd rog' "$FIXTURE/output"
    [[ "$(tail -n 1 "$FIXTURE/output")" == 'INFO: ACTION REQUIRED: set a password for rog with: passwd rog' ]] || fail 'password reminder was not the final line'
    rm -rf "$FIXTURE"
}

test_default_ssh_key_sources() {
    make_fixture
    KEYS='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA rog@test'
    run_setup
    assert_contains 'https://github.com/rogernolan.keys' "$FIXTURE/calls"
    assert_contains 'https://github.com/JaneSales.keys' "$FIXTURE/calls"
    assert_contains 'ACTION REQUIRED: set a password for rog with: passwd rog' "$FIXTURE/output"
    rm -rf "$FIXTURE"
}

test_uses_jane_local_key_file() {
    make_fixture
    key_file="$FIXTURE/jane.pub"
    jane_local_key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA jane@local'
    printf '%s\n' "$jane_local_key" > "$key_file"

    run_setup --jane-ssh-public-key-file "$key_file"
    assert_contains "$jane_local_key" "$ROOT/home/jane/.ssh/authorized_keys"
    assert_not_contains 'https://github.com/JaneSales.keys' "$FIXTURE/calls"
    assert_contains 'https://github.com/rogernolan.keys' "$FIXTURE/calls"
    rm -rf "$FIXTURE"
}

test_empty_jane_key_source_leaves_accounts_and_ssh_policy_untouched() {
    make_fixture
    if JANE_KEYS='' run_setup; then
        fail 'empty Jane key source was accepted'
    fi
    assert_contains 'no SSH public key was installed for jane' "$FIXTURE/output"
    assert_file_not_exists "$ROOT/home/rog"
    assert_file_not_exists "$ROOT/home/jane"
    assert_file_not_exists "$ROOT/etc/sudoers.d/jane"
    assert_file_not_exists "$ROOT/etc/ssh/sshd_config.d/99-tob-lxc-setup.conf"
    assert_not_contains 'sshd -t' "$FIXTURE/calls"
    rm -rf "$FIXTURE"
}

test_rejects_removed_no_ssh_key_option() {
    make_fixture
    if TEST_ROOT="$ROOT" TEST_BIN="$BIN" TEST_CALLS="$FIXTURE/calls" PATH="$BIN:$PATH" SETUP_ROOT="$ROOT" SETUP_TEST_MODE=1 SETUP_TEST_PATH="$BIN" "$SETUP_SCRIPT" --no-ssh-key >"$FIXTURE/output" 2>&1; then
        fail '--no-ssh-key was accepted'
    fi
    assert_contains 'unknown option: --no-ssh-key' "$FIXTURE/output"
    [[ ! -s "$FIXTURE/calls" ]] || fail 'commands ran before removed-option rejection'
    rm -rf "$FIXTURE"
}

test_empty_key_source_does_not_harden_ssh() {
    make_fixture
    key_file="$FIXTURE/empty.pub"
    : > "$key_file"
    if run_setup --ssh-public-key-file "$key_file"; then
        fail 'empty SSH key source was accepted'
    fi
    assert_contains 'no SSH public key was installed for rog' "$FIXTURE/output"
    assert_file_not_exists "$ROOT/etc/ssh/sshd_config.d/99-tob-lxc-setup.conf"
    assert_not_contains 'sshd -t' "$FIXTURE/calls"
    rm -rf "$FIXTURE"
}

test_installs_npm_separately_when_missing() {
    make_fixture
    rm -f "$BIN/npm"
    KEYS='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA rog@test'
    run_setup
    assert_contains 'apt-get install -y --no-install-recommends npm' "$FIXTURE/calls"
    rm -rf "$FIXTURE"
}

test_rog_terminfo_alias_rejects_symlinks() {
    make_fixture
    KEYS='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA rog@test'
    mkdir -p "$ROOT/home/rog/.terminfo/x"
    printf 'PRECIOUS\n' > "$FIXTURE/target"
    ln -s "$FIXTURE/target" "$ROOT/home/rog/.terminfo/x/xterm-ghostty"
    if run_setup; then
        fail 'setup accepted a symlinked rog terminfo entry'
    fi
    assert_contains 'refusing to overwrite symlinked' "$FIXTURE/output"
    assert_contains 'PRECIOUS' "$FIXTURE/target"
    rm -rf "$FIXTURE"
}

test_bootstrap_fetches_missing_payload() {
    make_fixture
    KEYS='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA rog@test'
    TEST_PAYLOAD_DIR="$FIXTURE/missing" run_setup
    assert_file_exists "$ROOT/home/rog/AGENTS.md"
    assert_file_exists "$ROOT/home/rog/.ssh/authorized_keys"
    assert_count 1 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA rog@test' "$ROOT/home/rog/.ssh/authorized_keys"
    assert_contains 'raw.githubusercontent.com/rogernolan/tob-lxc-setup/main/files/rog/AGENTS.md' "$FIXTURE/calls"
    assert_contains 'raw.githubusercontent.com/rogernolan/tob-lxc-setup/main/files/terminfo/ghostty.terminfo' "$FIXTURE/calls"
    assert_file_exists "$ROOT/usr/share/terminfo/x/xterm-ghostty"
    rm -rf "$FIXTURE"
}

test_help
test_rejects_unsupported_os
test_dry_run_is_non_mutating
test_setup_is_idempotent
test_default_ssh_key_sources
test_uses_jane_local_key_file
test_empty_jane_key_source_leaves_accounts_and_ssh_policy_untouched
test_rejects_removed_no_ssh_key_option
test_empty_key_source_does_not_harden_ssh
test_installs_npm_separately_when_missing
test_rog_terminfo_alias_rejects_symlinks
test_bootstrap_fetches_missing_payload
printf 'PASS: setup tests\n'
