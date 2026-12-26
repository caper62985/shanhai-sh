import 'dart:convert';

import 'package:fl_clash/core/api/core_api.dart';
import 'package:fl_clash/core/api/dto.dart';
import 'package:fl_clash/core/api/proxy_worker.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/shanhai_account.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/shanhai/shanhai.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_app.dart';
import '../helpers/shanhai_real_proxy_watch_fixture.dart';
import '../helpers/test_database_providers.dart';
import '../helpers/test_profiles.dart';

const _paidProfile = Profile(
  id: 1,
  type: ProfileType.url,
  label: '山海标准版',
  url: 'https://subscription.example.com/config.yaml',
  currentGroupName: 'Secondary',
  autoUpdateDuration: Duration.zero,
);

class _RecordingGlobalRules extends TestGlobalRules {
  _RecordingGlobalRules(super.initial);

  final deleted = <List<int>>[];
  final added = <Rule>[];

  @override
  void delAll(Iterable<int> ruleIds) {
    deleted.add(List<int>.from(ruleIds));
  }

  @override
  void put(Rule rule) => added.add(rule);
}

class _RecordingProfilesAction extends ProfilesAction {
  final updated = <int>[];
  final deleted = <int>[];
  final imported = <String>[];
  Profile? profileToImport;

  @override
  Future<void> updateProfile(Profile profile, {bool ifMissing = false}) async {
    updated.add(profile.id);
  }

  @override
  Future<List<Profile>> providerUsers(Profile profile) async => const [];

  @override
  Future<void> deleteProfile(int id) async => deleted.add(id);

  @override
  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    imported.add(link);
    final profile = profileToImport;
    if (profile != null) {
      ref.read(profilesProvider.notifier).put(profile.copyWith(url: link));
    }
  }
}

class _RecordingProxiesAction extends ProxiesAction {
  final tested = <String>[];
  final selections = <({String group, String proxy})>[];
  String? testedUrl;

  @override
  void updateGroupsDebounce([Duration? duration]) {}

  @override
  void changeProxyDebounce(String groupName, String proxyName) {
    ref
        .read(profilesActionProvider.notifier)
        .updateCurrentSelectedMap(groupName, proxyName);
    selections.add((group: groupName, proxy: proxyName));
  }

  @override
  Future<void> delayTest(List<Proxy> proxies, [String? testUrl]) async {
    tested.addAll(proxies.map((proxy) => proxy.name));
    testedUrl = testUrl;
  }

  @override
  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
  }) async {
    selections.add((group: groupName, proxy: proxyName));
  }
}

class _RecordingCommonAction extends CommonAction {
  int toggles = 0;

  @override
  void toggleRunning() => toggles++;
}

Group _group(
  String name,
  List<Proxy> all, {
  String? testUrl,
  GroupType type = GroupType.Selector,
}) => Group(type: type, name: name, all: all, testUrl: testUrl);

final class _TestProxiesReset extends ProxiesReset {
  const _TestProxiesReset(this.groups);

  @override
  final ProxyGroupsDto groups;
}

ProviderContainer _container(dynamic overrides) {
  final container = ProviderContainer(overrides: overrides);
  addTearDown(container.dispose);
  globalState.container = container;
  return container;
}

