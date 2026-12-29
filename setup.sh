#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'
PATH='/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
if [[ ${SETUP_TEST_MODE:-0} == 1 && -n ${SETUP_TEST_PATH:-} ]]; then
    PATH="$SETUP_TEST_PATH:$PATH"
fi
export PATH

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT=${SETUP_ROOT:-/}
PAYLOAD_DIR=${SETUP_PAYLOAD_DIR:-"$SCRIPT_DIR/files"}
GITHUB_USER=rogernolan
SSH_PUBLIC_KEY_FILE=
JANE_SSH_PUBLIC_KEY_FILE=
DRY_RUN=0
SUDOERS_TMP=
NOPASSWD_TMP=
GUIDANCE_TMP=
TERMINFO_TMP=
SSH_KEYS_DIR=
PAYLOAD_URL=${SETUP_PAYLOAD_URL:-https://raw.githubusercontent.com/rogernolan/tob-lxc-setup/main/files/rog/AGENTS.md}
TERMINFO_URL=${SETUP_TERMINFO_URL:-https://raw.githubusercontent.com/rogernolan/tob-lxc-setup/main/files/terminfo/ghostty.terminfo}

usage() {
    cat <<'EOF'
Usage: setup.sh [options]

Configure a Debian or Ubuntu LXC for Rog's homelab.

Options:
  --github-user USER               Fetch rog's keys from GitHub (default: rogernolan)
  --ssh-public-key-file FILE      Use a local public-key file for rog
  --jane-ssh-public-key-file FILE  Use a local file for jane (default: JaneSales on GitHub)
  --dry-run                       Show planned changes without mutating the host
  --help                          Show this help
EOF
}

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

log() {
    printf 'INFO: %s\n' "$*"
}

root_path() {
    printf '%s%s' "$ROOT" "$1"
}

run() {
    if ((DRY_RUN)); then
        printf '+ %q' "$1"
        shift
        printf ' %q' "$@"
        printf '\n'
        return 0
    fi
    "$@"
}

run_env() {
    if ((DRY_RUN)); then
        printf '+ env'
        printf ' %q' "$@"
        printf '\n'
        return 0
    fi
    env "$@"
}

cleanup() {
    if [[ -n "$SUDOERS_TMP" && -e "$SUDOERS_TMP" ]]; then
        rm -f -- "$SUDOERS_TMP"
    fi
    if [[ -n "$NOPASSWD_TMP" && -e "$NOPASSWD_TMP" ]]; then
        rm -f -- "$NOPASSWD_TMP"
    fi
    if [[ -n "$GUIDANCE_TMP" && -e "$GUIDANCE_TMP" ]]; then
        rm -f -- "$GUIDANCE_TMP"
    fi
    if [[ -n "$TERMINFO_TMP" && -e "$TERMINFO_TMP" ]]; then
        rm -f -- "$TERMINFO_TMP"
    fi
    if [[ -n "$SSH_KEYS_DIR" && -d "$SSH_KEYS_DIR" ]]; then
        rm -f -- "$SSH_KEYS_DIR/rog" "$SSH_KEYS_DIR/jane"
        rmdir -- "$SSH_KEYS_DIR"
    fi
}
trap cleanup EXIT

parse_args() {
    while (($#)); do
        case "$1" in
            --github-user)
                (($# >= 2)) || die "--github-user requires a value"
                GITHUB_USER=$2
                shift 2
                ;;
            --ssh-public-key-file)
                (($# >= 2)) || die "--ssh-public-key-file requires a path"
                SSH_PUBLIC_KEY_FILE=$2
                shift 2
                ;;
            --jane-ssh-public-key-file)
                (($# >= 2)) || die "--jane-ssh-public-key-file requires a path"
                JANE_SSH_PUBLIC_KEY_FILE=$2
                shift 2
                ;;
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            *)
                die "unknown option: $1"
                ;;
        esac
    done
}

validate_environment() {
    if ((EUID != 0)) && [[ ${SETUP_TEST_MODE:-0} != 1 ]]; then
        die 'run this setup from a root shell'
    fi

    local os_release id key_file
    os_release=$(root_path /etc/os-release)
    [[ -r "$os_release" ]] || die "missing $os_release"
    id=
    while IFS='=' read -r key value; do
        if [[ "$key" == ID ]]; then
            id=${value//\"/}
            break
        fi
    done < "$os_release"
    case "$id" in
        debian|ubuntu) ;;
        *) die "unsupported operating system: ${id:-unknown}; only Debian and Ubuntu are supported" ;;
    esac

    [[ "$GITHUB_USER" =~ ^[A-Za-z0-9-]+$ ]] || die 'GitHub username contains unsupported characters'
    for key_file in "$SSH_PUBLIC_KEY_FILE" "$JANE_SSH_PUBLIC_KEY_FILE"; do
        if [[ -n "$key_file" && ! -r "$key_file" ]]; then
            die "SSH public-key file is not readable: $key_file"
        fi
    done
}

install_packages() {
    local packages=(
        ca-certificates
        curl
        git
        jq
        locales
        openssh-client
        openssh-server
        mosh
        ripgrep
        sudo
        tmux
        ncurses-bin
        avahi-daemon
    )
    log 'updating package metadata'
    run_env DEBIAN_FRONTEND=noninteractive apt-get update
    log 'upgrading installed packages'
    run_env DEBIAN_FRONTEND=noninteractive apt-get -y upgrade
    log 'installing required packages'
    run_env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"
    if ! command -v npm >/dev/null 2>&1; then
        log 'installing npm'
        run_env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends npm
    fi
}

install_ghostty_terminfo() {
    local source destination
    source="$PAYLOAD_DIR/terminfo/ghostty.terminfo"
    destination=$(root_path /usr/share/terminfo)
    if [[ ! -r "$source" ]]; then
        ((DRY_RUN)) && {
            log "would fetch and install Ghostty terminfo from $TERMINFO_URL"
            return
        }
        log "fetching Ghostty terminfo from $TERMINFO_URL"
        TERMINFO_TMP=$(mktemp "$(root_path /tmp)/tob-lxc-setup.terminfo.XXXXXX")
        curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 "$TERMINFO_URL" > "$TERMINFO_TMP"
        source=$TERMINFO_TMP
    fi
    grep -q '^xterm-ghostty|ghostty|Ghostty,' "$source" || die 'Ghostty terminfo payload failed validation'
    if ((!DRY_RUN)); then
        command -v tic >/dev/null 2>&1 || die 'tic is unavailable after installing ncurses-bin'
    fi
    log 'installing Ghostty terminfo system-wide'
    run mkdir -p "$destination"
    run tic -x -o "$destination" "$source"
}

configure_locale() {
    local locale_file temp_file
    locale_file=$(root_path /etc/locale.gen)
    [[ -f "$locale_file" ]] || {
        log 'locale.gen is unavailable; skipping locale generation'
        return
    }
    if ((DRY_RUN)); then
        log 'would enable and generate en_GB.UTF-8'
        return
    fi
    if grep -qE '^en_GB\.UTF-8[[:space:]]+UTF-8$' "$locale_file"; then
        :
    elif grep -qE '^#[[:space:]]*en_GB\.UTF-8[[:space:]]+UTF-8$' "$locale_file"; then
        temp_file=$(mktemp "${locale_file}.XXXXXX")
        awk '{ if ($0 ~ /^#[[:space:]]*en_GB\.UTF-8[[:space:]]+UTF-8$/) sub(/^#[[:space:]]*/, ""); print }' "$locale_file" > "$temp_file"
        mv -- "$temp_file" "$locale_file"
    else
        printf 'en_GB.UTF-8 UTF-8\n' >> "$locale_file"
    fi
    locale-gen en_GB.UTF-8
}

install_codex() {
    if command -v codex >/dev/null 2>&1; then
        log 'Codex CLI already installed'
        return
    fi
    log 'installing Codex CLI from npm'
    run npm install --global @openai/codex
    ((DRY_RUN)) && return
    command -v codex >/dev/null 2>&1 || die 'Codex installation completed without a usable codex command'
    codex --version >/dev/null || die 'Codex command failed its version check'
}

install_opencode() {
    if command -v opencode >/dev/null 2>&1; then
        log 'OpenCode CLI already installed'
        return
    fi
    log 'installing OpenCode CLI from npm'
    run npm install --global opencode-ai
    ((DRY_RUN)) && return
    command -v opencode >/dev/null 2>&1 || die 'OpenCode installation completed without a usable opencode command'
    opencode --version >/dev/null || die 'OpenCode command failed its version check'
}

user_exists() {
    grep -q "^$1:" "$(root_path /etc/passwd)"
}

group_exists() {
    grep -q "^$1:" "$(root_path /etc/group)"
}

user_in_group() {
    awk -F: -v user="$1" '$1 == "sudo" && index("," $4 ",", "," user ",") { found = 1 }
        END { exit !found }' "$(root_path /etc/group)"
}

configure_user() {
    local user=$1
    if user_exists "$user"; then
        log "user $user already exists"
    else
        log "creating user $user"
        run useradd --create-home --user-group --shell /bin/bash "$user"
    fi

    if ! user_in_group "$user"; then
        log "adding $user to sudo group"
        run usermod --append --groups sudo "$user"
    fi
}

configure_sudo() {
    local user=$1 sudoers_dir sudoers_file
    sudoers_dir=$(root_path /etc/sudoers.d)
    sudoers_file="$sudoers_dir/$user"
    run mkdir -p "$sudoers_dir"
    if ((DRY_RUN)); then
        log "would install $sudoers_file"
        return
    fi
    SUDOERS_TMP=$(mktemp "$(root_path /tmp)/tob-lxc-setup.sudoers.XXXXXX")
    printf '%s ALL=(ALL:ALL) ALL\n' "$user" > "$SUDOERS_TMP"
    visudo -cf "$SUDOERS_TMP" >/dev/null || die 'generated sudoers policy failed visudo validation'
    install -m 0440 "$SUDOERS_TMP" "$sudoers_file"
    chown root:root "$sudoers_file"
    rm -f -- "$SUDOERS_TMP"
    SUDOERS_TMP=
}

install_sudo_nopasswd() {
    local user=$1 sudoers_dir sudoers_file
    sudoers_dir=$(root_path /etc/sudoers.d)
    sudoers_file="$sudoers_dir/$user-nopasswd"
    run mkdir -p "$sudoers_dir"
    if ((DRY_RUN)); then
        log "would install $sudoers_file"
        return
    fi
    NOPASSWD_TMP=$(mktemp "$(root_path /tmp)/tob-lxc-setup.nopasswd.XXXXXX")
    printf '%s ALL=(ALL:ALL) NOPASSWD: /usr/bin/systemctl start *, /usr/bin/systemctl stop *, /usr/bin/systemctl restart *, /usr/bin/systemctl status *, /usr/bin/journalctl, /usr/bin/pvesh get *, /usr/sbin/pct list, /usr/sbin/qm list\n' \
        "$user" > "$NOPASSWD_TMP"
    visudo -cf "$NOPASSWD_TMP" >/dev/null || die 'generated passwordless sudoers policy failed visudo validation'
    install -m 0440 "$NOPASSWD_TMP" "$sudoers_file"
    chown root:root "$sudoers_file"
    rm -f -- "$NOPASSWD_TMP"
    NOPASSWD_TMP=
}

install_rog_terminfo_alias() {
    local terminfo_dir entry tmp stage
    terminfo_dir=$(root_path /home/rog/.terminfo)
    entry="$terminfo_dir/x/xterm-ghostty"
    if ((DRY_RUN)); then
        log 'would install rog-local xterm-ghostty terminfo alias'
        return
    fi
    command -v tic >/dev/null 2>&1 || die 'tic is unavailable for the rog terminfo alias'
    command -v infocmp >/dev/null 2>&1 || die 'infocmp is unavailable for the rog terminfo alias'
    infocmp -x ghostty >/dev/null 2>&1 || die "the 'ghostty' terminfo entry is missing; install ncurses-term"
    [[ ! -L $terminfo_dir ]] || die "refusing to install into symlinked path: $terminfo_dir"
    if [[ -e $terminfo_dir/x || -L $terminfo_dir/x ]]; then
        [[ -d $terminfo_dir/x && ! -L $terminfo_dir/x ]] || die "refusing to install into symlinked path: $terminfo_dir/x"
    fi
    [[ ! -L $entry ]] || die "refusing to overwrite symlinked rog terminfo entry: $entry"
    tmp=$(mktemp "$(root_path /tmp)/tob-lxc-setup.terminfo.XXXXXX")
    stage=$(mktemp -d "$(root_path /tmp)/tob-lxc-setup.terminfo-dir.XXXXXX")
    trap 'rm -rf -- "$tmp" "$stage"; cleanup' RETURN
    infocmp -x ghostty | sed '2c\xterm-ghostty|ghostty|Ghostty terminal emulator,' > "$tmp"
    run tic -x -o "$stage" "$tmp"
    run mkdir -p "$terminfo_dir/x"
    run install -m 0644 "$stage/x/xterm-ghostty" "$entry"
    run chown -R rog:rog "$terminfo_dir"
    rm -rf -- "$tmp" "$stage"
    trap - RETURN
}

valid_key_line() {
    local key_type key_data rest
    IFS=' ' read -r key_type key_data rest <<< "$1"
    [[ "$key_type" == ssh-ed25519 || "$key_type" == ssh-rsa || "$key_type" == ecdsa-sha2-* ]] || return 1
    [[ -n "$key_data" ]] || return 1
    printf '%s' "$key_data" | base64 --decode >/dev/null 2>&1
}

stage_ssh_keys() {
    local user=$1 github_user=$2 key_file=$3 url line has_key=0
    if [[ -n "$key_file" ]]; then
        cp -- "$key_file" "$SSH_KEYS_DIR/$user"
    else
        url="https://github.com/${github_user}.keys"
        log "fetching SSH public keys for $user from $url"
        curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 "$url" > "$SSH_KEYS_DIR/$user" ||
            die "failed to fetch SSH public keys for $user"
    fi

    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" ]] && continue
        valid_key_line "$line" || die "SSH key source for $user contains an invalid or unsupported public-key line"
        has_key=1
    done < "$SSH_KEYS_DIR/$user"
    ((has_key)) || die "no SSH public key was installed for $user"
}

install_ssh_keys() {
    local user=$1 user_home ssh_dir authorized_keys line key_type key_data
    if ((DRY_RUN)); then
        log "would install SSH keys for $user"
        return
    fi

    user_home=$(root_path "/home/$user")
    ssh_dir="$user_home/.ssh"
    authorized_keys="$ssh_dir/authorized_keys"
    [[ -d "$user_home" && ! -L "$user_home" && ! -L "$ssh_dir" && ! -L "$authorized_keys" ]] ||
        die "unsafe home or SSH path for $user"
    [[ ! -e "$authorized_keys" || -f "$authorized_keys" ]] ||
        die "authorized_keys is not a regular file for $user"
    mkdir -p "$ssh_dir"
    chmod 0700 "$ssh_dir"
    touch "$authorized_keys"
    chmod 0600 "$authorized_keys"
    chown "$user:$user" "$ssh_dir" "$authorized_keys"

    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" ]] && continue
        IFS=' ' read -r key_type key_data _ <<< "$line"
        if ! awk -F'[[:space:]]+' -v type="$key_type" -v data="$key_data" '$1 == type && $2 == data { found = 1 } END { exit !found }' "$authorized_keys" 2>/dev/null; then
            printf '%s\n' "$line" >> "$authorized_keys"
        fi
    done < "$SSH_KEYS_DIR/$user"
}

configure_ssh_authentication() {
    local ssh_config_dir ssh_config_file ssh_config_tmp
    ssh_config_dir=$(root_path /etc/ssh/sshd_config.d)
    ssh_config_file="$ssh_config_dir/99-tob-lxc-setup.conf"
    if ((DRY_RUN)); then
        log 'would warn and harden SSH authentication after installing a public key'
        return
    fi

    log 'WARNING: disabling password authentication and unused SSH authentication methods; public-key authentication is required'
    run mkdir -p "$ssh_config_dir"
    ssh_config_tmp=$(mktemp "$(root_path /tmp)/tob-lxc-setup.sshd.XXXXXX")
    trap 'rm -f -- "$ssh_config_tmp"; cleanup' RETURN
    cat > "$ssh_config_tmp" <<'EOF'
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
ChallengeResponseAuthentication no
GSSAPIAuthentication no
PermitEmptyPasswords no
EOF
    sshd -t -f "$ssh_config_tmp" || die 'generated SSH authentication policy failed sshd validation'
    install -m 0644 "$ssh_config_tmp" "$ssh_config_file"
    rm -f -- "$ssh_config_tmp"
    trap - RETURN
}

install_user_guidance() {
    local source destination
    source="$PAYLOAD_DIR/rog/AGENTS.md"
    destination=$(root_path /home/rog/AGENTS.md)
    if [[ ! -r "$source" ]]; then
        ((DRY_RUN)) && {
            log "would fetch user guidance payload from $PAYLOAD_URL"
            return
        }
        log "fetching user guidance payload from $PAYLOAD_URL"
        GUIDANCE_TMP=$(mktemp "$(root_path /tmp)/tob-lxc-setup.guidance.XXXXXX")
        curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 "$PAYLOAD_URL" > "$GUIDANCE_TMP"
        grep -q '^# AGENTS.md$' "$GUIDANCE_TMP" || die 'downloaded user guidance payload failed validation'
        source=$GUIDANCE_TMP
    fi
    if [[ -e "$destination" ]]; then
        log "preserving existing $destination"
        return
    fi
    run cp -- "$source" "$destination"
    run chmod 0644 "$destination"
    run chown rog:rog "$destination"
}

manage_services() {
    local service
    if ((DRY_RUN)); then
        log 'would enable and start ssh and avahi-daemon when systemd services are available'
        return
    fi
    [[ -d "$(root_path /run/systemd/system)" ]] || {
        log 'systemd is not active; skipping service activation'
        return
    }
    command -v systemctl >/dev/null 2>&1 || {
        log 'systemctl is unavailable; skipping service activation'
        return
    }
    if systemctl list-unit-files ssh.service >/dev/null 2>&1; then
        run systemctl enable --now ssh
    elif systemctl list-unit-files sshd.service >/dev/null 2>&1; then
        run systemctl enable --now sshd
    fi
    service=avahi-daemon
    if systemctl list-unit-files "${service}.service" >/dev/null 2>&1; then
        run systemctl enable --now "$service"
    fi
}

main() {
    local user
    parse_args "$@"
    validate_environment
    install_packages
    if ((!DRY_RUN)); then
        SSH_KEYS_DIR=$(mktemp -d "$(root_path /tmp)/tob-lxc-setup.keys.XXXXXX")
        stage_ssh_keys rog "$GITHUB_USER" "$SSH_PUBLIC_KEY_FILE"
        stage_ssh_keys jane JaneSales "$JANE_SSH_PUBLIC_KEY_FILE"
    fi
    install_ghostty_terminfo
    configure_locale
    install_codex
    install_opencode
    if ! group_exists sudo; then
        log 'creating sudo group'
        run groupadd sudo
    fi
    for user in rog jane; do
        configure_user "$user"
        install_ssh_keys "$user"
        configure_sudo "$user"
        install_sudo_nopasswd "$user"
    done
    install_rog_terminfo_alias
    configure_ssh_authentication
    install_user_guidance
    manage_services
    log 'LXC setup complete'
    log 'ACTION REQUIRED: set a password for jane with: passwd jane'
    log 'ACTION REQUIRED: set a password for rog with: passwd rog'
}

main "$@"
