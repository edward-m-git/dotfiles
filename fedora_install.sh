#!/usr/bin/env bash
set -euo pipefail

# 1. System packages (Fedora / DNF)
sudo dnf install -y \
  terminator \
  git \
  python3-pip \
  zsh \
  zsh-syntax-highlighting \
  zsh-autosuggestions \
  curl

# Font fallback: mozilla-fira-mono-fonts -> fira-code-fonts -> google-droid-sans-mono-fonts
if ! sudo dnf install -y mozilla-fira-mono-fonts; then
  sudo dnf install -y fira-code-fonts || sudo dnf install -y google-droid-sans-mono-fonts
fi

# Starship prompt via COPR
sudo dnf copr enable -y atim/starship
sudo dnf install -y starship

# 2. Install Zed (official Linux installer)
curl -f https://zed.dev/install.sh | sh
export PATH="$HOME/.local/bin:$PATH"

# 3. Xfce panel setup:
# - Remove panel-2 / stray panels, keep panel-1 locked at bottom (size 32)
# - Remove pager (workspace switcher)
# - Order: Applications Menu -> Separator -> Firefox -> Terminator -> Zed -> File Manager -> Mousepad -> Separator -> rest
configure_xfce_panel() {
  command -v xfconf-query >/dev/null 2>&1 || return 0

  local panel_cfg="$HOME/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
  local panel_dir="$HOME/.config/xfce4/panel"
  mkdir -p "$panel_dir"

  if [ -f "$panel_cfg" ]; then
    cp "$panel_cfg" "$panel_cfg.pre-fix.$(date +%F-%H%M%S)"
  fi

  # Stop panel and xfconfd so cached state cannot overwrite XML edits
  xfce4-panel --quit 2>/dev/null || true
  pkill -x xfce4-panel 2>/dev/null || true
  pkill -f "/usr/lib64/xfce4/xfconf/xfconfd" 2>/dev/null || true
  sleep 1

  # Remove stale flat launcher files from earlier iterations
  rm -f "$panel_dir"/launcher-19-*.desktop \
        "$panel_dir"/launcher-20-*.desktop \
        "$panel_dir"/launcher-21-*.desktop \
        "$panel_dir"/launcher-22-*.desktop \
        "$panel_dir"/launcher-23-*.desktop

  find_desktop() {
    for p in "$@"; do
      if [ -f "$p" ]; then
        printf '%s\n' "$p"
        return 0
      fi
    done
    return 1
  }

  local ff_src term_src zed_src fm_src mp_src
  ff_src="$(find_desktop /usr/share/applications/org.mozilla.firefox.desktop /usr/share/applications/firefox.desktop || true)"
  term_src="$(find_desktop /usr/share/applications/terminator.desktop || true)"
  zed_src="$(find_desktop "$HOME/.local/share/applications/dev.zed.Zed.desktop" /usr/share/applications/dev.zed.Zed.desktop /usr/share/applications/zed.desktop || true)"
  fm_src="$(find_desktop /usr/share/applications/thunar.desktop /usr/share/applications/org.gnome.Nautilus.desktop || true)"
  mp_src="$(find_desktop /usr/share/applications/org.xfce.mousepad.desktop /usr/share/applications/mousepad.desktop || true)"

  local sep_pre_id=25
  local ff_id=26
  local term_id=27
  local zed_id=28
  local fm_id=29
  local mp_id=30
  local sep_post_id=31

  install_launcher_dir() {
    local pid="$1"
    local src="$2"
    local fname="$3"
    local fallback_name="$4"
    local fallback_exec="$5"
    local fallback_icon="$6"
    local dir="$panel_dir/launcher-${pid}"

    rm -rf "$dir"
    mkdir -p "$dir"

    if [ -n "$src" ] && [ -f "$src" ]; then
      cp "$src" "$dir/$fname"
    else
      cat <<EOF > "$dir/$fname"
[Desktop Entry]
Version=1.0
Type=Application
Name=${fallback_name}
Exec=${fallback_exec}
Icon=${fallback_icon}
Terminal=false
StartupNotify=true
EOF
    fi
  }

  install_launcher_dir "$ff_id" "$ff_src" "org.mozilla.firefox.desktop" "Firefox" "firefox %u" "firefox"
  install_launcher_dir "$term_id" "$term_src" "terminator.desktop" "Terminator" "terminator" "terminator"
  install_launcher_dir "$zed_id" "$zed_src" "dev.zed.Zed.desktop" "Zed" "$HOME/.local/bin/zed" "zed"
  install_launcher_dir "$fm_id" "$fm_src" "thunar.desktop" "File Manager" "thunar" "system-file-manager"
  install_launcher_dir "$mp_id" "$mp_src" "org.xfce.mousepad.desktop" "Mousepad" "mousepad %F" "org.xfce.mousepad"

  python3 - "$panel_cfg" "$sep_pre_id" "$ff_id" "$term_id" "$zed_id" "$fm_id" "$mp_id" "$sep_post_id" <<'PY'
import os, sys, xml.etree.ElementTree as ET

cfg_path = sys.argv[1]
sep_pre_id, ff_id, term_id, zed_id, fm_id, mp_id, sep_post_id = [int(x) for x in sys.argv[2:9]]

old_ids = []
dark_mode = "true"
known_items = ["dnfdragora-updater"]
known_legacy = [
    "ethernet network connection \u201cwired connection 1\u201d active",
    "xfce4-power-manager",
    "networkmanager applet",
]
dir_menu_base = os.path.expanduser("~")

if os.path.exists(cfg_path):
    try:
        prev_tree = ET.parse(cfg_path)
        prev_root = prev_tree.getroot()
        dm = prev_root.find(".//property[@name='dark-mode']")
        if dm is not None and dm.get("value"):
            dark_mode = dm.get("value")
        p1 = prev_root.find(".//property[@name='panel-1']")
        if p1 is not None:
            for ch in p1:
                if ch.tag == "property" and ch.findall("./value"):
                    for v in ch.findall("./value"):
                        try:
                            old_ids.append(int(v.get("value", "")))
                        except ValueError:
                            pass
        ki = prev_root.findall(".//property[@name='known-items']/value")
        if ki:
            known_items = [v.text for v in ki if v.text]
        kl = prev_root.findall(".//property[@name='known-legacy-items']/value")
        if kl:
            known_legacy = [v.text for v in kl if v.text]
        dmb = prev_root.find(".//property[@name='plugin-18']/property[@name='base-directory']")
        if dmb is not None and dmb.get("value"):
            dir_menu_base = dmb.get("value")
    except Exception:
        pass

managed_ids = {1, 4, 19, 20, 21, 22, 23, 24, sep_pre_id, ff_id, term_id, zed_id, fm_id, mp_id, sep_post_id}
tail_ids = [pid for pid in old_ids if pid not in managed_ids]
if not tail_ids:
    tail_ids = [2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18]

ordered_ids = [1, sep_pre_id, ff_id, term_id, zed_id, fm_id, mp_id, sep_post_id] + tail_ids

# Build a clean XML 1.0 channel so no broken/nameless properties survive
root = ET.Element("channel", {"name": "xfce4-panel", "version": "1.0"})
ET.SubElement(root, "property", {"name": "configver", "type": "int", "value": "2"})

panels = ET.SubElement(root, "property", {"name": "panels", "type": "array"})
ET.SubElement(panels, "value", {"type": "int", "value": "1"})
ET.SubElement(panels, "property", {"name": "dark-mode", "type": "bool", "value": dark_mode})

panel1 = ET.SubElement(panels, "property", {"name": "panel-1", "type": "empty"})
ET.SubElement(panel1, "property", {"name": "position", "type": "string", "value": "p=8;x=0;y=0"})
ET.SubElement(panel1, "property", {"name": "length", "type": "uint", "value": "100"})
ET.SubElement(panel1, "property", {"name": "position-locked", "type": "bool", "value": "true"})
ET.SubElement(panel1, "property", {"name": "icon-size", "type": "uint", "value": "16"})
ET.SubElement(panel1, "property", {"name": "size", "type": "int", "value": "32"})

pids_el = ET.SubElement(panel1, "property", {"name": "plugin-ids", "type": "array"})
for pid in ordered_ids:
    ET.SubElement(pids_el, "value", {"type": "int", "value": str(pid)})

plugins = ET.SubElement(root, "property", {"name": "plugins", "type": "empty"})

def add_sep(pid, expand=False, style="1"):
    el = ET.SubElement(plugins, "property", {"name": f"plugin-{pid}", "type": "string", "value": "separator"})
    if expand:
        ET.SubElement(el, "property", {"name": "expand", "type": "bool", "value": "true"})
    ET.SubElement(el, "property", {"name": "style", "type": "uint", "value": style})

def add_launcher(pid, fname):
    el = ET.SubElement(plugins, "property", {"name": f"plugin-{pid}", "type": "string", "value": "launcher"})
    items = ET.SubElement(el, "property", {"name": "items", "type": "array"})
    ET.SubElement(items, "value", {"type": "string", "value": fname})

ET.SubElement(plugins, "property", {"name": "plugin-1", "type": "string", "value": "applicationsmenu"})
add_sep(sep_pre_id, style="1")
add_launcher(ff_id, "org.mozilla.firefox.desktop")
add_launcher(term_id, "terminator.desktop")
add_launcher(zed_id, "dev.zed.Zed.desktop")
add_launcher(fm_id, "thunar.desktop")
add_launcher(mp_id, "org.xfce.mousepad.desktop")
add_sep(sep_post_id, style="1")

tasklist = ET.SubElement(plugins, "property", {"name": "plugin-2", "type": "string", "value": "tasklist"})
ET.SubElement(tasklist, "property", {"name": "grouping", "type": "uint", "value": "1"})

add_sep(3, expand=True, style="0")
add_sep(5, style="0")

systray = ET.SubElement(plugins, "property", {"name": "plugin-6", "type": "string", "value": "systray"})
ET.SubElement(systray, "property", {"name": "square-icons", "type": "bool", "value": "true"})
kl_el = ET.SubElement(systray, "property", {"name": "known-legacy-items", "type": "array"})
for item in known_legacy:
    v = ET.SubElement(kl_el, "value", {"type": "string"})
    v.text = item
ki_el = ET.SubElement(systray, "property", {"name": "known-items", "type": "array"})
for item in known_items:
    v = ET.SubElement(ki_el, "value", {"type": "string"})
    v.text = item

add_sep(7, style="0")
ET.SubElement(plugins, "property", {"name": "plugin-8", "type": "string", "value": "clock"})
add_sep(9, style="0")
ET.SubElement(plugins, "property", {"name": "plugin-10", "type": "string", "value": "actions"})
ET.SubElement(plugins, "property", {"name": "plugin-11", "type": "string", "value": "showdesktop"})
add_sep(12, style="0")
for pid, fname in [
    (13, "17981233141.desktop"),
    (14, "17981233142.desktop"),
    (15, "17981233143.desktop"),
    (16, "17981233144.desktop"),
]:
    add_launcher(pid, fname)
add_sep(17, style="0")
dirmenu = ET.SubElement(plugins, "property", {"name": "plugin-18", "type": "string", "value": "directorymenu"})
ET.SubElement(dirmenu, "property", {"name": "base-directory", "type": "string", "value": dir_menu_base})

tree = ET.ElementTree(root)
ET.indent(tree, space="  ")
tree.write(cfg_path, encoding="utf-8", xml_declaration=True)
PY

  # Start fresh xfconfd + panel from the updated XML
  /usr/lib64/xfce4/xfconf/xfconfd >/dev/null 2>&1 &
  sleep 1
  nohup xfce4-panel >/dev/null 2>&1 &
}

