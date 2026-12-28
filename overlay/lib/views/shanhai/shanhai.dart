import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/shanhai_node_tree.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bg = Color(0xFF1C1E1C), _card = Color(0xFF232523), _ink = Color(0xFFE9E7DD);
const _sub = Color(0xFF9A9C94), _green = Color(0xFFA8C5A0), _amber = Color(0xFFD9B566);

TextStyle _t(double size, [Color color = _ink, bool bold = false]) => TextStyle(
    fontSize: size, color: color, fontWeight: bold ? FontWeight.w700 : FontWeight.w400);

Widget _box(Widget child, {bool active = false, VoidCallback? onTap}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: _card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: active ? _green : Colors.white10),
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

Widget _page(List<Widget> children) => _material(Material(
      color: _bg,
      child: SafeArea(
        child: ListView(padding: const EdgeInsets.all(18), children: [
          Row(children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: _ink, borderRadius: BorderRadius.circular(12)),
              child: Text('山', style: _t(20, _bg, true)),
            ),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('山海 SH', style: _t(19, _ink, true)),
              Text('世界在指尖', style: _t(12, _sub)),
            ]),
          ]),
          const SizedBox(height: 20),
          ...children,
        ]),
      ),
    ));

/// The first visible selector group is the one the user picks nodes in.
Group? _mainGroup(List<Group> groups) {
  for (final g in groups) {
    if (g.type == GroupType.Selector && g.hidden != true && g.name != 'GLOBAL') return g;
  }
  return null;
}

class ShanhaiHome extends ConsumerWidget {
  const ShanhaiHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(isStartProvider);
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final group = _mainGroup(ref.watch(groupsProvider));
    final node = group == null ? null : ref.watch(selectedProxyNameProvider(group.name));
    final delay = node == null
        ? null
        : ref.watch(delayProvider(proxyName: node, testUrl: group!.testUrl));
    final info = ref.watch(currentProfileProvider)?.subscriptionInfo;

    Widget modeButton(String label, Mode value) => Expanded(
          child: TextButton(
            style: TextButton.styleFrom(backgroundColor: mode == value ? _ink : null),
            onPressed: () => ref.read(setupActionProvider.notifier).changeMode(value),
            child: Text(label, style: _t(15, mode == value ? _bg : _sub, true)),
          ),
        );

    return _page([
      Center(
        child: GestureDetector(
          onTap: () => ref.read(commonActionProvider.notifier).toggleRunning(),
          child: Container(
            width: 170,
            height: 170,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: on ? _green : _card,
              border: Border.all(color: Colors.white10, width: 8),
            ),
            child: Text(on ? '已连接' : '未连接', style: _t(22, on ? _bg : _sub, true)),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Center(child: Text(on ? '点大圆圈断开' : '点上面的大圆圈开始', style: _t(17, _ink, true))),
      const SizedBox(height: 18),
      _box(Column(children: [
        Row(children: [
          Text('当前节点', style: _t(13, _sub)),
          const Spacer(),
          Flexible(child: Text(node ?? '请先导入订阅', style: _t(15, _ink, true))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Text('速度', style: _t(13, _sub)),
          const Spacer(),
          Text(delay != null && delay > 0 ? '$delay ms · ${delay < 80 ? '很快' : delay < 200 ? '一般' : '较慢'}' : '未测速', style: _t(15, _green, true)),
        ]),
        const SizedBox(height: 12),
        Row(children: [modeButton('规则模式', Mode.rule), modeButton('全局模式', Mode.global)]),
      ])),
      if (info != null && info.total > 0) _traffic(info),
    ]);
  }

  Widget _traffic(SubscriptionInfo info) {
    const gb = 1024 * 1024 * 1024;
    final used = (info.upload + info.download) / gb;
    final total = info.total / gb;
    final expire = info.expire > 0
        ? DateTime.fromMillisecondsSinceEpoch(info.expire * 1000).toString().substring(0, 10)
        : '长期';
    return _box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('已用流量 ${used.toStringAsFixed(0)} / ${total.toStringAsFixed(0)} GB',
          style: _t(16, _ink, true)),
      const SizedBox(height: 12),
      LinearProgressIndicator(
          value: (used / total).clamp(0.0, 1.0), color: _green, minHeight: 10),
      const SizedBox(height: 10),
      Text('还剩 ${(total - used).clamp(0, total).toStringAsFixed(0)} GB　到期：$expire', style: _t(12, _sub)),
    ]));
  }
}

