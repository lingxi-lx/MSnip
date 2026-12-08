cask "msnip" do
  arch arm: "arm64", intel: "x86_64"

  version "1.2.3"
  sha256 arm:   "49f917dc242922603ec5d6611c8b17f11772a3c906b827a2723f81a90c9b61e9",
         intel: "0f595b31835295933f1fa403699cdd3e4289ce377a0b2f3e0ae5fc57e523ddd0"

  url "https://github.com/xy-tuoren/MSnip/releases/download/v#{version}/MSnip-v#{version}-macOS-#{arch}.zip"
  name "MSnip"
  name "麦截"
  desc "Screenshot, annotation, pinning, recording, OCR and translation tool"
  homepage "https://github.com/xy-tuoren/MSnip"

  depends_on macos: :sonoma

  app "MSnip.app"

  postflight_steps do
    run "/usr/bin/xattr",
        args:           ["-dr", "com.apple.quarantine", "{{appdir}}/MSnip.app"],
        writable_paths: ["MSnip.app"],
        writable_base:  :appdir
  end

  zap trash: [
    "~/Library/Application Support/MSnip",
    "~/Library/Caches/top.xy.msnip",
    "~/Library/LaunchAgents/top.xy.msnip.launch.plist",
  ]
end
