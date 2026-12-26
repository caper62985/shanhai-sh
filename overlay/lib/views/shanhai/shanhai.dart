import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/scan.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/shanhai_account.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart' as ui;
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/views/shanhai.dart' as account_view;
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bg = Color(0xFF1C1E1C),
    _card = Color(0xFF232523),
    _ink = Color(0xFFE9E7DD);
const _sub = Color(0xFF9A9C94),
    _green = Color(0xFFA8C5A0),
    _amber = Color(0xFFD9B566);

TextStyle _t(double size, [Color color = _ink, bool bold = false]) => TextStyle(
  fontSize: size,
  color: color,
  fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
);

Widget _box(Widget child, {bool active = false, VoidCallback? onTap}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: _card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: active ? _green : const Color(0xFF2E322E),
            width: active ? 2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(18), child: child),
        ),
      ),
    );

/// Upstream runs PrismApp without Material localizations, so Material
/// widgets (TextField/FilledButton/...) throw and render as a grey box.
/// Provide them (plus a dark Theme) for every Shanhai page/dialog.
Widget _material(Widget child) => Localizations(
  locale: const Locale('zh'),
  delegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ],
  child: Theme(
    data: ThemeData.dark(useMaterial3: true).copyWith(
      scaffoldBackgroundColor: _bg,
      colorScheme: const ColorScheme.dark(primary: _green, surface: _card),
    ),
    child: child,
  ),
);

Widget _page(List<Widget> children, {Widget? headerActions}) => _material(
  Material(
    color: _bg,
    child: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.asset(
                    'assets/images/shanhai-brand-logo.jpg',
                    width: 42,
                    height: 42,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('山海', style: _t(21, _ink, true)),
                      Text('世界在指尖', style: _t(12, _sub)),
                    ],
                  ),
                ),
                if (headerActions != null) const SizedBox(width: 8),
                if (headerActions != null)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 170),
                    child: headerActions,
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 18),
              children: children,
            ),
          ),
        ],
      ),
    ),
  ),
);

Future<void> _confirmAndSwitchProfile(
  BuildContext context,
  WidgetRef ref,
  Profile profile,
) async {
  final currentId = ref.read(currentProfileIdProvider);
  if (currentId == profile.id) return;
  if (currentId != null) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _material(
        AlertDialog(
          title: const Text('切换并应用订阅？'),
          content: Text('切换会用“${profile.realLabel}”替换当前核心配置，可能中断当前连接。是否继续？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留当前配置'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('切换并应用'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !context.mounted) return;
  }
  ref.read(currentProfileIdProvider.notifier).value = profile.id;
}

/// Prefer a conventional full selector; converted subscriptions may expose
/// only GLOBAL, which is still a valid selectable group for their proxies.
Group? _mainGroup(List<Group> groups, {String? preferredName}) {
  final selectors = groups
      .where(
        (group) =>
            group.type == GroupType.Selector &&
            group.hidden != true &&
            group.name.toUpperCase() != 'GLOBAL',
      )
      .toList();
  for (final group in selectors) {
    final name = group.name.trim().toLowerCase();
    if (name == 'proxy' || name == '代理' || name == '节点选择' || name == '代理选择') {
      return group;
    }
  }
  final preferred = selectors
      .where((group) => group.name == preferredName)
      .firstOrNull;
  if (preferred != null) return preferred;
  return selectors.firstOrNull ??
      groups
          .where(
            (group) =>
                group.type == GroupType.Selector &&
                group.hidden != true &&
                group.name.trim().toUpperCase() == 'GLOBAL',
          )
          .firstOrNull;
}

bool shanhaiVpnActive({
  required bool isAndroid,
  required bool coreTunEnabled,
  required bool androidActualVpnEnabled,
  required bool androidObservationConfirmed,
}) => isAndroid
    ? androidObservationConfirmed && androidActualVpnEnabled
    : coreTunEnabled;

class ShanhaiHome extends ConsumerWidget {
  const ShanhaiHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isRunning = ref.watch(isStartProvider);
    final coreConnected = ref.watch(coreStatusProvider) == CoreStatus.connected;
    final tunEnabled = ref.watch(
      updateParamsProvider.select((patch) => patch.tun?.enable ?? false),
    );
    final isAndroid = system.isAndroid;
    final serviceView = ref.watch(androidServiceViewProvider);
    final observation = serviceView.last;
    final vpnSetting = ref.watch(vpnSettingProvider);
    final vpnStateKnown =
        !isAndroid ||
        (serviceView.known && observation != null && observation.settled);
    final androidObservationConfirmed =
        vpnStateKnown &&
        observation?.wanted == true &&
        observation?.paused != true;
    final vpnActive = shanhaiVpnActive(
      isAndroid: isAndroid,
      coreTunEnabled: tunEnabled,
      androidActualVpnEnabled: observation?.actual?.options.enable == true,
      androidObservationConfirmed: androidObservationConfirmed,
    );
    final on = isRunning && coreConnected && vpnActive;
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final profile = ref.watch(currentProfileProvider);
    final group = _mainGroup(
      ref.watch(groupsProvider),
      preferredName: profile?.currentGroupName,
    );
    final node = group == null
        ? null
        : ref.watch(selectedProxyNameProvider(group.name));
    final actualNode = node == null
        ? null
        : ref.watch(realSelectedProxyStateProvider(node)).proxyName;
    final probe = actualNode == null
        ? null
        : ref.watch(shanhaiProbeProvider.select((state) => state[actualNode]));
    final info = profile?.subscriptionInfo;
    final connectionLabel = !isRunning
        ? '未连接'
        : !coreConnected
        ? '连接中'
        : !vpnStateKnown
        ? 'VPN 状态确认中'
        : vpnActive
        ? '已连接'
        : '未启用 VPN';
    final connectionHint = !isRunning
        ? isAndroid
              ? '点击大圆圈启动 VPN；未授权时会请求系统许可'
              : '当前节点已准备好，连接状态由你控制'
        : !coreConnected
        ? '正在启动核心与 VPN 服务'
        : !vpnStateKnown
        ? '正在等待 Android VPN 服务报告实际状态'
        : vpnActive
        ? isAndroid
              ? 'Core 与 Android VPN 服务已启动'
              : 'Core 与 VPN/TUN 已启动'
        : isAndroid && vpnSetting.enable
        ? 'Core 已启动，但 Android VPN 隧道未运行。点击大圆圈重试并授权。'
        : isAndroid
        ? 'VPN 开关已关闭。点击大圆圈启用；需要时会请求系统授权。'
        : 'Core 已启动，但 TUN 未启用，系统流量不会进入代理';

    Future<void> onConnectionTap() async {
      unawaited(HapticFeedback.selectionClick());
      if (isAndroid && !isRunning) {
        if (!ref.read(vpnSettingProvider).enable) {
          ref
              .read(vpnSettingProvider.notifier)
              .update((state) => state.copyWith(enable: true));
        }
        ref.read(commonActionProvider.notifier).toggleRunning();
        return;
      }
      if (isAndroid && isRunning && coreConnected && !vpnStateKnown) return;
      if (isAndroid && isRunning && coreConnected && !vpnActive) {
        if (!ref.read(vpnSettingProvider).enable) {
          ref
              .read(vpnSettingProvider.notifier)
              .update((state) => state.copyWith(enable: true));
        }
        final current = ref.read(androidServiceViewProvider).last;
        final setup = ref.read(setupActionProvider.notifier);
        try {
          if (current != null &&
              current.run != null &&
              current.actual != null &&
              current.settled &&
              current.wanted &&
              !current.paused) {
            final options = await ref.read(vpnOptionsProvider.future);
            await setup.restartVpn((id: current.run!, options: options));
          } else {
            final stopped = await setup.setRunning(false);
            if (!stopped || !context.mounted) return;
            await setup.setRunning(true, initialize: !ref.read(initProvider));
          }
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('VPN 启动失败，请检查系统授权后重试')),
            );
          }
        }
        return;
      }
      ref.read(commonActionProvider.notifier).toggleRunning();
    }

    Widget modeButton(String label, Mode value) => Expanded(
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: mode == value ? _ink : Colors.transparent,
          foregroundColor: mode == value ? _bg : _sub,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
        onPressed: () =>
            ref.read(setupActionProvider.notifier).changeMode(value),
        child: Text(label, style: _t(16, mode == value ? _bg : _sub, true)),
      ),
    );

    return _page([
      const SizedBox(height: 8),
      Center(
        child: GestureDetector(
          onTap: () => unawaited(onConnectionTap()),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 168,
            height: 168,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: on
                  ? _green
                  : isRunning
                  ? _amber
                  : const Color(0xFF2A2E2A),
              border: Border.all(color: _card, width: 10),
              boxShadow: on
                  ? [
                      BoxShadow(
                        color: _green.withValues(alpha: 0.20),
                        blurRadius: 28,
                        offset: const Offset(0, 10),
                      ),
                    ]
                  : null,
            ),
            child: Text(connectionLabel, style: _t(22, on ? _bg : _sub, true)),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Center(
        child: Column(
          children: [
            Text(
              on
                  ? '已连接'
                  : isRunning
                  ? connectionLabel
                  : '点上面的大圆圈开始',
              style: _t(18, _ink, true),
            ),
            const SizedBox(height: 4),
            Text(connectionHint, style: _t(13, _sub)),
          ],
        ),
      ),
      const SizedBox(height: 18),
      _box(
        Column(
          children: [
            Row(
              children: [
                Text('当前节点', style: _t(13, _sub)),
                const Spacer(),
                Flexible(
                  child: Text(node ?? '请先导入订阅', style: _t(15, _ink, true)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text('延迟', style: _t(13, _sub)),
                const Spacer(),
                Text(
                  _probeLabel(probe),
                  style: _t(15, _probeColor(probe), true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: _bg,
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  modeButton('规则模式', Mode.rule),
                  modeButton('全局模式', Mode.global),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                mode == Mode.rule ? '规则模式：按分流规则决定连接方式' : '全局模式：所有流量都通过当前代理组',
                style: _t(12, _sub),
              ),
            ),
          ],
        ),
      ),
      if (info != null && info.total > 0) _traffic(info),
    ]);
  }

  Widget _traffic(SubscriptionInfo info) {
    const gb = 1024 * 1024 * 1024;
    final used = (info.upload + info.download) / gb;
    final total = info.total / gb;
    final expire = info.expire > 0
        ? DateTime.fromMillisecondsSinceEpoch(
            info.expire * 1000,
          ).toString().substring(0, 10)
        : '长期';
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '已用流量 ${used.toStringAsFixed(0)} / ${total.toStringAsFixed(0)} GB',
            style: _t(16, _ink, true),
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: (used / total).clamp(0.0, 1.0),
            color: _green,
            minHeight: 10,
          ),
          const SizedBox(height: 10),
          Text(
            '还剩 ${(total - used).clamp(0, total).toStringAsFixed(0)} GB　到期：$expire',
            style: _t(12, _sub),
          ),
        ],
      ),
    );
  }
}

