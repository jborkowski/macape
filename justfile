set shell := ["bash", "-euo", "pipefail", "-c"]

default:
    @just --list

test:
    swift test

lint:
    swiftformat --trailingcommas never Sources Tests
    swiftlint lint --quiet Sources Tests

build:
    swift build -c release --disable-sandbox --product Macape -Xswiftc -Osize

team:
    @defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null \
        | sed -n 's/.*teamID = \([A-Z0-9]*\);/\1/p' | head -n1

app version="": build (app-pack version)

app-pack version="":
    #!/usr/bin/env bash
    set -euo pipefail
    ver="{{version}}"
    ver="${ver:-$(git describe --tags --abbrev=0 2>/dev/null || echo "0.3.0")}"
    ver="${ver#v}"

    app="dist/Macape.app"
    macos="$app/Contents/MacOS"
    resources="$app/Contents/Resources"
    rm -rf "$app"
    mkdir -p "$macos" "$resources"

    cp ".build/release/Macape" "$macos/Macape"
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

    tmp_meta="$(mktemp -d "${TMPDIR:-/tmp}/macape-meta.XXXXXX")"
    trap 'rm -rf "$tmp_meta"' EXIT
    ls -1 "$PWD"/Sources/Macape/*.swift >"$tmp_meta/sources.txt"
    find "$PWD/.build" -ipath "*/Release/macape-p.build/*.swiftconstvalues" >"$tmp_meta/consts.txt"
    toolchain_dir="$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")"
    sdk_root="$(xcrun --show-sdk-path)"
    xcode_ver="$(xcodebuild -version | awk '/Build version/{print $3}')"

    xcrun appintentsmetadataprocessor \
        --output "$resources" \
        --toolchain-dir "$toolchain_dir" \
        --module-name Macape \
        --sdk-root "$sdk_root" \
        --xcode-version "$xcode_ver" \
        --platform-family macOS \
        --deployment-target 13.0 \
        --target-triple "$(uname -m)-apple-macos13.0" \
        --source-file-list "$tmp_meta/sources.txt" \
        --swift-const-vals-list "$tmp_meta/consts.txt" \
        --no-app-shortcuts-localization \
        --force
    test -s "$resources/Metadata.appintents/extract.actionsdata"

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
    [[ "$identity" != "Developer ID Application:"* ]] || sign_args+=(--options runtime --timestamp)

    echo "==> Team: ${team:-none} | Identity: $identity"
    codesign "${sign_args[@]}" "$app"
    codesign --verify --strict --verbose=2 "$app"
    codesign -dr - "$app"
    plutil -lint "$app/Contents/Info.plist"

start:
    open /Applications/Macape.app

stop:
    pkill -x Macape || true

restart: stop
    while pgrep -x Macape >/dev/null; do sleep 0.1; done
    open /Applications/Macape.app

install: app stop
    while pgrep -x Macape >/dev/null; do sleep 0.1; done
    rm -rf /Applications/Macape.app
    cp -R dist/Macape.app /Applications/Macape.app
    touch /Applications/Macape.app
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -f /Applications/Macape.app
    sleep 0.2
    open /Applications/Macape.app

[positional-arguments]
publish *args:
    #!/usr/bin/env bash
    set -euo pipefail
    SKIP_TESTS=0 DRAFT=0 CREATE=0 DRY_RUN=0 NOTES_FILE="" TAG=""
    usage() {
        cat <<'EOF'
    Usage: just publish [OPTIONS] [TAG]
    Options: --skip-tests | --draft | --create | --notes-file <path> | --dry-run | -h/--help
    EOF
        exit "${1:-0}"
    }
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --skip-tests) SKIP_TESTS=1; shift ;;
            --draft) DRAFT=1; CREATE=1; shift ;;
            --create) CREATE=1; shift ;;
            --notes-file)
                [[ $# -ge 2 ]] || { echo "error: --notes-file requires a path" >&2; exit 2; }
                NOTES_FILE="$2"; CREATE=1; shift 2 ;;
            --dry-run) DRY_RUN=1; shift ;;
            -h|--help) usage 0 ;;
            -*) echo "error: unknown option: $1" >&2; usage 2 ;;
            *) [[ -z "$TAG" ]] || { echo "error: unexpected argument: $1" >&2; usage 2; }; TAG="$1"; shift ;;
        esac
    done

    TAG="${TAG:-$(git describe --tags --abbrev=0 2>/dev/null || true)}"
    [[ -n "$TAG" ]] || { echo "error: no TAG provided and no git tags found" >&2; exit 1; }
    [[ "$TAG" == v* ]] || TAG="v${TAG}"

    case "$(uname -m)" in
        arm64|aarch64) ARCH_SLUG="arm64" ;;
        x86_64) ARCH_SLUG="x86_64" ;;
        *) echo "error: unsupported architecture: $(uname -m)" >&2; exit 1 ;;
    esac

    cmds=(swift shasum ditto)
    [[ "$DRY_RUN" -eq 1 ]] || cmds+=(gh)
    for cmd in "${cmds[@]}"; do
        command -v "$cmd" >/dev/null 2>&1 || { echo "error: required command not found: $cmd" >&2; exit 1; }
    done

    APP_ZIP="dist/Macape-${TAG}-darwin-${ARCH_SLUG}.zip"
    echo "==> Publishing ${TAG} (${ARCH_SLUG})"
    [[ "$SKIP_TESTS" -eq 1 ]] || just test
    just app "$TAG"

    rm -f "$APP_ZIP" "$APP_ZIP.sha256"
    ditto -c -k --keepParent dist/Macape.app "$APP_ZIP"
    (cd dist && shasum -a 256 "$(basename "$APP_ZIP")" > "$(basename "$APP_ZIP").sha256")
    ls -lh "$APP_ZIP"
    cat "$APP_ZIP.sha256"

    [[ "$DRY_RUN" -eq 0 ]] || { echo "==> Dry run complete (not uploading)"; exit 0; }
    if ! gh release view "$TAG" >/dev/null 2>&1; then
        [[ "$CREATE" -eq 1 ]] || { echo "error: release ${TAG} missing; re-run with --create" >&2; exit 1; }
        CREATE_ARGS=(release create "$TAG" --title "$TAG")
        [[ "$DRAFT" -eq 0 ]] || CREATE_ARGS+=(--draft)
        if [[ -n "$NOTES_FILE" ]]; then
            CREATE_ARGS+=(--notes-file "$NOTES_FILE")
        else
            PREV_TAG="$(git describe --tags --abbrev=0 "${TAG}^" 2>/dev/null || true)"
            NOTES="$([[ -n "$PREV_TAG" ]] && git log "${PREV_TAG}..HEAD" --pretty=format:'- %s' || echo "Release ${TAG}")"
            CREATE_ARGS+=(--notes "$NOTES")
        fi
        gh "${CREATE_ARGS[@]}"
    fi

    gh release upload "$TAG" "$APP_ZIP" "$APP_ZIP.sha256" --clobber
    echo "==> Done: https://github.com/$(gh repo view --json nameWithOwner -q .nameWithOwner)/releases/tag/${TAG}"

release version:
    #!/usr/bin/env bash
    set -euo pipefail
    ver="{{version}}"
    ver="${ver#v}"
    [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: invalid version '$ver' (expected X.Y.Z)" >&2; exit 2; }
    tag="v${ver}"

    git diff --quiet && git diff --cached --quiet \
        || { echo "error: working tree is dirty; commit changes first" >&2; exit 1; }
    ! git rev-parse -q --verify "refs/tags/${tag}" >/dev/null \
        || { echo "error: tag ${tag} already exists locally" >&2; exit 1; }
    ! git ls-remote --exit-code --tags origin "refs/tags/${tag}" >/dev/null 2>&1 \
        || { echo "error: tag ${tag} already exists on origin" >&2; exit 1; }

    notes_file="$(mktemp "${TMPDIR:-/tmp}/macape-notes.XXXXXX")"
    trap 'rm -f "$notes_file"' EXIT
    python3 - "$tag" "$(date +%Y-%m-%d)" "$notes_file" <<'PY'
    import re, sys
    tag, today, notes_path = sys.argv[1:4]
    text = open("CHANGELOG.md", encoding="utf-8").read()
    m = re.search(r"(?m)^## \[Unreleased\]\s*\n(.*?)(?=^## \[|\Z)", text, re.S)
    assert m, "error: ## [Unreleased] section missing in CHANGELOG.md"
    notes = m.group(1).strip()
    if not notes:
        sys.exit("error: ## [Unreleased] in CHANGELOG.md is empty")
    open(notes_path, "w", encoding="utf-8").write(notes + "\n")
    replacement = f"## [Unreleased]\n\n## [{tag}] - {today}\n\n{notes}\n\n"
    updated = text[:m.start()] + replacement + text[m.end():].lstrip("\n")
    open("CHANGELOG.md", "w", encoding="utf-8").write(updated)
    PY

    just test
    swiftlint lint --quiet Sources Tests

    python3 - "$ver" <<'PY'
    import re, sys
    ver = sys.argv[1]
    cask = open("Casks/macape.rb", encoding="utf-8").read()
    updated, count = re.subn(r'(^\s*version\s+)"[^"]+"', rf'\1"{ver}"', cask, count=1, flags=re.M)
    assert count == 1, "error: version line missing in Casks/macape.rb"
    open("Casks/macape.rb", "w", encoding="utf-8").write(updated)
    PY

    git add CHANGELOG.md Casks/macape.rb
    git commit -m "release: ${tag}"
    git tag "$tag"
    git push origin main "$tag"
    just publish --create --skip-tests --notes-file "$notes_file" "$tag"
    gh release view "$tag"