const _homeRegions = [
  ('🇯🇵', '日本家宽', r'(?=.*(?:日本|🇯🇵|\\bJP|Japan))(?=.*(?:家宽|住宅|residential|home\\s?broadband))'),
  ('🇰🇷', '韩国家宽', r'(?=.*(?:韩国|🇰🇷|\\bKR|Korea))(?=.*(?:家宽|住宅|residential|home\\s?broadband))'),
];

const _regions = [
  ('🇯🇵', '日本', r'日本|🇯🇵|\\bJP|Japan'),
  ('🇰🇷', '韩国', r'韩国|🇰🇷|\\bKR|Korea'),
  ('🇺🇸', '美国', r'美国|🇺🇸|\\bUS|United States'),
  ('🇸🇬', '新加坡', r'新加坡|狮城|🇸🇬|\\bSG|Singapore'),
  ('🇭🇰', '中国香港', r'香港|🇭🇰|\\bHK|Hong ?Kong'),
  ('🇨🇳', '中国台湾', r'台湾|🇹🇼|\\bTW|Taiwan'),
];

final _nodePreview = ValueNotifier(false);

class ShanhaiNodes extends ConsumerWidget {
  const ShanhaiNodes({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(groupsProvider);
    final group = _mainGroup(groups);
    if (group == null) {
      return _page([Text('还没有节点。请到“配置”页导入订阅。', style: _t(15, _sub))]);
    }
    final now = ref.watch(selectedProxyNameProvider(group.name)) ?? '';
    // Auto mode needs a url-test group inside the main group.
    final autoNames = {
      for (final g in groups)
        if (g.type == GroupType.URLTest) g.name,
    };
    final auto = group.all.where((p) => autoNames.contains(p.name)).firstOrNull;
    // Traverse every reachable selector, not just one nested level.
    // Membership is resolved by node/group name; server and servername are
    // deliberately never used as deduplication keys.
    final groupNames = {for (final g in groups) g.name};
    final selectorNames = {
      for (final g in groups)
        if (g.type == GroupType.Selector) g.name,
    };
    final groupMembers = {
      for (final g in groups) g.name: [for (final p in g.all) p.name],
    };
    final allByName = <String, Proxy>{};
    for (final g in groups) {
      for (final p in g.all) {
        if (!groupNames.contains(p.name) &&
            p.name != 'DIRECT' &&
            p.name != 'REJECT') {
          allByName.putIfAbsent(p.name, () => p);
        }
      }
    }
    final nodeNames = collectSelectableNodeNames(
      root: group.name,
      groupMembers: groupMembers,
      selectorGroups: selectorNames,
    );
    final nodes = nodeNames
        .map((name) => allByName[name])
        .whereType<Proxy>()
        .toList();
    int? delayOf(Proxy p) {
      final d = ref.watch(delayProvider(proxyName: p.name, testUrl: group.testUrl));
      return d != null && d > 0 ? d : null;
    }

    Future<void> select(String name) async {
      final path = selectorPathForNode(
        root: group.name,
        node: name,
        groupMembers: groupMembers,
        selectorGroups: selectorNames,
      );
      if (path == null || path.isEmpty) return;
      final action = ref.read(proxiesActionProvider.notifier);
      for (var i = path.length - 1; i >= 0; i--) {
        final target = i == path.length - 1 ? name : path[i + 1];
        await action.changeProxy(groupName: path[i], proxyName: target);
      }
    }

    final cards = <Widget>[];
    final displayedNames = <String>{};
    for (final (flag, label, pattern) in [..._homeRegions, ..._regions]) {
      final re = RegExp(pattern, caseSensitive: false);
      final list = nodes
          .where((p) => re.hasMatch(p.name) && displayedNames.add(p.name))
          .toList();
      if (list.isEmpty) continue;
      final delays = {for (final p in list) p.name: delayOf(p)};
      list.sort((a, b) => (delays[a.name] ?? 1 << 30).compareTo(delays[b.name] ?? 1 << 30));
      cards.add(_box(
        Row(children: [
          Text(flag, style: _t(25)),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: _t(16, _ink, true))),
          Text('${list.length} 个节点', style: _t(12, _sub)),
        ]),
      ));
      for (final proxy in list) {
        final delay = delays[proxy.name];
        cards.add(_box(
          Row(children: [
            Expanded(
              child: Text(
                proxy.name,
                style: _t(14, proxy.name == now ? _green : _ink, true),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (proxy.name == now) Text('当前使用', style: _t(11, _green, true)),
                Text(delay == null ? '--' : '${delay} ms',
                    style: _t(13, (delay ?? 0) > 100 ? _amber : _green, true)),
              ],
            ),
          ]),
          active: proxy.name == now,
          onTap: () => select(proxy.name),
        ));
      }
    }

