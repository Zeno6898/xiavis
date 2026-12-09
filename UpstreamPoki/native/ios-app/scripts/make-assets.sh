#!/bin/bash
# Builds the app and activity catalogs from Xia's original artwork. Run before XcodeGen on macOS.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
BRAND="$HERE/Poki/BrandArt"
ICON="$BRAND/XiaIcon.png"
MARK="$BRAND/XiaMark.png"
meta='{"info":{"version":1,"author":"xiaminger"}}'

catalog() { rm -rf "$1"; mkdir -p "$1"; echo "$meta" > "$1/Contents.json"; }
image_set() {
  local catalog_path="$1" name="$2" source="$3" pixels="${4:-}"
  local directory="$catalog_path/$name.imageset"
  mkdir -p "$directory"
  if [[ -n "$pixels" ]]; then
    sips -Z "$pixels" "$source" --out "$directory/mark@3x.png" >/dev/null
  else
    cp "$source" "$directory/mark@3x.png"
  fi
  echo '{"images":[{"filename":"mark@3x.png","idiom":"universal","scale":"3x"}],"info":{"version":1,"author":"xiaminger"}}' > "$directory/Contents.json"
}

APP="$HERE/Poki/Assets.xcassets"
catalog "$APP"
mkdir -p "$APP/AppIcon.appiconset"
cp "$ICON" "$APP/AppIcon.appiconset/icon-1024.png"
echo '{"images":[{"filename":"icon-1024.png","idiom":"universal","platform":"ios","size":"1024x1024"},{"appearances":[{"appearance":"luminosity","value":"dark"}],"filename":"icon-1024.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"version":1,"author":"xiaminger"}}' > "$APP/AppIcon.appiconset/Contents.json"
mkdir -p "$APP/AccentColor.colorset"
echo '{"colors":[{"idiom":"universal","color":{"color-space":"srgb","components":{"red":"0x20","green":"0x84","blue":"0xFD","alpha":"1.000"}}}],"info":{"version":1,"author":"xiaminger"}}' > "$APP/AccentColor.colorset/Contents.json"
# Existing catalog keys are kept for shared view code. The images are Xia's own artwork.
image_set "$APP" Bear "$ICON" 360
image_set "$APP" PokiIcon "$ICON" 192
image_set "$APP" XiaMark "$MARK"
# Provider logos (Poki/ProviderIcons, see its README) as vector template images.
logos() {
  for svg in "$HERE"/Poki/ProviderIcons/*.svg; do
    name="Provider-$(basename "$svg" .svg)"
    mkdir -p "$1/$name.imageset"
    cp "$svg" "$1/$name.imageset/logo.svg"
    echo '{"images":[{"filename":"logo.svg","idiom":"universal"}],"info":{"version":1,"author":"poki"},"properties":{"preserves-vector-representation":true,"template-rendering-intent":"template"}}' > "$1/$name.imageset/Contents.json"
  done
}
logos "$APP"
# Connectors' own marks (Poki/ConnectorIcons) in their colours, as vectors: name.svg, with
# name-dark.svg for Dark Mode where the company draws the mark for a dark ground.
for svg in "$HERE"/Poki/ConnectorIcons/*.svg; do
  base="$(basename "$svg" .svg)"
  case "$base" in *-dark) continue ;; esac
  set="$APP/Connector-$base.imageset"
  mkdir -p "$set"
  cp "$svg" "$set/mark.svg"
  if [ -f "$HERE/Poki/ConnectorIcons/$base-dark.svg" ]; then
    cp "$HERE/Poki/ConnectorIcons/$base-dark.svg" "$set/mark-dark.svg"
    echo '{"images":[{"filename":"mark.svg","idiom":"universal"},{"appearances":[{"appearance":"luminosity","value":"dark"}],"filename":"mark-dark.svg","idiom":"universal"}],"info":{"version":1,"author":"poki"},"properties":{"preserves-vector-representation":true,"template-rendering-intent":"original"}}' > "$set/Contents.json"
  else
    echo '{"images":[{"filename":"mark.svg","idiom":"universal"}],"info":{"version":1,"author":"poki"},"properties":{"preserves-vector-representation":true,"template-rendering-intent":"original"}}' > "$set/Contents.json"
  fi
done
# A connector whose company publishes only its full logo, as a picture: name.png in Poki/ConnectorIcons.
for png in "$HERE"/Poki/ConnectorIcons/*.png; do
  set="$APP/Connector-$(basename "$png" .png).imageset"
  mkdir -p "$set"
  cp "$png" "$set/logo.png"
  echo '{"images":[{"filename":"logo.png","idiom":"universal"}],"info":{"version":1,"author":"poki"}}' > "$set/Contents.json"
done
# Proxy apps' own App Store icons (Poki/ProxyIcons, see its README) beside their names in Setup.
for png in "$HERE"/Poki/ProxyIcons/*.png; do
  name="Proxy-$(basename "$png" .png)"
  mkdir -p "$APP/$name.imageset"
  cp "$png" "$APP/$name.imageset/icon@3x.png"
  echo '{"images":[{"filename":"icon@3x.png","idiom":"universal","scale":"3x"}],"info":{"version":1,"author":"poki"}}' > "$APP/$name.imageset/Contents.json"
done
# Apps' own App Store icons (Poki/AppIcons) are not in the catalogue: the build copies the PNGs into
# the app and AppIconStore reads them there, so a stale catalogue cannot drop one.

# Existing activity layouts request size variants under these keys.
activity_marks() {
  local state name
  for state in ready thinking phone checking needs turn done tripped paused; do
    name="ActivityBear-$state"
    image_set "$1" "$name" "$MARK" 408
    image_set "$1" "${name}Compact" "$MARK" 81
    image_set "$1" "${name}Small" "$MARK" 66
  done
}
activity_marks "$APP"

# The launch screen (Poki/LaunchArt/README.md). Layered so the worst case is still the right ground:
# - the storyboard's own ground is a system colour, which iOS draws in the right appearance with no
#   asset catalogue at all;
# - over it, the paper (LaunchGround), the light and the word come from the catalogue with a Dark
#   Mode version each, under names that carry the pictures' version. SplashBoard has drawn a launch
#   screen from an app's older catalogue after an update (#536): a versioned name it does not find
#   leaves the ground, never an older or a light picture;
# - Xia's mark, the same in both appearances, stays a loose PNG, at 2x.
# The loose word, dark word and light stay for the welcome's hello and the tests.
LAUNCH="$HERE/Poki/LaunchArt"
LAUNCH_IMAGES="$HERE/Poki/LaunchImages"
rm -rf "$LAUNCH_IMAGES"
mkdir -p "$LAUNCH_IMAGES"
cp "$LAUNCH/LaunchBackdrop.png" "$LAUNCH_IMAGES/LaunchBackdrop.png"
swift "$HERE/scripts/make-launch-art.swift" --wordmark "$HERE/Shared/Fonts/AlloRounded-Bold.ttf" \
  "$LAUNCH_IMAGES/LaunchWordmark@3x.png" "$LAUNCH_IMAGES/LaunchWordmarkDark@3x.png"
sips -Z 360 "$MARK" --out "$LAUNCH_IMAGES/LaunchBear@2x.png" >/dev/null
LAUNCH_GROUND='"red":"0xF5","green":"0xF7","blue":"0xFA"'
LAUNCH_GROUND_DARK='"red":"0x05","green":"0x07","blue":"0x0D"'
LAUNCH_VERSION="$(cat "$LAUNCH/LaunchBackdrop.png" "$LAUNCH/LaunchBackdropDark.png" "$LAUNCH_IMAGES/LaunchWordmark@3x.png" \
  "$LAUNCH_IMAGES/LaunchWordmarkDark@3x.png" <(echo "$LAUNCH_GROUND $LAUNCH_GROUND_DARK") | shasum | cut -c1-10)"
dark='"appearances":[{"appearance":"luminosity","value":"dark"}],'
mkdir -p "$APP/LaunchBackdrop-$LAUNCH_VERSION.imageset" "$APP/LaunchWord-$LAUNCH_VERSION.imageset" "$APP/LaunchGround-$LAUNCH_VERSION.colorset"
cp "$LAUNCH/LaunchBackdrop.png" "$APP/LaunchBackdrop-$LAUNCH_VERSION.imageset/light.png"
cp "$LAUNCH/LaunchBackdropDark.png" "$APP/LaunchBackdrop-$LAUNCH_VERSION.imageset/dark.png"
echo "{\"images\":[{\"filename\":\"light.png\",\"idiom\":\"universal\",\"scale\":\"1x\"},{$dark\"filename\":\"dark.png\",\"idiom\":\"universal\",\"scale\":\"1x\"}],\"info\":{\"version\":1,\"author\":\"poki\"}}" > "$APP/LaunchBackdrop-$LAUNCH_VERSION.imageset/Contents.json"
cp "$LAUNCH_IMAGES/LaunchWordmark@3x.png" "$APP/LaunchWord-$LAUNCH_VERSION.imageset/light@3x.png"
cp "$LAUNCH_IMAGES/LaunchWordmarkDark@3x.png" "$APP/LaunchWord-$LAUNCH_VERSION.imageset/dark@3x.png"
echo "{\"images\":[{\"filename\":\"light@3x.png\",\"idiom\":\"universal\",\"scale\":\"3x\"},{$dark\"filename\":\"dark@3x.png\",\"idiom\":\"universal\",\"scale\":\"3x\"}],\"info\":{\"version\":1,\"author\":\"poki\"}}" > "$APP/LaunchWord-$LAUNCH_VERSION.imageset/Contents.json"
echo "{\"colors\":[{\"idiom\":\"universal\",\"color\":{\"color-space\":\"srgb\",\"components\":{$LAUNCH_GROUND,\"alpha\":\"1.000\"}}},{$dark\"idiom\":\"universal\",\"color\":{\"color-space\":\"srgb\",\"components\":{$LAUNCH_GROUND_DARK,\"alpha\":\"1.000\"}}}],\"info\":{\"version\":1,\"author\":\"poki\"}}" > "$APP/LaunchGround-$LAUNCH_VERSION.colorset/Contents.json"
sed "s/__V__/$LAUNCH_VERSION/g" "$LAUNCH/LaunchScreen.storyboard" > "$HERE/Poki/LaunchScreen.storyboard"
echo "launch pictures version $LAUNCH_VERSION"

WIDGET="$HERE/PokiWidgets/Assets.xcassets"
catalog "$WIDGET"
image_set "$WIDGET" Bear "$ICON" 360
activity_marks "$WIDGET"
# The calling agent's logo on the Live Activity.
logos "$WIDGET"
echo "assets in $APP and $WIDGET"