const _regions = [
  ('🇯🇵', '日本', r'日本|🇯🇵|\bJP|Japan'),
  ('🇸🇬', '新加坡', r'新加坡|狮城|獅城|🇸🇬|\bSG|Singapore'),
  ('🇺🇸', '美国', r'美国|🇺🇸|\bUS|United States'),
  ('🇭🇰', '香港', r'香港|中国香港|🇭🇰|\bHK|Hong ?Kong'),
];

const _koreaRegionPattern =
    r'韩国|韓國|🇰🇷|\bKR\b|\bKR[-_][A-Z]|\bKOR\b|\bKOR[-_][A-Z]|Korea|South\s*Korea|Seoul|首尔|首爾';

const _nodeRegions = [
  ..._regions,
  ('🇰🇷', '韩国', _koreaRegionPattern),
  ('🇹🇼', '中国台湾', r'台湾|🇹🇼|\bTW|Taiwan'),
];

const _ruleRegions = [..._regions, ('🇹🇼', '中国台湾', r'台湾|🇹🇼|\bTW|Taiwan')];

// Existing sort order keeps the main regions together, then Korea and Taiwan.
int _nodeRegionRank(Proxy proxy) {
  final index = _nodeRegions.indexWhere(
    (region) => RegExp(region.$3, caseSensitive: false).hasMatch(proxy.name),
  );
  return index < 0 ? _nodeRegions.length : index;
}

String _nodeDisplayName(String name, String? regionFlag) {
  if (regionFlag == null) return name;
  return name.replaceFirst(
    RegExp('^(?:${RegExp.escape(regionFlag)}\\s*)+'),
    '',
  );
}

