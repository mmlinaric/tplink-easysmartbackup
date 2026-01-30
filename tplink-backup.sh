#!/bin/bash
#
# tplink-backup.sh - TP-Link Easy Smart Switch Backup Tool
#
# Backup configuration from TP-Link Easy Smart switches via web interface.
# These switches (TL-SG105E, TL-SG108E, TL-SG116E, etc.) don't support
# SSH/Telnet, so this script automates the web-based backup process.
#
# Copyright (c) 2026 - MIT License
# https://github.com/mmlinaric/tplink-easysmartbackup
#

set -euo pipefail

readonly VERSION="1.0.0"
readonly SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Default configuration
BACKUP_DIR="${BACKUP_DIR:-${SCRIPT_DIR}/backups}"
CONFIG_FILE="${CONFIG_FILE:-${SCRIPT_DIR}/switches.conf}"
TIMEOUT="${TIMEOUT:-30}"
VERBOSE="${VERBOSE:-false}"
QUIET="${QUIET:-false}"
NO_INFO="${NO_INFO:-false}"

# Colors (disabled if not a terminal)
if [[ -t 1 ]]; then
    readonly RED=$'\033[0;31m'
    readonly GREEN=$'\033[0;32m'
    readonly YELLOW=$'\033[1;33m'
    readonly BLUE=$'\033[0;34m'
    readonly BOLD=$'\033[1m'
    readonly NC=$'\033[0m'
else
    readonly RED='' GREEN='' YELLOW='' BLUE='' BOLD='' NC=''
fi

# ============================================================================
# Output Functions
# ============================================================================

