import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'services/launch_look.dart';
import 'services/family_code_join.dart';
import 'services/genealogy_api_service.dart';
import 'services/home_preloader.dart';
import 'services/api_endpoint_config.dart';
import 'services/firebase_push_source.dart';
import 'services/native_push_lifecycle.dart';
import 'services/native_push_inbox_router.dart';
import 'screens/native_push_inbox_entry.dart';
import 'theme/app_theme.dart';
import 'screens/person_search_screen.dart';
import 'screens/sign_in_screen.dart';
import 'screens/authenticator_screen.dart';
import 'screens/personal_profile_onboarding.dart';
import 'localization/launch_copy.dart';
import 'widgets/appearance.dart';
import 'widgets/server_wait_notice.dart';
import 'widgets/keyboard_guard.dart';
import 'widgets/look/quiet_loading.dart';
import 'widgets/look/opening.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!isUsableApiEndpoint(mobileApiBaseUrl)) {
    final usesNepali =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'ne';
    runApp(MaterialApp(
        home: Scaffold(
            body: Center(
                child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
          usesNepali ? 'सेवा हाल उपलब्ध छैन।' : 'Service unavailable.',
          textAlign: TextAlign.center),
    )))));
    return;
  }
  // One batched read before the first frame, so a chosen theme or language
  // never flashes the other one and the opening plays from the first frame.
  ThemeMode? themeMode;
  Locale? initialLocale;
  OpeningSession? opening;
  try {
    final prefs = await SharedPreferencesAsync().getAll(
      allowList: {
        _themeKey,
        _languageKey,
        PreferencesOpeningStore.key,
      },
    ).timeout(const Duration(seconds: 2));
    final rawTheme = prefs[_themeKey];
    if (rawTheme is String) {
      themeMode = _themeModeNamed(rawTheme);
    }
    final rawLanguage = prefs[_languageKey];
    if (rawLanguage == 'en' || rawLanguage == 'ne') {
      initialLocale = Locale(rawLanguage as String);
    }
    final rawOpening = prefs[PreferencesOpeningStore.key];
    opening = OpeningSession.fromSavedDate(
      rawOpening is String ? rawOpening : null,
    );
  } catch (_) {
    opening = OpeningSession(kind: OpeningKind.line);
  }
  runApp(KashyapApp(
      initialThemeMode: themeMode,
      initialLocale: initialLocale,
      openingPicture: true,
      openingSession: opening));
  unawaited(GenealogyApiService.wakeServer());
  // Also for a look chosen before the phone was told.
  if (themeMode != null) unawaited(tellPhoneLook(themeMode.name));
}

const _themeKey = 'display_theme';
const _languageKey = 'display_language';

Future<ThemeMode> _readThemeMode() async =>
    _themeModeNamed(await SharedPreferencesAsync().getString(_themeKey));

ThemeMode _themeModeNamed(String? name) => ThemeMode.values
    .firstWhere((mode) => mode.name == name, orElse: () => ThemeMode.system);

class KashyapApp extends StatefulWidget {
  final String? initialToken;
  final GenealogyApiService? apiService;
  final PushInboxEventSource? pushInboxSource;
  final Future<String?> Function()? loadSavedLanguage;
  final Future<void> Function(String languageCode)? saveLanguage;
  final ThemeMode? initialThemeMode;
  final Locale? initialLocale;
  final Future<String?> Function()? loadSavedTheme;
  final Future<void> Function(String themeMode)? saveTheme;
  const KashyapApp({
    super.key,
    this.initialToken,
    this.apiService,
    this.pushInboxSource,
    this.loadSavedLanguage,
    this.saveLanguage,
    this.initialThemeMode,
    this.initialLocale,
    this.loadSavedTheme,
    this.saveTheme,
    this.openingPicture = false,
    this.openingSession,
  });

  final bool openingPicture;
  final OpeningSession? openingSession;

  @override
  State<KashyapApp> createState() => _KashyapAppState();
}

