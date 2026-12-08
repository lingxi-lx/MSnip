cask "msnip" do
  arch arm: "arm64", intel: "x86_64"

  version "1.2.5"
  sha256 arm:   "ac20bad99d602790a06cbe7c8ca916660d8fe995f7813ec6e136162cd49ffb96",
         intel: "4e2af74bab64e472e7deac5b7df8b58ce6f0231c88a176e2ba36e6289ec75dd1"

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