int _compareNodesByRegion(Proxy a, Proxy b) {
  final regionOrder = _nodeRegionRank(a).compareTo(_nodeRegionRank(b));
  if (regionOrder != 0) return regionOrder;
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

const _autoRuleRegions = [
  ('🇯🇵', '日本自动优选', r'日本|🇯🇵|\bJP|Japan'),
  ('🇸🇬', '新加坡自动优选', r'新加坡|狮城|獅城|🇸🇬|\bSG|Singapore'),
  ('🇺🇸', '美国自动优选', r'美国|🇺🇸|\bUS|United States'),
  ('🇭🇰', '香港自动优选', r'香港|中国香港|🇭🇰|\bHK|Hong ?Kong'),
];

const _residentialRuleRegions = [
  ('🇯🇵', '日本住宅', r'日本|🇯🇵|\bJP|Japan'),
  ('🇰🇷', '韩国住宅', _koreaRegionPattern),
];

List<String> _ruleChoices() => [
  '直连',
  for (final region in _ruleRegions) region.$2,
  for (final region in _residentialRuleRegions) region.$2,
];

String _normalizeRuleRegion(String region) => switch (region) {
  '中国香港' => '香港',
  '韩国' => '韩国住宅',
  _ => region,
};

({List<String> domains, List<String> invalid}) _parseDomains(String input) {
  final domains = <String>{};
  final invalid = <String>[];
  final validDomain = RegExp(
    r'^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9-]{2,63}$',
  );
  for (final token in input.split(RegExp(r'[\s,，]+'))) {
    final raw = token.trim();
    if (raw.isEmpty) continue;
    final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    final host = uri?.host.toLowerCase() ?? '';
    if (validDomain.hasMatch(host)) {
      domains.add(host);
    } else {
      invalid.add(raw);
    }
  }
  return (domains: domains.toList(), invalid: invalid);
}

bool _isHomeProxy(Proxy proxy) =>
    RegExp(r'家宽|住宅|residential', caseSensitive: false).hasMatch(proxy.name);

bool _isSpeedTestable(Proxy proxy) => !const {
  'direct',
  'reject',
  'block',
  'dns',
}.contains(proxy.type.toLowerCase());

String _probeLabel(ShanhaiProbeResult? probe) {
  if (probe == null) return '未测速';
  final entry = probe.entryDelayMs;
  if (probe.available == false) {
    return entry == null ? '测速失败' : '测速失败 · 入口 $entry ms';
  }
  if (probe.available == true) {
    return entry == null ? '代理可用 · 入口未测' : '代理可用 · 入口 $entry ms';
  }
  return entry == null ? '入口未测' : '入口 $entry ms';
}

Color _probeColor(ShanhaiProbeResult? probe) {
  if (probe == null) return _sub;
  if (probe.available == false) return _amber;
  if (probe.available == true) {
    return (probe.entryDelayMs ?? 1 << 30) <= 120 ? _green : _amber;
  }
  return _sub;
}

int _probeRank(ShanhaiProbeResult? probe) =>
    probe?.available == true && (probe?.entryDelayMs ?? 0) > 0
    ? probe!.entryDelayMs!
    : 1 << 30;

class ShanhaiNodes extends ConsumerStatefulWidget {
  const ShanhaiNodes({super.key});

  @override
  ConsumerState<ShanhaiNodes> createState() => _ShanhaiNodesState();
}

class _ShanhaiNodesState extends ConsumerState<ShanhaiNodes> {
  String? _autoRegion;
  String? _autoPickedRegion;
  bool _autoTestedOnOpen = false;
  bool _refreshingSubscription = false;

  Future<void> _refreshSubscription() async {
    if (_refreshingSubscription) return;
    final profile = ref.read(currentProfileProvider);
    if (profile == null || profile.url.trim().isEmpty) return;
    setState(() => _refreshingSubscription = true);
    try {
      await globalState.safeRun(
        () => ref.read(profilesActionProvider.notifier).updateProfile(profile),
        silence: false,
      );
    } finally {
      if (mounted) setState(() => _refreshingSubscription = false);
    }
  }

  Widget _toolbar(Profile? profile, {VoidCallback? onRetest}) {
    final canRefresh = profile?.url.trim().isNotEmpty ?? false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onRetest != null)
              TextButton.icon(
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: onRetest,
                icon: const Icon(Icons.speed, size: 16),
                label: Text('测速', style: _t(12, _green, true)),
              ),
            TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: canRefresh && !_refreshingSubscription
                  ? () => unawaited(_refreshSubscription())
                  : null,
              icon: _refreshingSubscription
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh, size: 16),
              label: Text('刷新订阅', style: _t(12, _green, true)),
            ),
          ],
        ),
        SizedBox(
          width: 170,
          child: Text(
            '每日更新最快节点；测速失败或超时可刷新订阅',
            textAlign: TextAlign.right,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _t(10, _sub),
          ),
        ),
      ],
    );
  }

  Widget _switchProfiles(List<Profile> profiles) {
    if (profiles.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Text('其他已导入订阅', style: _t(15, _green, true)),
        const SizedBox(height: 8),
        for (final profile in profiles)
          _box(
            Row(
              children: [
                Expanded(child: Text(profile.realLabel, style: _t(15, _ink))),
                TextButton(
                  onPressed: () => unawaited(
                    _confirmAndSwitchProfile(context, ref, profile),
                  ),
                  child: const Text('切换并应用'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<bool> _chooseRegion(
    Group group,
    List<Proxy> candidates, {
    Group? nestedGroup,
    Group? Function(String name)? groupForNode,
  }) async {
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先启动核心，再测速或切换节点')));
      return false;
    }
    final action = ref.read(proxiesActionProvider.notifier);
    final testable = candidates.where(_isSpeedTestable).toList();
    if (testable.isEmpty) return false;
    await action.delayTest(testable, nestedGroup?.testUrl ?? group.testUrl);
    if (!mounted) return false;
    ShanhaiProbeResult? probeOf(Proxy proxy) {
      final realName = ref
          .read(realSelectedProxyStateProvider(proxy.name))
          .proxyName;
      return ref.read(shanhaiProbeProvider)[realName];
    }

    final ranked =
        testable.where((proxy) {
          final probe = probeOf(proxy);
          return probe?.available == true && (probe?.entryDelayMs ?? 0) > 0;
        }).toList()..sort(
          (a, b) => _probeRank(probeOf(a)).compareTo(_probeRank(probeOf(b))),
        );
    if (ranked.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('没有代理可用且入口延迟可测的节点')));
      return false;
    }
    if (nestedGroup != null) {
      final rootSelection =
          ref.read(selectedProxyNameProvider(group.name)) ?? '';
      if (rootSelection != nestedGroup.name) {
        await action.changeProxy(
          groupName: group.name,
          proxyName: nestedGroup.name,
        );
      }
      await action.changeProxy(
        groupName: nestedGroup.name,
        proxyName: ranked.first.name,
      );
    } else {
      final nodeGroup = groupForNode?.call(ranked.first.name);
      if (nodeGroup == null) {
        await action.changeProxy(
          groupName: group.name,
          proxyName: ranked.first.name,
        );
      } else {
        await action.changeProxy(
          groupName: nodeGroup.name,
          proxyName: ranked.first.name,
        );
        await action.changeProxy(
          groupName: group.name,
          proxyName: nodeGroup.name,
        );
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(groupsProvider);
    final profile = ref.watch(currentProfileProvider);
    final currentProfileId = ref.watch(currentProfileIdProvider);
    final otherSubscriptions = ref
        .watch(profilesProvider)
        .where(
          (candidate) =>
              candidate.id != currentProfileId &&
              candidate.url.trim().isNotEmpty,
        )
        .toList();
    final group = _mainGroup(groups, preferredName: profile?.currentGroupName);
    final isPaid = _isPaid(profile);
    if (group == null) {
      return _page([
        Text('选节点', style: _t(22, _ink, true)),
        Text(
          profile == null
              ? '还没有节点，请先导入订阅。'
              : '当前配置没有可显示节点。可刷新当前订阅，或切换到其他已导入订阅。',
          style: _t(15, _sub),
        ),
        _switchProfiles(otherSubscriptions),
      ], headerActions: _toolbar(profile));
    }
    final now = ref.watch(selectedProxyNameProvider(group.name)) ?? '';
    // Auto mode uses a matching URL-test group when the config provides one.
    final autoNames = {
      for (final g in groups)
        if (g.type == GroupType.URLTest) g.name,
    };
    final autoGroups = group.all.where((proxy) {
      if (!autoNames.contains(proxy.name)) return false;
      final candidates = groups.getGroup(proxy.name)?.all;
      return candidates?.any(
            (candidate) =>
                _isSpeedTestable(candidate) &&
                (isPaid || !_isHomeProxy(candidate)),
          ) ??
          false;
    }).toList();
    final groupNames = {for (final g in groups) g.name};
    final allByName = <String, Proxy>{};
    for (final g in [group, ...groups]) {
      for (final p in g.all) {
        if (!groupNames.contains(p.name) && _isSpeedTestable(p)) {
          allByName.putIfAbsent(p.name, () => p);
        }
      }
    }
    final allNodes = allByName.values.toList()..sort(_compareNodesByRegion);
    final currentLeaf = groupNames.contains(now)
        ? ref.watch(selectedProxyNameProvider(now)) ?? ''
        : now;
    // Child selector nodes are reachable only through a selector referenced by the main group.
    Group? viaGroup(String name) => groups
        .where(
          (g) =>
              g.type == GroupType.Selector &&
              g.hidden != true &&
              group.all.any((p) => p.name == g.name) &&
              g.all.any((p) => p.name == name),
        )
        .firstOrNull;
    final accessibleNodes = allNodes
        .where(
          (p) =>
              group.all.any((member) => member.name == p.name) ||
              viaGroup(p.name) != null,
        )
        .toList();
    final selectableAllNodes = accessibleNodes
        .where((proxy) => isPaid || !_isHomeProxy(proxy))
        .toList();
    final availableRegions = _regions.where((region) {
      final re = RegExp(region.$3, caseSensitive: false);
      return accessibleNodes.any((proxy) => re.hasMatch(proxy.name)) ||
          autoGroups.any((proxy) => re.hasMatch(proxy.name)) ||
          region.$2 == '新加坡';
    }).toList();
    final selectedRegion =
        availableRegions
            .where((region) => region.$2 == _autoRegion)
            .firstOrNull ??
        availableRegions
            .where(
              (region) =>
                  RegExp(region.$3, caseSensitive: false).hasMatch(currentLeaf),
            )
            .firstOrNull ??
        availableRegions.firstOrNull;
    final allMatchedRegionNodes = selectedRegion == null
        ? <Proxy>[]
        : selectableAllNodes
              .where(
                (proxy) => RegExp(
                  selectedRegion.$3,
                  caseSensitive: false,
                ).hasMatch(proxy.name),
              )
              .toList();
    final regionNodes = allMatchedRegionNodes.where(_isSpeedTestable).toList();
    final auto = selectedRegion == null
        ? null
        : autoGroups
              .where(
                (proxy) => RegExp(
                  selectedRegion.$3,
                  caseSensitive: false,
                ).hasMatch(proxy.name),
              )
              .firstOrNull;
    ShanhaiProbeResult? probeOf(Proxy proxy) {
      final realName = ref
          .watch(realSelectedProxyStateProvider(proxy.name))
          .proxyName;
      return ref.watch(shanhaiProbeProvider.select((state) => state[realName]));
    }

    final coreReady = ref.watch(coreStatusProvider) == CoreStatus.connected;
    final autoSelected = _autoPickedRegion == selectedRegion?.$2;
    final hasLockedHomeNodes =
        !isPaid &&
        selectedRegion != null &&
        accessibleNodes.any(
          (proxy) =>
              RegExp(
                selectedRegion.$3,
                caseSensitive: false,
              ).hasMatch(proxy.name) &&
              _isHomeProxy(proxy),
        );
    final autoHint = !coreReady
        ? '请先启动核心，再测速或切换节点'
        : auto != null
        ? '代理访问仅判断可用，再按入口 TCP 延迟选最快节点；不会后台持续重排'
        : regionNodes.isNotEmpty
        ? '代理访问仅判断可用；入口延迟只计 TCP 建连时间'
        : hasLockedHomeNodes
        ? '该地区匹配的是付费住宅节点，当前套餐不可选择'
        : '当前配置没有该地区可测速节点，请检查订阅节点';

    final speedTestNodes = selectableAllNodes.where(_isSpeedTestable).toList();
    final canRetest = coreReady && speedTestNodes.isNotEmpty;
    if (!_autoTestedOnOpen &&
        coreReady &&
        speedTestNodes.any((proxy) => probeOf(proxy) == null)) {
      _autoTestedOnOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          ref
              .read(proxiesActionProvider.notifier)
              .delayTest(speedTestNodes, group.testUrl),
        );
      });
    }

    void select(String name) => ref
        .read(proxiesActionProvider.notifier)
        .changeProxyDebounce(group.name, name);

    final cards = <Widget>[];
    for (final (flag, label, pattern) in _regions) {
      final re = RegExp(pattern, caseSensitive: false);
      final list = selectableAllNodes
          .where((p) => re.hasMatch(p.name))
          .toList();
      final autoGroup = autoGroups
          .where((proxy) => re.hasMatch(proxy.name))
          .firstOrNull;
      final candidates = autoGroup == null
          ? list.where(_isSpeedTestable).toList()
          : (groups.getGroup(autoGroup.name)?.all ?? const <Proxy>[])
                .where(
                  (proxy) =>
                      _isSpeedTestable(proxy) &&
                      (isPaid || !_isHomeProxy(proxy)) &&
                      re.hasMatch(proxy.name),
                )
                .toList();
      final hasChoices = candidates.isNotEmpty;
      if (!hasChoices && label != '新加坡') continue;
      candidates.sort(
        (a, b) => _probeRank(probeOf(a)).compareTo(_probeRank(probeOf(b))),
      );
      final current =
          list.any((p) => p.name == currentLeaf) || autoGroup?.name == now;
      final bestProbe = candidates
          .map(probeOf)
          .where(
            (probe) =>
                probe?.available == true && (probe?.entryDelayMs ?? 0) > 0,
          )
          .firstOrNull;
      final failedProbe = candidates
          .map(probeOf)
          .where((probe) => probe?.available == false)
          .firstOrNull;
      final allProbed =
          candidates.isNotEmpty &&
          candidates.every((proxy) => probeOf(proxy) != null);
      final statusText = !hasChoices
          ? '无可用节点'
          : bestProbe != null
          ? _probeLabel(bestProbe)
          : allProbed
          ? _probeLabel(failedProbe)
          : '未测速';
      cards.add(
        _box(
          Row(
            children: [
              Text(flag, style: _t(28)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: _t(17, _ink, true)),
                    Text(
                      !hasChoices
                          ? '当前配置暂无匹配节点'
                          : current
                          ? '当前使用'
                          : '测速后按入口延迟优选',
                      style: _t(12, _sub),
                    ),
                  ],
                ),
              ),
              Text(
                statusText,
                style: _t(13, _probeColor(bestProbe ?? failedProbe), true),
              ),
            ],
          ),
          active: current,
          onTap: hasChoices && coreReady
              ? () => _chooseRegion(
                  group,
                  candidates,
                  nestedGroup: autoGroup == null
                      ? null
                      : groups.getGroup(autoGroup.name),
                  groupForNode: autoGroup == null ? viaGroup : null,
                )
              : null,
        ),
      );
    }

    final Widget autoControl;
    if (auto != null) {
      final regionPattern = selectedRegion?.$3;
      final autoCandidates =
          groups.getGroup(auto.name)?.all.where((proxy) {
            return _isSpeedTestable(proxy) &&
                (isPaid || !_isHomeProxy(proxy)) &&
                (regionPattern == null ||
                    RegExp(
                      regionPattern,
                      caseSensitive: false,
                    ).hasMatch(proxy.name));
          }).toList() ??
          regionNodes;
      final canToggleAuto = coreReady && autoCandidates.isNotEmpty;
      autoControl = _switch(
        '自动优选',
        autoHint,
        autoSelected,
        canToggleAuto
            ? (value) async {
                if (value) {
                  final picked = await _chooseRegion(
                    group,
                    autoCandidates,
                    nestedGroup: groups.getGroup(auto.name),
                  );
                  if (picked && mounted) {
                    setState(() => _autoPickedRegion = selectedRegion?.$2);
                  }
                } else {
                  setState(() => _autoPickedRegion = null);
                }
              }
            : null,
      );
    } else {
      final canQuickPick = coreReady && regionNodes.isNotEmpty;
      autoControl = Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('自动优选', style: _t(16, _ink, true)),
                  Text(autoHint, style: _t(12, _sub)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: canQuickPick
                  ? () => _chooseRegion(group, regionNodes)
                  : null,
              child: const Text('测速并选最快'),
            ),
          ],
        ),
      );
    }

    return _page(
      [
        Text('选节点', style: _t(22, _ink, true)),
        Text(
          coreReady ? '入口延迟只计 TCP 建连时间；代理访问测试仅判断可用性' : '请先启动核心，才能测试节点延迟',
          style: _t(12, _sub),
        ),
        const SizedBox(height: 14),
        _box(
          Column(
            children: [
              Row(
                children: [
                  Text('优选地区', style: _t(15, _ink, true)),
                  const Spacer(),
                  DropdownButton<String>(
                    value: selectedRegion?.$2,
                    hint: Text('请选择', style: _t(14, _sub)),
                    items: [
                      for (final region in availableRegions)
                        DropdownMenuItem(
                          value: region.$2,
                          child: Text('${region.$1} ${region.$2}'),
                        ),
                    ],
                    onChanged: availableRegions.isEmpty
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => _autoRegion = value);
                            }
                          },
                  ),
                ],
              ),
              autoControl,
            ],
          ),
        ),
        if (cards.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: Text('地区快速切换', style: _t(14, _green, true)),
          ),
          const SizedBox(height: 4),
          ...cards,
        ],
        if (allNodes.isEmpty) _switchProfiles(otherSubscriptions),
        if (allNodes.isNotEmpty) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: Text('全部节点（${allNodes.length}）', style: _t(17, _ink, true)),
          ),
          const SizedBox(height: 8),
          for (final p in allNodes)
            Builder(
              builder: (context) {
                final probe = probeOf(p);
                final region = _nodeRegions
                    .where(
                      (r) =>
                          RegExp(r.$3, caseSensitive: false).hasMatch(p.name),
                    )
                    .firstOrNull;
                final locked = !isPaid && _isHomeProxy(p);
                final direct = group.all.any((x) => x.name == p.name);
                final via = direct ? null : viaGroup(p.name);
                final unreachable = !direct && via == null;
                final current = p.name == currentLeaf;
                return Opacity(
                  opacity: locked ? 0.48 : 1,
                  child: _box(
                    Row(
                      children: [
                        Text(region?.$1 ?? '🌐', style: _t(30)),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _nodeDisplayName(p.name, region?.$1),
                                style: _t(17, _ink, true),
                              ),
                              Text(
                                locked
                                    ? '付费版专享 · 暂不可选'
                                    : current
                                    ? '当前使用'
                                    : unreachable
                                    ? '由其他策略组管理'
                                    : '点一下切换',
                                style: _t(12, _sub),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          _probeLabel(probe),
                          style: _t(13, _probeColor(probe), true),
                        ),
                        if (locked)
                          const Padding(
                            padding: EdgeInsets.only(left: 8),
                            child: Icon(
                              Icons.lock_outline,
                              color: _sub,
                              size: 18,
                            ),
                          )
                        else if (current)
                          const Padding(
                            padding: EdgeInsets.only(left: 8),
                            child: Icon(
                              Icons.check_circle,
                              color: _green,
                              size: 20,
                            ),
                          ),
                      ],
                    ),
                    active: current,
                    onTap: locked || unreachable
                        ? null
                        : () async {
                            if (via == null) {
                              select(p.name);
                              return;
                            }
                            final action = ref.read(
                              proxiesActionProvider.notifier,
                            );
                            await action.changeProxy(
                              groupName: via.name,
                              proxyName: p.name,
                            );
                            await action.changeProxy(
                              groupName: group.name,
                              proxyName: via.name,
                            );
                          },
                  ),
                );
              },
            ),
        ],
        if (allNodes.isEmpty) Text('当前配置没有可直接选择的节点', style: _t(14, _sub)),
      ],
      headerActions: _toolbar(
        profile,
        onRetest: canRetest
            ? () => unawaited(
                ref
                    .read(proxiesActionProvider.notifier)
                    .delayTest(speedTestNodes, group.testUrl),
              )
            : null,
      ),
    );
  }
}

