# LXC creation and configuration

Repository: `/Users/rog/Development/tob-lxc-setup`.

## New container

Rog creates LXCs manually by default. Prepare the Proxmox creation settings and a concise handoff rather than running `pct create`, cloning a guest or downloading/executing a community creation script. The repo has no LXC creation tool. If Rog explicitly delegates creation, establish the concrete parameters and use the installed Proxmox tools/documentation; the manual default is not a permanent prohibition.

Discover available VMIDs, templates, storage capacity and bridges. Establish hostname, Debian/Ubuntu template, CPU, RAM, disk, storage, bridge, DHCP/static addressing and intended service. Prefer an unprivileged guest unless its requirements justify something else; nesting, device passthrough and mounts depend on the service. Do not copy another guest's MAC, IP, secrets or storage bindings. Give Rog the selected settings, then verify the resulting VMID/configuration before bootstrap. Inspect storage and guest requirements before proposing features or mounts.

## Existing or newly created guest

Read `setup.sh`, `README.md` and `files/rog/AGENTS.md`. Inspect guest `/etc/os-release`, identity, networking, disk space, existing `rog` and `jane` accounts and keys, and SSH and systemd state. Keep Proxmox console or `pct exec` access available while setup changes SSH authentication.

Stage the reviewed checkout inside the guest, including `setup.sh` and `files/`. Transfer the same reviewed revision, preserving paths, instead of installing a second download. The script can fetch missing guidance/terminfo from `main`; include `files/rog/AGENTS.md` and `files/terminfo/ghostty.terminfo` to keep those payloads local. Public SSH keys still come from GitHub unless a local public-key file is selected.

Inside the guest, from the staged repository directory, preview and then apply the authorized bootstrap:

```sh
bash setup.sh --dry-run --github-user rogernolan
bash setup.sh --github-user rogernolan
```

These commands require root, including preview. When invoking from the Mac, wrap the remote invocation with `rtk proxy ssh`. Run the root command through authorized `sudo` or the Proxmox console. Use `--ssh-public-key-file PATH` for Rog's local public keys and `--jane-ssh-public-key-file PATH` for Jane's. Refer to `setup.sh --help` for the current options.

Setup upgrades packages, installs admin tools and Codex/OpenCode, configures SSH and sudo for `rog` and `jane`, installs Ghostty terminfo, and starts SSH and Avahi when systemd is active. It preserves an existing `/home/rog/AGENTS.md`. Set hostname, timezone, networking and firewall policy separately when requested. Run guest bootstrap inside the guest.

Set the local sudo passwords privately with `passwd rog` and `passwd jane`. CLI provider sign-in remains a separate manual step.

Verify a fresh SSH connection as `rog` before closing recovery access; inspect installed packages, sudo rules with `visudo`, SSH configuration with `sshd -t`, SSH/Avahi service state, and `infocmp xterm-ghostty` as `rog`. Report anything requiring manual sign-in. Configure the guest firewall separately using [firewall.md](firewall.md), and use [services.md](services.md) only when gateway publication is part of the request.
