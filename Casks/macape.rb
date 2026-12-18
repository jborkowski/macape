cask "macape" do
  version "0.3.0"
  sha256 :no_check

  arch arm: "arm64", intel: "x86_64"

  url "https://github.com/jborkowski/macape/releases/download/v#{version}/Macape-v#{version}-darwin-#{arch}.zip"
  name "Macape"
  desc "QMK-grade home-row modifiers for macOS"
  homepage "https://github.com/jborkowski/macape"

  depends_on macos: ">= :ventura"

  app "Macape.app"

  caveats <<~EOS
    1. Open Macape.app and grant Accessibility permission when prompted
       (System Settings -> Privacy & Security -> Accessibility).
    2. Optionally enable "Open at Login" from the menu bar icon.
    3. Copy example config if you want custom bindings:
         mkdir -p ~/.config/macape
         curl -fsSL https://raw.githubusercontent.com/jborkowski/macape/main/macape.conf.example -o ~/.config/macape/macape.conf
  EOS
end
