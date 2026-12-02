import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/db.dart';
import 'data/store.dart';
import 'providers.dart';
import 'sync/sync_service.dart';
import 'ui/home_screen.dart';
import 'ui/name_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await Store.open(AppDatabase(driftDatabase(name: 'splitmate')));
  var name = await store.setting('myName') ?? '';
  store.watchSetting('myName').listen((n) => name = n ?? '');
  final sync = SyncService(store, myName: () => name);

  runApp(
    ProviderScope(
      overrides: [
        storeProvider.overrideWithValue(store),
        syncProvider.overrideWithValue(sync),
      ],
      child: const SplitMateApp(),
    ),
  );
}

class SplitMateApp extends ConsumerStatefulWidget {
  const SplitMateApp({super.key});

  @override
  ConsumerState<SplitMateApp> createState() => _SplitMateAppState();
}

class _SplitMateAppState extends ConsumerState<SplitMateApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(syncProvider).start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Sync runs only while the app is open (iOS doesn't allow background
  /// networking like this), so pause it in the background and resume after.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final sync = ref.read(syncProvider);
    if (state == AppLifecycleState.resumed) {
      sync.start();
    } else if (state == AppLifecycleState.paused) {
      sync.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = ref.watch(myNameProvider);
    ThemeData theme(Brightness b) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF0F8B6E),
        brightness: b,
      ),
      useMaterial3: true,
      cardTheme: const CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
      ),
    );
    return MaterialApp(
      title: 'SplitMate',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: name.when(
        data: (n) =>
            n == null || n.isEmpty ? const NameScreen() : const HomeScreen(),
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (e, _) => Scaffold(body: Center(child: Text('$e'))),
      ),
    );
  }
}