Widget _title(String title, String hint) => Padding(
  padding: const EdgeInsets.only(bottom: 14),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: _t(20, _ink, true)),
      Text(hint, style: _t(12, _sub)),
    ],
  ),
);

Widget _switch(
  String title,
  String hint,
  bool value,
  ValueChanged<bool>? onChanged,
) => SwitchListTile(
  contentPadding: EdgeInsets.zero,
  title: Text(title, style: _t(16, _ink, true)),
  subtitle: Text(hint, style: _t(12, _sub)),
  activeTrackColor: _green,
  value: value,
  onChanged: onChanged,
);

class _Set {
  _Set(this.name, this.domains, this.region, [List<int>? ids])
    : ids = ids ?? [];
  String name;
  List<String> domains;
  String region; // a region label, '直连' or '自动优选'
  List<int> ids;

  Map<String, Object> toJson() => {
    'n': name,
    'd': domains,
    'r': region,
    'i': ids,
  };
  static _Set fromJson(Map<String, dynamic> j) => _Set(
    j['n'] as String? ?? '',
    List<String>.from(j['d'] as List? ?? const <String>[]),
    _normalizeRuleRegion(j['r'] as String? ?? '自动优选'),
    List<int>.from(j['i'] as List? ?? const <int>[]),
  );
}