class _KashyapAppState extends State<KashyapApp> with WidgetsBindingObserver {
  late final GenealogyApiService _apiService;
  late final HomePreloader _preloader;
  NativePushLifecycle? _push;
  NativePushInboxRouter? _pushInbox;
  bool _loading = true;
  bool _accountDeleted = false;
  int _sessionEpoch = 0;
  bool _openingAllowed = true;
  final _openingKey = GlobalKey<OpeningCurtainState>();
  late final _openingSession =
      widget.openingSession ?? OpeningSession(kind: OpeningKind.line);
  late final _openingObserver = OpeningNavigationObserver(
      () => _openingKey.currentState?.dismiss());
  Locale? _locale;
  ThemeMode? _themeMode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _locale = widget.initialLocale;
    if (_locale == null) { unawaited(_restoreLanguage()); }
    _themeMode = widget.initialThemeMode;
    if (_themeMode == null) { unawaited(_restoreTheme()); }
    _apiService = widget.apiService ?? GenealogyApiService();
    if (_locale != null) { _apiService.pushLanguage = _locale!.languageCode; }
    _preloader = HomePreloader.of(_apiService);
    final firebaseSource = firebasePushConfigured ? FirebasePushSource() : null;
    if (firebaseSource != null) { _push = NativePushLifecycle(_apiService, firebaseSource); }
    final inboxSource = widget.pushInboxSource ?? firebaseSource;
    if (inboxSource != null) { _pushInbox = NativePushInboxRouter(_apiService, inboxSource); }
    unawaited(_apiService.joinInvitation.start());
    _apiService.onAccountDeleted = () { if (mounted) setState(() => _accountDeleted = true); };
    _apiService.onSessionExpired = () {
      if (_push != null) { unawaited(_push!.signOut().then<void>((_) {}, onError: (Object _) {})); }
      if (mounted) { setState(() { _accountDeleted = false; _sessionEpoch++; }); }
    };
    _apiService.onMfaRequired = () {
      if (mounted) { setState(() => _sessionEpoch++); }
    };
    if (widget.initialToken != null) {
      _apiService.setAuthToken(widget.initialToken);
      unawaited(_preloader.start());
      unawaited(_rememberSignedIn());
      _loading = false;
      _resumePush();
      _startInboxEvents();
    } else {
      _restoreSession();
    }
  }

  /// A phone somebody has used is not opened at "Create an account" again.
  Future<void> _rememberSignedIn() async {
    try {
      await SharedPreferencesAsync().setBool(signedInBeforeKey, true);
    } catch (_) {
      // Without preferences the phone simply opens as a new one next time.
    }
  }

  Future<void> _restoreSession() async {
    void open() {
      if (!mounted || !_loading) { return; }
      setState(() => _loading = false);
      _startInboxEvents();
    }
    // A slow or sleeping server must not hold back, or sign out, someone who is signed in.
    final patience = Timer(const Duration(milliseconds: 1500), () {
      if (_apiService.hasSession) {
        unawaited(_preloader.start());
        open();
      }
    });
    try {
      if (await _apiService.restoreSession()) {
        unawaited(_preloader.start());
        unawaited(_rememberSignedIn());
        _resumePush();
      }
    }
    catch (_) { if (!_apiService.hasSession) { _apiService.setAuthToken(null); } }
    finally { patience.cancel(); }
    open();
  }

  Future<void> _restoreLanguage() async {
    try {
      final loader = widget.loadSavedLanguage;
      final language = loader != null
          ? await loader()
          : await SharedPreferencesAsync().getString(_languageKey);
      if (mounted && _locale == null && (language == 'en' || language == 'ne')) {
        setState(() => _locale = Locale(language!));
        _apiService.pushLanguage = language;
        _resumePush();
      }
    } catch (_) {
      // The system language remains usable when preferences are unavailable.
    }
  }

  void _selectLanguage(Locale locale) {
    setState(() => _locale = locale);
    unawaited(_persistLanguage(locale.languageCode));
    // Tells the server, so this phone's alerts change language too.
    _apiService.pushLanguage = locale.languageCode;
    _resumePush();
  }

  Future<void> _persistLanguage(String languageCode) async {
    try {
      final saver = widget.saveLanguage;
      if (saver != null) {
        await saver(languageCode);
      } else {
        await SharedPreferencesAsync().setString(_languageKey, languageCode);
      }
    } catch (_) {
      // The in-memory choice continues to work without platform preferences.
    }
  }

  Future<void> _restoreTheme() async {
    try {
      final loader = widget.loadSavedTheme;
      final mode = loader != null
          ? _themeModeNamed(await loader())
          : await _readThemeMode();
      if (mounted && _themeMode == null) { setState(() => _themeMode = mode); }
    } catch (_) {
      // Following the phone remains usable when preferences are unavailable.
    }
  }

  void _selectTheme(ThemeMode mode) {
    setState(() => _themeMode = mode);
    unawaited(_persistTheme(mode.name));
    unawaited(tellPhoneLook(mode.name));
  }

  Future<void> _persistTheme(String name) async {
    try {
      final saver = widget.saveTheme;
      if (saver != null) {
        await saver(name);
      } else {
        await SharedPreferencesAsync().setString(_themeKey, name);
      }
    } catch (_) {
      // The in-memory choice continues to work without platform preferences.
    }
  }

  void _startInboxEvents() {
    if (_pushInbox != null) { unawaited(_pushInbox!.start()); }
  }

  void _resumePush() {
    if (_push != null && _apiService.authToken != null) {
      unawaited(_push!.resumeExisting().then<void>((_) {}, onError: (Object _) {}));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resumePush();
      if (_apiService.authToken != null) {
        unawaited(_apiService.eventRsvpOutbox.resume());
        unawaited(_apiService.refreshCapabilitiesIfStale());
        _apiService.chatOutbox.start();
        familyCodeJoinStatusPulse.value++;
      }
    } else if (state == AppLifecycleState.paused &&
        _apiService.authToken != null) {
      _apiService.chatOutbox.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_push != null) { unawaited(_push!.close().then<void>((_) {}, onError: (Object _) {})); }
    if (_pushInbox != null) { unawaited(_pushInbox!.close().then<void>((_) {}, onError: (Object _) {})); }
    _apiService.onSessionExpired = null;
    _apiService.onAccountDeleted = null;
    _apiService.onMfaRequired = null;
    if (widget.apiService == null) { _apiService.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      key: ValueKey(_sessionEpoch),
      onGenerateTitle: (context) =>
          context.launchText(ne: 'वंशज', en: 'Bansaj'),
      debugShowCheckedModeBanner: false,
      navigatorObservers: widget.openingPicture ? [_openingObserver] : [],
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: _themeMode ?? ThemeMode.system,
      builder: (context, child) => AppearanceScope(
          mode: _themeMode ?? ThemeMode.system,
          onSelected: _selectTheme,
          child: SystemBars(
              child: KeyboardInsetGuard(
                  child: ReadingScope(
                      child: ServerWaitNotice(
                        wait: _apiService.serverWait,
                        child: widget.openingPicture
                          ? OpeningCurtain(
                              key: _openingKey,
                              session: _openingSession,
                              playing: _openingAllowed,
                              holdForHome: () => _preloader.shouldHoldOpening,
                              onCanApplyWork: _preloader.setCanApplyResults,
                              onDone: () => _openingAllowed = false,
                              child: child!)
                          : child!))))),
      locale: _locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: _loading ? const StartPage()
        : _apiService.authToken != null
          ? AuthenticatorScreen(apiService: _apiService, child: () => _authenticatedSearch())
          : SignInScreen(apiService: _apiService, accountDeletionConfirmed: _accountDeleted,
              onLanguageSelected: _selectLanguage,
              onSignedIn: () {
                unawaited(_rememberSignedIn());
                unawaited(_preloader.start());
                setState(() { _accountDeleted = false; _sessionEpoch++; });
                _resumePush();
              }),
    );
  }

  Widget _authenticatedSearch() => PersonalProfileGate(api: _apiService,
    onLanguageSelected: _selectLanguage,
    onSignOut: () async {
      try { await _push?.signOut(); }
      finally {
        try { await _apiService.logout(); }
        finally { if (mounted) { setState(() => _sessionEpoch++); } }
      }
    }, content: (findFamilyOnOpen, canFindFamily) {
      final search = _personSearch(findFamilyOnOpen: findFamilyOnOpen,
          canFindFamily: canFindFamily);
      if (_pushInbox == null) { return search; }
      return NativePushInboxEntry(apiService: _apiService, router: _pushInbox!,
        onEnablePush: _push?.enable, onDisablePush: _push?.disable, child: search);
    });

  Widget _personSearch({bool findFamilyOnOpen = false, bool canFindFamily = false}) =>
      PersonSearchScreen(apiService: _apiService,
              findFamilyOnOpen: findFamilyOnOpen, canFindFamily: canFindFamily,
              onLanguageSelected: _selectLanguage,
              onEnablePush: _push?.enable,
              onDisablePush: _push?.disable,
              onSignOut: () async { await _push?.signOut(); await _apiService.logout(); });
}