    // Names that do not match a known region must still remain visible and
    // selectable (for example UK, Germany, Canada, or custom provider names).
    final otherNodes = nodes
        .where((p) => !displayedNames.contains(p.name))
        .toList();
    if (otherNodes.isNotEmpty) {
      cards.add(_box(
        Row(children: [
          Text('🌐', style: _t(25)),
          const SizedBox(width: 12),
          Expanded(child: Text('其他地区', style: _t(16, _ink, true))),
          Text('${otherNodes.length} 个节点', style: _t(12, _sub)),
        ]),
      ));
      for (final proxy in otherNodes) {
        final delay = delayOf(proxy);
        cards.add(_box(
          Row(children: [
            Expanded(
              child: Text(
                proxy.name,
                style: _t(14, proxy.name == now ? _green : _ink, true),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (proxy.name == now) Text('当前使用', style: _t(11, _green, true)),
                Text(delay == null ? '--' : '${delay} ms',
                    style: _t(13, (delay ?? 0) > 100 ? _amber : _green, true)),
              ],
            ),
          ]),
          active: proxy.name == now,
          onTap: () => select(proxy.name),
        ));
      }
    }

    return _page([
      Text('选节点', style: _t(20, _ink, true)),
      Text('共 ${nodes.length} 个节点 · 数字越小越快，点一下即可切换', style: _t(12, _sub)),
      const SizedBox(height: 14),
      _box(_switch('自动优选', auto != null ? '自动换最快的节点' : '打开时测速并选一次最快的',
          auto != null && now == auto.name, (v) async {
        if (auto != null) {
          if (v) select(auto.name);
          if (!v && nodes.isNotEmpty) select(nodes.first.name);
          return;
        }
        await ref.read(proxiesActionProvider.notifier).delayTest(nodes, group.testUrl);
        if (!context.mounted) return;
        int ms(Proxy p) {
          final d = ref.read(delayProvider(proxyName: p.name, testUrl: group.testUrl));
          return d != null && d > 0 ? d : 1 << 30;
        }

        final sorted = [...nodes]..sort((a, b) => ms(a).compareTo(ms(b)));
        if (sorted.isNotEmpty) select(sorted.first.name);
      })),
      Wrap(
        spacing: 10,
        children: [
          TextButton(
            onPressed: () async {
              final profile = ref.read(currentProfileProvider);
              if (profile == null || profile.type != ProfileType.url) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('当前没有可刷新的订阅')),
                );
                return;
              }
              try {
                await ref.read(profilesActionProvider.notifier).updateProfile(profile);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('订阅刷新成功')),
                );
              } catch (error) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('订阅刷新失败：$error')),
                );
              }
            },
            child: Text('刷新订阅（直连）', style: _t(15, _green, true)),
          ),
          TextButton(
            onPressed: () => ref.read(proxiesActionProvider.notifier).delayTest(nodes, group.testUrl),
            child: Text('测速', style: _t(15, _green, true)),
          ),
        ],
      ),
      if (_isPaid(ref.watch(currentProfileProvider))) ...[
        Text('家宽出口', style: _t(17, _ink, true)),
        Text('标准版 / 大流量版可用 · 轻量版不含家宽', style: _t(12, _sub)),
        const SizedBox(height: 10),
        for (final (flag, label, pattern) in _homeRegions)
          Builder(builder: (_) {
            final re = RegExp(pattern, caseSensitive: false);
            final home = nodes
                .where((p) => re.hasMatch(p.name) && true)
                .toList();
            return _box(
              Row(children: [
                Text(flag, style: _t(28)),
                const SizedBox(width: 14),
                Expanded(child: Text(label, style: _t(17, _ink, true))),
                Text(home.isEmpty ? '暂无' : '点一下切换', style: _t(13, _sub)),
              ]),
              active: home.any((p) => p.name == now),
              onTap: home.isEmpty ? null : () => select(home.first.name),
            );
          }),
      ],
      ValueListenableBuilder(
        valueListenable: _nodePreview,
        builder: (_, preview, _) => Column(children: [
          _planTabs(preview, (v) => _nodePreview.value = v),
          if (preview)
            _box(Text('免费版可用节点由服务端决定，接入接口后显示', style: _t(14, _sub)))
          else
            ...cards,
        ]),
      ),
      if (cards.isEmpty) Text('没有识别到这些地区的节点', style: _t(14, _sub)),
    ]);
  }
}