class ShanhaiRules extends ConsumerStatefulWidget {
  const ShanhaiRules({super.key});

  @override
  ConsumerState<ShanhaiRules> createState() => _ShanhaiRulesState();
}

class _ShanhaiRulesState extends ConsumerState<ShanhaiRules> {
  static const _key = 'shanhai_sets', _customKey = 'shanhai_custom';
  List<_Set> _sets = [];
  bool _custom = true, _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (!mounted) return;
    setState(() {
      _custom = prefs.getBool(_customKey) ?? true;
      if (raw != null) {
        _sets = [
          for (final j in jsonDecode(raw) as List)
            _Set.fromJson(j as Map<String, dynamic>),
        ];
      }
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode([for (final s in _sets) s.toJson()]),
    );
    await prefs.setBool(_customKey, _custom);
  }

  String? _target(String region) {
    final normalized = _normalizeRuleRegion(region);
    if (normalized == '直连') return 'DIRECT';
    final groups = ref.read(groupsProvider);
    final autoRegion = _autoRuleRegions
        .where((r) => r.$2 == normalized)
        .firstOrNull;
    if (autoRegion != null) {
      final re = RegExp(autoRegion.$3, caseSensitive: false);
      return groups
          .where(
            (group) =>
                group.type == GroupType.URLTest &&
                re.hasMatch(group.name) &&
                group.all.any(_isSpeedTestable),
          )
          .firstOrNull
          ?.name;
    }
    final main = _mainGroup(
      groups,
      preferredName: ref.read(currentProfileProvider)?.currentGroupName,
    );
    if (main == null) return null;
    if (normalized == '自动优选') return main.name;
    final residential = _residentialRuleRegions
        .where((r) => r.$2 == normalized)
        .firstOrNull;
    if (residential != null) {
      final re = RegExp(residential.$3, caseSensitive: false);
      return main.all
          .where((proxy) => re.hasMatch(proxy.name) && _isHomeProxy(proxy))
          .firstOrNull
          ?.name;
    }
    final pattern = _ruleRegions
        .where((r) => r.$2 == normalized)
        .firstOrNull
        ?.$3;
    if (pattern == null) return null;
    final re = RegExp(pattern, caseSensitive: false);
    return main.all.where((p) => re.hasMatch(p.name)).firstOrNull?.name;
  }

