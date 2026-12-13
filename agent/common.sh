# Shared by the agent's handlers (busybox httpd CGI, as root, on 127.0.0.1 only).
# Every request carries the token the agent made at start-up (?token=…): only the shell can read it, so other
# local programs can't shut the device down.

json_str() {  # a JSON string from $1 (sysfs and command output: quotes, backslashes and control characters)
    printf '"%s"' "$(printf '%s' "$1" | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g')"
}

param() {  # the value of query parameter $1 (letters, digits, - and _ only)
    printf '%s' "$QUERY_STRING" | tr '&' '\n' | sed -n "s/^$1=\([A-Za-z0-9_-]*\)$/\1/p" | head -1
}

reply() {  # status, then the JSON body
    printf 'Status: %s\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n\r\n%s\n' "$1" "$2"
    exit 0
}

[ -s /run/thinos-agent/token ] && [ "$(param token)" = "$(cat /run/thinos-agent/token)" ] \
    || reply "403 Forbidden" '{"error":"token"}'