void _setProbe(
  ProviderContainer container,
  String name, {
  required int? entryDelayMs,
  required bool? available,
}) => container
    .read(shanhaiProbeProvider.notifier)
    .setResult(name, entryDelayMs: entryDelayMs, available: available);

Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container,
  Widget child,
) async {
  tester.view.physicalSize = const Size(420, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(child: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: '山海',
      packageName: 'ci.xyz.shanhai.app',
      version: 'test',
      buildNumber: '1',
    );
  });

  testWidgets(
    'creates an empty rule group without auto or unavailable targets',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([_paidProfile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => _paidProfile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', const [Proxy(name: 'US-LA', type: 'ss')]),
        ]),
        globalRulesProvider.overrideWith(() => TestGlobalRules()),
      ]);

      await _pump(tester, container, const ShanhaiRules());
      expect(find.text('原有规则管理'), findsNothing);
      final add = find.widgetWithText(FilledButton, '新建分组');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '空域名分组');
      await tester.enterText(find.byType(TextField).last, 'not-a-domain');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('无法识别域名：not-a-domain'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('空域名分组'), findsOneWidget);
      expect(find.text('尚未添加域名'), findsOneWidget);
      expect(find.text('自动优选'), findsNothing);
      expect(find.textContaining('自动优选'), findsNothing);
      expect(find.textContaining('无当前节点'), findsNothing);
      expect(find.text('直连'), findsOneWidget);
      expect(find.text('美国'), findsOneWidget);
    },
  );

  testWidgets(
    'advanced import previews valid groups and preserves existing ones',
    (tester) async {
      const existing = Rule(
        id: 73,
        ruleAction: RuleAction.DOMAIN_SUFFIX,
        content: 'old.example.com',
        ruleTarget: 'US-LA',
        order: '1',
      );
      SharedPreferences.setMockInitialValues({
        'shanhai_custom': true,
        'shanhai_sets': jsonEncode([
          {
            'n': '旧规则组',
            'd': ['old.example.com'],
            'r': '美国',
            'i': [73],
          },
        ]),
      });
      final rules = _RecordingGlobalRules([existing]);
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([_paidProfile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => _paidProfile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', const [Proxy(name: 'US-LA', type: 'ss')]),
        ]),
        globalRulesProvider.overrideWith(() => rules),
      ]);

      await _pump(tester, container, const ShanhaiRules());
      await tester.tap(find.text('高级操作'));
      await tester.pumpAndSettle();
      final importButton = find.widgetWithText(OutlinedButton, '导入规则');
      await tester.ensureVisible(importButton);
      await tester.tap(importButton);
      await tester.pumpAndSettle();
      expect(find.textContaining('DOMAIN-SUFFIX'), findsNothing);
      expect(find.textContaining('Clash YAML'), findsNothing);
      expect(find.textContaining('JSON'), findsNothing);
      expect(find.text('填入示例'), findsOneWidget);
      final confirmImport = find.widgetWithText(FilledButton, '确认导入');
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNull);
      await tester.tap(find.text('预览内容'));
      await tester.pumpAndSettle();
      expect(find.text('请先粘贴需要导入的内容。'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNull);

      await tester.enterText(
        find.byType(TextField).first,
        'not a rules document',
      );
      await tester.tap(find.text('预览内容'));
      await tester.pumpAndSettle();
      expect(find.text('内容无法读取，请检查是否完整。'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNull);

      await tester.enterText(
        find.byType(TextField).first,
        jsonEncode({
          'groups': [
            {
              'name': '导入组',
              'domains': ['https://new.example.com/path', 'chat.example.com'],
              'region': '美国',
            },
          ],
        }),
      );
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNull);
      await tester.tap(find.text('预览内容'));
      await tester.pumpAndSettle();
      expect(find.text('预览：1 个分组'), findsOneWidget);
      expect(find.text('导入组'), findsOneWidget);
      expect(find.text('出口：美国'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirmImport).onPressed, isNotNull);
      await tester.tap(confirmImport);
      await tester.pumpAndSettle();

      expect(find.text('导入组'), findsOneWidget);
      expect(find.text('new.example.com、chat.example.com'), findsOneWidget);
      expect(rules.deleted, isEmpty);
      expect(rules.added, hasLength(2));
      expect(rules.added.map((rule) => rule.content), [
        'new.example.com',
        'chat.example.com',
      ]);
      expect(rules.added.every((rule) => rule.ruleTarget == 'US-LA'), isTrue);
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString('shanhai_sets')!) as List;
      expect(saved, hasLength(2));
      expect(saved.first['n'], '旧规则组');
      expect(saved.first['i'], [73]);
      expect(saved.last['n'], '导入组');
    },
  );

  testWidgets('editing a rule with no available target preserves old rules', (
    tester,
  ) async {
    const existing = Rule(
      id: 73,
      ruleAction: RuleAction.DOMAIN_SUFFIX,
      content: 'old.example.com',
      ruleTarget: 'Japan-Residential',
      order: '1',
    );
    SharedPreferences.setMockInitialValues({
      'shanhai_custom': true,
      'shanhai_sets': jsonEncode([
        {
          'n': '旧规则组',
          'd': ['old.example.com'],
          'r': '日本',
          'i': [73],
        },
      ]),
    });
    final rules = _RecordingGlobalRules([existing]);
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([_paidProfile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => _paidProfile.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [Proxy(name: 'US-LA', type: 'ss')]),
      ]),
      globalRulesProvider.overrideWith(() => rules),
    ]);

    await _pump(tester, container, const ShanhaiRules());
    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'new.example.com');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(rules.deleted, isEmpty);
    expect(rules.added, isEmpty);
    expect(find.text('当前配置没有“日本”目标，已保存规则会保留。'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('shanhai_sets')!) as List;
    expect(saved.single['r'], '日本');
    expect(saved.single['i'], [73]);
  });

  testWidgets('free users can preview rule content but cannot edit it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const free = Profile(
      id: 2,
      type: ProfileType.url,
      label: 'Free subscription',
      url: 'https://example.com/free.yaml',
      autoUpdateDuration: Duration.zero,
    );
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([free])),
      currentProfileIdProvider.overrideWithBuild((_, _) => free.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [Proxy(name: 'JP-01', type: 'ss')]),
      ]),
      globalRulesProvider.overrideWith(() => TestGlobalRules()),
    ]);

    await _pump(tester, container, const ShanhaiRules());
    expect(find.text('日本'), findsWidgets);
    expect(find.textContaining('自动优选'), findsNothing);
    expect(find.textContaining('无当前节点'), findsNothing);
    expect(find.text('日本住宅'), findsNothing);
    expect(find.text('韩国住宅'), findsNothing);
    final createFinder = find.widgetWithText(FilledButton, '新建分组');
    await tester.scrollUntilVisible(
      createFinder,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    final create = tester.widget<FilledButton>(createFinder);
    expect(create.onPressed, isNull);
    final advanced = find.text('高级操作');
    await tester.scrollUntilVisible(
      advanced,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    final import = find.widgetWithText(OutlinedButton, '导入规则');
    expect(tester.widget<OutlinedButton>(import).onPressed, isNull);
  });

  testWidgets(
    'subscription cards refresh and delete only through local actions',
    (tester) async {
      const localProfile = Profile(
        id: 2,
        type: ProfileType.file,
        label: '本地配置',
        autoUpdateDuration: Duration.zero,
      );
      const legacyFileSubscription = Profile(
        id: 3,
        type: ProfileType.file,
        label: '旧链接订阅',
        url: 'https://legacy.example.com/sub.yaml',
        autoUpdateDuration: Duration.zero,
      );
      final profilesAction = _RecordingProfilesAction();
      final container = _container([
        profilesProvider.overrideWith(
          () => TestProfiles([
            _paidProfile,
            legacyFileSubscription,
            localProfile,
          ]),
        ),
        currentProfileIdProvider.overrideWithBuild((_, _) => _paidProfile.id),
        profilesActionProvider.overrideWith(() => profilesAction),
        shanhaiAccountProvider.overrideWithBuild(
          (_, _) => const ShanhaiAccountState(hasStoredAuth: true),
        ),
      ]);

      await _pump(tester, container, const ShanhaiMine());
      tester.view.physicalSize = const Size(420, 1800);
      await tester.pump();
      expect(find.text('会员中心'), findsOneWidget);
      expect(find.text('退出登录'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '退出登录'))
            .onPressed,
        isNotNull,
      );
      expect(find.text('关于'), findsOneWidget);
      expect(find.text('语言'), findsNothing);
      expect(find.text('字体'), findsNothing);
      expect(find.text('高级设置'), findsNothing);
      expect(
        tester.getTopLeft(find.text('会员中心')).dy,
        lessThan(tester.getTopLeft(find.text('关于')).dy),
      );
      final memberEntry = find.ancestor(
        of: find.text('会员中心'),
        matching: find.byType(InkWell),
      );
      expect(tester.widget<InkWell>(memberEntry).onTap, isNotNull);

      final refreshButtons = find.widgetWithText(TextButton, '刷新');
      expect(refreshButtons, findsNWidgets(3));
      expect(
        tester.widget<TextButton>(refreshButtons.at(0)).onPressed,
        isNotNull,
      );
      expect(
        tester.widget<TextButton>(refreshButtons.at(1)).onPressed,
        isNotNull,
      );
      expect(tester.widget<TextButton>(refreshButtons.at(2)).onPressed, isNull);
      expect(find.widgetWithText(TextButton, '删除'), findsNWidgets(3));

      await tester.tap(refreshButtons.at(1));
      await tester.pumpAndSettle();
      expect(profilesAction.updated, [legacyFileSubscription.id]);

      await tester.tap(find.widgetWithText(TextButton, '删除').first);
      await tester.pumpAndSettle();
      expect(find.text('将从本机移除此订阅记录及已下载配置。服务器上的订阅和账号不会改变。'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, '删除'),
        ),
      );
      await tester.pumpAndSettle();
      expect(profilesAction.deleted, [_paidProfile.id]);

      await tester.tap(find.text('关于'));
      await tester.pumpAndSettle();
      expect(find.text('关于山海'), findsOneWidget);
      expect(find.text('语言'), findsNothing);
      expect(find.text('字体'), findsNothing);
    },
  );

  testWidgets('subscription input keeps long-press selection and import flow', (
    tester,
  ) async {
    final profilesAction = _RecordingProfilesAction();
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles()),
      currentProfileIdProvider.overrideWithBuild((_, _) => null),
      profilesActionProvider.overrideWith(() => profilesAction),
      shanhaiAccountProvider.overrideWithBuild(
        (_, _) => const ShanhaiAccountState(),
      ),
    ]);

    await _pump(tester, container, const ShanhaiMine());
    expect(find.text('扫描二维码'), findsOneWidget);
    final field = find.byType(EditableText).first;
    await tester.enterText(field, 'https://sub.example.com/config.yaml');
    await tester.longPress(field);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.enterText(
      find.byType(TextField).first,
      'https://sub.example.com/config.yaml',
    );
    await tester.tap(find.widgetWithText(FilledButton, '导入订阅'));
    await tester.pumpAndSettle();
    expect(profilesAction.imported, ['https://sub.example.com/config.yaml']);
  });

  testWidgets(
    'node page refreshes the active URL profile from its top toolbar',
    (tester) async {
      final profile = _paidProfile.copyWith(currentGroupName: 'Proxy');
      final profilesAction = _RecordingProfilesAction();
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', const [Proxy(name: 'SG-01', type: 'ss')]),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        profilesActionProvider.overrideWith(() => profilesAction),
      ]);
      _setProbe(container, 'SG-01', entryDelayMs: 28, available: true);

      await _pump(tester, container, const ShanhaiNodes());
      final refresh = find.widgetWithText(TextButton, '刷新订阅');
      expect(refresh, findsOneWidget);
      expect(find.text('测速'), findsOneWidget);
      expect(find.text('每日更新最快节点；测速失败或超时可刷新订阅'), findsOneWidget);
      expect(
        tester.getTopLeft(refresh).dy,
        lessThan(tester.getTopLeft(find.text('选节点')).dy),
      );
      expect(tester.getTopLeft(refresh).dx, greaterThan(180));

      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(profilesAction.updated, [profile.id]);
    },
  );

  testWidgets(
    'URL import leaves another active profile in place until confirmed switch',
    (tester) async {
      const link = 'https://sub.example.com/config.yaml';
      final imported = Profile.normal(label: '新加坡订阅', url: link);
      final profilesAction = _RecordingProfilesAction()
        ..profileToImport = imported;
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([_paidProfile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => _paidProfile.id),
        profilesActionProvider.overrideWith(() => profilesAction),
        shanhaiAccountProvider.overrideWithBuild(
          (_, _) => const ShanhaiAccountState(),
        ),
      ]);

      await _pump(tester, container, const ShanhaiMine());
      await tester.enterText(find.byType(TextField).first, link);
      await tester.tap(find.widgetWithText(FilledButton, '导入订阅'));
      await tester.pumpAndSettle();

      expect(profilesAction.imported, [link]);
      expect(container.read(currentProfileIdProvider), _paidProfile.id);
      expect(find.textContaining('已导入“新加坡订阅”'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '切换并应用').first);
      await tester.pumpAndSettle();

      expect(container.read(currentProfileIdProvider), _paidProfile.id);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('切换会用“新加坡订阅”替换当前核心配置，可能中断当前连接。是否继续？'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, '切换并应用'),
        ),
      );
      await tester.pumpAndSettle();
      expect(container.read(currentProfileIdProvider), imported.id);
    },
  );

  testWidgets(
    'empty node page keeps an explicit switch path to another imported subscription',
    (tester) async {
      final imported = Profile.normal(
        label: '备用订阅',
        url: 'https://backup.example.com/sub.yaml',
      );
      final container = _container([
        profilesProvider.overrideWith(
          () => TestProfiles([_paidProfile, imported]),
        ),
        currentProfileIdProvider.overrideWithBuild((_, _) => _paidProfile.id),
        groupsProvider.overrideWithValue(const []),
      ]);

      await _pump(tester, container, const ShanhaiNodes());
      expect(find.text('刷新订阅'), findsOneWidget);
      final switchButton = find.widgetWithText(TextButton, '切换并应用');
      expect(switchButton, findsOneWidget);
      await tester.tap(switchButton);
      await tester.pumpAndSettle();

      expect(container.read(currentProfileIdProvider), _paidProfile.id);
      expect(find.text('切换会用“备用订阅”替换当前核心配置，可能中断当前连接。是否继续？'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '保留当前配置'));
      await tester.pumpAndSettle();
      expect(container.read(currentProfileIdProvider), _paidProfile.id);

      await tester.tap(switchButton);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '切换并应用'));
      await tester.pumpAndSettle();
      expect(container.read(currentProfileIdProvider), imported.id);
    },
  );

  testWidgets('regional quick-pick tests delays on the full Proxy selector', (
    tester,
  ) async {
    const testUrl = 'https://delay.example.com';
    final profile = _paidProfile.copyWith(
      selectedMap: const {'Proxy': 'US-01', 'Secondary': 'JP-Slow'},
    );
    final proxiesAction = _RecordingProxiesAction();
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [
          Proxy(name: 'US-01', type: 'ss'),
          Proxy(name: 'JP-Slow', type: 'ss'),
          Proxy(name: 'JP-Fast', type: 'vmess'),
        ], testUrl: testUrl),
        _group('Secondary', const [Proxy(name: 'Other-01', type: 'ss')]),
      ]),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      proxiesActionProvider.overrideWith(() => proxiesAction),
    ]);
    _setProbe(container, 'JP-Slow', entryDelayMs: 240, available: true);
    _setProbe(container, 'JP-Fast', entryDelayMs: 30, available: true);
    _setProbe(container, 'US-01', entryDelayMs: 50, available: true);

    await _pump(tester, container, const ShanhaiNodes());
    expect(find.text('未测速'), findsNothing);
    await tester.tap(find.text('日本'));
    await tester.pumpAndSettle();

    expect(proxiesAction.tested, unorderedEquals(['JP-Slow', 'JP-Fast']));
    expect(proxiesAction.testedUrl, testUrl);
    expect(proxiesAction.selections, [(group: 'Proxy', proxy: 'JP-Fast')]);
  });

  testWidgets(
    'Singapore quick-pick recognizes the traditional Lion City alias',
    (tester) async {
      const testUrl = 'https://delay.example.com';
      final profile = _paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': '獅城-01'},
      );
      final proxiesAction = _RecordingProxiesAction();
      final commonAction = _RecordingCommonAction();
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', const [
            Proxy(name: '獅城-01', type: 'ss'),
          ], testUrl: testUrl),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
        commonActionProvider.overrideWith(() => commonAction),
      ]);
      _setProbe(container, '獅城-01', entryDelayMs: 28, available: true);

      await _pump(tester, container, const ShanhaiNodes());
      expect(find.text('新加坡'), findsOneWidget);
      await tester.tap(find.text('新加坡'));
      await tester.pumpAndSettle();

      expect(proxiesAction.selections, [(group: 'Proxy', proxy: '獅城-01')]);
      expect(commonAction.toggles, 0);
    },
  );

  testWidgets(
    'Singapore quick-pick finds all matching nodes in a 16-node group',
    (tester) async {
      const testUrl = 'https://delay.example.com';
      final profile = _paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'SG-01'},
      );
      final proxiesAction = _RecordingProxiesAction();
      final all = <Proxy>[
        const Proxy(name: 'SG-01', type: 'ss'),
        for (var i = 0; i < 7; i++) Proxy(name: 'Node-${i + 1}', type: 'ss'),
        const Proxy(name: '新加坡-02', type: 'vless'),
        for (var i = 0; i < 6; i++) Proxy(name: 'Node-${i + 8}', type: 'ss'),
        const Proxy(name: '獅城-03', type: 'vless'),
      ];
      expect(all, hasLength(16));
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', all, testUrl: testUrl),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);
      _setProbe(container, 'SG-01', entryDelayMs: 70, available: true);
      _setProbe(container, '新加坡-02', entryDelayMs: 44, available: true);
      _setProbe(container, '獅城-03', entryDelayMs: 55, available: true);

      await _pump(tester, container, const ShanhaiNodes());
      proxiesAction
        ..tested.clear()
        ..selections.clear();
      proxiesAction.testedUrl = null;
      await tester.tap(find.text('新加坡'));
      await tester.pumpAndSettle();

      expect(
        proxiesAction.tested,
        unorderedEquals(['SG-01', '新加坡-02', '獅城-03']),
      );
      expect(proxiesAction.selections, [(group: 'Proxy', proxy: '新加坡-02')]);
    },
  );

  testWidgets(
    'all-node list aggregates groups while Shanhai prefers the full Proxy selector',
    (tester) async {
      final profile = _paidProfile.copyWith(currentGroupName: 'Secondary');
      final mainNodes = <Proxy>[
        for (var i = 1; i <= 10; i++) Proxy(name: 'Node-$i', type: 'ss'),
        const Proxy(name: 'SG-11', type: 'ss'),
        const Proxy(name: 'Node-12', type: 'ss'),
        const Proxy(name: 'Node-13', type: 'ss'),
        const Proxy(name: '新加坡-14', type: 'ss'),
        const Proxy(name: 'Node-15', type: 'ss'),
        const Proxy(name: '獅城-16', type: 'ss'),
      ];
      final secondaryNodes = [
        for (var i = 1; i <= 10; i++) Proxy(name: 'Secondary-$i', type: 'ss'),
      ];
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Secondary', secondaryNodes),
          _group('Proxy', mainNodes),
        ]),
      ]);

      await _pump(tester, container, const ShanhaiNodes());

      expect(find.text('全部节点（26）'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('SG-11'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('SG-11'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('新加坡-14'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('新加坡-14'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('獅城-16'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('獅城-16'), findsOneWidget);
      expect(find.text('全部节点（10）'), findsNothing);
    },
  );

  testWidgets(
    'only nodes reachable from the main selector or its visible child selector can be chosen',
    (tester) async {
      final profile = _paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'JP-01'},
      );
      final proxiesAction = _RecordingProxiesAction();
      final hidden = Group(
        type: GroupType.Selector,
        name: 'HiddenGroup',
        hidden: true,
        all: const [Proxy(name: 'US-01', type: 'ss')],
      );
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', const [
            Proxy(name: 'JP-01', type: 'ss'),
            Proxy(name: 'SingaporeGroup', type: 'Selector'),
          ]),
          _group('SingaporeGroup', const [Proxy(name: 'SG-01', type: 'ss')]),
          _group('OrphanGroup', const [Proxy(name: 'HK-01', type: 'ss')]),
          hidden,
        ]),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);

      await _pump(tester, container, const ShanhaiNodes());
      expect(find.text('全部节点（4）'), findsOneWidget);
      expect(find.text('SG-01'), findsOneWidget);
      for (final node in ['HK-01', 'US-01']) {
        final tile = find
            .ancestor(of: find.text(node), matching: find.byType(InkWell))
            .first;
        expect(tester.widget<InkWell>(tile).onTap, isNull);
        await tester.tap(find.text(node));
        await tester.pumpAndSettle();
      }
      expect(proxiesAction.selections, isEmpty);

      final reachableTile = find
          .ancestor(of: find.text('SG-01'), matching: find.byType(InkWell))
          .first;
      expect(tester.widget<InkWell>(reachableTile).onTap, isNotNull);
      await tester.tap(find.text('SG-01'));
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'SingaporeGroup', proxy: 'SG-01'),
        (group: 'Proxy', proxy: 'SingaporeGroup'),
      ]);
    },
  );

  testWidgets(
    'shows and selects child-selector Singapore nodes and sorts individual residential nodes by region',
    (tester) async {
      final profile = _paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'Main-1', 'SingaporeGroup': 'SG-01'},
      );
      final proxiesAction = _RecordingProxiesAction();
      final mainNodes = <Proxy>[
        for (var i = 1; i <= 10; i++) Proxy(name: 'Main-$i', type: 'ss'),
        const Proxy(name: 'SingaporeGroup', type: 'Selector'),
      ];
      const singaporeNodes = <Proxy>[
        Proxy(name: '日本住宅-01', type: 'ss'),
        Proxy(name: 'SG-01', type: 'ss'),
        Proxy(name: '新加坡-02', type: 'vless'),
        Proxy(name: '獅城-03', type: 'ss'),
      ];
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', mainNodes),
          _group('SingaporeGroup', singaporeNodes),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);
      _setProbe(container, 'SG-01', entryDelayMs: 35, available: true);
      _setProbe(container, '新加坡-02', entryDelayMs: 18, available: true);
      _setProbe(container, '獅城-03', entryDelayMs: 26, available: true);

      await _pump(tester, container, const ShanhaiNodes());
      tester.view.physicalSize = const Size(420, 1800);
      await tester.pump();

      expect(find.text('全部节点（14）'), findsOneWidget);
      expect(find.text('住宅组'), findsNothing);
      expect(find.text('日本住宅-01'), findsOneWidget);
      expect(find.text('当前配置暂无匹配节点'), findsNothing);
      expect(
        tester.getTopLeft(find.text('优选地区')).dy,
        lessThan(tester.getTopLeft(find.text('地区快速切换')).dy),
      );
      expect(
        tester.getTopLeft(find.text('地区快速切换')).dy,
        lessThan(tester.getTopLeft(find.text('全部节点（14）')).dy),
      );
      expect(
        tester.getTopLeft(find.text('日本住宅-01')).dy,
        lessThan(tester.getTopLeft(find.text('SG-01')).dy),
      );
      expect(
        tester.getTopLeft(find.text('SG-01')).dy,
        lessThan(tester.getTopLeft(find.text('Main-1')).dy),
      );
      final singaporeCard = find.ancestor(
        of: find.text('新加坡'),
        matching: find.byType(InkWell),
      );
      expect(singaporeCard, findsOneWidget);
      await tester.tap(singaporeCard);
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'SingaporeGroup', proxy: '新加坡-02'),
        (group: 'Proxy', proxy: 'SingaporeGroup'),
      ]);

      proxiesAction.selections.clear();
      await tester.scrollUntilVisible(
        find.text('獅城-03'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('獅城-03'));
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'SingaporeGroup', proxy: '獅城-03'),
        (group: 'Proxy', proxy: 'SingaporeGroup'),
      ]);
    },
  );

  testWidgets(
    'real GLOBAL-only proxy.watch snapshot exposes 16 nodes and selects Singapore in GLOBAL',
    (tester) async {
      final dto = ProxyGroupsDto.fromJson(
        Map<String, Object?>.from(
          jsonDecode(shanhaiRealProxyWatchSnapshot) as Map,
        ),
      );
      final worker = ProxyWorker();
      addTearDown(worker.close);
      worker.apply(_TestProxiesReset(dto));
      final groups =
          await tester.runAsync(
            () => worker.build(
              sortType: ProxiesSortType.none,
              delayMap: const {},
              selectedMap: const {},
              defaultTestUrl: '',
            ),
          ) ??
          (throw StateError('ProxyWorker did not return GLOBAL groups'));
      expect(groups, hasLength(1));
      expect(groups.single.name, 'GLOBAL');
      expect(
        groups.single.all.where(
          (proxy) => proxy.name != 'DIRECT' && proxy.name != 'REJECT',
        ),
        hasLength(16),
      );

      final profile = _paidProfile.copyWith(
        currentGroupName: 'MissingProxy',
        selectedMap: const {'GLOBAL': 'DIRECT'},
      );
      final proxiesAction = _RecordingProxiesAction();
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue(groups),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);
      _setProbe(container, '🇸🇬 新加坡 A', entryDelayMs: 55, available: true);
      _setProbe(container, '🇸🇬 新加坡 B', entryDelayMs: 24, available: true);
      _setProbe(container, '🇸🇬 新加坡 C', entryDelayMs: 37, available: true);

      await _pump(tester, container, const ShanhaiNodes());
      tester.view.physicalSize = const Size(420, 1800);
      await tester.pumpAndSettle();

      expect(find.text('全部节点（16）'), findsOneWidget);
      expect(find.text('住宅组'), findsNothing);
      expect(find.text('日本住宅 A'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('优选地区')).dy,
        lessThan(tester.getTopLeft(find.text('地区快速切换')).dy),
      );
      expect(
        tester.getTopLeft(find.text('地区快速切换')).dy,
        lessThan(tester.getTopLeft(find.text('全部节点（16）')).dy),
      );
      expect(
        tester.getTopLeft(find.text('日本')).dy,
        lessThan(tester.getTopLeft(find.text('新加坡')).dy),
      );
      expect(
        tester.getTopLeft(find.text('新加坡')).dy,
        lessThan(tester.getTopLeft(find.text('美国')).dy),
      );
      expect(
        tester.getTopLeft(find.text('美国')).dy,
        lessThan(tester.getTopLeft(find.text('香港')).dy),
      );

      proxiesAction
        ..tested.clear()
        ..selections.clear();
      await tester.tap(
        find
            .ancestor(of: find.text('新加坡'), matching: find.byType(InkWell))
            .first,
      );
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'GLOBAL', proxy: '🇸🇬 新加坡 B'),
      ]);

      await tester.scrollUntilVisible(
        find.text('韩国住宅 A'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('韩国住宅 A'), findsOneWidget);
      for (final node in const ['新加坡 A', '新加坡 B', '新加坡 C']) {
        await tester.ensureVisible(find.text(node));
        expect(find.text(node), findsOneWidget);
      }
    },
  );

  testWidgets(
    'Korea residential A/B flags map once without changing proxy names',
    (tester) async {
      const koreaNodes = <Proxy>[
        Proxy(name: '🇰🇷 韩国住宅 A', type: 'ss'),
        Proxy(name: '🇰🇷 韩国住宅 B', type: 'ss'),
        Proxy(name: 'KR_HOME_A', type: 'ss'),
        Proxy(name: 'KR_HOME_B', type: 'ss'),
      ];
      final profile = _paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': '🇰🇷 韩国住宅 A'},
      );
      final proxiesAction = _RecordingProxiesAction();
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([_group('Proxy', koreaNodes)]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);

      await _pump(tester, container, const ShanhaiNodes());
      tester.view.physicalSize = const Size(420, 1800);
      await tester.pump();

      for (final label in ['韩国住宅 A', '韩国住宅 B', 'KR_HOME_A', 'KR_HOME_B']) {
        final nodeName = find.text(label);
        expect(nodeName, findsOneWidget);
        final nodeRow = find
            .ancestor(of: nodeName, matching: find.byType(Row))
            .first;
        expect(
          find.descendant(of: nodeRow, matching: find.text('🇰🇷')),
          findsOneWidget,
        );
      }
      expect(find.text('🇰🇷 韩国住宅 A'), findsNothing);
      expect(find.text('🇰🇷 韩国住宅 B'), findsNothing);

      await tester.tap(find.text('KR_HOME_B'));
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [(group: 'Proxy', proxy: 'KR_HOME_B')]);
    },
  );

  testWidgets('shows proxy availability separately from entry TCP delay', (
    tester,
  ) async {
    const testUrl = 'https://delay.example.com';
    final profile = _paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'SG-01'},
    );
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [
          Proxy(name: 'SG-01', type: 'ss'),
        ], testUrl: testUrl),
      ]),
    ]);
    _setProbe(container, 'SG-01', entryDelayMs: 27, available: false);

    await _pump(tester, container, const ShanhaiNodes());

    expect(find.textContaining('测速失败 · 入口 27 ms'), findsNWidgets(2));
    expect(find.text('未测速'), findsNothing);
  });

  testWidgets('regional quick-pick explains when Core is not connected', (
    tester,
  ) async {
    final profile = _paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'SG-01'},
    );
    final proxiesAction = _RecordingProxiesAction();
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [Proxy(name: 'SG-01', type: 'ss')]),
      ]),
      proxiesActionProvider.overrideWith(() => proxiesAction),
    ]);

    await _pump(tester, container, const ShanhaiNodes());
    expect(find.text('请先启动核心，才能测试节点延迟'), findsOneWidget);
    expect(find.text('请先启动核心，再测速或切换节点'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '测速并选最快'))
          .onPressed,
      isNull,
    );
    final singapore = find.text('新加坡');
    final card = tester.widget<InkWell>(
      find.ancestor(of: singapore, matching: find.byType(InkWell)).first,
    );
    expect(card.onTap, isNull);
    expect(proxiesAction.tested, isEmpty);
    expect(proxiesAction.selections, isEmpty);
  });

  testWidgets('Singapore remains visible but disabled when no node matches', (
    tester,
  ) async {
    final profile = _paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'US-01'},
    );
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [Proxy(name: 'US-01', type: 'ss')]),
      ]),
    ]);

    await _pump(tester, container, const ShanhaiNodes());

    final singapore = find.text('新加坡');
    expect(singapore, findsOneWidget);
    expect(find.text('当前配置暂无匹配节点'), findsOneWidget);
    expect(find.text('无可用节点'), findsOneWidget);
    final card = tester.widget<InkWell>(
      find.ancestor(of: singapore, matching: find.byType(InkWell)).first,
    );
    expect(card.onTap, isNull);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('🇸🇬 新加坡'), findsOneWidget);
  });

  testWidgets(
    'Singapore URLTest subgroup stays selectable without direct nodes',
    (tester) async {
      const autoName = '🇸🇬 新加坡自动优选';
      final profile = _paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'JP-01'},
      );
      final proxiesAction = _RecordingProxiesAction();
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', const [
            Proxy(name: 'JP-01', type: 'ss'),
            Proxy(name: autoName, type: 'url-test'),
          ]),
          _group(autoName, const [
            Proxy(name: 'SG-01', type: 'ss'),
          ], type: GroupType.URLTest),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);

      _setProbe(container, 'SG-01', entryDelayMs: 39, available: true);
      await _pump(tester, container, const ShanhaiNodes());
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('🇸🇬 新加坡'));
      await tester.pumpAndSettle();

      final autoSwitch = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '自动优选'),
      );
      expect(autoSwitch.onChanged, isNotNull);
      await tester.tap(find.byType(Switch));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(proxiesAction.selections, [
        (group: 'Proxy', proxy: autoName),
        (group: autoName, proxy: 'SG-01'),
      ]);
    },
  );

  testWidgets('infers the current region and enables the real URLTest switch', (
    tester,
  ) async {
    const testUrl = 'https://delay.example.com';
    const autoName = '🇺🇸 美国自动优选';
    final profile = _paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'US-01'},
    );
    final proxiesAction = _RecordingProxiesAction();
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [
          Proxy(name: 'US-01', type: 'ss'),
          Proxy(name: autoName, type: 'url-test'),
        ], testUrl: testUrl),
        _group(
          autoName,
          const [
            Proxy(name: 'US-01', type: 'ss'),
            Proxy(name: 'US-02', type: 'vless'),
          ],
          testUrl: testUrl,
          type: GroupType.URLTest,
        ),
      ]),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      proxiesActionProvider.overrideWith(() => proxiesAction),
    ]);
    _setProbe(container, 'US-01', entryDelayMs: 48, available: true);
    _setProbe(container, 'US-02', entryDelayMs: 24, available: true);

    await _pump(tester, container, const ShanhaiNodes());

    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      '美国',
    );
    final autoSwitch = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '自动优选'),
    );
    expect(autoSwitch.value, isFalse);
    expect(autoSwitch.onChanged, isNotNull);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(proxiesAction.selections, [
      (group: 'Proxy', proxy: autoName),
      (group: autoName, proxy: 'US-02'),
    ]);
  });

  testWidgets(
    'without a URLTest group, one-shot quick-pick is a working button',
    (tester) async {
      const testUrl = 'https://delay.example.com';
      final profile = _paidProfile.copyWith(
        currentGroupName: 'Proxy',
        selectedMap: const {'Proxy': 'US-Slow'},
      );
      final proxiesAction = _RecordingProxiesAction();
      final container = _container([
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Proxy', const [
            Proxy(name: 'US-Slow', type: 'ss'),
            Proxy(name: 'US-Fast', type: 'vless'),
          ], testUrl: testUrl),
        ]),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        proxiesActionProvider.overrideWith(() => proxiesAction),
      ]);
      _setProbe(container, 'US-Slow', entryDelayMs: 180, available: true);
      _setProbe(container, 'US-Fast', entryDelayMs: 42, available: true);

      await _pump(tester, container, const ShanhaiNodes());

      expect(find.widgetWithText(SwitchListTile, '自动优选'), findsNothing);
      final quickPick = find.widgetWithText(FilledButton, '测速并选最快');
      expect(tester.widget<FilledButton>(quickPick).onPressed, isNotNull);
      await tester.tap(quickPick);
      await tester.pumpAndSettle();

      expect(proxiesAction.tested, unorderedEquals(['US-Slow', 'US-Fast']));
      expect(proxiesAction.testedUrl, testUrl);
      expect(proxiesAction.selections, [(group: 'Proxy', proxy: 'US-Fast')]);
    },
  );

  testWidgets('quick-pick excludes a faster node when proxy access fails', (
    tester,
  ) async {
    final profile = _paidProfile.copyWith(
      currentGroupName: 'Proxy',
      selectedMap: const {'Proxy': 'US-Slow'},
    );
    final proxiesAction = _RecordingProxiesAction();
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [
          Proxy(name: 'US-Slow', type: 'ss'),
          Proxy(name: 'US-Fast-But-Broken', type: 'vless'),
        ]),
      ]),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      proxiesActionProvider.overrideWith(() => proxiesAction),
    ]);
    _setProbe(container, 'US-Slow', entryDelayMs: 120, available: true);
    _setProbe(
      container,
      'US-Fast-But-Broken',
      entryDelayMs: 8,
      available: false,
    );

    await _pump(tester, container, const ShanhaiNodes());
    await tester.tap(find.text('美国'));
    await tester.pumpAndSettle();

    expect(proxiesAction.selections, [(group: 'Proxy', proxy: 'US-Slow')]);
  });

  testWidgets('explains when only paid residential nodes match the region', (
    tester,
  ) async {
    const freeProfile = Profile(
      id: 4,
      type: ProfileType.url,
      label: 'Free plan',
      url: 'https://example.com/free.yaml',
      currentGroupName: 'Proxy',
      selectedMap: {'Proxy': 'US-Residential-01'},
      autoUpdateDuration: Duration.zero,
    );
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles([freeProfile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => freeProfile.id),
      groupsProvider.overrideWithValue([
        _group('Proxy', const [
          Proxy(name: 'US-Residential-01', type: 'vless'),
        ]),
      ]),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
    ]);

    await _pump(tester, container, const ShanhaiNodes());

    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      '美国',
    );
    expect(find.text('该地区匹配的是付费住宅节点，当前套餐不可选择'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '测速并选最快'))
          .onPressed,
      isNull,
    );
  });

  test(
    'Android connection status uses actual VPN service state, not Core TUN',
    () {
      expect(
        shanhaiVpnActive(
          isAndroid: true,
          coreTunEnabled: true,
          androidActualVpnEnabled: false,
          androidObservationConfirmed: true,
        ),
        isFalse,
      );
      expect(
        shanhaiVpnActive(
          isAndroid: true,
          coreTunEnabled: false,
          androidActualVpnEnabled: true,
          androidObservationConfirmed: true,
        ),
        isTrue,
      );
      expect(
        shanhaiVpnActive(
          isAndroid: true,
          coreTunEnabled: true,
          androidActualVpnEnabled: true,
          androidObservationConfirmed: false,
        ),
        isFalse,
      );
      expect(
        shanhaiVpnActive(
          isAndroid: false,
          coreTunEnabled: true,
          androidActualVpnEnabled: false,
          androidObservationConfirmed: false,
        ),
        isTrue,
      );
    },
  );

  testWidgets('home circle haptics only when manually tapped', (tester) async {
    final commonAction = _RecordingCommonAction();
    final container = _container([
      profilesProvider.overrideWith(() => TestProfiles()),
      currentProfileIdProvider.overrideWithBuild((_, _) => null),
      groupsProvider.overrideWithValue(const <Group>[]),
      commonActionProvider.overrideWith(() => commonAction),
    ]);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pump(tester, container, const ShanhaiHome());
    expect(
      calls.where((call) => call.method == 'HapticFeedback.vibrate'),
      isEmpty,
    );
    await tester.tap(find.text('未连接'));
    await tester.pumpAndSettle();

    expect(commonAction.toggles, 1);
    expect(
      calls.where(
        (call) =>
            call.method == 'HapticFeedback.vibrate' &&
            call.arguments == 'HapticFeedbackType.selectionClick',
      ),
      hasLength(1),
    );
  });
}
