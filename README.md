# KA9Q Radiod Manager

A standalone Bash menu for managing receiver groups in a running KA9Q Radio instance.

## Purpose

You can keep as many named receiver groups as your system supports in one radiod configuration. For example, you might run HFDL monitoring during the day and switch to WSPR overnight. Each group keeps its frequencies, demodulation settings and multicast destinations even while disabled.

To **“hot switch” groups**, toggle all the groups you need, then press **S** once. A single controlled restart applies the changes and minimizes interruption. All streams from that instance pause briefly during the restart.

## Installation

Use Linux with systemd, Bash 4 or later, awk, GNU coreutils, cmp and sudo. You need a running radiod service, read access to its process arguments and configuration, and sudo permissions to install the configuration and restart the service.

```sh
git clone https://github.com/wa2zkd/ka9q-radiod-manager.git
cd ka9q-radiod-manager
chmod +x radiod-manager.sh
./radiod-manager.sh
```

Run as a normal user. The manager requests elevated privileges when needed.

## Usage

If several instances are running, choose one by number. Check the service and configuration path before making changes.

```text
RADIOD GROUP MANAGER
Service: radiod@rx888-web.service
Config: /etc/radio/radiod@rx888-web.conf
 1. HFDL                 DISABLED
 2. MONITOR              ENABLED
A - Enable all groups     D - Disable all groups
S - Save and restart      R - Restart without saving
V - View service status   Q - Quit without saving
```

Enter a group number to toggle it. In this example, enter 1, then 2, then S to switch from MONITOR to HFDL. **S applies changes immediately.** R restarts using the on-disk configuration and leaves pending edits in the menu. Q discards pending edits.

## Service and group discovery

The manager lists running `radiod.service` and `radiod@…service` units. It reads the main process command line to find one absolute path matching `/etc/radio/*.conf` directly in that directory. Use a regular file with unique section names. Symbolic links are unsupported.

The manager skips `[global]` and sections with an uncommented `device =` setting. It treats every other named section as a receiver group. **Check the list before using A or D**, especially if your hardware section lacks a device setting.

Only the selected groups’ `disable` settings are edited. A missing setting or `disable = no` means enabled. Use `disable = yes` to disable a group. See the [example configuration](examples/radiod-example.conf) for a sample layout. It is an illustration, not a complete hardware configuration.

## Backups and recovery

Edits stay in a private working copy. On save, the manager checks for external changes, makes a timestamped backup alongside the original, then replaces the configuration and restarts the selected service. Avoid simultaneous edits. Keep enough disk space for backups.

If the restart fails or the service is inactive after two seconds, the manager displays recent logs and attempts to restore the backup and restart again. If recovery fails, check the reported backup path and service logs before retrying. A successful service check alone cannot verify receiver audio.

## Operational considerations

Plan around reception windows for **wsprdaemon**, **SigMonD (AI6VN)**, FT8 decoders, ka9q-web, Receive Console, HFDL Observatory and other multicast consumers. Any of them may miss data during the restart. A disabled group stays offline until you enable it again and save.

## Validation

Bash syntax and simulated service tests passed, including multi-instance selection, group edits, cancellation, backups and rollback. Live systemd restarts, sudo permissions, SDR hardware and downstream stream recovery remain untested. Try a noncritical instance first.

## License

[MIT License](LICENSE) · Copyright (c) 2026 Jim Lill (WA2ZKD)
