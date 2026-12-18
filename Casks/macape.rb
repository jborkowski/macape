cask "macape" do
  version "0.3.1"
  sha256 :no_check

  arch arm: "arm64", intel: "x86_64"

  url "https://github.com/jborkowski/macape/releases/download/v#{version}/Macape-v#{version}-darwin-#{arch}.zip"
  name "Macape"
  desc "Lightweight macOS key remapper"
  homepage "https://github.com/jborkowski/macape"

  depends_on macos: ">= :ventura"

  app "Macape.app"

  caveats <<~EOS
    1. Open Macape.app and grant Accessibility permission when prompted
       (System Settings -> Privacy & Security -> Accessibility).
    2. Control Macape from Spotlight (Cmd+Space):
       Start Macape, Stop Macape, Restart Macape, Quit Macape,
       Open Macape Config, Toggle Macape Login, Macape Status.
  EOS
end
