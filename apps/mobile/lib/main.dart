import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'call/call_overlay.dart';
import 'call/calls.dart';
import 'meet/meet_screen.dart';
import 'chat/chat.dart';
import 'status/status.dart';
import 'core/crypto.dart';
import 'core/error_report.dart';
import 'core/app_updates.dart';
import 'core/prefs.dart';
import 'core/push.dart';
import 'core/session.dart';
import 'screens/home.dart';
import 'screens/floating_chat.dart';
import 'screens/app_update.dart';
import 'screens/signin.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorReport.install();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await Future.wait([Crypto.init(), initializeDateFormatting('bn'), initializeDateFormatting('en')]);
  final prefs = Prefs();
  await prefs.load();
  final initialRoute = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  final floating = initialRoute.startsWith('/floating-chat');
  if (!floating) await push.init(bangla: prefs.bn);
  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: prefs),
      if (!floating) ChangeNotifierProvider(create: (_) => Session()..restore()),
      ChangeNotifierProvider(lazy: false, create: (_) => AppUpdates()..start()),
    ],
    child: floating
        ? MandatoryUpdateGate(child: FloatingChatApp(prefs: prefs, route: initialRoute))
        : const TalkieApp(),
  ));
}

class TalkieApp extends StatelessWidget {
  const TalkieApp({super.key});
  static final navigation = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<Prefs>();
    if (context.select<AppUpdates, bool>((updates) => updates.initialCheckPending)) {
      return const MandatoryUpdateGate(child: SizedBox.shrink());
    }
    final session = context.watch<Session>();
    final signedIn = session.status == SessionStatus.signedIn;
    final app = MaterialApp(
      navigatorKey: signedIn ? navigation : null,
      builder: (context, child) {
        // Quicksand looks larger than Baloo Da 2 at the same size: English uses slightly smaller text (as on the web).
        final framed = signedIn ? CallOverlay(navigator: navigation, child: child!) : child!;
        final content = AnnotatedRegion<SystemUiOverlayStyle>(value: systemBars(Theme.of(context).brightness), child: framed);
        if (prefs.locale != 'en') return content;
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(textScaler: _EnglishTextScaler(media.textScaler)),
          child: content,
        );
      },
      title: 'Talkie',
      debugShowCheckedModeBanner: false,
      themeMode: prefs.theme,
      theme: buildTheme(Brightness.light, bangla: prefs.bn, font: prefs.font),
      darkTheme: buildTheme(Brightness.dark, bangla: prefs.bn, font: prefs.font),
      locale: Locale(prefs.locale),
      home: switch (session.status) {
        SessionStatus.loading => const _Splash(),
        SessionStatus.reconnecting => Scaffold(body: Center(child: FilledButton(
          onPressed: session.restore,
          child: Text(prefs.t('আবার সংযোগ করুন', 'Reconnect')),
        ))),
        SessionStatus.signedOut => const SignInScreen(),
        SessionStatus.signedIn => const HomeScreen(),
      },
    );
    if (!signedIn) return MandatoryUpdateGate(child: app);
    // One chat engine (and call engine) per signed-in account, above the navigator so every screen can reach them.
    return ChangeNotifierProvider<Chat>(
      key: ValueKey(session.userId),
      create: (_) => Chat(session),
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<MeetingHub>(create: (context) => MeetingHub(context.read<Chat>())),
          ChangeNotifierProvider<Calls>(create: (context) => Calls(context.read<Chat>(), inMeeting: () => context.read<MeetingHub>().current?.room != null, t: (bn, en) => context.read<Prefs>().t(bn, en))),
          ChangeNotifierProvider<Statuses>(create: (context) => Statuses(context.read<Chat>())),
        ],
        child: MandatoryUpdateGate(child: app),
      ),
    );
  }
}

class _EnglishTextScaler extends TextScaler {
  const _EnglishTextScaler(this.systemScaler);

  final TextScaler systemScaler;

  @override
  double scale(double fontSize) => systemScaler.scale(fontSize * 0.94);

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _EnglishTextScaler && other.systemScaler == systemScaler;

  @override
  int get hashCode => systemScaler.hashCode;
}

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: LogoMark(size: 72)));
}
