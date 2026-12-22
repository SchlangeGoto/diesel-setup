#!/bin/bash
# Sync the Caelestia colour schemes into the local IntelliJ-platform theme
# plugins (IntelliJ IDEA, PyCharm, and any other JetBrains IDE that has the
# Caelestia theme plugins installed).
#
# Two themes are installed side by side:
#   - Caelestia          (original Caelestia look)
#   - Caelestia Islands  (Islands-Dark-style readability, Caelestia palette)
set -euo pipefail

STATE="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/theme"
JETBRAINS_DATA="${XDG_DATA_HOME:-$HOME/.local/share}/JetBrains"
JETBRAINS_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/JetBrains"

for file in \
    caelestia-intellij-theme.json \
    caelestia-intellij-editorscheme.xml \
    caelestia-islands-intellij-theme.json \
    caelestia-islands-intellij-editorscheme.xml
do
    if [[ ! -f "$STATE/$file" ]]; then
        echo "error: Caelestia JetBrains templates have not been rendered yet ($file missing)" >&2
        exit 1
    fi
done

install_if_changed() {
    local src="$1"
    local dst="$2"
    if [[ -f "$dst" ]] && cmp -s "$src" "$dst"; then
        return 0
    fi
    local tmp="${dst}.tmp.$$"
    cp "$src" "$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$dst"
}

