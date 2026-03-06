# FreeBSD Idle Shutdown Script

Automatic shutdown script for FreeBSD servers that powers off the machine only when all idle conditions are met.

## Problem

You want the server to shut down automatically when not in use, but:
- It must not shut down during an active SSH session
- It must not shut down while important processes are running (updates, backups, etc.)
- It must not shut down while HDDs are active (someone is reading/writing data)
- It must not shut down prematurely (a single check is not enough)

## Solution

The script checks **5 conditions** and shuts down only if **all are met 3 times in a row**:

| # | Condition | Description |
|---|-----------|-------------|
| 1 | Critical processes | None of the defined processes may be running |
| 2 | SFTP activity | No SFTP session younger than 10 minutes |
| 3 | SSH activity | All SSH sessions must be idle > 10 minutes |
| 4 | HDD disks | All must be in standby mode |
| 5 | Counter | Conditions 1–4 must be met 3 times in a row |

## Timing

```
Disks spin down after:          10 minutes of inactivity
Script runs every:              15 minutes (cron)
SSH/SFTP idle timeout:          10 minutes
Required consecutive checks:    3 times in a row
─────────────────────────────────────────────────────
Minimum time to shutdown:       45 minutes
```

## Requirements

- FreeBSD (tested on 13.x/14.x)
- Root access
- HDD disks with ATA standby support (SATA disks)
- Configured disk spin-down

## Installation

### 1. Copy the script

```sh
sudo cp idle-shutdown.sh /usr/local/sbin/idle-shutdown.sh
sudo chmod 750 /usr/local/sbin/idle-shutdown.sh
```

### 2. Edit configuration

Open the script and edit the `CONFIGURATION` section:

```sh
sudo nano /usr/local/sbin/idle-shutdown.sh
```

```sh
# Your HDD disks (find them with: camcontrol devlist)
DATA_DISKS="ada0 ada1 ada3"

# SSH/SFTP idle timeout in seconds (600 = 10 minutes)
IDLE_TIMEOUT=600

# Number of checks required before shutdown (3 = 45 min with 15-min cron)
REQUIRED_CONSECUTIVE=3

# Processes that always block shutdown
SAFE_PROCESSES="pkg freebsd-update rsync gitea gmake build poudriere syncthing git"
```

### 3. Configure disk spin-down

Disks must be configured for automatic spin-down:

```sh
# One-time (lost after reboot)
camcontrol standby ada0 -t 600
camcontrol standby ada1 -t 600
camcontrol standby ada3 -t 600

# Or add to /etc/rc.local for persistent configuration
```

**Note:** The `-t` parameter unit depends on the disk. To verify:
```sh
# Manually spin down a disk
camcontrol standby ada0

# Check if it is in standby
camcontrol cmd ada0 -a "E5 00 00 00 00 00 00 00 00 00 00 00" -r -
# Standby: 50 00 00 00 00 40 00 00 00 00 00
# Active:  50 00 82 00 00 40 00 00 00 81 00
```

### 4. Set up cron

```sh
sudo crontab -e
```

Add the line:

```cron
*/15 * * * * /usr/local/sbin/idle-shutdown.sh >> /var/log/idle-shutdown.log 2>&1
```

### 5. Create log file

```sh
sudo touch /var/log/idle-shutdown.log
```

## Testing

### Manual run with debug output

```sh
sudo sh -x /usr/local/sbin/idle-shutdown.sh
```

### Watch the log

```sh
tail -f /var/log/idle-shutdown.log
```

### Sample log output

```
2026-02-21 10:00:01: === STARTING CHECK ===
2026-02-21 10:00:01: OK: No critical processes
2026-02-21 10:00:01: OK: No active SFTP sessions
2026-02-21 10:00:01: OK: No active SSH sessions
2026-02-21 10:00:01: OK: Disk ada0 is in STANDBY
2026-02-21 10:00:01: OK: Disk ada1 is in STANDBY
2026-02-21 10:00:01: OK: Disk ada3 is in STANDBY
2026-02-21 10:00:01: OK: All disks in standby
2026-02-21 10:00:01: COUNTER: 1 / 3
2026-02-21 10:00:01: Waiting for more checks (remaining: 2)
2026-02-21 10:00:01: === CHECK COMPLETE ===
```

### Sample blocked output

```
2026-02-21 10:15:01: === STARTING CHECK ===
2026-02-21 10:15:01: OK: No critical processes
2026-02-21 10:15:01: BLOCKED: Active SFTP session (idle: 45s < 600s)
```

