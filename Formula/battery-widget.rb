# Source-build formula. Before installing, publish a v1.0.0 tag and replace
# SHA256_PLACEHOLDER with the SHA-256 of the release tarball:
#   curl -L https://github.com/EspetoRx/battery-widget/archive/refs/tags/v1.0.0.tar.gz | shasum -a 256
class BatteryWidget < Formula
  desc "Battery and last known location for every device in your Apple Account"
  homepage "https://github.com/EspetoRx/battery-widget"
  url "https://github.com/EspetoRx/battery-widget/archive/refs/tags/v1.0.0.tar.gz"
  sha256 "SHA256_PLACEHOLDER"
  license "MIT"

  depends_on macos: ">= :sonoma"

  def install
    system "./scripts/build-app.sh"
    prefix.install "build/BatteryWidget.app"
    (bin/"battery-widget").write <<~SH
      #!/bin/bash
      exec open -a "#{opt_prefix}/BatteryWidget.app"
    SH
  end

  def caveats
    <<~EOS
      Open the panel with:
        battery-widget

      The app is compiled on your machine and signed ad-hoc. It does not use a
      Developer ID, notarization, App Groups or WidgetKit. Upgrade with:
        brew upgrade battery-widget
    EOS
  end

  test do
    assert_predicate prefix/"BatteryWidget.app", :directory?
  end
end
