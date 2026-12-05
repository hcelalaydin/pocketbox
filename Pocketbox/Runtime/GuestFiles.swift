import Foundation

/// Files Pocketbox installs into the Linux system at every boot. They are
/// ordinary scripts the user can read (and override through
/// ~/.pocketbox/startup.sh or their own ~/.profile); nothing here is hidden.
nonisolated enum GuestFiles {
    /// Private OSC number used by the guest helpers to talk to the app.
    static let oscCode = 6464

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

    alias ll='ls -lah'
    alias la='ls -A'
    alias ..='cd ..'

    # Prompt: OSC 133 marks let the app know when a command starts and ends,
    # OSC 7 reports the working directory for tab titles and "Open in Files".
    _pb_e=$(printf '\033')
    _pb_a=$(printf '\007')
    PS1="\[${_pb_e}]133;A${_pb_a}${_pb_e}]7;file://pocketbox\${PWD}${_pb_a}\]\[${_pb_e}[1;32m\]\h\[${_pb_e}[0m\]:\[${_pb_e}[1;34m\]\w\[${_pb_e}[0m\]\\\$ \[${_pb_e}]133;B${_pb_a}\]"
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
    if ! printf '%s' "$seq" > /dev/tty 2>/dev/null; then
        printf '%s' "$seq"
    fi
    echo "Opening $url"

    """#

    static let notifyScript = #"""
    #!/bin/sh
    # pocketbox-notify "Title" "Body": shows an iOS notification when the app is in the background.
    printf '\033]777;notify;%s;%s\007' "${1:-Pocketbox}" "${2:-}" > /dev/tty 2>/dev/null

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

    All of these are rewritten when the app starts. Put your changes in
    ~/.profile, ~/.bashrc or ~/.pocketbox/startup.sh instead.

    """
}
