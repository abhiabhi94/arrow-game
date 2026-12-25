import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n/app_localizations.dart';
import 'models/settings.dart';
import 'providers/app_providers.dart';
import 'providers/settings_provider.dart';
import 'screens/game_screen.dart';
import 'screens/home_screen.dart';
import 'screens/level_link_launcher.dart';
import 'screens/onboarding_screen.dart';
import 'services/audio_service.dart';
import 'services/sfx_service.dart';
import 'ui/layout.dart';
import 'ui/theme.dart';
import 'utils/level_link.dart';
import 'utils/perf_hooks.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  reportFrameTimings();
  runApp(
    ProviderScope(
      // Riverpod 3 retries a provider that throws; none of ours fails for a
      // reason a retry would fix, so an error surfaces once, as in 2.x.
      retry: (_, _) => null,
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const ArrowApp(),
    ),
  );
}

class ArrowApp extends ConsumerStatefulWidget {
  const ArrowApp({super.key});

  @override
  ConsumerState<ArrowApp> createState() => _ArrowAppState();
}

class _ArrowAppState extends ConsumerState<ArrowApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // ref.listen below only fires on a *change*, so the persisted settings
    // have to be applied once explicitly or music never starts on a cold
    // launch.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(audioServiceProvider).apply(ref.read(settingsProvider));
      // Build the effect players now rather than on the first tap of a
      // level: creating them is the moment the plugin gets busy, and the
      // first arrow of a level is a bad time for that.
      ref.read(sfxProvider).warmUp();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Don't keep playing over a phone call, another app, or a locked screen.
    ref.read(audioServiceProvider).handleLifecycle(state);
  }

  @override
  Widget build(BuildContext context) {
    // Keep background music in sync with the music/volume settings.
    ref.listen(settingsProvider, (_, next) {
      ref.read(audioServiceProvider).apply(next);
    });
    final settings = ref.watch(settingsProvider);
    // Browsers will not start audio until the page has been touched, and say
    // nothing when they refuse, so the first tap anywhere is the cue to try
    // the music again. Harmless everywhere else: a nudge is a no-op once the
    // loop is audible.
    return Listener(
      onPointerDown: (_) => ref.read(audioServiceProvider).nudge(),
      child: MaterialApp(
        onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
        debugShowCheckedModeBanner: false,
        scrollBehavior: const AppScrollBehavior(),
        // "Reduce motion" in Settings becomes the same flag the OS setting
        // sets, so every widget asks one question (see ui/motion.dart).
        builder: (context, child) => settings.reduceMotion
            ? MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              )
            : child!,
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        themeMode: themeModeFor(settings.themeChoice),
        // Null lets Flutter resolve the device locale against
        // supportedLocales — a phone set to Hindi opens in Hindi.
        locale: localeFor(settings.languageChoice),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: switch (startLevelFrom(Uri.base, allowed: perfHooksOn)) {
          // The profiler (tool/perf.mjs) opens a level straight away.
          final int level => GameScreen(level: level),
          null => switch (levelLinksOn ? levelFromLink(Uri.base) : null) {
              // A link to a level (`?level=N`, PR previews only) opens it over home.
              final int level => LevelLinkLauncher(
                  level: level,
                  child: settings.onboardingDone ? const HomeScreen() : const OnboardingScreen(),
                ),
              null => settings.onboardingDone ? const HomeScreen() : const OnboardingScreen(),
            },
        },
      ),
    );
  }
}

/// Maps the persisted [LanguageChoice] to a [Locale], or null for
/// [LanguageChoice.system] — which hands the choice back to the device.
Locale? localeFor(LanguageChoice choice) => switch (choice) {
      LanguageChoice.system => null,
      LanguageChoice.english => const Locale('en'),
      LanguageChoice.hindi => const Locale('hi'),
    };

/// Maps the persisted [ThemeChoice] to Flutter's [ThemeMode].
ThemeMode themeModeFor(ThemeChoice choice) => switch (choice) {
      ThemeChoice.system => ThemeMode.system,
      ThemeChoice.light => ThemeMode.light,
      ThemeChoice.dark => ThemeMode.dark,
    };
