# TP-Link Easy Smart Switch Backup Tool

This script is used to automate configuration backups for TP-Link Easy Smart switches (TL-SG105E, TL-SG108E, TL-SG116E, and similar) that only provide a web interface (no SSH/Telnet).

## Overview
TP-Link Easy Smart switches only offer a web interface, making automated backups difficult. 
This script logs in to the web interface and downloads configuration files automatically, allowing you to schedule regular backups.

## Features
- Back up configuration from multiple switches
- Handles web login and session automatically
- Stores backups with timestamped filenames
- Optionally generates metadata files for each backup (.info files)
- Designed for automation (cron, systemd, etc.)

## Requirements
- curl
- md5sum or md5

This script has been tested on Linux and macOS.

## Setup
1. Clone or download this repository.
2. Copy `switches.conf.example` to `switches.conf` and edit the file with your switch details:

    ```
    192.168.0.1:admin:admin:Main Office Switch
    192.168.0.2:admin:password123:Server Room Switch
    ```

   Format: `IP_ADDRESS:USERNAME:PASSWORD:DESCRIPTION`

3. Make the script executable:

    ```sh
    chmod +x tplink-backup.sh
    ```

## Usage

### Basic backup (all switches in config file)

```sh
./tplink-backup.sh
```

### Use a specific config file

```sh
./tplink-backup.sh -c /path/to/switches.conf
```

### Set a custom backup directory

```sh
./tplink-backup.sh -d /path/to/backups
```

### Set a connection timeout (in seconds)

```sh
./tplink-backup.sh -t 10
```

### Suppress non-error output (quiet mode)

```sh
./tplink-backup.sh -q
```

### Enable verbose/debug output

```sh
./tplink-backup.sh -v
```

### Skip creation of .info metadata files

```sh
./tplink-backup.sh -n
```

### Show help

```sh
./tplink-backup.sh --help
```

## Automation

You can automate backups using cron. Example (daily at 2:00 AM):

```
0 2 * * * /path/to/tplink-backup.sh -q
```

## Environment Variables

You can also set options via environment variables:

- `BACKUP_DIR` - Backup output directory
- `CONFIG_FILE` - Path to configuration file
- `TIMEOUT` - Connection timeout in seconds
- `VERBOSE` - Set to `true` for debug output
- `QUIET` - Set to `true` for quiet mode
- `NO_INFO` - Set to `true` to skip .info files

Example:

```sh
export BACKUP_DIR=/mnt/backups/switches
export TIMEOUT=15
./tplink-backup.sh
```

## Notes
- The script is designed for TP-Link Easy Smart switches. It will not work with Omada, JetStream, or other TP-Link models with different web interfaces.
- The script does not change any configuration on the switch.
- Backups are saved as `.cfg` files. Metadata is saved as `.info` files unless disabled.

## Troubleshooting
- If you see authentication errors, double-check your username and password in `switches.conf`.
- If backups are not created, check network connectivity and that the switch's web interface is reachable.
- For debug output, use the `-v` flag.

## License
MIT
