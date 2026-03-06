# Changelog

All notable changes to the idle-shutdown project.

Format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [3.0.0] - 2026-02-21

### Added
- SFTP session check (new STEP 2)
  - Monitors existence of the `sftp-server` process
  - Records time and PID of first occurrence in `/tmp/shutdown_sftp_seen`
  - Session idle >= 10 minutes is ignored (shutdown allowed)
  - If PID changes (new session), timer resets
  - New configuration variable `SFTP_SEEN_FILE`

### Changed
- **BREAKING:** SSH/SFTP idle timeout changed from 30 minutes (1800s) to 10 minutes (600s)
- Script permissions changed from `chmod +x` to `chmod 750` (more secure)

### Removed
- **BREAKING:** Network activity check (STEP 3 in 2.0.0)
  - Removed variables `NETWORK_INTERFACE` and `NETWORK_THRESHOLD`
  - Reason: SCP transfers are implicitly covered by active disks (STEP 4)
  - Fewer dependencies, simpler configuration

## [2.0.0] - 2025-02-15

### Changed
- **BREAKING:** Completely rewritten SSH check logic
  - Original script blocked shutdown on ANY SSH connection
  - New script checks IDLE time of each session
  - Session idle > 30 minutes is ignored (shutdown allowed)
- **BREAKING:** Fixed HDD disk state detection
  - Original script checked the last byte (`$NF`)
  - New script checks the second-to-last byte (`$(NF-1)`)
  - Tested values: `00` = standby, `81` = active
- Cron interval changed from 10 to 15 minutes
  - Better spacing from the 10-minute disk standby timeout
  - Minimum time to shutdown: 45 minutes (3 × 15 min)

### Added
- Network activity check
  - Measures received bytes on interface `re0`
  - Threshold: 100 KB per 2 seconds (~50 KB/s)
  - Blocks shutdown during active downloads/uploads
- `parse_idle_to_seconds()` function for parsing idle time
  - Supports formats: `0.00s`, `5:23`, `1:23:45`, `2days`
- `log()` function for consistent log formatting
- `reset_counter()` function for cleaner code
- Detailed comments at each section
- README.md with complete documentation
- CHANGELOG.md (this file)

### Fixed
- SSH check no longer blocks shutdown for idle sessions
- Disk standby detection uses the correct byte
- Added error handling for `camcontrol` commands

## [1.0.0] - 2025-02-15 (original version)

### Features
- Critical process check (`pkg`, `freebsd-update`, `rsync`, `gitea`, `gmake`, `build`)
- SSH connection check (blocks on any ESTABLISHED connection)
- HDD disk check via `camcontrol cmd`
- Counter requiring 3 consecutive successful checks
- Automatic shutdown via `shutdown -p now`

### Known issues (fixed in 2.0.0)
- SSH check was too aggressive — blocked even idle sessions
- Disk state detection checked the wrong byte
- No network activity check
- No timestamped logging

---

## Planned changes

### [2.1.0] - planned
- [ ] NVMe disk support
- [ ] Configuration file separate from the script
- [ ] Notification before shutdown (wall message)
- [ ] Dry-run mode

### [3.0.0] - future ideas
- [ ] Systemd timer as an alternative to cron (for FreeBSD 14+)
- [ ] Web UI for status monitoring
- [ ] Home Assistant integration
- [ ] Wake-on-LAN scheduling support

---

## Versions and compatibility

| Version | FreeBSD | Status |
|---------|---------|--------|
| 3.0.0 | 13.x, 14.x | Current |
| 2.0.0 | 13.x, 14.x | Deprecated |
| 1.0.0 | 13.x, 14.x | Deprecated |

## Migration from 1.0.0 to 2.0.0

1. **Back up the original script:**
   ```sh
   sudo cp /usr/local/sbin/idle-shutdown.sh /usr/local/sbin/idle-shutdown.sh.v1.backup
   ```

2. **Replace with the new script:**
   ```sh
   sudo cp idle-shutdown.sh /usr/local/sbin/idle-shutdown.sh
   sudo chmod +x /usr/local/sbin/idle-shutdown.sh
   ```

3. **Update cron to 15 minutes:**
   ```sh
   sudo crontab -e
   # Change */10 to */15
   */15 * * * * /usr/local/sbin/idle-shutdown.sh >> /var/log/idle-shutdown.log 2>&1
   ```

4. **Review configuration:**
   - `DATA_DISKS` - list of your disks
   - `NETWORK_INTERFACE` - your network interface
   - `SAFE_PROCESSES` - processes that block shutdown

5. **Test:**
   ```sh
   sudo sh -x /usr/local/sbin/idle-shutdown.sh
   ```
