import 'package:fl_clash/services/shanhai_account.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:material_ui/material_ui.dart' as material;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ShanhaiView extends ConsumerStatefulWidget {
  const ShanhaiView({super.key});

  @override
  ConsumerState<ShanhaiView> createState() => _ShanhaiViewState();
}

class _ShanhaiViewState extends ConsumerState<ShanhaiView> {
  late final TextEditingController _emailController;
  late final TextEditingController _passwordController;
  var _hidePassword = true;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController();
    _passwordController = TextEditingController();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _formError = '请填写网站邮箱和密码。');
      return;
    }
    setState(() => _formError = null);
    await ref.read(shanhaiAccountProvider.notifier).login(email, password);
    _passwordController.clear();
  }

  Widget _row(String title, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 88, child: Text(title)),
        const SizedBox(width: 8),
        Expanded(child: Text(value)),
      ],
    ),
  );

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 10 ? 1 : 2)} ${units[unit]}';
  }

  String _formatExpiry(int seconds) {
    if (seconds <= 0) return '不限时';
    final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toLocal();
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '${date.year}-$month-$day $hour:$minute';
  }

  Widget _loginForm(ShanhaiAccountState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('网站账号登录', style: TextStyle(fontSize: 22)),
        const SizedBox(height: 8),
        const Text(
          '使用你在山海网站注册的邮箱和密码登录。密码仅用于本次认证，不会保存到本机。',
          style: TextStyle(height: 1.5),
        ),
        const SizedBox(height: 20),
        material.TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.username, AutofillHints.email],
          textInputAction: TextInputAction.next,
          decoration: const material.InputDecoration(
            labelText: '邮箱',
            border: material.OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        material.TextField(
          controller: _passwordController,
          obscureText: _hidePassword,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _login(),
          decoration: material.InputDecoration(
            labelText: '密码',
            border: const material.OutlineInputBorder(),
            suffixIcon: material.IconButton(
              tooltip: _hidePassword ? '显示密码' : '隐藏密码',
              onPressed: () => setState(() => _hidePassword = !_hidePassword),
              icon: Icon(
                _hidePassword
                    ? material.Icons.visibility
                    : material.Icons.visibility_off,
              ),
            ),
          ),
        ),
        if (_formError != null) ...[
          const SizedBox(height: 8),
          Text(_formError!, style: const TextStyle(color: Color(0xFFB3261E))),
        ],
        if (state.error != null) ...[
          const SizedBox(height: 8),
          Text(state.error!, style: const TextStyle(color: Color(0xFFB3261E))),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: material.FilledButton.icon(
            onPressed: state.loading ? null : _login,
            icon: state.loading
                ? const SizedBox.square(
                    dimension: 18,
                    child: material.CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(material.Icons.login),
            label: Text(state.loading ? '正在登录…' : '登录并导入订阅'),
          ),
        ),
      ],
    );
  }

  Widget _savedSession(ShanhaiAccountState state) {
    if (state.account == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('山海网站账号', style: TextStyle(fontSize: 22)),
          const SizedBox(height: 10),
          if (state.loading)
            const Center(child: material.CircularProgressIndicator())
          else ...[
            if (state.error != null) Text(state.error!),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                material.FilledButton.tonal(
                  onPressed: state.loading
                      ? null
                      : () =>
                            ref.read(shanhaiAccountProvider.notifier).refresh(),
                  child: const Text('重新读取'),
                ),
                material.TextButton(
                  onPressed: () =>
                      ref.read(shanhaiAccountProvider.notifier).logout(),
                  child: const Text('退出登录'),
                ),
              ],
            ),
          ],
        ],
      );
    }

    final account = state.account!;
    final used = account.upload + account.download;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('山海网站账号', style: TextStyle(fontSize: 22)),
        const SizedBox(height: 12),
        _row('邮箱', account.email.isEmpty ? '服务器未返回' : account.email),
        _row('当前套餐', account.planName),
        _row('到期时间', _formatExpiry(account.expire)),
        _row('已用流量', account.total > 0 ? _formatBytes(used) : '服务器未提供总流量'),
        _row('总流量', account.total > 0 ? _formatBytes(account.total) : '服务器未提供'),
        if (account.total > 0) ...[
          const SizedBox(height: 8),
          SubscriptionInfoView(subscriptionInfo: account.subscriptionInfo),
        ],
        if (state.subscriptionImportStatus != null) ...[
          const SizedBox(height: 12),
          Text(state.subscriptionImportStatus!),
        ],
        if (state.error != null) ...[
          const SizedBox(height: 8),
          Text(state.error!, style: const TextStyle(color: Color(0xFFB3261E))),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            material.FilledButton.tonalIcon(
              onPressed: state.loading
                  ? null
                  : () => ref.read(shanhaiAccountProvider.notifier).refresh(),
              icon: state.loading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: material.CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(material.Icons.refresh),
              label: const Text('刷新套餐与流量'),
            ),
            material.TextButton(
              onPressed: state.loading
                  ? null
                  : () => ref.read(shanhaiAccountProvider.notifier).logout(),
              child: const Text('退出登录'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(shanhaiAccountProvider);
    return Scaffold(
      title: '山海会员与套餐',
      body: material.Material(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text('山海', style: TextStyle(fontSize: 28)),
            const SizedBox(height: 4),
            const Text('世界在指尖', style: TextStyle(fontSize: 16)),
            const SizedBox(height: 24),
            if (state.hasStoredAuth)
              _savedSession(state)
            else
              _loginForm(state),
            const SizedBox(height: 24),
            const Text(
              '订阅链接由登录后的账号接口返回，并自动导入到本机配置；已有相同链接时不会重复添加。',
              style: TextStyle(fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 24),
            const Text(
              '开源声明：本应用基于 FlClash（Concord 内核）二次开发，遵循 GNU GPL-3.0 许可证，源代码与许可证随项目保留。',
              style: TextStyle(fontSize: 14, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }
}
