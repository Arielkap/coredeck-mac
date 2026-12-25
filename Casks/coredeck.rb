cask "coredeck" do
  version "2.3.0"
  sha256 "b12ac59e916c76e27019bb6fd8d5d30ace8343206365bd806b88565fa0ca140d"

  url "https://armako.co.uk/coredeck/CoreDeck-Installer.dmg"
  name "CoreDeck"
  desc "Apple Silicon HUD & remote Linux/VPS telemetry companion"
  homepage "https://armako.co.uk/coredeck/"

  livecheck do
    url :homepage
    regex(/v?(\d+(?:\.\d+)+)/i)
  end

  auto_updates false
  depends_on macos: :ventura
  depends_on arch: :arm64

  app "CoreDeck.app"

  zap trash: [
    "~/Library/Application Support/CoreDeck",
    "~/Library/Preferences/com.arielkap.CoreDeck.plist",
  ]
end