```
2026-02-21 10:15:01: === STARTING CHECK ===
2026-02-21 10:15:01: OK: No critical processes
2026-02-21 10:15:01: OK: No active SFTP sessions
2026-02-21 10:15:01: BLOCKED: User 'arch' on pts/0 is active (idle: 5:23 = 323s)
```

## How each check works

### 1. Critical processes

```sh
SAFE_PROCESSES="pkg freebsd-update rsync gitea gmake build poudriere syncthing git"
```

The script uses `pgrep -x` to check if any of the processes are running. The `-x` flag means exact name match (not substring).

**When to add a process:**
- Long-running operations that must not be interrupted
- Processes working with data on disks
- Network services that may have active clients

### 2. SFTP sessions

The script monitors the existence of the `sftp-server` process. Since SFTP does not create an interactive session visible via `w`, the process time and PID are tracked:

- First occurrence → time and PID are saved to `/tmp/shutdown_sftp_seen`
- Same PID, idle < 10 min → blocks shutdown
- Same PID, idle >= 10 min → ignored
- New PID (new session) → timer resets
- Process not running → record is deleted

**SCP transfers** are not tracked directly — during an active copy, disks are active (STEP 4), which blocks shutdown on its own.

### 3. SSH sessions

The script parses the output of the `w` command:

```
USER  TTY   FROM          LOGIN@  IDLE  WHAT
arch  pts/0 192.168.1.10  10:00   5:23  -bash
```

The IDLE column contains inactivity time in the following formats:
- `0.00s` - active right now
- `5:23` - 5 minutes 23 seconds
- `1:23:45` - 1 hour 23 minutes
- `2days` - 2 days

If IDLE < 10 minutes, the session is considered active.

### 4. HDD disks

```sh
DATA_DISKS="ada0 ada1 ada3"
```

Uses the ATA CHECK POWER MODE command (E5h):

```sh
camcontrol cmd ada0 -a "E5 00 00 00 00 00 00 00 00 00 00 00" -r -
```

Output:
- `50 00 00 00 00 40 00 00 00 00 00` - disk is in **STANDBY**
- `50 00 82 00 00 40 00 00 00 81 00` - disk is **ACTIVE**

The second-to-last byte (position 10) is checked:
- `00` = standby
- anything else = active

**Important:** This command does NOT wake the disk — it only queries its state.

### 5. Counter

The file `/tmp/shutdown_counter` holds the count of consecutive successful checks.

- If any condition fails → counter resets
- If all conditions pass → counter +1
- If counter reaches 3 → shutdown

## Troubleshooting

### Script never shuts down

1. **Check the log:**
   ```sh
   tail -50 /var/log/idle-shutdown.log
   ```

2. **Common causes:**
   - SFTP session is active (idle < 10 min)
   - SSH session is active (idle < 10 min)
   - Disks are not in standby
   - A process from SAFE_PROCESSES is running

3. **Debug:**
   ```sh
   # Which processes are running?
   for proc in pkg freebsd-update rsync gitea gmake build; do
       pgrep -x "$proc" && echo "$proc is running!"
   done

   # Disk state?
   for disk in ada0 ada1 ada3; do
       echo -n "$disk: "
       camcontrol cmd $disk -a "E5 00 00 00 00 00 00 00 00 00 00 00" -r -
   done

   # Who is logged in?
   w
   ```

### Script shuts down too early

1. **Increase REQUIRED_CONSECUTIVE:**
   ```sh
   REQUIRED_CONSECUTIVE=5  # 75 minutes with 15-min cron
   ```

2. **Increase IDLE_TIMEOUT:**
   ```sh
   IDLE_TIMEOUT=1800  # 30 minutes
   ```

### Error checking disks

```
ERROR: Disk ada0 - check failed: ...
```

Verify the disk exists:
```sh
camcontrol devlist
```

### Cron not running the script

1. **Check crontab:**
   ```sh
   sudo crontab -l
   ```

2. **Check root mail:**
   ```sh
   mail
   ```

3. **Check /var/log/cron:**
   ```sh
   grep idle-shutdown /var/log/cron
   ```

## Recommended values

| Scenario | Cron | IDLE_TIMEOUT | REQUIRED_CONSECUTIVE | Time to off |
|----------|------|--------------|---------------------|-------------|
| Aggressive | 10 min | 10 min | 2 | 20 min |
| Standard | 15 min | 10 min | 3 | 45 min |
| Conservative | 15 min | 30 min | 4 | 60 min |
| Very cautious | 30 min | 30 min | 3 | 90 min |

## Security notes

- Script runs as root (required for shutdown)
- Log file may contain usernames
- Counter is in /tmp — cleared on reboot
- Script does not wake sleeping disks

## License

MIT License

Copyright (c) 2026 krse

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Author

krse
