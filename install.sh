#!/bin/sh
# Hotkey Helper — installer
# Copies the plugin files from this repository into Noctalia's plugin
# directory and (by default) installs the `hotkey-helper-uninstall` command.
#
# Usage:
#   sh install.sh                        install everything
#   sh install.sh --only panel widget    install only these components
#   sh install.sh --without remover      install everything except this
#   sh install.sh --help
set -e

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SOURCE_DIR="$SCRIPT_DIR/plugin"
PLUGIN_DIR="$HOME/.local/share/noctalia/plugins/hotkeys"
BIN_DIR="$HOME/.local/bin"

want_panel=true
want_widget=true
want_remover=true
mode=""

usage() {
    cat <<'EOF_USAGE'
Hotkey Helper installer

Usage:
  sh install.sh [OPTIONS]

Options:
  --only COMPONENTS      install only the listed components
  --without COMPONENTS   install everything except the listed components
  -h, --help             show this help

Components (space- or comma-separated):
  panel     searchable hotkey panel (panel.luau, lib/, translations/, manifest)
  widget    bar widget that toggles the panel (widget.luau)
  remover   "hotkey-helper-uninstall" command in ~/.local/bin

Examples:
  sh install.sh
  sh install.sh --only panel
  sh install.sh --without widget remover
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
            echo "install.sh: unknown component '$c' (see --help)" >&2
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
            echo "install.sh: unknown option '$1' (see --help)" >&2
            exit 1
            ;;
        *)
            if [ -z "$mode" ]; then
                echo "install.sh: unexpected argument '$1' — did you mean '--only $1'? (see --help)" >&2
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

if [ ! -f "$SOURCE_DIR/plugin.toml" ] || [ ! -f "$SOURCE_DIR/panel.luau" ]; then
    echo "install.sh: plugin files not found at $SOURCE_DIR" >&2
    echo "Run this script from a checkout of the hotkey-helper repository." >&2
    exit 1
fi

echo "Hotkey Helper installer"
echo "  source: $SOURCE_DIR"
echo "  target: $PLUGIN_DIR"
mkdir -p "$PLUGIN_DIR/lib" "$PLUGIN_DIR/translations"

manifest="$PLUGIN_DIR/.manifest.tmp"
cp "$SOURCE_DIR/plugin.toml" "$manifest"
if ! $want_panel; then
    strip_section "$manifest" panel > "$manifest.out"
    mv "$manifest.out" "$manifest"
fi
if ! $want_widget; then
    strip_section "$manifest" widget > "$manifest.out"
    mv "$manifest.out" "$manifest"
fi
mv "$manifest" "$PLUGIN_DIR/plugin.toml"

if $want_panel; then
    cp "$SOURCE_DIR/panel.luau" "$PLUGIN_DIR/panel.luau"
    cp "$SOURCE_DIR"/lib/*.luau "$PLUGIN_DIR/lib/"
    cp "$SOURCE_DIR"/translations/*.json "$PLUGIN_DIR/translations/"
else
    rm -rf "$PLUGIN_DIR/lib" "$PLUGIN_DIR/translations"
    rm -f "$PLUGIN_DIR/panel.luau"
fi

if $want_widget; then
    cp "$SOURCE_DIR/widget.luau" "$PLUGIN_DIR/widget.luau"
else
    rm -f "$PLUGIN_DIR/widget.luau"
fi

if $want_remover; then
    mkdir -p "$BIN_DIR"
    cp "$SCRIPT_DIR/uninstall.sh" "$BIN_DIR/hotkey-helper-uninstall"
    chmod +x "$BIN_DIR/hotkey-helper-uninstall"
else
    rm -f "$BIN_DIR/hotkey-helper-uninstall"
fi

echo "Installed:"
if $want_panel; then
    echo "  panel:   $PLUGIN_DIR (panel.luau, lib/, translations/)"
fi
if $want_widget; then
    echo "  widget:  $PLUGIN_DIR/widget.luau"
fi
if $want_remover; then
    echo "  remover: $BIN_DIR/hotkey-helper-uninstall"
fi

cat <<'EOF_NEXT'

Next steps:
  1. noctalia msg plugins enable necrqum/hotkeys
  2. add to your keybind file (e.g. ~/.config/hypr/config/binds.lua):
       hl.bind(mainMod .. " + K", hl.dsp.exec_cmd(noctCall .. "panel-toggle necrqum/hotkeys:panel"))
  3. reload Hyprland, then press Super+K

Uninstall any time with: hotkey-helper-uninstall
EOF_NEXT
