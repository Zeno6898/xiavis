# Shared by the direct Duo installer and unsigned builds. Work in a private,
# disposable checkout so XcodeGen and the asset scripts cannot edit the source.
function unpack_xiavis_full() {
  local root="$1" work="$2" revision="$3"
  if [[ -n "$(git -C "$root" status --porcelain -- UpstreamPoki Integration Xiavis Poki.lock.json Scripts Package.swift Sources Tests)" ]]; then
    echo "Building committed source $revision. Local changes are only included in full --check." >&2
  fi
  mkdir "$work/layers"
  git -C "$root" archive "$revision" UpstreamPoki Integration Xiavis Poki.lock.json Scripts/poki_layers.py | tar xf - -C "$work/layers"
  git -C "$root" archive "$revision" Package.swift Sources Tests | tar xf - -C "$work"
  python3 "$work/layers/Scripts/poki_layers.py" --output "$work/UpstreamPoki"
}

function prepare_xiavis_device() {
  local edition="$1"
  export RUSTUP_TOOLCHAIN=stable
  rustup target add aarch64-apple-ios
  native/launcher/fetch-idevice.sh
  cargo build --release --locked --target aarch64-apple-ios --manifest-path native/launcher/Cargo.toml
  native/codex-voice/build.sh build aarch64-apple-ios
  if [[ "$edition" == full ]]; then python3 native/ios-app/scripts/brand-xiavis.py; fi
  native/ios-app/scripts/make-assets.sh
  xcodegen generate --spec native/ios-app/project-external.yml
}
