import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const shanhaiPanelApiBaseUrl = 'https://panel.shanhai.xyz.ci/api/v1/';
const _authDataStorageKey = 'shanhai.panel.auth_data';

abstract interface class ShanhaiAuthDataStorage {
  Future<String?> read();
  Future<void> write(String authData);
  Future<void> delete();
}

class FlutterSecureShanhaiAuthDataStorage implements ShanhaiAuthDataStorage {
  FlutterSecureShanhaiAuthDataStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<void> delete() => _storage.delete(key: _authDataStorageKey);

  @override
  Future<String?> read() => _storage.read(key: _authDataStorageKey);

  @override
  Future<void> write(String authData) =>
      _storage.write(key: _authDataStorageKey, value: authData);
}

class ShanhaiAccountException implements Exception {
  const ShanhaiAccountException(
    this.message, {
    this.authenticationExpired = false,
  });

  final String message;
  final bool authenticationExpired;

  @override
  String toString() => message;
}

class ShanhaiAccount {
  const ShanhaiAccount({
    required this.email,
    required this.planName,
    required this.expire,
    required this.upload,
    required this.download,
    required this.total,
    required this.subscribeUrl,
  });

  final String email;
  final String planName;
  final int expire;
  final int upload;
  final int download;
  final int total;
  final String? subscribeUrl;

  SubscriptionInfo get subscriptionInfo => SubscriptionInfo(
    upload: upload,
    download: download,
    total: total,
    expire: expire,
  );
}

class ShanhaiPanelApi {
  ShanhaiPanelApi({Dio? dio, String baseUrl = shanhaiPanelApiBaseUrl})
    : _dio = dio ?? Dio(),
      _baseUrl = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';

  final Dio _dio;
  final String _baseUrl;

