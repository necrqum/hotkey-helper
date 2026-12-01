#!/bin/sh
# Hotkey Helper — uninstaller
# Removes the selected components. With no options, removes everything.
#
# Usage:
#   hotkey-helper-uninstall                     remove everything
#   hotkey-helper-uninstall --only widget       remove only the widget
#   hotkey-helper-uninstall --without remover   keep the uninstaller itself
#   hotkey-helper-uninstall --help
set -e

PLUGIN_DIR="$HOME/.local/share/noctalia/plugins/hotkeys"
SELF="$HOME/.local/bin/hotkey-helper-uninstall"

want_panel=true
want_widget=true
want_remover=true
mode=""

usage() {
    cat <<'EOF_USAGE'
Hotkey Helper uninstaller

Usage:
  hotkey-helper-uninstall [OPTIONS]

Options:
  --only COMPONENTS      remove only the listed components
  --without COMPONENTS   remove everything except the listed components
  -h, --help             show this help

Components (space- or comma-separated):
  panel     searchable hotkey panel (panel.luau, lib/, translations/, manifest entry)
  widget    bar widget (widget.luau, manifest entry)
  remover   this uninstaller command itself

Examples:
  hotkey-helper-uninstall
  hotkey-helper-uninstall --only widget
  hotkey-helper-uninstall --without remover
EOF_USAGE
}

set_component() {
    m=$1
    c=$2
    case "$c" in
        panel)
            if [ "$m" = "only" ]; then want_panel=true; else want_panel=false; fi
            ;;
        widget)
            if [ "$m" = "only" ]; then want_widget=true; else want_widget=false; fi
            ;;
        remover)
            if [ "$m" = "only" ]; then want_remover=true; else want_remover=false; fi
            ;;
        *)
            echo "hotkey-helper-uninstall: unknown component '$c' (see --help)" >&2
            exit 1
            ;;
    esac
}

while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --only)
            want_panel=false
            want_widget=false
            want_remover=false
            mode="only"
            shift
            ;;
        --without)
            mode="without"
            shift
            ;;
        -*)
            echo "hotkey-helper-uninstall: unknown option '$1' (see --help)" >&2
            exit 1
            ;;
        *)
            if [ -z "$mode" ]; then
                echo "hotkey-helper-uninstall: unexpected argument '$1' — did you mean '--only $1'? (see --help)" >&2
                exit 1
            fi
            for c in $(printf '%s' "$1" | tr ',' ' '); do
                set_component "$mode" "$c"
            done
            shift
            ;;
    esac
done

strip_section() {
    awk -v sec="$2" '
        /^\[\[/ { insec = ($0 == "[[" sec "]]") }
        !insec { print }
    ' "$1"
}

remove_section() {
    file=$1
    sec=$2
    if [ -f "$file" ]; then
        strip_section "$file" "$sec" > "$file.out"
        mv "$file.out" "$file"
    fi
}

if [ ! -d "$PLUGIN_DIR" ] && [ ! -f "$SELF" ]; then
    echo "hotkey-helper-uninstall: nothing to remove (no plugin dir, no uninstaller)"
    exit 0
fi

if $want_panel; then
    rm -f "$PLUGIN_DIR/panel.luau"
    rm -rf "$PLUGIN_DIR/lib" "$PLUGIN_DIR/translations"
    remove_section "$PLUGIN_DIR/plugin.toml" panel
    echo "removed panel"
fi

if $want_widget; then
    rm -f "$PLUGIN_DIR/widget.luau"
    remove_section "$PLUGIN_DIR/plugin.toml" widget
    echo "removed widget"
fi

if $want_panel && $want_widget; then
    rm -f "$PLUGIN_DIR/plugin.toml"
fi

if [ -d "$PLUGIN_DIR" ]; then
    rmdir "$PLUGIN_DIR" 2>/dev/null || true
fi

if $want_remover; then
    rm -f "$SELF"
    echo "removed remover"
fi

echo "Done. If the plugin was enabled, run:"
echo "  noctalia msg plugins disable necrqum/hotkeys"