ensure_live_reload() {
    local product="$1"
    local classes_dir="$2"
    local islands_classes_dir="$3"
    local live_plugin="$JETBRAINS_DATA/$product/LivePlugin"
    local script_dir="$JETBRAINS_CONFIG/$product/live-plugins/reload-theme"
    local script="$script_dir/plugin.groovy"

    # Only install for IDEs that already have LivePlugin.
    [[ -d "$live_plugin" ]] || return 0

    mkdir -p "$script_dir"
    local tmp="$script_dir/.plugin.groovy.tmp"
    cat > "$tmp" <<'GROOVY'
import com.intellij.ide.plugins.DynamicPlugins
import com.intellij.ide.plugins.PluginManagerCore
import com.intellij.ide.ui.LafManager
import com.intellij.openapi.extensions.PluginId
import com.intellij.openapi.application.ApplicationManager
import java.nio.file.*
import java.time.LocalTime
import java.time.format.DateTimeFormatter

def themes = [
    caelestia: [
        name: "Caelestia",
        providerId: "caelestia.theme",
        pluginId: "com.caelestia.theme",
        json: "caelestia.theme.json",
        xml: "caelestia.theme.xml"
    ],
    islands: [
        name: "Caelestia Islands",
        providerId: "caelestia.islands.theme",
        pluginId: "com.caelestia.islands.theme",
        json: "caelestia-islands.theme.json",
        xml: "caelestia-islands.theme.xml"
    ]
]

def watchPaths = [
    caelestia: Paths.get("__WATCH_DIR_CAELESTIA__"),
    islands: Paths.get("__WATCH_DIR_ISLANDS__")
]

def watcher = FileSystems.default.newWatchService()
def dirThemeKeys = [:]
watchPaths.each { themeKey, path ->
    if (Files.isDirectory(path)) {
        path.register(
            watcher,
            StandardWatchEventKinds.ENTRY_MODIFY,
            StandardWatchEventKinds.ENTRY_CREATE,
            StandardWatchEventKinds.ENTRY_DELETE
        )
        dirThemeKeys[path.toAbsolutePath().normalize()] = themeKey
    }
}

println "Auto-reloader active. Watching: ${watchPaths.values()}"

def reloadTheme = { String themeKey ->
    def theme = themes[themeKey]
    if (theme == null) {
        println "Unknown theme key '${themeKey}'."
        return
    }
    def active = LafManager.getInstance().currentUIThemeLookAndFeel
    if (active == null || (active.name != theme.name && active.id != theme.providerId)) {
        println "Skipping reload for inactive theme '${theme.name}' (active: '${active?.name ?: 'unknown'}')."
        return
    }

    def dynamicPlugins = DynamicPlugins.INSTANCE
    def pluginId = PluginId.getId(theme.pluginId)
    def pluginDescriptor = PluginManagerCore.findPlugin(pluginId)
    if (pluginDescriptor == null) {
        println "Plugin ID '${theme.pluginId}' not found."
        return
    }

    // IntelliJ 2026.3 removed DynamicPlugins.UnloadPluginOptions and made
    // loadPlugin take a nullable Project. Resolve both APIs reflectively so
    // the same script keeps working across IDE versions.
    def unloadOne = dynamicPlugins.class.methods.find { it.name == 'unloadPlugin' && it.parameterCount == 1 }
    def unloadTwo = dynamicPlugins.class.methods.find { it.name == 'unloadPlugin' && it.parameterCount == 2 }
    boolean unloaded = false
    if (unloadOne != null) {
        unloaded = unloadOne.invoke(dynamicPlugins, [pluginDescriptor] as Object[]) as boolean
    } else if (unloadTwo != null) {
        def optionsType = unloadTwo.parameterTypes[1]
        def options = optionsType.getDeclaredConstructor().newInstance()
        unloaded = unloadTwo.invoke(dynamicPlugins, [pluginDescriptor, options] as Object[]) as boolean
    }

    if (!unloaded) {
        println "Failed to unload theme plugin '${theme.pluginId}'."
        return
    }

    def loadOne = dynamicPlugins.class.methods.find { it.name == 'loadPlugin' && it.parameterCount == 1 }
    def loadTwo = dynamicPlugins.class.methods.find { it.name == 'loadPlugin' && it.parameterCount == 2 }
    boolean loaded = false
    if (loadOne != null) {
        loaded = loadOne.invoke(dynamicPlugins, [pluginDescriptor] as Object[]) as boolean
    } else if (loadTwo != null) {
        loaded = loadTwo.invoke(dynamicPlugins, [pluginDescriptor, null] as Object[]) as boolean
    }
    if (loaded) {
        def now = LocalTime.now().format(DateTimeFormatter.ofPattern('HH:mm:ss'))
        println "Theme '${theme.name}' auto-reloaded successfully at ${now}"
    } else {
        println "Failed to load theme plugin '${theme.pluginId}'."
    }
}

new Thread({
    while (true) {
        def changedThemes = new HashSet<String>()
        def processKey = { key ->
            def watchable = key.watchable()
            def normalized = (watchable instanceof Path) ? watchable.toAbsolutePath().normalize() : watchable
            def themeKey = dirThemeKeys[normalized]
            if (themeKey != null) {
                def theme = themes[themeKey]
                for (def event : key.pollEvents()) {
                    if (event.kind() == StandardWatchEventKinds.OVERFLOW) continue
                    def filename = event.context()?.toString()
                    if (filename == theme.json || filename == theme.xml) {
                        changedThemes.add(themeKey)
                    }
                }
            }
            key.reset()
        }
        processKey(watcher.take())
        Thread.sleep(300)
        while (true) {
            def extra = watcher.poll()
            if (extra == null) break
            processKey(extra)
        }
        if (!changedThemes.isEmpty()) {
            ApplicationManager.application.invokeLater {
                try {
                    changedThemes.each { themeKey -> reloadTheme(themeKey) }
                } catch (Throwable t) {
                    println "Theme auto-reload failed: ${t}"
                }
            }
        }
    }
}).start()
GROOVY

    sed -i \
        -e "s|__WATCH_DIR_CAELESTIA__|$classes_dir|g" \
        -e "s|__WATCH_DIR_ISLANDS__|$islands_classes_dir|g" \
        "$tmp"
    chmod 644 "$tmp"
    if [[ -f "$script" ]] && cmp -s "$tmp" "$script"; then
        rm -f "$tmp"
        return 0
    fi
    mv "$tmp" "$script"
    echo "  ✓ live reload watcher updated: $product"
}

ensure_islands_plugin() {
    local source_classes="$1"
    local target_classes="$2"
    local meta_dir="$target_classes/META-INF"
    local plugin_xml="$meta_dir/plugin.xml"
    local tmp="$meta_dir/.plugin.xml.tmp"

    mkdir -p "$meta_dir"
    for icon in pluginIcon.svg pluginIcon_dark.svg; do
        if [[ -f "$source_classes/META-INF/$icon" ]]; then
            install_if_changed "$source_classes/META-INF/$icon" "$meta_dir/$icon"
        fi
    done

    cat > "$tmp" <<'XML'
<idea-plugin>
  <id>com.caelestia.islands.theme</id>
  <name>Caelestia Islands Theme</name>
  <version>1.0.0</version>
  <vendor>SchlangeGoto</vendor>

  <depends>com.intellij.modules.platform</depends>

  <extensions defaultExtensionNs="com.intellij">
    <themeProvider id="caelestia.islands.theme" path="/caelestia-islands.theme.json"/>
  </extensions>
</idea-plugin>
XML

    chmod 644 "$tmp"
    if [[ -f "$plugin_xml" ]] && cmp -s "$tmp" "$plugin_xml"; then
        rm -f "$tmp"
        return 0
    fi
    mv "$tmp" "$plugin_xml"
}

