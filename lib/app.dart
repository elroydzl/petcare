import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'features/analytics/data/analytics_repository.dart';
import 'features/pets/presentation/pet_list_page.dart';
import 'features/reminders/presentation/reminder_page.dart';
import 'features/supplies/presentation/supplies_page.dart';
import 'features/today/presentation/today_page.dart';
import 'main.dart' show navigatorKey;
import 'providers.dart';
import 'theme/app_theme.dart';
import 'theme/pet_icon_assets.dart';

class PetCareApp extends StatelessWidget {
  const PetCareApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PetCare',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: buildAppTheme(),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const <Locale>[Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (BuildContext context, Widget? child) {
        return MediaQuery.withClampedTextScaling(
          maxScaleFactor: maxTextScale,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const RootShell(),
    );
  }
}

/// 系统字号的渲染上限。
const double maxTextScale = 1.3;

/// 底部四个 Tab：今日 / 计划 / 用品 / 档案（悬浮毛玻璃胶囊底栏）。
class RootShell extends ConsumerStatefulWidget {
  const RootShell({super.key});

  @override
  ConsumerState<RootShell> createState() => _RootShellState();
}

class _RootShellState extends ConsumerState<RootShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_logHomeView());
  }

  Future<void> _logHomeView() async {
    try {
      await AnalyticsRepository(ref.read(dbProvider)).log(
        AnalyticsEvent.homeView,
      );
    } catch (_) {
      // 埋点是旁路。
    }
  }

  void _select(int index) {
    if (index == _index) return;
    setState(() => _index = index);
    if (index == 0) unawaited(_logHomeView());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: IndexedStack(
        index: _index,
        children: <Widget>[
          TodayPage(onGoToPets: () => _select(3)),
          ReminderPage(onGoToPets: () => _select(3)),
          SuppliesPage(onGoToPets: () => _select(3)),
          const PetListPage(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(T.rPill),
            boxShadow: T.glassShadow,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(T.rPill),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: T.glassFill,
                  borderRadius: BorderRadius.circular(T.rPill),
                  border: Border.all(color: T.glassBorder, width: 1.2),
                ),
                child: NavigationBar(
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  selectedIndex: _index,
                  onDestinationSelected: _select,
                  destinations: const <NavigationDestination>[
                    NavigationDestination(
                      icon: PetIcon(PetIconAssets.uiToday, size: 26),
                      selectedIcon: _NavSelectedIcon(PetIconAssets.uiToday),
                      label: '今日',
                    ),
                    NavigationDestination(
                      icon: PetIcon(PetIconAssets.plan, size: 26),
                      selectedIcon: _NavSelectedIcon(PetIconAssets.plan),
                      label: '计划',
                    ),
                    NavigationDestination(
                      icon: PetIcon(PetIconAssets.purchase, size: 26),
                      selectedIcon: _NavSelectedIcon(PetIconAssets.purchase),
                      label: '用品',
                    ),
                    NavigationDestination(
                      icon: PetIcon(PetIconAssets.profile, size: 26),
                      selectedIcon: _NavSelectedIcon(PetIconAssets.profile),
                      label: '档案',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部导航的选中态：柔和暖米胶囊高亮 + 原版水彩图标。
class _NavSelectedIcon extends StatelessWidget {
  const _NavSelectedIcon(this.asset);

  final String asset;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 46,
      height: 30,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: T.brandSoft,
        borderRadius: BorderRadius.circular(T.rPill),
      ),
      child: PetIcon(asset, size: 27),
    );
  }
}
