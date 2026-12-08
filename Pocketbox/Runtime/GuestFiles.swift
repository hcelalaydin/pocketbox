import Foundation

/// Files Pocketbox installs into the Linux system at every boot. They are
/// ordinary scripts the user can read (and override through
/// ~/.pocketbox/startup.sh or their own ~/.profile); nothing here is hidden.
nonisolated enum GuestFiles {
    /// Private OSC number used by the guest helpers to talk to the app.
    static let oscCode = 6464
    private static let osc7HelperPath = "/usr/local/bin/pocketbox-osc7-path"

    static func all(hostname: String) -> (files: [String: Data], modes: [String: NSNumber]) {
        var files: [String: Data] = [:]
        var modes: [String: NSNumber] = [:]
        func add(_ path: String, _ text: String, mode: Int = 0o644) {
            files[path] = Data(text.utf8)
            modes[path] = NSNumber(value: mode)
        }
        add("/etc/inittab", inittab)
        add("/opt/pocketbox/boot.sh", bootScript, mode: 0o755)
        add("/etc/profile.d/pocketbox.sh", profile)
        add(osc7HelperPath, osc7PathScript, mode: 0o755)
        add("/etc/gitconfig", gitconfig)
        add("/etc/hostname", hostname + "\n")
        add("/opt/pocketbox/recipes/lib.sh", recipeLib)
        add("/opt/pocketbox/README", readme)
        for name in ["pocketbox-open", "open", "xdg-open"] {
            add("/usr/local/bin/\(name)", openScript, mode: 0o755)
        }
        add("/usr/local/bin/pbcopy", "#!/bin/sh\n# Copies stdin to the iOS clipboard.\ncat > /dev/clipboard\n", mode: 0o755)
        add("/usr/local/bin/pbpaste", "#!/bin/sh\n# Prints the iOS clipboard.\ncat /dev/clipboard\n", mode: 0o755)
        add("/usr/local/bin/pocketbox-notify", notifyScript, mode: 0o755)
        add("/usr/local/bin/pocketbox-progress", progressScript, mode: 0o755)
        add("/usr/local/bin/pocketbox-request", requestScript, mode: 0o755)
        add("/usr/local/bin/pocketbox-net", netScript, mode: 0o755)
        add("/usr/local/bin/pocketbox-discover", discoverScript, mode: 0o755)
        add("/usr/local/bin/pocketbox-lan-scan", lanScanScript, mode: 0o755)
        add("/usr/local/bin/ifconfig", ifconfigScript, mode: 0o755)
        add("/usr/local/bin/ip", ipScript, mode: 0o755)
        add("/etc/claude-code/CLAUDE.md", claudeGuide)
        add("/etc/codex/config.toml", codexSystemConfig)
        return (files, modes)
    }

    static let inittab = """
    # Pocketbox init table. busybox init runs boot.sh once, then idles.
    # Terminal tabs are started by the app, not by init.
    ::sysinit:/bin/sh /opt/pocketbox/boot.sh
    ::shutdown:/bin/true

    """

    static let bootScript = #"""
    #!/bin/sh
    # Runs once when Linux starts. Add your own steps to ~/.pocketbox/startup.sh.
    mkdir -p /tmp /var/tmp /run /root/.pocketbox
    chmod 1777 /tmp /var/tmp
    [ -f /etc/hostname ] && hostname -F /etc/hostname 2>/dev/null
    if [ -f /root/.pocketbox/startup.sh ]; then
        sh /root/.pocketbox/startup.sh > /root/.pocketbox/startup.log 2>&1 &
    fi
    exit 0

    """#

    static let profile = #"""
    # Pocketbox shell setup. Loaded by every login shell through /etc/profile.
    # Override anything here in ~/.profile (sh) or ~/.bashrc (bash).
    export LANG="${LANG:-C.UTF-8}"
    export COLORTERM=truecolor
    export BROWSER=pocketbox-open
    export PAGER="${PAGER:-less}"
    if command -v nano >/dev/null 2>&1; then export EDITOR="${EDITOR:-nano}"; else export EDITOR="${EDITOR:-vi}"; fi
    export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:/usr/local/bin:$PATH"
    export npm_config_prefix="${npm_config_prefix:-$HOME/.npm-global}"
    # Codex's bundled OpenSSL can select ARM SVE instructions the guest cannot run.
    # Use its portable implementation for Codex and leave other tools' environment alone.
    codex() { OPENSSL_armcap=0 command codex "$@"; }
    # iOS has no raw sockets: make nmap use connect() scans instead of failing.
    export NMAP_UNPRIVILEGED=1

    alias ll='ls -lah'
    alias la='ls -A'
    alias ..='cd ..'

    # Prompt: OSC 133 marks let the app know when a command starts and ends,
    # OSC 7 reports the working directory for tab titles and "Open in Files".
    # Expand $? before the path helper runs to keep the last command's status.
    # Non-login subshells inherit PS1 and can call the installed helper.
    _pb_e=$(printf '\033')
    _pb_a=$(printf '\007')
    PS1="\[${_pb_e}]133;D;\$?${_pb_a}${_pb_e}]133;A${_pb_a}${_pb_e}]7;file://pocketbox\$(\#(osc7HelperPath) \"\$PWD\")${_pb_a}\]\[${_pb_e}[1;32m\]\h\[${_pb_e}[0m\]:\[${_pb_e}[1;34m\]\w\[${_pb_e}[0m\]\\\$ \[${_pb_e}]133;B${_pb_a}\]"
    export PS1

    if [ -n "$PB_START_DIR" ] && [ -d "$PB_START_DIR" ]; then
        cd "$PB_START_DIR"
        unset PB_START_DIR
    fi

    if [ -z "$PB_WELCOMED" ] && [ -z "$PB_QUIET" ]; then
        export PB_WELCOMED=1
        printf '\033[1mPocketbox\033[0m  Alpine Linux, running on this device\n'
        printf '  Your files    ~/projects (also in the Files app)\n'
        printf '  Open a URL    open http://localhost:5173\n'
        printf '  Clipboard     pbcopy / pbpaste\n\n'
    fi

    """#

    private static let osc7PathScript = #"""
    #!/bin/sh
    # Percent-encode a working directory for an OSC 7 file URL.
    export LC_ALL=C
    path=$1
    case "$path" in
        *[!a-zA-Z0-9._~/-]*) ;;
        *) printf '%s' "$path"; exit ;;
    esac
    printf '%s' "$path" | /usr/bin/od -An -v -tu1 | /usr/bin/awk '{
        for (i = 1; i <= NF; i++) {
            byte = $i
            character = sprintf("%c", byte)
            if (character == "/" || character ~ /^[a-zA-Z0-9._~-]$/) printf "%s", character
            else printf "%%%02X", byte
        }
    }'

    """#

    /// Codex's lowest-priority config layer; ~/.codex/config.toml and command-line
    /// flags still override it. Codex's own sandbox needs Linux user namespaces
    /// (bubblewrap), which do not exist under iOS; Pocketbox already confines all
    /// of Linux to the app's sandbox.
    static let codexSystemConfig = """
    # Written by Pocketbox at every start. Your ~/.codex/config.toml overrides it.
    # Codex's command sandbox (bubblewrap) needs Linux namespaces, which iOS does
    # not offer, so every command would fail. Linux here already runs inside the
    # iOS app sandbox: it cannot reach anything outside Pocketbox.
    sandbox_mode = "danger-full-access"

    # Pocketbox handles the bell even when the terminal has no focus reporting.
    [tui]
    notifications = ["approval-requested", "agent-turn-complete"]
    notification_method = "bel"
    notification_condition = "always"

    """

    static let gitconfig = """
    # Pocketbox: ~/projects lives on the iOS side, so its owner differs from
    # root inside Linux. Trust it, or git refuses to work there.
    [safe]
    \tdirectory = *
    [init]
    \tdefaultBranch = main

    """

    static let openScript = #"""
    #!/bin/sh
    # Opens a URL in Safari (asks first). Used as $BROWSER and xdg-open.
    if [ -z "$1" ]; then
        echo "usage: open <url>" >&2
        exit 1
    fi
    url="$1"
    case "$url" in
        http://*|https://*) ;;
        *) echo "open: only http(s) URLs can be opened from Linux" >&2; exit 1 ;;
    esac
    seq=$(printf '\033]6464;open;%s\007' "$url")
    if [ -t 1 ] && printf '%s' "$seq" > /dev/tty 2>/dev/null; then
        :
    elif ! PB_TIMEOUT=5 pocketbox-request open "$url" >/dev/null 2>&1; then
        printf '%s' "$seq" > /dev/tty 2>/dev/null || printf '%s' "$seq"
    fi
    echo "Opening $url"

    """#

    static let notifyScript = #"""
    #!/bin/sh
    # pocketbox-notify "Title" "Body": shows an iOS notification when the app is in the background.
    if ! printf '\033]777;notify;%s;%s\007' "${1:-Pocketbox}" "${2:-}" > /dev/tty 2>/dev/null; then
        PB_TIMEOUT=5 pocketbox-request notify "${1:-Pocketbox}" "${2:-}" >/dev/null
    fi

    """#

    static let progressScript = #"""
    #!/bin/sh
    # pocketbox-progress <0-100>|done|error|busy: shows a progress bar above the terminal.
    case "$1" in
        done) printf '\033]9;4;0;100\007' ;;
        error) printf '\033]9;4;2;100\007' ;;
        busy) printf '\033]9;4;3;0\007' ;;
        *) printf '\033]9;4;1;%s\007' "${1:-0}" ;;
    esac > /dev/tty 2>/dev/null

    """#

    static let recipeLib = #"""
    # Shared helpers for Pocketbox recipes. Source with: . /opt/pocketbox/recipes/lib.sh
    pb_i=0

    pb_step() {
        # PB_STEPS is set by the recipe after sourcing this file, so read it here.
        pb_total=${PB_STEPS:-1}
        pb_i=$((pb_i + 1))
        [ "$pb_i" -gt "$pb_total" ] && pb_total=$pb_i
        pb_pct=$(( (pb_i - 1) * 100 / pb_total ))
        printf '\033]9;4;1;%d\007' "$pb_pct"
        printf '\n\033[1;36m==> [%d/%d] %s\033[0m\n' "$pb_i" "$pb_total" "$*"
    }

    pb_info() { printf '\033[2m    %s\033[0m\n' "$*"; }

    pb_done() {
        printf '\033]9;4;0;100\007'
        printf '\n\033[1;32m✓ %s\033[0m\n' "$*"
        printf '\033]777;notify;Recipe finished;%s\007' "$*"
    }

    pb_fail() {
        printf '\033]9;4;2;100\007'
        printf '\n\033[1;31m✗ %s\033[0m\n' "$*" >&2
        printf '\033]777;notify;Recipe failed;%s\007' "$*"
        exit 1
    }

    pb_has() { command -v "$1" >/dev/null 2>&1; }

    pb_need_net() {
        if ! wget -q -T 15 --spider https://dl-cdn.alpinelinux.org/alpine/ 2>/dev/null && ! apk update >/dev/null 2>&1; then
            pb_fail "No internet connection. Connect to Wi-Fi or cellular data and run the recipe again."
        fi
    }

    pb_apk() {
        apk add --no-progress "$@" && return 0
        pb_info "Refreshing the package index and retrying"
        apk update >/dev/null 2>&1
        apk add --no-progress "$@" || pb_fail "Could not install: $*"
    }

    """#

    static let requestScript = #"""
    #!/bin/sh
    # pocketbox-request <command> [args...]: asks the Pocketbox app to do something
    # outside Linux and prints its answer. Commands: open URL, notify TITLE BODY,
    # discover [SECONDS], scan [ports], net, ping. Works without a terminal.
    dir=/run/pocketbox
    if [ ! -d "$dir/requests" ]; then
        echo "pocketbox: the app bridge is not available" >&2
        exit 1
    fi
    id="$$-$(date +%s)-$(head -c 4 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    printf '%s\n' "$@" > "$dir/requests/$id.tmp" && mv "$dir/requests/$id.tmp" "$dir/requests/$id.req"
    limit=$(( ${PB_TIMEOUT:-60} * 5 ))
    i=0
    while [ ! -f "$dir/responses/$id.out" ]; do
        sleep 0.2
        i=$((i + 1))
        if [ "$i" -gt "$limit" ]; then
            rm -f "$dir/requests/$id.req"
            echo "pocketbox: no answer from the app (is Pocketbox open?)" >&2
            exit 1
        fi
    done
    cat "$dir/responses/$id.out"
    rm -f "$dir/responses/$id.out"

    """#

    static let netScript = #"""
    #!/bin/sh
    # pocketbox-net [--env]: this device's network (IP, subnet, gateway, DNS).
    # iOS hides the routing table from Linux, so `ip route` is empty; use this instead.
    if [ "$1" = "--env" ]; then
        cat /run/pocketbox/network
    else
        PB_TIMEOUT=10 pocketbox-request net 2>/dev/null || cat /run/pocketbox/network.txt
    fi

    """#

    static let discoverScript = #"""
    #!/bin/sh
    # pocketbox-discover [SECONDS]: lists devices that announce themselves with
    # Bonjour/mDNS (printers, TVs, speakers, computers, NAS, smart home...).
    PB_TIMEOUT=$(( ${1:-4} + 90 )) pocketbox-request discover "${1:-4}"

    """#

    static let lanScanScript = #"""
    #!/bin/sh
    # pocketbox-lan-scan [-p]: finds every device on your Wi-Fi network.
    # Ping sweep + TCP probes + reverse DNS + Bonjour names, done natively by the app.
    # -p also checks ~30 common ports on each device found.
    case "$1" in
        -h|--help) sed -n '2,4p' "$0" | sed 's/^# //'; exit 0 ;;
        -p|--ports) PB_TIMEOUT=240 exec pocketbox-request scan ports ;;
        *) PB_TIMEOUT=180 exec pocketbox-request scan ;;
    esac

    """#

    static let ipScript = #"""
    #!/bin/sh
    # Wraps /sbin/ip: hides harmless warnings about interface ioctls iOS does not
    # support, and explains the empty routing table.
    if [ "$1" = "route" ] || [ "$1" = "r" ] || { [ "$1" = "-4" ] && [ "$2" = "route" ]; }; then
        out=$(/sbin/ip "$@" 2>/dev/null)
        if [ -z "$out" ]; then
            . /run/pocketbox/network 2>/dev/null
            [ -n "$PB_NET_GATEWAY" ] && echo "default via $PB_NET_GATEWAY dev ${PB_NET_IFACE:-en0}"
            [ -n "$PB_NET_SUBNET" ] && echo "$PB_NET_SUBNET dev ${PB_NET_IFACE:-en0} scope link src $PB_NET_IP"
            exit 0
        fi
        echo "$out"
        exit 0
    fi
    { /sbin/ip "$@" 2>&1 1>&3 3>&- | grep -v 'ioctl 0x89' >&2; } 3>&1

    """#

    static let ifconfigScript = #"""
    #!/bin/sh
    # ifconfig is not supported by the iOS runtime; show the same facts with `ip`.
    if busybox ifconfig "$@" 2>/dev/null; then exit 0; fi
    ip addr "$@"

    """#

    /// Read by Claude Code as system-wide instructions (managed memory on Linux).
    static let claudeGuide = """
    # Environment: Pocketbox (Alpine Linux inside an iOS app)

    You are running in Alpine Linux (aarch64, musl) inside the Pocketbox app on an iPhone or iPad,
    through a user-mode Linux interpreter (no real kernel, no JIT). The user is root. Things work
    like a normal Linux shell with these differences:

    ## Files
    - `~/projects` is shared with the iOS Files app. Put user work there so the user can open it.
    - Install packages with `apk add <pkg>` (Alpine names, e.g. `build-base`, `py3-pip`, `nodejs npm`).
    - Everything is slower than on a computer (interpreted CPU). Prefer small installs and avoid
      unnecessary full rebuilds.

    ## Network (full access, same LAN as the device)
    - Outgoing TCP/UDP, DNS, HTTPS, SSH and `ping` work normally, to the internet and the local network.
    - iOS does not allow raw sockets, packet capture or ARP: `arp-scan`, `tcpdump`, `nmap -sS/-sU/-O`
      and `traceroute` do not work. `nmap` works in connect mode (NMAP_UNPRIVILEGED=1 is set): `nmap -sT`.
    - `ip addr` works; `ip route` is empty and `ifconfig` is limited. Get the IP, subnet, gateway and
      DNS with `pocketbox-net` (or `. /run/pocketbox/network` for shell variables PB_NET_*).
    - To find devices on the Wi-Fi network use `pocketbox-lan-scan` (add `-p` to also list open
      common ports). It does a fast native ping sweep, TCP probes, reverse DNS and Bonjour names.
    - `pocketbox-discover` lists Bonjour/mDNS services (printers, TVs, NAS, smart home, computers).
    - Both ask the user on screen first ("Allow" / "Don't Allow"). Tell the user to look at the app
      before running them; "Not allowed" in the output means the user declined, so do not retry.
    - Multicast (mDNS, SSDP) from Linux tools is not available; use `pocketbox-discover` instead.

    ## Showing things to the user
    - Dev servers: bind to 127.0.0.1 (or 0.0.0.0 to reach them from other devices). The app detects
      listening ports and offers to open them in Safari; you can also run `open http://localhost:PORT`.
    - `open <url>` opens a page for the user. `pocketbox-notify "Title" "Body"` posts a notification.
    - `pbcopy` / `pbpaste` use the iOS clipboard.

    ## Limits
    - Memory is limited by iOS (often 2 to 6 GB for the whole app). Avoid running many heavy
      processes at once.
    - The app can be suspended when the user leaves it, which pauses everything.

    """

    static let readme = """
    Pocketbox helpers
    =================
    /opt/pocketbox/boot.sh          runs once at startup (then ~/.pocketbox/startup.sh)
    /opt/pocketbox/recipes/         setup recipes (copied here when you run them)
    /etc/profile.d/pocketbox.sh     prompt, aliases, environment
    /usr/local/bin/open             open a URL in Safari
    /usr/local/bin/pbcopy, pbpaste  iOS clipboard
    /usr/local/bin/pocketbox-notify     post a notification
    /usr/local/bin/pocketbox-progress   show a progress bar above the terminal
    /usr/local/bin/pocketbox-net        IP, subnet, gateway, DNS of this device
    /usr/local/bin/pocketbox-lan-scan   find devices on the Wi-Fi network (-p: open ports)
    /usr/local/bin/pocketbox-discover   Bonjour/mDNS devices and services
    /usr/local/bin/pocketbox-request    talk to the app without a terminal
    /run/pocketbox/                     shared with the app (network info, requests)
    /etc/claude-code/CLAUDE.md          tells Claude Code about this environment

    All of these are rewritten when the app starts. Put your changes in
    ~/.profile, ~/.bashrc or ~/.pocketbox/startup.sh instead.

    """
}