mode="${SCHEME_MODE:-$(caelestia scheme get -m 2>/dev/null || echo dark)}"
case "$mode" in
    light)
        dark=false
        parent_theme="Islands Light"
        parent_scheme="Default"
        ;;
    *)
        dark=true
        parent_theme="Islands Dark"
        parent_scheme="Darcula"
        ;;
esac

# Render the final theme files once; per-product installs only write files whose
# contents actually changed, so the IDE watchers are not spammed on every sync.
TMP_RENDER_DIR="$(mktemp -d "${TMPDIR:-/tmp}/caelestia-jetbrains.XXXXXX")"
trap 'rm -rf "$TMP_RENDER_DIR"' EXIT

sed -e "s/__DARK_MODE__/$dark/g" -e "s/__PARENT_THEME__/$parent_theme/g" \
    "$STATE/caelestia-intellij-theme.json" > "$TMP_RENDER_DIR/caelestia.theme.json"
sed -e "s/__PARENT_SCHEME__/$parent_scheme/g" \
    "$STATE/caelestia-intellij-editorscheme.xml" > "$TMP_RENDER_DIR/caelestia.theme.xml"
sed -e "s/__DARK_MODE__/$dark/g" -e "s/__PARENT_THEME__/$parent_theme/g" \
    "$STATE/caelestia-islands-intellij-theme.json" > "$TMP_RENDER_DIR/caelestia-islands.theme.json"

# Resolve the Caelestia Islands syntax palette from the live Caelestia scheme.
# The template uses ci_* placeholders for syntax roles; derive them from the
# current palette (hue kept, lightness/saturation tuned for Islands-like
# readability) so theme changes still propagate automatically.
SCHEME_JSON="${XDG_STATE_HOME:-$HOME/.local/state}/caelestia/scheme.json"
python3 - "$STATE/caelestia-islands-intellij-editorscheme.xml" "$TMP_RENDER_DIR/caelestia-islands.theme.xml" "$SCHEME_JSON" "$parent_scheme" <<'PY'
import colorsys
import json
import re
import sys

src_path, dst_path, scheme_path, parent_scheme = sys.argv[1:5]
with open(scheme_path) as f:
    scheme = json.load(f)
cols = scheme.get("colours", {})
mode = scheme.get("mode", "dark")

FALLBACKS = {
    "green": ("green", "primary", "tertiary"),
    "success": ("success", "green", "tertiary"),
    "teal": ("teal", "sky", "blue"),
    "blue": ("blue", "sapphire", "primary"),
    "red": ("red", "mauve", "pink"),
    "tertiary": ("tertiary", "error", "primary"),
}

DARK_TARGETS = {
    "ci_keyword": ("green", 0.68, 0.90),
    "ci_string": ("success", 0.58, 0.38),
    "ci_number": ("teal", 0.68, 0.62),
    "ci_function": ("blue", 0.68, 0.80),
    "ci_field": ("red", 0.64, 0.65),
    "ci_annotation": ("tertiary", 0.66, 0.80),
    "ci_escape": ("green", 0.72, 0.90),
    "ci_doc": ("success", 0.50, 0.30),
    "ci_doctag": ("success", 0.65, 0.45),
}
LIGHT_TARGETS = {
    "ci_keyword": ("green", 0.40, 0.85),
    "ci_string": ("success", 0.36, 0.45),
    "ci_number": ("teal", 0.40, 0.65),
    "ci_function": ("blue", 0.40, 0.80),
    "ci_field": ("red", 0.38, 0.65),
    "ci_annotation": ("tertiary", 0.40, 0.80),
    "ci_escape": ("green", 0.44, 0.85),
    "ci_doc": ("success", 0.34, 0.35),
    "ci_doctag": ("success", 0.30, 0.50),
}

def pick(base):
    for name in FALLBACKS.get(base, (base,)):
        if name in cols:
            return cols[name]
    return cols.get("primary", "ffffff")

def to_rgb(hx):
    return [int(hx[i:i+2], 16) / 255 for i in (0, 2, 4)]

def from_rgb(rgb):
    return "".join(f"{max(0, min(255, round(v * 255))):02x}" for v in rgb)

def luminance(hx):
    rgb = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in to_rgb(hx)]
    return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]

def contrast(a, b):
    l1, l2 = sorted((luminance(a), luminance(b)), reverse=True)
    return (l1 + 0.05) / (l2 + 0.05)

