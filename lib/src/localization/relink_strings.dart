enum RelinkLanguage {
  russian('ru', 'Русский'),
  english('en', 'English');

  const RelinkLanguage(this.code, this.label);
  final String code, label;

  static RelinkLanguage? fromCode(Object? value) =>
      values.where((language) => language.code == value).firstOrNull;
}

RelinkLanguage activeLanguage = RelinkLanguage.russian;

final _placeholder = RegExp(r'\{(\d+)\}');

String tr(TextId id, [List<Object?> arguments = const []]) {
  final template = switch (activeLanguage) {
    RelinkLanguage.russian => id.russian,
    RelinkLanguage.english => id.english,
  };
  if (arguments.isEmpty) return template;
  return template.replaceAllMapped(_placeholder, (match) {
    return '${arguments[int.parse(match[1]!)]}';
  });
}

enum TextId {
  vpnPermissionRequired(
    'Разрешите добавление VPN-конфигурации в системе.',
    'Allow the system to add the VPN configuration.',
  ),
  macVpnInfo('Как работает VPN', 'How VPN works'),
  macVpnDetails(
    'При подключении Sky Relink запускает системный osascript. Через него macOS запрашивает права администратора для встроенного помощника RelinkNetwork. Пароль обрабатывает macOS.\n\nПомощник создаёт туннель и временно меняет маршруты и DNS. При отключении он освобождает их и завершает работу. Постоянная служба не устанавливается.\n\nУправлять подключением можно через значок Sky Relink в строке меню или через Dock. В системном списке VPN эта сборка не отображается.',
    'When you connect, Sky Relink runs the system osascript tool. macOS asks for administrator access for the bundled RelinkNetwork helper and handles your password.\n\nThe helper creates the tunnel and temporarily sets routes and DNS. It releases them and exits when you disconnect. No permanent service is installed.\n\nControl the connection from the Sky Relink menu bar icon or the Dock. This build does not appear in the system VPN list.',
  ),
  macAdminRequired(
    'Разрешите Sky Relink настроить туннель в окне администратора macOS.',
    'Allow Sky Relink to set up the tunnel in the macOS administrator prompt.',
  ),
  appRoutes('Правила приложений', 'App routing'),
  onlyCheckedVpn(
    'Только отмеченные приложения используют VPN.',
    'Only selected apps use the VPN.',
  ),
  checkedDirect(
    'Отмеченные приложения выходят напрямую.',
    'Selected apps connect directly.',
  ),
  findApp('Название или пакет приложения', 'App name or package'),
  endpointDnsFailed(
    'Не удалось определить адрес сервера.',
    'Could not resolve the server address.',
  ),
  checkRefused('Соединение отклонено.', 'The connection was refused.'),
  checkTimedOut('Истекло время ожидания ответа.', 'The request timed out.'),
  noProbeResponse(
    'Проверочные сайты не ответили через профиль.',
    'The check sites did not respond through this profile.',
  ),
  noPhysicalNetwork('Ожидаем подключения к сети', 'Waiting for a network'),
  probeDetails('{0} · {1} мс', '{0} · {1} ms'),
  otherProfiles('Все профили', 'All profiles'),
  androidVpnFailure(
    'Не удалось запустить VPN ({0}).',
    'Could not start VPN ({0}).',
  ),
  androidUnsupported(
    'Этот протокол пока недоступен на устройстве.',
    'This protocol is not available on this device yet.',
  ),
  addProfile('Добавить профиль', 'Add profile'),
  selectedMobileProfile('Текущий профиль', 'Current profile'),
  profileLibraryHint(
    'Добавьте подписку или отдельный профиль.',
    'Add a subscription or an individual profile.',
  ),
  scanQr('Сканировать QR-код', 'Scan QR code'),
  openCameraSettings(
    'Разрешите доступ к камере в настройках приложения.',
    'Allow camera access in app settings.',
  ),
  cameraUnavailable('Не удалось открыть камеру.', 'Could not open the camera.'),
  profileSource('Ссылка или конфигурация', 'Link or configuration'),
  mobileTunnelUnavailable(
    'В этой сборке доступны импорт и выбор профилей. Мобильный туннель пока недоступен.',
    'You can import and select profiles in this build. The mobile tunnel is not available yet.',
  ),
  language('Язык', 'Language'),
  languageSaveFailed(
    'Не удалось сохранить язык.',
    'Could not save the language.',
  ),
  advancedTitle("Sky Relink · Дополнительно", "Sky Relink · Advanced"),
  settings("Настройки", "Settings"),
  relinkUpdates('Обновления', 'Updates'),
  relinkCurrentVersion('Текущая версия {0}', 'Current version {0}'),
  relinkCheckUpdates('Проверить обновления', 'Check for updates'),
  relinkCheckingUpdates('Проверяем…', 'Checking…'),
  relinkNoUpdate('Обновлений нет.', 'No updates available.'),
  relinkUpdateAvailable('Доступна версия {0}', 'Version {0} is available'),
  relinkUpdateCheckFailed(
    'Не удалось проверить обновления на GitHub. Попробуйте ещё раз.',
    'Could not check for updates on GitHub. Please try again.',
  ),
  relinkInstallUpdate('Обновить', 'Update'),
  relinkUpdatePreparing('Подготовка обновления…', 'Preparing the update…'),
  relinkUpdateDownloading('Скачивание с GitHub…', 'Downloading from GitHub…'),
  relinkUpdateInstalling(
    'Проверяем пакет. Relink перезапустится после установки.',
    'Verifying the package. Relink will restart after installation.',
  ),
  relinkUpdateDownloadFailed(
    'Не удалось скачать обновление. Попробуйте ещё раз.',
    'Could not download the update. Please try again.',
  ),
  relinkUpdateInstallFailed(
    'Не удалось подготовить установку. Попробуйте ещё раз.',
    'Could not prepare installation. Please try again.',
  ),
  relinkUpdateErrorCode(
    'Не удалось установить обновление (код {0}).',
    'Could not install the update (code {0}).',
  ),
  relinkUpdateBusy(
    'Relink занят. Дождитесь завершения операции и повторите.',
    'Relink is busy. Wait for the current operation to finish and try again.',
  ),
  sessions("Сессии", "Sessions"),
  logs("Логи", "Logs"),
  routing("Маршрутизация", "Routing"),
  primaryProfile("Основной", "Primary"),
  backupProfile("Резервный", "Backup"),
  appStarted("Relink запущен", "Relink started"),
  modeReadFailed(
    "Не удалось прочитать последний режим работы.",
    "Could not read the last connection mode.",
  ),
  modeSaveFailed(
    "Не удалось сохранить режим работы.",
    "Could not save the connection mode.",
  ),
  profilesReadFailed(
    "Не удалось прочитать сохранённые профили.",
    "Could not read saved profiles.",
  ),
  profilesSaveFailed(
    "Не удалось сохранить профили на диск.",
    "Could not save profiles to disk.",
  ),
  advancedOpenFailed(
    "Не удалось открыть дополнительное окно.",
    "Could not open the Advanced window.",
  ),
  profilesImported("Профили импортированы ({0})", "Profiles imported ({0})"),
  profileRemoved("Профиль удалён", "Profile removed"),
  profileRemoveFailed(
    "Не удалось удалить профиль с диска.",
    "Could not remove the profile from disk.",
  ),
  installEngineTitle("Установить движок?", "Install engine?"),
  installEnginePrompt(
    "Для этого подключения нужно установить компоненты Relink.",
    "This connection requires additional Relink components.",
  ),
  cancel("Отмена", "Cancel"),
  install("Установить", "Install"),
  updatingComponents("Обновление компонентов", "Updating components"),
  installingComponents("Установка компонентов", "Installing components"),
  componentUpdateStarted(
    "Обновление компонентов начато",
    "Component update started",
  ),
  componentInstallStarted(
    "Установка компонентов начата",
    "Component installation started",
  ),
  invalidConfiguration(
    "Конфигурация подключения неполная или содержит неподдерживаемые параметры.",
    "The connection configuration is incomplete or contains unsupported settings.",
  ),
  startingTunnel("Запуск туннеля", "Starting tunnel"),
  tunnelConnected("Туннель подключён", "Tunnel connected"),
  stoppingTunnel("Остановка туннеля", "Stopping tunnel"),
  tunnelDisconnected("Туннель отключён", "Tunnel disconnected"),
  connectionCancelledError("Подключение отменено.", "Connection cancelled."),
  connectionCancelled("Подключение отменено", "Connection cancelled"),
  tunnelChangeFailed(
    "Не удалось изменить состояние туннеля",
    "Could not change tunnel state",
  ),
  modeUnavailable(
    "Этот режим недоступен для профиля.",
    "This mode is unavailable for this profile.",
  ),
  modeChangeFailed("Не удалось переключить режим", "Could not switch modes"),
  tunnelRestoreFailed(
    "Не удалось восстановить туннель",
    "Could not restore the tunnel",
  ),
  modeAndRestoreFailed(
    "Не удалось переключить режим и восстановить прежнее подключение.",
    "Could not switch modes or restore the previous connection.",
  ),
  profileUnavailable(
    "Этот профиль пока недоступен на Windows.",
    "This profile is currently unavailable on Windows.",
  ),
  startupConnectSkipped(
    "Автоподключение пропущено. Нажмите «Подключить», чтобы подготовить движок.",
    "Auto-connect was skipped. Select Connect to prepare the engine.",
  ),
  cancelConnectFailed(
    "Не удалось отменить подключение",
    "Could not cancel the connection",
  ),
  tunnelStoppedRecovery(
    "Служба туннеля остановилась. Восстанавливаю сеть.",
    "The tunnel service stopped. Restoring network access.",
  ),
  tunnelLost("Туннель потерял связь", "The tunnel lost its connection"),
  profileCheckUnavailable(
    "Проверка этого профиля пока недоступна на Windows.",
    "Checking this profile is currently unavailable on Windows.",
  ),
  checkStarted("Проверка подключения начата", "Connection check started"),
  checkFinished("Проверка завершена", "Connection check completed"),
  checkFailed(
    "Не удалось проверить подключение",
    "Could not check the connection",
  ),
  connection("Подключение", "Connection"),
  profiles("Профили", "Profiles"),
  advanced("Дополнительно", "Advanced"),
  directMode("Прямой", "Direct"),
  tunnelMode("Туннель", "Tunnel"),
  rulesMode("Правила", "Rules"),
  pleaseWait("Подождите…", "Please wait…"),
  connected("Подключено", "Connected"),
  withoutVpn("Без VPN", "VPN off"),
  disconnected("Не подключено", "Disconnected"),
  chooseProfile("Выбрать профиль", "Choose a profile"),
  connectionMode("Режим работы", "Connection mode"),
  recoveringConnection("Восстанавливаем связь", "Restoring connection"),
  ping("Пинг", "Ping"),
  received("Получено", "Received"),
  sent("Отправлено", "Sent"),
  disconnect("Отключить", "Disconnect"),
  connect("Подключить", "Connect"),
  checking("Проверка…", "Checking…"),
  check("Проверить", "Check"),
  profileCheck("Проверка профиля", "Profile check"),
  serverReachable("Узел доступен", "Server reachable"),
  latency("Задержка", "Latency"),
  download("Загрузка", "Download"),
  upload("Отдача", "Upload"),
  handshakeWithLatency("Проверка пройдена · {0} мс", "Check passed · {0} ms"),
  tunnelResponding(
    "Туннель отвечает на запрос состояния",
    "The tunnel responded to the status check",
  ),
  refresh("Обновить", "Refresh"),
  copy("Копировать", "Copy"),
  source("Источник", "Source"),
  level("Уровень", "Level"),
  engineLogsReadFailed(
    "Не удалось прочитать логи движка.",
    "Could not read engine logs.",
  ),
  noLogEntries("Нет записей", "No log entries"),
  runAsAdministrator(
    "Закройте Relink через трей и запустите от имени администратора.",
    "Exit Relink from the tray and run it as administrator.",
  ),
  checkingFiles("Проверка файлов", "Checking files"),
  enginePackageMissing(
    "В этой сборке Relink нет пакета движка для Windows.",
    "This build of Relink is missing the Windows engine package.",
  ),
  enginePackageIncomplete(
    "Пакет движка неполный.",
    "The engine package is incomplete.",
  ),
  engineChecksumMismatch(
    "Контрольная сумма пакета движка не совпала.",
    "The engine package checksum did not match.",
  ),
  copyingEngine("Копирование движка", "Copying engine"),
  unsafeEnginePath("Небезопасный путь к движку.", "The engine path is unsafe."),
  checkingLibraries("Проверка библиотек", "Checking libraries"),
  engineLibraryLoadFailed(
    "Windows не смогла загрузить библиотеку движка.",
    "Windows could not load the engine library.",
  ),
  engineInstalled("Движок установлен", "Engine installed"),
  engineDirectoryProtectionFailed(
    "Не удалось защитить папку движка.",
    "Could not secure the engine directory.",
  ),
  tunnelIpv4Required(
    "Для этого туннеля нужен IPv4-адрес из профиля.",
    "This tunnel requires an IPv4 address in the profile.",
  ),
  engineRequired(
    "Движок нужно установить.",
    "The engine needs to be installed.",
  ),
  serviceRegistrationResult(
    "Регистрация службы (exit {0})",
    "Registering service (exit {0})",
  ),
  tunnelServiceRegisterFailed(
    "Не удалось зарегистрировать службу туннеля.",
    "Could not register the tunnel service.",
  ),
  tunnelServicePermissionsFailed(
    "Не удалось настроить права службы туннеля.",
    "Could not set the tunnel service permissions.",
  ),
  serviceStartResult("Запуск службы (exit {0})", "Starting service (exit {0})"),
  tunnelServiceStartFailed(
    "Не удалось запустить службу туннеля.",
    "Could not start the tunnel service.",
  ),
  handshakeConfirmed("Рукопожатие подтверждено", "Handshake confirmed"),
  connectionConfirmationTimeout(
    "Подключение не подтвердилось за 5 секунд.",
    "The connection was not confirmed within 5 seconds.",
  ),
  tunnelInternetConfirmed(
    "Доступ в интернет через туннель подтверждён",
    "Internet access through the tunnel confirmed",
  ),
  networkRollbackFailed(
    "Сбой подключения. Не удалось завершить откат сети.",
    "Connection failed. Network settings could not be restored.",
  ),
  startup("Запуск", "Startup"),
  networkLeaseRevokeFailed(
    "Не удалось отозвать network.lease (Windows error {0})",
    "Could not revoke network.lease (Windows error {0})",
  ),
  temporaryConfigRemoveFailed(
    "Не удалось удалить active.conf (Windows error {0})",
    "Could not remove active.conf (Windows error {0})",
  ),
  temporaryConfigLocked(
    "Windows удерживает временный файл конфигурации.",
    "Windows is holding the temporary configuration file open.",
  ),
  wintunStartFailed(
    "Windows не смогла запустить адаптер Wintun.",
    "Windows could not start the Wintun adapter.",
  ),
  tunnelIpv4SetupFailed(
    "Windows не подготовила IPv4-адрес туннеля.",
    "Windows did not configure an IPv4 address for the tunnel.",
  ),
  cleanupInProgress(
    "Windows ещё завершает очистку туннеля.",
    "Windows is still cleaning up the tunnel.",
  ),
  tunnelServiceOwnershipUnverified(
    "Windows не подтвердила, что служба туннеля принадлежит Relink.",
    "Windows could not confirm that the tunnel service belongs to Relink.",
  ),
  adapterRemovalUnverified(
    "Windows не подтвердила удаление адаптера Relink.",
    "Windows could not confirm that the Relink adapter was removed.",
  ),
  adapterRemoved(
    "Удаление адаптера Relink подтверждено",
    "Relink adapter removal confirmed",
  ),
  tunnelStopFailed(
    "Не удалось остановить туннель.",
    "Could not stop the tunnel.",
  ),
  tunnelServiceRemoveFailed(
    "Не удалось удалить службу туннеля.",
    "Could not remove the tunnel service.",
  ),
  tunnelServiceStopped(
    "Служба туннеля остановилась.",
    "The tunnel service stopped.",
  ),
  tunnelService("Служба туннеля", "Tunnel service"),
  tunnelConnectionRestored(
    "Связь через туннель подтверждена снова",
    "The tunnel connection has been confirmed again",
  ),
  tunnelControllerTimeout(
    "Контроллер туннеля не ответил (Windows error {0}).",
    "The tunnel controller did not respond (Windows error {0}).",
  ),
  tunnelRemainsActive(
    "Связь не подтверждена. Туннель остаётся включённым.",
    "Connection could not be confirmed. The tunnel remains active.",
  ),
  runningTunnel("Рабочий туннель", "Active tunnel"),
  noTunnelInternet(
    "Через туннель нет доступа в интернет.",
    "There is no internet access through the tunnel.",
  ),
  tunnelTcpProbeFailed(
    "Проверка TCP через туннель ({0}:443), Windows error {1}",
    "TCP check through the tunnel ({0}:443), Windows error {1}",
  ),
  tunnelDnsFailed(
    "DNS перестал отвечать после запуска туннеля.",
    "DNS stopped responding after the tunnel started.",
  ),
  tunnelAlreadyStopped(
    "Туннель уже остановлен.",
    "The tunnel is already stopped.",
  ),
  activeTunnelResponding(
    "Активный туннель отвечает на запрос состояния",
    "The active tunnel responded to the status check",
  ),
  udpHandshakeCheck(
    "Проверка UDP-рукопожатия без запуска TUN",
    "Checking the UDP handshake without starting TUN",
  ),
  handshakeCompletedIn(
    "Рукопожатие подтверждено за {0} ms",
    "Handshake confirmed in {0} ms",
  ),
  profileRejectedByEngine(
    "Движок отклонил конфигурацию профиля.",
    "The engine rejected the profile configuration.",
  ),
  serverAddressResolutionFailed(
    "Не удалось разрешить адрес сервера.",
    "Could not resolve the server address.",
  ),
  udpProbeSocketFailed(
    "Не удалось открыть UDP-сокет для проверки.",
    "Could not open a UDP socket for the check.",
  ),
  awgHandshakeFailed(
    "Сервер не подтвердил UDP-рукопожатие AmneziaWG.",
    "The server did not confirm the AmneziaWG UDP handshake.",
  ),
  engineProbeFailed(
    "Не удалось запустить проверку движка (exit {0}).",
    "Could not run the engine check (exit {0}).",
  ),
  engineRequestTimeout(
    "Windows не ответила на запрос к движку.",
    "Windows did not respond to the engine request.",
  ),
  invalidEndpoint(
    "Некорректный адрес подключения.",
    "The connection address is invalid.",
  ),
  missingProfileOption(
    "В профиле отсутствует параметр {0}. Обновите подписку.",
    "The profile is missing {0}. Refresh your subscription.",
  ),
  protocolUnsupported(
    "Этот протокол пока не поддерживается.",
    "This protocol is not supported yet.",
  ),
  naiveNotPrepared(
    "Не подготовлен компонент NaiveProxy.",
    "The NaiveProxy component is not ready.",
  ),
  protocolOptionUnsupported(
    "Параметр {0} протокола {1} не поддерживается этой версией Relink.",
    "This version of Relink does not support {0} for {1}.",
  ),
  transportUnsupported(
    "Транспорт {0} не поддерживается.",
    "The {0} transport is not supported.",
  ),
  realityRequiresVless(
    "REALITY поддерживается для VLESS.",
    "REALITY is supported for VLESS.",
  ),
  securityUnsupported(
    "Маскировка {0} не поддерживается.",
    "The {0} security mode is not supported.",
  ),
  invalidNaiveConfiguration(
    "Некорректная конфигурация NaiveProxy.",
    "The NaiveProxy configuration is invalid.",
  ),
  componentsMissing(
    "В сборке отсутствует пакет компонентов подключения.",
    "This build is missing the connection components.",
  ),
  componentsIncomplete(
    "Пакет компонентов подключения неполный.",
    "The connection component package is incomplete.",
  ),
  componentCheckFailed(
    "Проверка компонентов подключения не прошла. Установите их заново.",
    "The connection components failed verification. Reinstall them.",
  ),
  checkingComponents("Проверка компонентов", "Checking components"),
  componentChecksumMismatch(
    "Контрольная сумма компонента подключения не совпала.",
    "A connection component checksum did not match.",
  ),
  unsafeComponentsPath(
    "Небезопасный путь к компонентам подключения.",
    "The connection components path is unsafe.",
  ),
  componentsDirectoryProtectionFailed(
    "Не удалось защитить папку компонентов Relink.",
    "Could not secure the Relink components directory.",
  ),
  copyingComponents("Копирование компонентов", "Copying components"),
  unsafeComponentFilePath(
    "Небезопасный путь к файлу компонента.",
    "The component file path is unsafe.",
  ),
  componentStartFailed(
    "Windows не смогла запустить компонент подключения.",
    "Windows could not start a connection component.",
  ),
  naiveComponentStartFailed(
    "Windows не смогла запустить компонент NaiveProxy.",
    "Windows could not start the NaiveProxy component.",
  ),
  componentsInstalled("Компоненты установлены", "Components installed"),
  relinkDataMissing(
    "Не найдена папка данных Relink.",
    "Could not find the Relink data directory.",
  ),
  strictRoutingReadFailed(
    "Не удалось прочитать настройку строгой маршрутизации. Проверьте «Настройки».",
    "Could not read the strict routing setting. Check Settings.",
  ),
  naiveStartFailed(
    "Компонент NaiveProxy не запустился.",
    "The NaiveProxy component did not start.",
  ),
  rulesEngineStartFailed(
    "Движок правил не запустился.",
    "The routing engine did not start.",
  ),
  probeAllFailed(
    "Через профиль не удалось открыть ни один проверочный адрес.",
    "None of the test sites responded through this profile.",
  ),
  probeTimeout("Время проверки истекло", "Probe timed out"),
  probeRejected(
    "Mihomo не смог выполнить запрос через профиль (HTTP 503 от ядра)",
    "Mihomo could not complete the request through the profile (engine HTTP 503)",
  ),
  probeInvalidResponse(
    "Mihomo вернул некорректный результат проверки.",
    "Mihomo returned an invalid probe result.",
  ),
  probeControllerLost(
    "Потеряна связь с локальным ядром Mihomo во время проверки.",
    "Lost contact with the local Mihomo engine during the check.",
  ),
  proxyAdapterReady(
    "Адаптер и маршруты готовы. Для проверки доступа в интернет нажмите «Проверить».",
    "The adapter and routes are ready. Select Check to test internet access.",
  ),
  engineRequestRejected(
    "Движок подключения отклонил запрос (HTTP {0}).",
    "The connection engine rejected the request (HTTP {0}).",
  ),
  adapterCheckFailed(
    "Не удалось проверить адаптер Relink в Windows.",
    "Could not check the Relink adapter in Windows.",
  ),
  routingEngineExitedAtStartup(
    "Движок маршрутизации остановился при запуске.",
    "The routing engine stopped during startup.",
  ),
  perAppRoutingEnabled(
    "Маршрутизация по приложениям включена",
    "Per-app routing enabled",
  ),
  tunnelEnabled("Туннель включён", "Tunnel enabled"),
  adapterAndRoutesSetupFailed(
    "Windows не подготовила адаптер и маршруты Relink.",
    "Windows did not set up the Relink adapter and routes.",
  ),
  connectionEngineStopped(
    "Движок подключения остановился.",
    "The connection engine stopped.",
  ),
  routingEngineStopped(
    "Движок маршрутизации остановился.",
    "The routing engine stopped.",
  ),
  deviceIdSaveFailed(
    "Не удалось сохранить ID устройства.",
    "Could not save the device ID.",
  ),
  subscriptionVersionRequired(
    "Для подписки нужна Sky UI 1.1.0 или новее.",
    "This subscription requires Sky UI 1.1.0 or later.",
  ),
  subscriptionNotFound("Подписка не найдена.", "Subscription not found."),
  subscriptionHttpError(
    "Сервер вернул HTTP {0}.",
    "The server returned HTTP {0}.",
  ),
  subscriptionRelinkRequired(
    "На сервере нужна версия Sky UI с поддержкой Relink.",
    "The server needs a version of Sky UI that supports Relink.",
  ),
  removeNamedProfile("Удалить {0}", "Delete {0}"),
  importLabel("Импорт", "Import"),
  noProfiles("Профилей пока нет", "No profiles yet"),
  subscriptions("Подписки", "Subscriptions"),
  refreshSubscription("Обновить подписку", "Refresh subscription"),
  subscriptionUpdated("Подписка обновлена", "Subscription refreshed"),
  subscriptionLinkRequired(
    "Укажите ссылку на эту подписку один раз. Дальше она будет обновляться по кнопке.",
    "Enter this subscription's link once. Future updates will use the refresh button.",
  ),
  subscriptionSourceMismatch(
    "Это другая подписка. Укажите исходную ссылку.",
    "This is a different subscription. Enter the original link.",
  ),
  activeProfileRemoved(
    "Активный профиль удалён из подписки. Отключитесь и повторите обновление.",
    "The active profile was removed from the subscription. Disconnect and refresh again.",
  ),
  profileChangeFailed(
    "Не удалось переключить профиль",
    "Could not switch profiles",
  ),
  profileAndRestoreFailed(
    "Не удалось переключить профиль и восстановить прежнее подключение.",
    "Could not switch profiles or restore the previous connection.",
  ),
  individualProfiles("Отдельные профили", "Individual profiles"),
  removeProfileTitle("Удалить профиль?", "Delete profile?"),
  delete("Удалить", "Delete"),
  importInputRequired(
    "Введите ссылку подписки Sky UI, ссылку VLESS или конфигурацию AmneziaWG.",
    "Enter a Sky UI subscription link, a VLESS link or an AmneziaWG configuration.",
  ),
  subscriptionLoadFailed(
    "Не удалось загрузить подписку.",
    "Could not load the subscription.",
  ),
  importProfile("Импорт профиля", "Import profile"),
  linkOrConfiguration("Ссылка или конфигурация", "Link or configuration"),
  loading("Загрузка…", "Loading…"),
  importAction("Импортировать", "Import"),
  appRule("Приложение", "Application"),
  domainRule("Домен", "Domain"),
  subnetRule("IP или подсеть", "IP address or subnet"),
  rulesLoadFailed("Не удалось загрузить правила.", "Could not load the rules."),
  rulesSaveFailed("Не удалось сохранить правила.", "Could not save the rules."),
  addException("Добавить исключение", "Add exception"),
  defaultRoute("Маршрут по умолчанию", "Default route"),
  everythingDirect("Всё напрямую", "Send everything directly"),
  everythingViaVpn("Всё через VPN", "Send everything through the VPN"),
  exceptionsReconnect(
    "Исключения идут {0}. Изменения применяются при следующем подключении.",
    "Exceptions are routed {0}. Changes apply the next time you connect.",
  ),
  retry("Повторить", "Retry"),
  noExceptions("Исключений пока нет", "No exceptions yet"),
  deleteException("Удалить исключение", "Delete exception"),
  duplicateException(
    "Такое исключение уже есть.",
    "This exception already exists.",
  ),
  invalidProcessRule(
    "Укажите имя .exe или полный путь к файлу.",
    "Enter an .exe name or the full path to the file.",
  ),
  invalidDomainRule(
    "Введите домен в формате example.com.",
    "Enter a domain such as example.com.",
  ),
  invalidSubnetRule(
    "Введите IP или сеть с префиксом CIDR.",
    "Enter an IP address or a network in CIDR notation.",
  ),
  newException("Новое исключение", "New exception"),
  exception("Исключение", "Exception"),
  close("Закрыть", "Close"),
  exceptionType("Тип исключения", "Exception type"),
  searchProcess(
    "Найти процесс или ввести имя .exe",
    "Find a process or enter an .exe name",
  ),
  cidrExamples(
    "192.168.1.0/24 или 2001:db8::/32",
    "192.168.1.0/24 or 2001:db8::/32",
  ),
  runningProcesses("Запущенные процессы", "Running processes"),
  refreshList("Обновить список", "Refresh list"),
  readingProcesses("Читаем процессы…", "Reading processes…"),
  processListUnavailable(
    "Список недоступен. Можно ввести имя вручную.",
    "The list is unavailable. You can enter a name manually.",
  ),
  noMatchingProcesses("Подходящих процессов нет", "No matching processes"),
  domainRuleHelp(
    "Домен и его поддомены. Кириллические домены вводятся в формате xn--.",
    "Matches the domain and its subdomains. Enter international domain names in xn-- format.",
  ),
  subnetRuleHelp(
    "Поддерживаются IPv4 и IPv6. Без префикса правило действует на один адрес.",
    "Supports IPv4 and IPv6. Without a prefix, the rule matches one address.",
  ),
  save("Сохранить", "Save"),
  directRoute("Напрямую", "Direct"),
  vpnRoute("Через VPN", "Through the VPN"),
  udpAdministratorRequired(
    "UDP требует запуска от администратора.",
    "UDP monitoring requires administrator privileges.",
  ),
  udpMonitorStartFailed(
    "Не удалось запустить наблюдение UDP.",
    "Could not start UDP monitoring.",
  ),
  localRoute("Локально", "Local"),
  unknownRoute("Не определён", "Unknown"),
  sessionCount("Сессии · {0}", "Sessions · {0}"),
  sessionSearch("Процесс, PID или IP", "Process, PID, or IP"),
  allProtocols("Все протоколы", "All protocols"),
  tcpSessionsRefreshFailed(
    "Не удалось обновить TCP-сессии",
    "Could not refresh TCP sessions",
  ),
  readingSessions("Читаем сессии…", "Reading sessions…"),
  noMatchingSessions("Нет подходящих сессий", "No matching sessions"),
  process("Процесс", "Process"),
  protocol("Протокол", "Protocol"),
  destination("Назначение", "Destination"),
  route("Маршрут", "Route"),
  pathUnavailable("Путь недоступен", "Path unavailable"),
  sessionLimit("Показано 200 из {0}", "Showing 200 of {0}"),
  settingsReadFailed(
    "Не удалось прочитать настройки.",
    "Could not read settings.",
  ),
  settingSaveFailed(
    "Не удалось сохранить настройку.",
    "Could not save the setting.",
  ),
  strictRouting("Строгая маршрутизация", "Strict routing"),
  strictRoutingHelp(
    "Для прокси-подключений и режима «Правила» ограничивает DNS через другие адаптеры. ",
    "Limits DNS over other adapters for proxy connections and Rules mode. ",
  ),
  strictRoutingVpnWarning(
    "Может мешать работе OpenVPN и других VPN.",
    "This can interfere with OpenVPN and other VPNs.",
  ),
  reconnectToApply(
    "Изменение применяется после переподключения.",
    "Reconnect for changes to take effect.",
  ),
  startupReadFailed(
    "Не удалось прочитать автозапуск.",
    "Could not read startup settings.",
  ),
  startupSaveFailed(
    "Не удалось изменить автозапуск.",
    "Could not change startup settings.",
  ),
  macProcess(
    "Имя процесса или полный путь к исполняемому файлу",
    "Process name or full executable path",
  ),
  macStartup("Автозапуск", "Startup"),
  macLogin("Запускать при входе в систему", "Launch at login"),
  macTray("Запускать в строке меню", "Start in the menu bar"),
  macLoginHelp(
    "При подключении macOS запросит права администратора.",
    "macOS requests administrator access when connecting.",
  ),
  macUpdate("Скачать DMG", "Download DMG"),
  macUpdateHelp(
    "Для обновления выйдите из Relink и замените приложение в Applications.",
    "To update, quit Relink and replace the app in Applications.",
  ),
  windowsStartup("Запуск Windows", "Windows startup"),
  launchOnSignIn("Запускать при входе в Windows", "Launch at Windows sign-in"),
  windowsAdministratorPrompt(
    "Windows запросит права администратора.",
    "Windows will request administrator privileges.",
  ),
  launchInTray("Запускать в трее", "Start in the tray"),
  connectLastProfile(
    "Подключать последний профиль",
    "Connect the last profile",
  ),
  startupDifferentBuild(
    "Автозапуск указывает на другую сборку Relink.",
    "Startup points to a different Relink build.",
  ),
  useCurrentBuild("Использовать текущую сборку", "Use this build"),
  hideInTray("Скрыть в трей", "Hide to tray");

  const TextId(this.russian, this.english);
  final String russian, english;
}
