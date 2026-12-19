# Homebrew cask FlowLocal. Репозиторий сам служит тапом:
#
#   brew tap kandoapps/flowlocal https://github.com/kandoapps/flowlocal
#   brew install --cask flowlocal
#
# Версию и sha256 обновляет mac/tools/bump-cask.sh после выпуска релиза.
cask "flowlocal" do
  version "3.6"
  sha256 "5ca431ea6ba1fa06a8dfbabfa75fd729fed1b0f13519417410993c7d151ed1bb"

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