  List<String> _availableRuleChoices() => [
    for (final choice in _ruleChoices())
      if (_target(choice) != null) choice,
  ];

  List<_Set> _decodeImportedRules(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('内容无法读取，请检查是否完整。');
    }
    final List<dynamic> groups;
    if (decoded is List) {
      groups = decoded;
    } else if (decoded is Map<String, dynamic> && decoded['groups'] is List) {
      groups = decoded['groups'] as List<dynamic>;
    } else if (decoded is Map<String, dynamic> &&
        (decoded.containsKey('name') || decoded.containsKey('n'))) {
      groups = [decoded];
    } else {
      throw const FormatException('内容中没有找到分组，请检查后重试。');
    }
    if (groups.isEmpty) throw const FormatException('请至少添加一个分组。');

    final imported = <_Set>[];
    final allowedRegions = _ruleChoices().toSet();
    for (var i = 0; i < groups.length; i++) {
      final item = groups[i];
      if (item is! Map<String, dynamic>) {
        throw FormatException('第 ${i + 1} 组内容无法读取，请检查后重试。');
      }
      final rawName = item['name'] ?? item['n'];
      final rawDomains = item['domains'] ?? item['d'];
      final rawRegion = item['region'] ?? item['r'];
      if (rawName is! String || rawName.trim().isEmpty) {
        throw FormatException('第 ${i + 1} 组缺少分组名称。');
      }
      if (rawDomains is! List || rawDomains.any((value) => value is! String)) {
        throw FormatException('第 ${i + 1} 组的域名内容无法读取。');
      }
      if (rawRegion is! String || rawRegion.trim().isEmpty) {
        throw FormatException('第 ${i + 1} 组缺少出口选择。');
      }
      final parsed = _parseDomains(rawDomains.cast<String>().join('\n'));
      if (parsed.invalid.isNotEmpty) {
        throw FormatException(
          '第 ${i + 1} 组含无法识别的域名：${parsed.invalid.join('、')}',
        );
      }
      if (parsed.domains.isEmpty) {
        throw FormatException('第 ${i + 1} 组至少需要一个域名或网址。');
      }
      final regionText = rawRegion.trim();
      final region = _normalizeRuleRegion(
        regionText.toUpperCase() == 'DIRECT' ? '直连' : regionText,
      );
      if (!allowedRegions.contains(region)) {
        throw FormatException('第 ${i + 1} 组的出口“$regionText”暂不可用，请选择直连或可用地区。');
      }
      imported.add(_Set(rawName.trim(), parsed.domains, region));
    }
    return imported;
  }

  /// If the current config lacks a destination, preserve that set's existing
  /// rules rather than deleting them before discovering that nothing can replace them.
  void _apply(_Set set) {
    final target = _custom ? _target(set.region) : null;
    if (_custom && target == null) return;
    final rules = ref.read(globalRulesProvider.notifier);
    if (set.ids.isNotEmpty) rules.delAll([...set.ids]);
    set.ids = [];
    if (target == null) return;
    for (final domain in set.domains) {
      final id = snowflake.id;
      set.ids.add(id);
      rules.put(
        Rule(
          id: id,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: domain,
          ruleTarget: target,
        ),
      );
    }
  }

  Future<void> _importCustomRules() async {
    final content = TextEditingController();
    const sample =
        '{"groups":[{"name":"AI","domains":["openai.com","chatgpt.com"],"region":"美国"}]}';
    try {
      ModalRoute<List<_Set>>? dialogRoute;
      final imported = await showDialog<List<_Set>>(
        context: context,
        builder: (context) {
          dialogRoute = ModalRoute.of<List<_Set>>(context);
          var error = '';
          List<_Set>? preview;
          return _material(
            StatefulBuilder(
              builder: (context, setLocal) => AlertDialog(
                title: const Text('高级导入'),
                content: SizedBox(
                  width: 420,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('粘贴已有的分组内容。先预览名称、域名和出口，确认无误后再导入。'),
                        const SizedBox(height: 8),
                        Text(
                          '示例：AI 分组包含 openai.com 和 chatgpt.com，并使用美国出口。',
                          style: _t(12, _sub),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            TextButton.icon(
                              onPressed: () async {
                                try {
                                  final file = await picker.pickerFile();
                                  if (file == null) return;
                                  if (!file.name.toLowerCase().endsWith(
                                    '.json',
                                  )) {
                                    setLocal(() {
                                      error = '所选文件格式不支持，请选择有效的规则文件。';
                                      preview = null;
                                    });
                                    return;
                                  }
                                  final text = utf8.decode(
                                    await file.readBytes(),
                                  );
                                  setLocal(() {
                                    content.text = text;
                                    error = '';
                                    preview = null;
                                  });
                                } catch (_) {
                                  setLocal(() {
                                    error = '文件无法读取，请检查文件后重试。';
                                    preview = null;
                                  });
                                }
                              },
                              icon: const Icon(Icons.file_open_outlined),
                              label: const Text('选择文件'),
                            ),
                            TextButton.icon(
                              onPressed: () => setLocal(() {
                                content.text = sample;
                                error = '';
                                preview = null;
                              }),
                              icon: const Icon(Icons.auto_awesome_outlined),
                              label: const Text('填入示例'),
                            ),
                          ],
                        ),
                        TextField(
                          controller: content,
                          minLines: 5,
                          maxLines: 9,
                          decoration: const InputDecoration(
                            labelText: '粘贴导入内容',
                            hintText: '在这里粘贴需要导入的内容',
                            alignLabelWithHint: true,
                          ),
                          onChanged: (_) => setLocal(() {
                            error = '';
                            preview = null;
                          }),
                        ),
                        if (error.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(error, style: _t(12, Colors.redAccent)),
                        ],
                        if (preview != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: ShapeDecoration(
                              color: _green.withValues(alpha: 0.08),
                              shape: RoundedSuperellipseBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '预览：${preview!.length} 个分组',
                                  style: _t(13, _ink, true),
                                ),
                                for (final set in preview!) ...[
                                  const SizedBox(height: 8),
                                  Text(set.name, style: _t(13, _ink, true)),
                                  Text(
                                    '域名：${set.domains.join('、')}',
                                    style: _t(12, _sub),
                                  ),
                                  Text('出口：${set.region}', style: _t(12, _sub)),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  TextButton(
                    onPressed: () {
                      if (content.text.trim().isEmpty) {
                        setLocal(() {
                          error = '请先粘贴需要导入的内容。';
                          preview = null;
                        });
                        return;
                      }
                      try {
                        final decoded = _decodeImportedRules(content.text);
                        setLocal(() {
                          preview = decoded;
                          error = '';
                        });
                      } on FormatException catch (e) {
                        setLocal(() {
                          preview = null;
                          error = e.message.toString();
                        });
                      } catch (_) {
                        setLocal(() {
                          preview = null;
                          error = '内容无法检查，请确认复制完整后再试。';
                        });
                      }
                    },
                    child: const Text('预览内容'),
                  ),
                  FilledButton(
                    onPressed: preview == null
                        ? null
                        : () => Navigator.pop(context, List<_Set>.of(preview!)),
                    child: const Text('确认导入'),
                  ),
                ],
              ),
            ),
          );
        },
      );
      await dialogRoute?.completed;
      if (imported == null || !mounted) return;
      setState(() {
        _sets.addAll(imported);
        for (final set in imported) {
          _apply(set);
        }
      });
      await _save();
    } finally {
      content.dispose();
    }
  }

  Future<void> _edit([_Set? old]) async {
    final name = TextEditingController(text: old?.name);
    final sites = TextEditingController(text: old?.domains.join('\n'));
    final choices = _availableRuleChoices();
    var region = _normalizeRuleRegion(old?.region ?? '直连');
    var error = '';
    try {
      ModalRoute<bool>? dialogRoute;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) {
          dialogRoute = ModalRoute.of<bool>(context);
          return _material(
            StatefulBuilder(
              builder: (context, setLocal) => AlertDialog(
                title: Text(old == null ? '新建分组' : '修改分组'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: name,
                        decoration: const InputDecoration(labelText: '分组名称'),
                        onChanged: (_) => setLocal(() => error = ''),
                      ),
                      TextField(
                        controller: sites,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          labelText: '域名（每行一个，可留空）',
                          hintText: '例如：openai.com',
                          alignLabelWithHint: true,
                        ),
                        onChanged: (_) => setLocal(() => error = ''),
                      ),
                      if (error.isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(error, style: _t(12, Colors.redAccent)),
                        ),
                      if (old != null && !choices.contains(region))
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '已保存目标“$region”当前不可选；未选择新目标时会保留。',
                            style: _t(12, _amber),
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text('选择出口', style: _t(12, _sub)),
                      ),
                      DropdownButton<String>(
                        isExpanded: true,
                        value: choices.contains(region) ? region : null,
                        hint: const Text('选择可用出口'),
                        items: [
                          for (final choice in choices)
                            DropdownMenuItem(
                              value: choice,
                              child: Text(choice),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) setLocal(() => region = value);
                        },
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消'),
                  ),
                  TextButton(
                    onPressed: () {
                      if (name.text.trim().isEmpty) {
                        setLocal(() => error = '请填写分组名称');
                        return;
                      }
                      final parsed = _parseDomains(sites.text);
                      if (parsed.invalid.isNotEmpty) {
                        setLocal(
                          () => error = '无法识别域名：${parsed.invalid.join('、')}',
                        );
                        return;
                      }
                      Navigator.pop(context, true);
                    },
                    child: const Text('保存'),
                  ),
                ],
              ),
            ),
          );
        },
      );
      await dialogRoute?.completed;
      if (ok != true || !mounted) return;
      final parsed = _parseDomains(sites.text);
      if (name.text.trim().isEmpty || parsed.invalid.isNotEmpty) return;
      setState(() {
        final set = old ?? _Set('', [], region);
        if (old == null) _sets.add(set);
        set
          ..name = name.text.trim()
          ..domains = parsed.domains
          ..region = region;
        _apply(set);
      });
      await _save();
    } finally {
      name.dispose();
      sites.dispose();
    }
  }

  void _addAi() {
    setState(() {
      final set = _Set('🤖 AI 组', [
        'openai.com',
        'chatgpt.com',
        'claude.ai',
        'anthropic.com',
        'gemini.google.com',
      ], '美国');
      _sets.add(set);
      _apply(set);
    });
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final lan = ref.watch(
      networkSettingProvider.select((s) => s.bypassPrivateRoute),
    );
    ref.watch(groupsProvider);
    ref.watch(globalRulesProvider);
    final profile = ref.watch(currentProfileProvider);
    final paid = _isPaid(profile);
    final ruleChoices = _availableRuleChoices();

    return _page([
      _title('分流规则', '一般不用改；有特殊网站再填'),
      _box(
        Column(
          children: [
            _switch(
              '规则模式',
              '国内网站直连，国外网站走节点',
              mode == Mode.rule,
              (v) => ref
                  .read(setupActionProvider.notifier)
                  .changeMode(v ? Mode.rule : Mode.global),
            ),
            _switch(
              '自定义规则',
              paid ? '使用下面的分组和网站' : '付费版功能预览 · 免费版不可操作',
              _custom,
              paid
                  ? (v) {
                      if (!_loaded) return;
                      setState(() {
                        _custom = v;
                        _sets.forEach(_apply);
                      });
                      _save();
                    }
                  : null,
            ),
            _switch(
              '局域网直连',
              '打印机、路由器等不走节点（重新连接后生效）',
              lan,
              (v) => ref
                  .read(networkSettingProvider.notifier)
                  .update((s) => s.copyWith(bypassPrivateRoute: v)),
            ),
          ],
        ),
      ),
      if (_loaded) ...[
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: Row(
            children: [
              Expanded(
                child: Text('常用分组 · 出口 IP 分流', style: _t(15, _green, true)),
              ),
              Text(paid ? '付费功能' : '付费功能预览', style: _t(12, _sub)),
              if (!paid) ...[
                const SizedBox(width: 6),
                const Icon(Icons.lock_outline, color: _sub, size: 16),
              ],
            ],
          ),
        ),
        if (!paid && _sets.isEmpty)
          Opacity(
            opacity: 0.48,
            child: _box(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('按网站分组选择出口地区', style: _t(16, _ink, true)),
                  const SizedBox(height: 4),
                  Text('免费版可查看功能；分组和出口选项不可操作', style: _t(12, _sub)),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final r in ruleChoices)
                        ChoiceChip(
                          label: Text(r),
                          selected: false,
                          onSelected: null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: paid ? () => _edit() : null,
            icon: const Icon(Icons.add),
            label: const Text('新建分组'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Text('按名称、域名和出口设置；每行填写一个域名。', style: _t(12, _sub)),
        ),
        for (final set in _sets)
          Opacity(
            opacity: paid ? 1 : 0.48,
            child: _box(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(set.name, style: _t(16, _ink, true)),
                      ),
                      if (!paid)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.lock_outline,
                            color: _sub,
                            size: 16,
                          ),
                        ),
                      TextButton(
                        onPressed: paid ? () => _edit(set) : null,
                        child: const Text('修改'),
                      ),
                      TextButton(
                        onPressed: paid
                            ? () {
                                if (set.ids.isNotEmpty) {
                                  ref.read(globalRulesProvider.notifier).delAll(
                                    [...set.ids],
                                  );
                                }
                                setState(() => _sets.remove(set));
                                _save();
                              }
                            : null,
                        child: const Text('删除'),
                      ),
                    ],
                  ),
                  Text(
                    set.domains.isEmpty ? '尚未添加域名' : set.domains.join('、'),
                    style: _t(12, _sub),
                  ),
                  if (set.domains.isNotEmpty && _target(set.region) == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '当前配置没有“${set.region}”目标，已保存规则会保留。',
                        style: _t(12, _amber),
                      ),
                    ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final r in ruleChoices)
                        ChoiceChip(
                          label: Text(r),
                          selected: _normalizeRuleRegion(set.region) == r,
                          selectedColor: _green,
                          onSelected: paid
                              ? (_) {
                                  setState(() {
                                    set.region = r;
                                    _apply(set);
                                  });
                                  _save();
                                }
                              : null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          title: Text('高级操作', style: _t(14, _sub, true)),
          children: [
            if (!_sets.any((s) => s.name.contains('AI')))
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: paid ? _addAi : null,
                  child: const Text('添加 AI 分组预设'),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: paid ? _importCustomRules : null,
                icon: const Icon(Icons.file_open_outlined),
                label: const Text('导入规则'),
              ),
            ),
          ],
        ),
      ],
    ]);
  }
}