Widget _title(String title, String hint) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: _t(20, _ink, true)),
        Text(hint, style: _t(12, _sub)),
      ]),
    );

Widget _switch(String title, String hint, bool value, ValueChanged<bool> onChanged) =>
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: _t(16, _ink, true)),
      subtitle: Text(hint, style: _t(12, _sub)),
      activeTrackColor: _green,
      value: value,
      onChanged: onChanged,
    );

class _Set {
  _Set(this.name, this.domains, this.region, [List<int>? ids]) : ids = ids ?? [];
  String name;
  List<String> domains;
  String region; // a region label, '直连' or '自动优选'
  List<int> ids;

  Map<String, Object> toJson() => {'n': name, 'd': domains, 'r': region, 'i': ids};
  static _Set fromJson(Map<String, dynamic> j) => _Set(j['n'] as String,
      List<String>.from(j['d'] as List), j['r'] as String, List<int>.from(j['i'] as List));
}

class ShanhaiRules extends ConsumerStatefulWidget {
  const ShanhaiRules({super.key});

  @override
  ConsumerState<ShanhaiRules> createState() => _ShanhaiRulesState();
}

class _ShanhaiRulesState extends ConsumerState<ShanhaiRules> {
  static const _key = 'shanhai_sets', _customKey = 'shanhai_custom';
  List<_Set> _sets = [];
  bool _custom = true, _loaded = false, _preview = false;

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
        _sets = [for (final j in jsonDecode(raw) as List) _Set.fromJson(j as Map<String, dynamic>)];
      }
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final s in _sets) s.toJson()]));
    await prefs.setBool(_customKey, _custom);
  }

  String? _target(String region) {
    if (region == '直连') return 'DIRECT';
    final groups = ref.read(groupsProvider);
    final main = _mainGroup(groups);
    if (main == null) return null;
    if (region == '自动优选') return main.name;
    final pattern = [..._homeRegions, ..._regions].where((r) => r.$2 == region).firstOrNull?.$3;
    if (pattern == null) return null;
    final re = RegExp(pattern, caseSensitive: false);
    return main.all.where((p) => re.hasMatch(p.name)).firstOrNull?.name;
  }

  /// Rewrites the rules of one set; a set with no usable target gets none.
  void _apply(_Set set) {
    final rules = ref.read(globalRulesProvider.notifier);
    if (set.ids.isNotEmpty) rules.delAll([...set.ids]);
    set.ids = [];
    final target = _custom ? _target(set.region) : null;
    if (target == null) return;
    for (final domain in set.domains) {
      final id = snowflake.id;
      set.ids.add(id);
      rules.put(Rule(
          id: id, ruleAction: RuleAction.DOMAIN_SUFFIX, content: domain, ruleTarget: target));
    }
  }

  Future<void> _edit([_Set? old]) async {
    final name = TextEditingController(text: old?.name);
    final sites = TextEditingController(text: old?.domains.join('\n'));
    var region = old?.region ?? '自动优选';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => _material(StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(old == null ? '新建分组' : '修改分组'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: '名称')),
              TextField(
                  controller: sites,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: '网站（每行一个）')),
              DropdownButton<String>(
                isExpanded: true,
                value: region,
                items: [
                  for (final r in ['自动优选', '直连', for (final x in _homeRegions) x.$2, for (final x in _regions) x.$2])
                    DropdownMenuItem(value: r, child: Text(r)),
                ],
                onChanged: (v) => setLocal(() => region = v!),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
          ],
        ),
      )),
    );
    final domains = sites.text
        .toLowerCase()
        .split(RegExp(r'[\s,，]+'))
        .map((e) => e.contains('://') ? Uri.tryParse(e)?.host ?? '' : e.split('/').first)
        .where((e) => RegExp(r'^[a-z0-9.-]+\.[a-z0-9-]+$').hasMatch(e))
        .toList();
    if (ok != true || !mounted || name.text.trim().isEmpty || domains.isEmpty) return;
    setState(() {
      final set = old ?? _Set('', [], region);
      if (old == null) _sets.add(set);
      set
        ..name = name.text.trim()
        ..domains = domains
        ..region = region;
      _apply(set);
    });
    await _save();
  }

  void _addAi() {
    setState(() {
      final set = _Set('🤖 AI 组',
          ['openai.com', 'chatgpt.com', 'claude.ai', 'anthropic.com', 'gemini.google.com'], '美国');
      _sets.add(set);
      _apply(set);
    });
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final lan = ref.watch(networkSettingProvider.select((s) => s.bypassPrivateRoute));
    ref.watch(groupsProvider);
    ref.watch(globalRulesProvider);
    final paid = _isPaid(ref.watch(currentProfileProvider)) && !_preview;

    return _page([
      _title('分流规则', '一般不用改；有特殊网站再填'),
      _box(Column(children: [
        _switch('规则模式', '国内网站直连，国外网站走节点', mode == Mode.rule,
            (v) => ref.read(setupActionProvider.notifier).changeMode(v ? Mode.rule : Mode.global)),
        _switch('自定义规则', '使用下面的分组和网站', _custom, (v) {
          if (!_loaded) return;
          setState(() {
            _custom = v;
            _sets.forEach(_apply);
          });
          _save();
        }),
        _switch(
            '局域网直连',
            '打印机、路由器等不走节点（重新连接后生效）',
            lan,
            (v) => ref
                .read(networkSettingProvider.notifier)
                .update((s) => s.copyWith(bypassPrivateRoute: v))),
      ])),
      _planTabs(_preview, (v) => setState(() => _preview = v)),
      if (!paid) _box(Text('常用分组是付费功能，开通后出现', style: _t(14, _sub))),
      if (paid && _loaded) ...[
        for (final set in _sets)
          _box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(set.name, style: _t(16, _ink, true))),
              TextButton(onPressed: () => _edit(set), child: const Text('修改')),
              TextButton(
                onPressed: () {
                  if (set.ids.isNotEmpty) {
                    ref.read(globalRulesProvider.notifier).delAll([...set.ids]);
                  }
                  setState(() => _sets.remove(set));
                  _save();
                },
                child: const Text('删除'),
              ),
            ]),
            Text(set.domains.join('、'), style: _t(12, _sub)),
            Wrap(spacing: 8, children: [
              for (final r in ['自动优选', '直连', for (final x in _regions) x.$2])
                if (_target(r) != null)
                  ChoiceChip(
                    label: Text(r),
                    selected: set.region == r,
                    selectedColor: _green,
                    onSelected: (_) {
                      setState(() {
                        set.region = r;
                        _apply(set);
                      });
                      _save();
                    },
                  ),
            ]),
          ])),
        if (!_sets.any((s) => s.name.contains('AI')))
          TextButton(onPressed: _addAi, child: const Text('添加 AI 组')),
        FilledButton(onPressed: () => _edit(), child: const Text('新建分组或网站规则')),
      ],
    ]);
  }
}

