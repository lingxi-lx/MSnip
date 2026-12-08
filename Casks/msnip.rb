cask "msnip" do
  arch arm: "arm64", intel: "x86_64"

  version "1.2.4"
  sha256 arm:   "4b78e7f057865b934049aee3067cc1df2c7f25141982c31caa266e7e1d0864d7",
         intel: "1b76a6d2a4f7f6febf5876c7fbb908ba4a0cf87d5f51e8de1fae9038c319eaac"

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