  Future<String> login(String email, String password) async {
    try {
      final response = await _dio.post<dynamic>(
        '${_baseUrl}passport/auth/login',
        data: {'email': email, 'password': password},
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
          followRedirects: false,
        ),
      );
      final payload = _unwrap(response.data);
      final authData = payload['auth_data'];
      if (authData is! String || authData.trim().isEmpty) {
        throw const ShanhaiAccountException('登录返回数据不完整，请稍后重试。');
      }
      return authData;
    } on ShanhaiAccountException {
      rethrow;
    } on DioException catch (error) {
      if (error.response?.statusCode == 401 ||
          error.response?.statusCode == 403) {
        throw const ShanhaiAccountException('登录失败，请检查邮箱和密码。');
      }
      throw const ShanhaiAccountException('登录失败，请检查网络后重试。');
    } on FormatException {
      throw const ShanhaiAccountException('登录返回数据无法识别，请稍后重试。');
    } catch (_) {
      throw const ShanhaiAccountException('登录失败，请稍后重试。');
    }
  }

  Future<ShanhaiAccount> fetchAccount(
    String authData, {
    String emailFallback = '',
  }) async {
    try {
      final options = Options(
        headers: {'Authorization': authData},
        responseType: ResponseType.json,
        followRedirects: false,
      );
      final responses = await Future.wait([
        _dio.get<dynamic>('${_baseUrl}user/info', options: options),
        _dio.get<dynamic>('${_baseUrl}user/getSubscribe', options: options),
      ]);
      final info = _unwrap(responses[0].data);
      final subscription = _unwrap(responses[1].data);
      final plan = _firstNonNull([
        subscription['plan'],
        info['plan'],
        subscription['plan_id'],
        info['plan_id'],
      ]);
      final planName = _planName(plan);
      final expire = _integer(
        _firstNonNull([subscription['expired_at'], info['expired_at']]),
      );
      final upload = _integer(subscription['u']);
      final download = _integer(subscription['d']);
      final total = _integer(
        _firstNonNull([
          subscription['transfer_enable'],
          info['transfer_enable'],
        ]),
      );
      final rawUrl = subscription['subscribe_url'];
      final subscribeUrl = rawUrl is String && rawUrl.trim().isNotEmpty
          ? rawUrl.trim()
          : null;
      return ShanhaiAccount(
        email: _string(subscription['email']).isNotEmpty
            ? _string(subscription['email'])
            : _string(info['email']).isNotEmpty
            ? _string(info['email'])
            : emailFallback,
        planName: planName,
        expire: expire,
        upload: upload,
        download: download,
        total: total,
        subscribeUrl: subscribeUrl,
      );
    } on ShanhaiAccountException {
      rethrow;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 401 || status == 403) {
        throw const ShanhaiAccountException(
          '登录状态已失效，请重新登录。',
          authenticationExpired: true,
        );
      }
      throw const ShanhaiAccountException('账号或订阅信息读取失败，请检查网络后重试。');
    } on FormatException {
      throw const ShanhaiAccountException('账号或订阅信息格式无法识别。');
    } catch (_) {
      throw const ShanhaiAccountException('账号或订阅信息读取失败，请稍后重试。');
    }
  }

  static Map<String, dynamic> _unwrap(dynamic value) {
    dynamic payload = value;
    for (var i = 0; i < 3; i++) {
      if (payload is Map && payload['data'] is Map) {
        payload = payload['data'];
      } else {
        break;
      }
    }
    if (payload is! Map) {
      throw const FormatException('Expected an object response');
    }
    return Map<String, dynamic>.from(payload);
  }

  static dynamic _firstNonNull(Iterable<dynamic> values) =>
      values.firstWhere((value) => value != null, orElse: () => null);

  static String _planName(dynamic plan) {
    if (plan is Map) {
      for (final key in ['name', 'plan_name', 'title', 'label']) {
        final value = plan[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      final id = plan['id'];
      if (id != null) return '套餐 ID ${_string(id)}';
    }
    if (plan is String && plan.trim().isNotEmpty) return plan.trim();
    if (plan is num) return '套餐 ID ${plan.toInt()}';
    return '未提供套餐名称';
  }

  static int _integer(dynamic value) {
    if (value is int) return value;
    if (value is num && value.isFinite) return value.toInt();
    if (value is String) {
      return int.tryParse(value) ?? double.tryParse(value)?.toInt() ?? 0;
    }
    return 0;
  }

  static String _string(dynamic value) => value?.toString() ?? '';
}

class ShanhaiAccountRepository {
  ShanhaiAccountRepository({
    required ShanhaiPanelApi api,
    required ShanhaiAuthDataStorage storage,
  }) : _api = api,
       _storage = storage;

  final ShanhaiPanelApi _api;
  final ShanhaiAuthDataStorage _storage;

  Future<String> loginAndSave(String email, String password) async {
    final authData = await _api.login(email, password);
    if (_authDataIsSubmittedCredential(authData, email, password)) {
      throw const ShanhaiAccountException(
        '面板返回的认证数据可还原为登录凭据；为避免持久化密码，本次未保存。请让面板返回独立访问令牌后重试。',
      );
    }
    await _storage.write(authData);
    return authData;
  }

  Future<String?> readAuthData() => _storage.read();

  Future<void> logout() => _storage.delete();

  Future<ShanhaiAccount> fetchAccount(
    String authData, {
    String emailFallback = '',
  }) => _api.fetchAccount(authData, emailFallback: emailFallback);

  static bool _authDataIsSubmittedCredential(
    String authData,
    String email,
    String password,
  ) {
    final encoded = authData.trim().replaceFirst(
      RegExp(r'^Basic\\s+', caseSensitive: false),
      '',
    );
    try {
      final normalized = base64.normalize(encoded);
      final decoded = utf8.decode(
        base64.decode(normalized),
        allowMalformed: false,
      );
      final separator = decoded.indexOf(':');
      if (separator < 0) return false;
      return decoded.substring(0, separator).toLowerCase() ==
              email.toLowerCase() &&
          decoded.substring(separator + 1) == password;
    } on FormatException {
      return false;
    }
  }
}

final shanhaiAccountRepositoryProvider = Provider<ShanhaiAccountRepository>(
  (ref) => ShanhaiAccountRepository(
    api: ShanhaiPanelApi(),
    storage: FlutterSecureShanhaiAuthDataStorage(),
  ),
);

final shanhaiAccountProvider =
    NotifierProvider<ShanhaiAccountNotifier, ShanhaiAccountState>(
      ShanhaiAccountNotifier.new,
    );

class ShanhaiAccountState {
  const ShanhaiAccountState({
    this.loading = false,
    this.hasStoredAuth = false,
    this.account,
    this.error,
    this.subscriptionImportStatus,
  });

  final bool loading;
  final bool hasStoredAuth;
  final ShanhaiAccount? account;
  final String? error;
  final String? subscriptionImportStatus;
}

class ShanhaiAccountNotifier extends Notifier<ShanhaiAccountState> {
  late ShanhaiAccountRepository _repository;
  var _started = false;

  @override
  ShanhaiAccountState build() {
    _repository = ref.watch(shanhaiAccountRepositoryProvider);
    if (!_started) {
      _started = true;
      Future<void>.microtask(restore);
    }
    return const ShanhaiAccountState(loading: true);
  }

  Future<void> restore() async {
    try {
      final authData = await _repository.readAuthData();
      if (authData == null || authData.trim().isEmpty) {
        state = const ShanhaiAccountState();
        return;
      }
      await _load(authData);
    } catch (_) {
      state = const ShanhaiAccountState(error: '无法读取安全保存的登录状态，请重新登录。');
    }
  }

  Future<void> login(String email, String password) async {
    state = const ShanhaiAccountState(loading: true);
    try {
      final authData = await _repository.loginAndSave(email, password);
      state = const ShanhaiAccountState(loading: true, hasStoredAuth: true);
      await _load(authData, emailFallback: email);
    } on ShanhaiAccountException catch (error) {
      state = ShanhaiAccountState(error: error.message);
    } catch (_) {
      state = const ShanhaiAccountState(error: '登录失败，请稍后重试。');
    }
  }

  Future<void> refresh() async {
    final authData = await _repository.readAuthData();
    if (authData == null || authData.trim().isEmpty) {
      state = const ShanhaiAccountState(error: '没有已保存的登录状态，请重新登录。');
      return;
    }
    state = ShanhaiAccountState(
      loading: true,
      hasStoredAuth: true,
      account: state.account,
    );
    await _load(authData, emailFallback: state.account?.email ?? '');
  }

  Future<void> logout() async {
    await _repository.logout();
    state = const ShanhaiAccountState();
  }

  Future<void> _load(String authData, {String emailFallback = ''}) async {
    try {
      final account = await _repository.fetchAccount(
        authData,
        emailFallback: emailFallback,
      );
      state = ShanhaiAccountState(
        hasStoredAuth: true,
        account: account,
        subscriptionImportStatus: account.subscribeUrl == null
            ? '账户已读取；当前响应没有订阅链接。'
            : null,
      );
      if (account.subscribeUrl case final link?) {
        if (!_isSecureSubscriptionUrl(link)) {
          state = ShanhaiAccountState(
            hasStoredAuth: true,
            account: account,
            subscriptionImportStatus: '订阅链接不是有效的 HTTPS 地址，未导入。',
          );
          return;
        }
        try {
          await ref
              .read(profilesActionProvider.notifier)
              .importProfileFromLinkSilently(link, label: '山海订阅');
          state = ShanhaiAccountState(
            hasStoredAuth: true,
            account: account,
            subscriptionImportStatus: '订阅已同步。',
          );
        } catch (_) {
          state = ShanhaiAccountState(
            hasStoredAuth: true,
            account: account,
            subscriptionImportStatus: '订阅自动导入失败，请稍后刷新重试。',
          );
        }
      }
    } on ShanhaiAccountException catch (error) {
      if (error.authenticationExpired) {
        await _repository.logout();
        state = ShanhaiAccountState(error: error.message);
      } else {
        state = ShanhaiAccountState(hasStoredAuth: true, error: error.message);
      }
    } catch (_) {
      state = const ShanhaiAccountState(
        hasStoredAuth: true,
        error: '账号或订阅信息读取失败，请稍后重试。',
      );
    }
  }

  bool _isSecureSubscriptionUrl(String link) {
    final uri = Uri.tryParse(link);
    return uri != null &&
        uri.isAbsolute &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty;
  }
}