configure_xfce_panel

# 4. Create ~/.zsh_aliases (la, ll, and cs)
cat <<'EOF' > "$HOME/.zsh_aliases"
alias la='ls -lisah'
alias ll='ls -lish'

cs() {
  cd -- "${1:-$HOME}" && ll
}
EOF

# 5. Create/update ~/.zshrc (idempotent block)
ZSHRC="$HOME/.zshrc"
touch "$ZSHRC"
BLOCK_START="# >>> custom-zsh-setup >>>"
BLOCK_END="# <<< custom-zsh-setup <<<"

if ! grep -qF "$BLOCK_START" "$ZSHRC"; then
  cat <<'EOF' >> "$ZSHRC"

# >>> custom-zsh-setup >>>
bindkey "^[[1;5C" forward-word
bindkey "^[[1;5D" backward-word
source ~/.zsh_aliases
eval "$(starship init zsh)"
source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
# <<< custom-zsh-setup <<<
EOF
fi

# 6. Zed configuration (keymap.json + settings.json)
ZED_DIR="$HOME/.config/zed"
mkdir -p "$ZED_DIR"

cat <<'EOF' > "$ZED_DIR/keymap.json"
// Zed keymap
//
// For information on binding keys, see the Zed
// documentation: https://zed.dev/docs/key-bindings
//
// To see the default key bindings run `zed: open default keymap`
// from the command palette.
[
  {
    "context": "Workspace",
    "bindings": {
      // "shift shift": "file_finder::Toggle"
    }
  },
  {
    "context": "Editor && vim_mode == insert",
    "bindings": {
      // "j k": "vim::NormalBefore"
    }
  },
  {
    "context": "Editor",
    "bindings": {
      "ctrl-e": "editor::MoveToEndOfLine",
      "ctrl-u": "editor::DeleteToBeginningOfLine",
      "ctrl-w": "editor::DeleteToPreviousWordStart"
    }
  }
]
EOF