/// Placeholder until a server reports the plan: 山海 subscriptions count as paid.
bool _isPaid(Profile? p) => p?.realLabel.contains('山海') ?? false;

Widget _planTabs(bool preview, ValueChanged<bool> onChanged) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: false, label: Text('当前版本')),
          ButtonSegment(value: true, label: Text('免费版预览')),
        ],
        selected: {preview},
        onSelectionChanged: (v) => onChanged(v.first),
      ),
    );

class ShanhaiMine extends ConsumerStatefulWidget {
  const ShanhaiMine({super.key});

  @override
  ConsumerState<ShanhaiMine> createState() => _ShanhaiMineState();
}

class _ShanhaiMineState extends ConsumerState<ShanhaiMine> {
  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(profilesProvider);
    final currentId = ref.watch(currentProfileIdProvider);
    final info = ref.watch(currentProfileProvider)?.subscriptionInfo;
    return _page([
      _title('我的订阅', '换设备时，把订阅链接粘贴进来就行'),
      _box(Row(children: [
        Expanded(
          child: Text('当前套餐 · ${_isPaid(ref.watch(currentProfileProvider)) ? '标准版' : '免费版'}',
              style: _t(16, _ink, true)),
        ),
        if (currentId != null) Text('使用中', style: _t(12, _green, true)),
      ])),
      if (info != null && info.total > 0) const ShanhaiHome()._traffic(info),
      for (final p in profiles)
        _box(
          Row(children: [
            Expanded(child: Text(p.realLabel, style: _t(16, _ink, true))),
            if (p.id == currentId) const Icon(Icons.check_circle, color: _green),
          ]),
          active: p.id == currentId,
          onTap: () => ref.read(currentProfileIdProvider.notifier).value = p.id,
        ),
      TextButton(
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const ToolsView())),
        child: Text('高级设置', style: _t(14, _sub)),
      ),
    ]);
  }
}