/// Placeholder until a server reports the plan: 山海 subscriptions count as paid.
bool _isPaid(Profile? p) => p?.realLabel.contains('山海') ?? false;

class ShanhaiMine extends ConsumerStatefulWidget {
  const ShanhaiMine({super.key});

  @override
  ConsumerState<ShanhaiMine> createState() => _ShanhaiMineState();
}

class _ShanhaiMineState extends ConsumerState<ShanhaiMine> {
  final _link = TextEditingController();
  final Set<int> _refreshingProfiles = {};
  bool _isScanning = false;
  Profile? _pendingSwitchProfile;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _importLink(String? link) async {
    final value = link?.trim();
    if (value == null || value.isEmpty) return;
    _link.clear();
    final previousProfileIds = ref
        .read(profilesProvider)
        .map((profile) => profile.id)
        .toSet();
    final activeProfileId = ref.read(currentProfileIdProvider);
    await ref.read(profilesActionProvider.notifier).addProfileFromLink(value);
    if (!mounted) return;
    final importedProfile = ref
        .read(profilesProvider)
        .where(
          (profile) =>
              profile.url == value && !previousProfileIds.contains(profile.id),
        )
        .lastOrNull;
    if (importedProfile == null ||
        activeProfileId == null ||
        activeProfileId == importedProfile.id) {
      return;
    }
    setState(() => _pendingSwitchProfile = importedProfile);
  }

