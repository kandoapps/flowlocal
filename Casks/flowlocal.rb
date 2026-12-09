# Homebrew cask FlowLocal. Репозиторий сам служит тапом:
#
#   brew tap kandoapps/flowlocal https://github.com/kandoapps/flowlocal
#   brew install --cask flowlocal
#
# Версию и sha256 обновляет mac/tools/bump-cask.sh после выпуска релиза.
cask "flowlocal" do
  version "3.4"
  sha256 "acc499016fcf3293b6201a64a27215a2388a8fbed99e0628e70e4be74c4b034c"

  url "https://github.com/kandoapps/flowlocal/releases/download/v#{version}/FlowLocal-#{version}.dmg"
  name "FlowLocal"
  desc "Local voice dictation: hold a key, speak, text appears where you type"
  homepage "https://kandoapps.github.io/flowlocal/"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Обновляется само (Настройки → Система → Обновления).
  auto_updates true
  depends_on macos: :sonoma

  app "FlowLocal.app"

  zap trash: [
    "~/Library/Application Support/FlowLocal",
    "~/Library/Logs/FlowLocal.log",
    "~/Library/Preferences/com.flowlocal.mac.plist",
  ]

  # Подписано своим сертификатом, без нотаризации Apple.
  caveats <<~EOS
    При первом запуске macOS скажет, что не может проверить разработчика.
    Откройте «Системные настройки → Конфиденциальность и безопасность»
    и нажмите «Всё равно открыть» — один раз.
  EOS
end