cat <<'EOF' > "$ZED_DIR/settings.json"
// Zed settings
//
// For information on how to configure Zed, see the Zed
// documentation: https://zed.dev/docs/configuring-zed
//
// To see all of Zed's default settings without changing your
// custom settings, run `zed: open default settings` from the
// command palette (cmd-shift-p / ctrl-shift-p)
{
  "project_panel": {
    "dock": "left"
  },
  "show_signature_help_after_edits": false,
  "auto_signature_help": false,
  "minimap": {
    "show": "never"
  },
  "show_completions_on_input": false,
  "show_edit_predictions": false,
  "base_keymap": "VSCode",
  "ui_font_size": 16,
  "buffer_font_size": 15,
  "theme": {
    "mode": "system",
    "light": "One Light",
    "dark": "One Dark"
  }
}
EOF

# 7. /etc/fstab VMware shared folder entry (idempotent + backup)
FSTAB_ENTRY=".host:/ /mnt/hgfs fuse.vmhgfs-fuse defaults,allow_other 0 0"
if ! grep -qF "$FSTAB_ENTRY" /etc/fstab; then
  sudo cp /etc/fstab "/etc/fstab.bak.$(date +%F-%H%M%S)"
  echo "$FSTAB_ENTRY" | sudo tee -a /etc/fstab >/dev/null
fi
sudo mkdir -p /mnt/hgfs

# 8. Install pwndbg
if curl -fsSL https://install.pwndbg.re >/dev/null 2>&1; then
  curl --proto '=https' --tlsv1.2 -LsSf 'https://install.pwndbg.re' | sh -s -- -t pwndbg-gdb
else
  mkdir -p "$HOME/tools"
  git clone https://github.com/pwndbg/pwndbg "$HOME/tools/pwndbg"
  (cd "$HOME/tools/pwndbg" && ./setup.sh)
fi

# 9. Change default shell to zsh
ZSH_PATH="$(command -v zsh)"
if [ "${SHELL:-}" != "$ZSH_PATH" ]; then
  chsh -s "$ZSH_PATH"
fi

echo "Done. Log out/in for zsh changes, then test: sudo mount -a"