def adjust(hx, target_l, target_s, bg):
    h, _l, _s = colorsys.rgb_to_hls(*to_rgb(hx))
    dark_bg = luminance(bg) < 0.5
    l = target_l
    out = from_rgb(colorsys.hls_to_rgb(h, l, target_s))
    # Guarantee readable contrast even for unusual palettes.
    for _ in range(40):
        if contrast(out, bg) >= 4.8:
            break
        l += 0.02 if dark_bg else -0.02
        l = max(0.05, min(0.95, l))
        out = from_rgb(colorsys.hls_to_rgb(h, l, target_s))
    return out

bg = cols.get("surface", "000000")
targets = LIGHT_TARGETS if mode == "light" else DARK_TARGETS
derived = {
    "ci_text": cols.get("onSurface", "ffffff"),
    "ci_type": cols.get("secondary", cols.get("onSurface", "ffffff")),
    "ci_comment": cols.get("outline", cols.get("onSurfaceVariant", "888888")),
    "ci_punct": cols.get("onSurfaceVariant", cols.get("onSurface", "cccccc")),
    "ci_operator": cols.get("onSurface", "ffffff"),
    "ci_error": cols.get("error", "ff5555"),
}
for token, (base, tl, ts) in targets.items():
    derived[token] = adjust(pick(base), tl, ts, bg)

text = open(src_path).read()
text = text.replace("__PARENT_SCHEME__", parent_scheme)
text = re.sub(
    r"\{\{\s*(ci_[a-z]+)\.hex\s*\}\}",
    lambda m: derived.get(m.group(1), m.group(0)),
    text,
)
leftover = re.findall(r"\{\{[^}]*\}\}", text)
if leftover:
    raise SystemExit(f"unresolved placeholders in Caelestia Islands scheme: {sorted(set(leftover))[:5]}")
with open(dst_path, "w") as f:
    f.write(text)
PY

found=0

while IFS= read -r classes_dir; do
    theme_dir="$(dirname "$classes_dir")"
    product_dir="$(dirname "$theme_dir")"
    product="$(basename "$product_dir")"

    # Original Caelestia theme.
    install_if_changed "$TMP_RENDER_DIR/caelestia.theme.json" "$classes_dir/caelestia.theme.json"
    install_if_changed "$TMP_RENDER_DIR/caelestia.theme.xml" "$classes_dir/caelestia.theme.xml"

    # Caelestia Islands theme (Islands-Dark readability with Caelestia palette).
    islands_dir="$product_dir/Caelestia Islands"
    islands_classes="$islands_dir/classes"
    mkdir -p "$islands_classes"
    ensure_islands_plugin "$classes_dir" "$islands_classes"

    install_if_changed "$TMP_RENDER_DIR/caelestia-islands.theme.json" "$islands_classes/caelestia-islands.theme.json"
    install_if_changed "$TMP_RENDER_DIR/caelestia-islands.theme.xml" "$islands_classes/caelestia-islands.theme.xml"

    # The IDE sometimes stores a partial copy of the editor scheme. It only
    # contains stale file-status colours, so let the plugin schemes provide them.
    for scheme_name in "Caelestia" "Caelestia Islands"; do
        user_scheme="$JETBRAINS_CONFIG/$product/colors/_@user_${scheme_name}.icls"
        if [[ -f "$user_scheme" ]]; then
            mv "$user_scheme" "$user_scheme.caelestia-backup"
        fi
    done

    # Remove the old separate Islands watcher; one combined watcher now reloads
    # only whichever theme is currently active.
    old_islands_script_dir="$JETBRAINS_CONFIG/$product/live-plugins/reload-theme-islands"
    if [[ -f "$old_islands_script_dir/plugin.groovy" ]]; then
        rm -rf "$old_islands_script_dir"
        echo "  ✓ removed old separate live reload watcher: $product"
    fi

    ensure_live_reload "$product" "$classes_dir" "$islands_classes"

    echo "  ✓ $product ($classes_dir)"
    echo "    + Caelestia Islands ($islands_classes)"
    found=1
done < <(find "$JETBRAINS_DATA" -maxdepth 4 -type d -path '*/Caelestia/classes' 2>/dev/null | sort)

if [[ "$found" -eq 0 ]]; then
    echo "No Caelestia theme plugin found under $JETBRAINS_DATA" >&2
    echo "Install the plugin into an IDE first." >&2
    exit 1
fi

echo
echo "Done. JetBrains IDEs with the reload-theme LivePlugin script reload live;"
echo "only the currently active Caelestia theme is reloaded."