  Future<void> _switchImportedProfile(Profile profile) async {
    await _confirmAndSwitchProfile(context, ref, profile);
    if (!mounted) return;
    if (ref.read(currentProfileIdProvider) == profile.id) {
      setState(() => _pendingSwitchProfile = null);
    }
  }

  Future<void> _refreshProfile(Profile profile) async {
    if (!_refreshingProfiles.add(profile.id)) return;
    setState(() {});
    try {
      await globalState.safeRun(
        () => ref.read(profilesActionProvider.notifier).updateProfile(profile),
        silence: false,
      );
    } finally {
      if (mounted) setState(() => _refreshingProfiles.remove(profile.id));
    }
  }

  Future<void> _deleteProfile(Profile profile) async {
    final action = ref.read(profilesActionProvider.notifier);
    final users = await action.providerUsers(profile);
    if (!mounted) return;
    final isSubscription = profile.url.trim().isNotEmpty;
    final message = users.isEmpty
        ? isSubscription
              ? '将从本机移除此订阅记录及已下载配置。服务器上的订阅和账号不会改变。'
              : '将从本机移除此配置文件。'
        : isSubscription
        ? '此订阅还被以下本机配置引用：${users.map((item) => item.realLabel).join('、')}。删除只移除本机订阅记录和配置，服务器上的订阅和账号不会改变。'
        : '此配置还被以下本机配置引用：${users.map((item) => item.realLabel).join('、')}。删除只移除本机配置。';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _material(
        AlertDialog(
          title: Text(isSubscription ? '删除本机订阅？' : '删除本机配置？'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await action.deleteProfile(profile.id);
  }

  Future<void> _scanAndImport() async {
    if (_isScanning) return;
    _isScanning = true;
    try {
      final url = await ui.BaseNavigator.push<String>(
        context,
        const ScanPage(),
      );
      if (url == null || !mounted) return;
      await ui.whenRouteSettled(context);
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_importLink(url));
      });
    } finally {
      _isScanning = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(profilesProvider);
    final currentId = ref.watch(currentProfileIdProvider);
    final info = ref.watch(currentProfileProvider)?.subscriptionInfo;
    final accountState = ref.watch(shanhaiAccountProvider);
    return _page([
      _title('我的订阅', '换设备时，把订阅链接粘贴进来就行'),
      _box(
        Row(
          children: [
            Expanded(
              child: Text(
                '当前套餐 · ${_isPaid(ref.watch(currentProfileProvider)) ? '标准版' : '免费版'}',
                style: _t(16, _ink, true),
              ),
            ),
            if (currentId != null) Text('使用中', style: _t(12, _green, true)),
          ],
        ),
      ),
      if (info != null && info.total > 0) const ShanhaiHome()._traffic(info),
      for (final p in profiles)
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text(p.realLabel, style: _t(16, _ink, true))),
                  if (p.id == currentId)
                    const Icon(Icons.check_circle, color: _green),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: 4,
                  children: [
                    Tooltip(
                      message: p.url.trim().isNotEmpty
                          ? '重新获取订阅配置'
                          : '本地配置不支持刷新',
                      child: TextButton.icon(
                        onPressed:
                            p.url.trim().isEmpty ||
                                _refreshingProfiles.contains(p.id)
                            ? null
                            : () => _refreshProfile(p),
                        icon: _refreshingProfiles.contains(p.id)
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh),
                        label: const Text('刷新'),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _deleteProfile(p),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('删除'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          active: p.id == currentId,
          onTap: () => ref.read(currentProfileIdProvider.notifier).value = p.id,
        ),
      if (_pendingSwitchProfile case final pending?
          when pending.id != currentId)
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '已导入“${pending.realLabel}”；当前配置未更改。切换会替换当前核心配置。',
                style: _t(13, _sub),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () => unawaited(_switchImportedProfile(pending)),
                  child: const Text('切换并应用'),
                ),
              ),
            ],
          ),
        ),
      _box(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('导入订阅', style: _t(16, _ink, true)),
            TextField(
              controller: _link,
              style: _t(16),
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                hintText: '粘贴订阅链接或节点链接',
                hintStyle: _t(14, _sub),
                filled: true,
                fillColor: _bg,
                contentPadding: const EdgeInsets.all(14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFF333833)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFF333833)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: _green, width: 2),
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _isScanning ? null : _scanAndImport,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('扫描二维码'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: _bg,
              ),
              onPressed: () => _importLink(_link.text),
              child: const Text('导入订阅'),
            ),
          ],
        ),
      ),
      _box(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.workspace_premium_outlined, color: _green),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        accountState.hasStoredAuth ? '会员中心' : '会员中心 / 登录',
                        style: _t(16, _ink, true),
                      ),
                      Text(
                        accountState.account?.email ??
                            (accountState.hasStoredAuth
                                ? '已登录，查看套餐并同步订阅'
                                : '登录山海账号，查看套餐并同步订阅'),
                        style: _t(12, _sub),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: _sub),
              ],
            ),
            if (accountState.hasStoredAuth)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: accountState.loading
                      ? null
                      : () =>
                            ref.read(shanhaiAccountProvider.notifier).logout(),
                  icon: const Icon(Icons.logout),
                  label: const Text('退出登录'),
                ),
              ),
          ],
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const account_view.ShanhaiView(),
          ),
        ),
      ),
      _box(
        Row(
          children: [
            const Icon(Icons.info_outline, color: _green),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('关于', style: _t(16, _ink, true)),
                  Text('软件说明、使用须知与开源声明', style: _t(12, _sub)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: _sub),
          ],
        ),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const AboutView())),
      ),
    ]);
  }
}