log_info()    { [[ "$QUIET" != "true" ]] && echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { [[ "$QUIET" != "true" ]] && echo -e "${GREEN}[OK]${NC} $*"; }
log_warning() { [[ "$QUIET" != "true" ]] && echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC} $*" >&2; }
log_debug()   { [[ "$VERBOSE" == "true" ]] && echo -e "${YELLOW}[DEBUG]${NC} $*"; }

# ============================================================================
# Help & Version
# ============================================================================

show_version() {
    echo "tplink-backup ${VERSION}"
    exit 0
}

show_help() {
    cat << EOF
${BOLD}tplink-backup${NC} - TP-Link Easy Smart Switch Backup Tool v${VERSION}

${BOLD}USAGE${NC}
    ${SCRIPT_NAME} [OPTIONS]
    ${SCRIPT_NAME} -c <config_file>

${BOLD}DESCRIPTION${NC}
    Backup configuration from TP-Link Easy Smart switches via their web
    interface. Supports multiple switches via a configuration file.

${BOLD}OPTIONS${NC}
    -c, --config FILE    Configuration file with switch list
                         (default: ./switches.conf)
    -d, --dir DIR        Backup output directory (default: ./backups)
    -t, --timeout SEC    Connection timeout in seconds (default: 30)
    -v, --verbose        Enable verbose/debug output
    -q, --quiet          Suppress non-error output
    -n, --no-info        Don't create .info metadata files
    -h, --help           Show this help message
    -V, --version        Show version information

${BOLD}CONFIGURATION FILE FORMAT${NC}
    One switch per line:
    IP_ADDRESS:USERNAME:PASSWORD:DESCRIPTION

    Lines starting with # are comments. Example:
        192.168.0.1:admin:admin:Office Switch
        192.168.0.2:admin:secret:Server Room

${BOLD}ENVIRONMENT VARIABLES${NC}
    BACKUP_DIR     Backup output directory
    CONFIG_FILE    Path to configuration file
    TIMEOUT        Connection timeout in seconds
    VERBOSE        Set to 'true' for debug output
    QUIET          Set to 'true' for quiet mode
    NO_INFO        Set to 'true' to skip .info files

${BOLD}EXAMPLES${NC}
    # Backup all switches in default config file
    ${SCRIPT_NAME}

    # Use a specific config file
    ${SCRIPT_NAME} -c /etc/switches.conf

    # Backup with custom output directory
    ${SCRIPT_NAME} -d /backup/switches

    # Verbose output for troubleshooting
    ${SCRIPT_NAME} -v

${BOLD}EXIT CODES${NC}
    0    All backups successful
    1    One or more backups failed
    2    Configuration or dependency error

${BOLD}MORE INFO${NC}
    https://github.com/mmlinaric/tplink-easysmartbackup

EOF
    exit 0
}

# ============================================================================
# Utility Functions
# ============================================================================

check_dependencies() {
    local missing=()
    
    for cmd in curl; do
        command -v "$cmd" &>/dev/null || missing+=("$cmd")
    done
    
    # Check for md5sum (Linux) or md5 (macOS)
    if ! command -v md5sum &>/dev/null && ! command -v md5 &>/dev/null; then
        missing+=("md5sum")
    fi
    
    if [[ ${#missing[@]} -gt 0 ]]; then
        log_error "Missing required dependencies: ${missing[*]}"
        exit 2
    fi
}

calculate_md5() {
    if command -v md5sum &>/dev/null; then
        md5sum "$1" | awk '{print $1}'
    else
        md5 -q "$1"
    fi
}

get_file_size() {
    if stat --version &>/dev/null 2>&1; then
        stat -c%s "$1"  # GNU/Linux
    else
        stat -f%z "$1"  # macOS/BSD
    fi
}

setup_backup_dir() {
    if [[ ! -d "$BACKUP_DIR" ]]; then
        log_info "Creating backup directory: ${BACKUP_DIR}"
        mkdir -p "$BACKUP_DIR"
    fi
}

# ============================================================================
# Backup
# ============================================================================

do_backup() {
    local cookie_file
    cookie_file=$(mktemp)
    trap "rm -f '$cookie_file'" RETURN
    
    # Get session cookie
    curl -s -c "$cookie_file" -b "$cookie_file" \
        --connect-timeout "$TIMEOUT" \
        "http://${SWITCH_IP}/" &>/dev/null || true
    
    # Login to the switch
    # Note: credentials passed via stdin to avoid exposure in process list
    local login_response
    login_response=$(printf 'username=%s&password=%s&logon=Login' "$SWITCH_USER" "$SWITCH_PASSWORD" | \
        curl -s -c "$cookie_file" -b "$cookie_file" \
        --connect-timeout "$TIMEOUT" \
        -X POST \
        -H "Content-Type: application/x-www-form-urlencoded" \
        -d @- \
        "http://${SWITCH_IP}/logon.cgi" 2>/dev/null) || true
    
    # Check for auth errors (logonInfo[0]: 0=success, 1=wrong password)
    local err_code
    err_code=$(echo "$login_response" | sed -n 's/.*logonInfo = new Array(\([0-9]*\).*/\1/p')
    if [[ -n "$err_code" && "$err_code" != "0" ]]; then
        log_debug "Auth failed: error code $err_code"
        AUTH_ERROR="$err_code"
        return 1
    fi
    
    # Download config
    local response
    response=$(curl -s -w "%{http_code}" \
        -c "$cookie_file" -b "$cookie_file" \
        --connect-timeout "$TIMEOUT" \
        "http://${SWITCH_IP}/config_back.cgi" \
        -o "${BACKUP_FILE}" 2>/dev/null) || true
    
    [[ "$response" == "200" ]] && [[ -s "$BACKUP_FILE" ]] && return 0
    return 1
}

# ============================================================================
# Backup Validation
# ============================================================================

validate_backup() {
    local file="$1"
    
    [[ ! -f "$file" ]] && return 1
    
    local size
    size=$(get_file_size "$file")
    
    # Config files are typically > 1KB
    if [[ "$size" -lt 512 ]]; then
        log_debug "File too small: ${size} bytes"
        return 1
    fi
    
    # Check if file contains HTML (login page instead of config)
    # Look for common HTML markers in the first 512 bytes
    if head -c 512 "$file" 2>/dev/null | grep -qi '<script>\|<html\|<!DOCTYPE\|<head>\|logonInfo'; then
        log_debug "Downloaded file is HTML (authentication failure)"
        return 1
    fi
    
    # Check file type - should be binary data, not text
    local file_type
    file_type=$(file -b "$file" 2>/dev/null || echo "unknown")
    log_debug "File type: ${file_type}"
    
    if echo "$file_type" | grep -qi "html\|ascii text\|utf-8"; then
        log_debug "File appears to be text/HTML, not binary config"
        return 1
    fi
    
    return 0
}

# ============================================================================
# Core Backup Function
# ============================================================================

backup_switch() {
    local ip="$1"
    local user="$2"
    local password="$3"
    local description="${4:-$ip}"
    
    # Export for use in backup methods
    SWITCH_IP="$ip"
    SWITCH_USER="$user"
    SWITCH_PASSWORD="$password"
    AUTH_ERROR=""
    
    local timestamp safe_ip
    timestamp=$(date +"%Y%m%d_%H%M%S")
    safe_ip=$(echo "$ip" | tr '.' '_')
    
    BACKUP_FILE="${BACKUP_DIR}/tplink_${safe_ip}_${timestamp}.cfg"
    
    log_info "Backing up: ${description} (${ip})"
    
    # Check connectivity
    if ! curl -s --connect-timeout "$TIMEOUT" "http://${ip}/" &>/dev/null; then
        log_error "Cannot connect to ${ip} (timeout ${TIMEOUT}s)"
        return 1
    fi
    
    if do_backup && validate_backup "$BACKUP_FILE"; then
        local file_size file_hash
        file_size=$(get_file_size "$BACKUP_FILE")
        file_hash=$(calculate_md5 "$BACKUP_FILE")
        
        log_success "Saved: $(basename "$BACKUP_FILE") (${file_size} bytes)"
        
        # Create metadata file
        if [[ "$NO_INFO" != "true" ]]; then
            cat > "${BACKUP_FILE%.cfg}.info" << EOF
Switch:      ${description}
IP Address:  ${ip}
Backup Date: $(date '+%Y-%m-%d %H:%M:%S')
File:        $(basename "$BACKUP_FILE")
Size:        ${file_size} bytes
MD5:         ${file_hash}
EOF
        fi
        return 0
    fi
    
    rm -f "$BACKUP_FILE" 2>/dev/null || true
    
    if [[ "$AUTH_ERROR" == "1" ]]; then
        log_error "Authentication failed for ${ip} - wrong username or password"
    else
        log_error "Backup failed for ${ip}"
    fi
    return 1
}

# ============================================================================
# Configuration File Parsing
# ============================================================================

validate_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        log_error "Configuration file not found: ${CONFIG_FILE}"
        echo ""
        echo "Create a config file with one switch per line:"
        echo "  IP_ADDRESS:USERNAME:PASSWORD:DESCRIPTION"
        echo ""
        echo "Example (${CONFIG_FILE}):"
        echo "  192.168.0.1:admin:admin:Office Switch"
        echo "  192.168.0.2:admin:secret:Server Room"
        echo ""
        exit 2
    fi
    
    # Check if file has any valid entries
    if ! grep -qvE '^\s*(#|$)' "$CONFIG_FILE"; then
        log_error "No switch entries found in ${CONFIG_FILE}"
        exit 2
    fi
}

process_config() {
    local total=0 success=0 failed=0
    local failed_switches=()
    
    while IFS=':' read -r ip user password description || [[ -n "$ip" ]]; do
        # Skip empty lines and comments
        [[ -z "$ip" || "$ip" =~ ^[[:space:]]*# ]] && continue
        
        # Trim whitespace
        ip="${ip// /}"
        user="${user// /}"
        
        ((total++))
        
        if backup_switch "$ip" "$user" "$password" "$description"; then
            ((success++))
        else
            ((failed++))
            failed_switches+=("${description:-$ip}")
        fi
        
        echo ""
    done < "$CONFIG_FILE"
    
    # Summary
    if [[ "$QUIET" != "true" ]]; then
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        echo -e "${BOLD}Backup Summary${NC}"
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        echo -e "Total:      ${total}"
        echo -e "Successful: ${GREEN}${success}${NC}"
        echo -e "Failed:     ${RED}${failed}${NC}"
        
        if [[ ${#failed_switches[@]} -gt 0 ]]; then
            echo ""
            echo "Failed switches:"
            for switch in "${failed_switches[@]}"; do
                echo -e "  ${RED}✗${NC} ${switch}"
            done
        fi
        
        echo ""
        echo "Backups saved to: ${BACKUP_DIR}"
    fi
    
    [[ $failed -gt 0 ]] && return 1
    return 0
}

# ============================================================================
# Argument Parsing
# ============================================================================

parse_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            -c|--config)
                CONFIG_FILE="$2"
                shift 2
                ;;
            -d|--dir)
                BACKUP_DIR="$2"
                shift 2
                ;;
            -t|--timeout)
                TIMEOUT="$2"
                shift 2
                ;;
            -v|--verbose)
                VERBOSE="true"
                shift
                ;;
            -q|--quiet)
                QUIET="true"
                shift
                ;;
            -n|--no-info)
                NO_INFO="true"
                shift
                ;;
            -h|--help)
                show_help
                ;;
            -V|--version)
                show_version
                ;;
            *)
                log_error "Unknown option: $1"
                echo "Use '${SCRIPT_NAME} --help' for usage information."
                exit 2
                ;;
        esac
    done
}

# ============================================================================
# Main
# ============================================================================

main() {
    parse_args "$@"
    check_dependencies
    validate_config
    setup_backup_dir
    
    if [[ "$QUIET" != "true" ]]; then
        echo ""
        echo -e "${BOLD}TP-Link Easy Smart Switch Backup Tool${NC} v${VERSION}"
        echo ""
    fi
    
    if process_config; then
        exit 0
    else
        exit 1
    fi
}

main "$@"
