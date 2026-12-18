set shell := ["bash", "-euo", "pipefail", "-c"]

default:
    @just --list

test:
    swift test

lint:
    swiftformat Sources Tests
    swiftlint lint --quiet Sources Tests

build:
    swift build -c release --disable-sandbox --product macape -Xswiftc -Osize
    swift build -c release --disable-sandbox --product macape-bar -Xswiftc -Osize

team:
    @defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null \
        | sed -n 's/.*teamID = \([A-Z0-9]*\);/\1/p' | head -n1

app version="": build (app-pack version)

app-pack version="":
    #!/usr/bin/env bash
    set -euo pipefail
    ver="{{version}}"
    if [[ -z "$ver" ]]; then
        ver="$(git describe --tags --abbrev=0 2>/dev/null || echo "0.3.0")"
    fi
    ver="${ver#v}"

    app="dist/Macape.app"
    macos="$app/Contents/MacOS"
    resources="$app/Contents/Resources"
    rm -rf "$app"
    mkdir -p "$macos" "$resources"

    cp ".build/release/macape-bar" "$macos/Macape"
    cp "Assets/AppIcon.icns" "$resources/AppIcon.icns"
    chmod 755 "$macos/Macape"

    cat >"$app/Contents/Info.plist" <<EOF
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
      <key>CFBundleDevelopmentRegion</key><string>en</string>
      <key>CFBundleExecutable</key><string>Macape</string>
      <key>CFBundleIconFile</key><string>AppIcon</string>
      <key>CFBundleIdentifier</key><string>com.jborkowski.macape</string>
      <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
      <key>CFBundleName</key><string>Macape</string>
      <key>CFBundlePackageType</key><string>APPL</string>
      <key>CFBundleShortVersionString</key><string>${ver}</string>
      <key>CFBundleVersion</key><string>${ver}</string>
      <key>LSMinimumSystemVersion</key><string>13.0</string>
      <key>LSUIElement</key><true/>
    </dict>
    </plist>
    EOF

    team="$(just team)"
    identities="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\([^"]*\)"/\1/p' || true)"

    pick_identity() {
        local prefix="$1"
        while IFS= read -r name; do
            [[ "$name" == "$prefix"* ]] || continue
            if [[ -z "$team" ]] || security find-certificate -c "$name" -p 2>/dev/null \
                | openssl x509 -noout -subject 2>/dev/null \
                | grep -qE "OU *= *${team}([,/ ]|$)"; then
                echo "$name"
                return 0
            fi
        done <<< "$identities"
        return 1
    }

    identity="$(pick_identity 'Developer ID Application:' || pick_identity 'Apple Development:' || echo '-')"
    sign_args=(--force --sign "$identity")
    if [[ "$identity" == "Developer ID Application:"* ]]; then
        sign_args+=(--options runtime --timestamp)
    fi

    echo "==> Team: ${team:-none} | Identity: $identity"
    codesign "${sign_args[@]}" "$app"
    codesign --verify --strict --verbose=2 "$app"
    codesign -dr - "$app"
    plutil -lint "$app/Contents/Info.plist"

install: app
    pkill -x Macape || true
    while pgrep -x Macape >/dev/null; do sleep 0.1; done
    rm -rf /Applications/Macape.app
    cp -R dist/Macape.app /Applications/Macape.app
    touch /Applications/Macape.app
    sleep 0.2
    open /Applications/Macape.app
