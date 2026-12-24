import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ShanhaiView extends StatefulWidget {
  const ShanhaiView({super.key});

  @override
  State<ShanhaiView> createState() => _ShanhaiViewState();
}

class _ShanhaiViewState extends State<ShanhaiView> {
  bool _paid = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) {
        setState(() => _paid = p.getBool('shanhai_paid') ?? false);
      }
    });
  }

  Future<void> _toggle() async {
    final value = !_paid;
    setState(() => _paid = value);
    final p = await SharedPreferences.getInstance();
    await p.setBool('shanhai_paid', value);
  }

  Widget _row(String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 18)),
          const SizedBox(height: 4),
          Text(subtitle, style: const TextStyle(fontSize: 14)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: '山海 SH · 世界在指尖',
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('山海 SH', style: TextStyle(fontSize: 28)),
          const SizedBox(height: 4),
          const Text('世界在指尖', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 24),
          GestureDetector(
            onTap: _toggle,
            child: Container(
              padding: const EdgeInsets.all(16),
              child: Text(
                _paid ? '付费版（当前）· 点一下切免费版预览' : '免费版（当前）· 点一下切付费版预览',
                style: const TextStyle(fontSize: 18),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_paid) ...[
            _row('五个地区', '日本 / 美国 / 新加坡 / 中国香港 / 中国台湾'),
            _row('东京住宅组', '住宅 IP 出口，适合注册、养号和 AI 服务'),
            _row('常用分组', 'AI / Google / 电报 / 流媒体出口分流'),
            _row('不限流量组', '出口不固定，可能不稳定'),
          ] else ...[
            _row('不限流量组', '出口不固定，可能不稳定'),
            _row('自动优选', '自动挑延迟最低的节点'),
            _row('升级套餐', '解锁五个地区、住宅组与常用分组'),
          ],
          const SizedBox(height: 24),
          const Text('套餐', style: TextStyle(fontSize: 22)),
          _row('基础版', '月付 2 U · 季付 5 U · 年付 19 U'),
          _row('标准版', '月付 4 U · 季付 11 U · 年付 38 U'),
          _row('高级版', '月付 7 U · 季付 19 U · 年付 67 U'),
          const SizedBox(height: 24),
          const Text(
            '说明：第一版为本地开关占位，购买与账号系统后续接入；'
            '节点与订阅在「节点 / 订阅」页导入测试配置后使用。\n\n'
            '开源声明：本应用基于 FlClash（Concord 内核）二次开发，'
            '遵循 GNU GPL-3.0 许可证，源代码与许可证随项目保留。',
            style: TextStyle(fontSize: 14, height: 1.6),
          ),
        ],
      ),
    );
  }
}
