import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/services/shanhai_account.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/shanhai.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as material;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this._respond);

  final ResponseBody Function(RequestOptions options) _respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return _respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object data, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

class _MemoryAuthDataStorage implements ShanhaiAuthDataStorage {
  String? value;
  final writes = <String>[];
  var deletes = 0;

  @override
  Future<void> delete() async {
    value = null;
    deletes++;
  }

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String authData) async {
    value = authData;
    writes.add(authData);
  }
}

class _FakeRepository extends ShanhaiAccountRepository {
  _FakeRepository(this.storage)
    : super(
        api: ShanhaiPanelApi(baseUrl: 'https://panel.example/api/v1/'),
        storage: storage,
      );

  final _MemoryAuthDataStorage storage;
  String loginEmail = '';
  String loginPassword = '';
  String? loginError;
  ShanhaiAccount? account;
  int fetchCount = 0;

  @override
  Future<String> loginAndSave(String email, String password) async {
    loginEmail = email;
    loginPassword = password;
    if (loginError != null) {
      throw ShanhaiAccountException(loginError!);
    }
    storage.value = 'Bearer fake-session-token';
    return storage.value!;
  }

  @override
  Future<String?> readAuthData() => storage.read();

  @override
  Future<ShanhaiAccount> fetchAccount(
    String authData, {
    String emailFallback = '',
  }) async {
    fetchCount++;
    if (account case final account?) return account;
    return ShanhaiAccount(
      email: emailFallback,
      planName: '标准版',
      expire: 1_900_000_000,
      upload: 128,
      download: 256,
      total: 1024,
      subscribeUrl: 'https://panel.example/subscription?token=secret',
    );
  }

  @override
  Future<void> logout() => storage.delete();
}

class _RecordingProfilesAction extends ProfilesAction {
  final Set<String> imported = {};
  final List<String> attempted = [];

  @override
  Future<void> importProfileFromLinkSilently(
    String link, {
    String? label,
  }) async {
    attempted.add(link);
    imported.add(link);
  }
}

class _RefreshRecordingProfilesAction extends ProfilesAction {
  final updated = <Profile>[];

  @override
  Future<void> updateProfile(Profile profile, {bool ifMissing = false}) async {
    updated.add(profile);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Shanhai panel API', () {
    test(
      'logs in, stores only returned auth_data, and uses it unchanged',
      () async {
        final adapter = _ScriptedAdapter((options) {
          if (options.path.endsWith('/passport/auth/login')) {
            return _json({
              'data': {
                'token': 'panel-token',
                'auth_data': 'Bearer server-token',
              },
            });
          }
          if (options.path.endsWith('/user/info')) {
            return _json({
              'data': {
                'email': 'member@example.com',
                'expired_at': 1_910_000_000,
                'transfer_enable': 4_294_967_296,
                'plan_id': {'name': '基础套餐'},
              },
            });
          }
          if (options.path.endsWith('/user/getSubscribe')) {
            return _json({
              'data': {
                'email': 'member@example.com',
                'plan': {'name': '标准套餐'},
                'expired_at': '1900000000',
                'u': '1073741824',
                'd': 536870912,
                'transfer_enable': '4294967296',
                'subscribe_url': 'https://panel.example/sub?token=sub-secret',
              },
            });
          }
          return _json({'message': 'unexpected endpoint'}, status: 404);
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final storage = _MemoryAuthDataStorage();
        final repository = ShanhaiAccountRepository(
          api: ShanhaiPanelApi(
            dio: dio,
            baseUrl: 'https://panel.example/api/v1/',
          ),
          storage: storage,
        );

        final authData = await repository.loginAndSave(
          'member@example.com',
          'not-persisted-password',
        );
        final account = await repository.fetchAccount(authData);

        expect(adapter.requests, hasLength(3));
        expect(adapter.requests.first.method, 'POST');
        expect(adapter.requests.first.uri.path, '/api/v1/passport/auth/login');
        expect(adapter.requests.first.data, {
          'email': 'member@example.com',
          'password': 'not-persisted-password',
        });
        expect(storage.writes, ['Bearer server-token']);
        expect(storage.value, 'Bearer server-token');
        expect(storage.value, isNot(contains('not-persisted-password')));
        for (final request in adapter.requests.skip(1)) {
          final authorization = request.headers.entries
              .where((entry) => entry.key.toLowerCase() == 'authorization')
              .map((entry) => entry.value)
              .single;
          expect(authorization, 'Bearer server-token');
        }
        expect(account.email, 'member@example.com');
        expect(account.planName, '标准套餐');
        expect(account.expire, 1_900_000_000);
        expect(account.upload, 1_073_741_824);
        expect(account.download, 536_870_912);
        expect(account.total, 4_294_967_296);
        expect(
          account.subscribeUrl,
          'https://panel.example/sub?token=sub-secret',
        );
      },
    );

    test(
      'does not persist auth_data that decodes to submitted credentials',
      () async {
        final encoded = base64.encode(utf8.encode('member@example.com:secret'));
        final adapter = _ScriptedAdapter(
          (_) => _json({
            'data': {'auth_data': encoded},
          }),
        );
        final storage = _MemoryAuthDataStorage();
        final repository = ShanhaiAccountRepository(
          api: ShanhaiPanelApi(
            dio: Dio()..httpClientAdapter = adapter,
            baseUrl: 'https://panel.example/api/v1/',
          ),
          storage: storage,
        );

        await expectLater(
          repository.loginAndSave('member@example.com', 'secret'),
          throwsA(isA<ShanhaiAccountException>()),
        );
        expect(storage.writes, isEmpty);
        expect(storage.value, isNull);
      },
    );

    test('maps authorization expiry to a user-safe session error', () async {
      final adapter = _ScriptedAdapter(
        (_) => _json({'message': 'unauthorized'}, status: 401),
      );
      final api = ShanhaiPanelApi(
        dio: Dio()..httpClientAdapter = adapter,
        baseUrl: 'https://panel.example/api/v1/',
      );

      await expectLater(
        api.fetchAccount('Bearer expired-token'),
        throwsA(
          isA<ShanhaiAccountException>().having(
            (error) => error.authenticationExpired,
            'authenticationExpired',
            isTrue,
          ),
        ),
      );
    });
  });

  test(
    'account restore and refresh use stored token and import only once',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storage = _MemoryAuthDataStorage()
        ..value = 'Bearer persisted-token';
      final repository = _FakeRepository(storage);
      final profilesAction = _RecordingProfilesAction();
      final container = ProviderContainer(
        overrides: [
          shanhaiAccountRepositoryProvider.overrideWithValue(repository),
          profilesActionProvider.overrideWith(() => profilesAction),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      const subscriptionUrl = 'https://panel.example/subscription?token=secret';

      container.read(shanhaiAccountProvider);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(shanhaiAccountProvider).account?.planName, '标准版');
      expect(profilesAction.attempted, [subscriptionUrl]);
      expect(profilesAction.imported, {subscriptionUrl});

      await container.read(shanhaiAccountProvider.notifier).refresh();
      expect(profilesAction.attempted, [subscriptionUrl, subscriptionUrl]);
      expect(profilesAction.imported, {subscriptionUrl});

      await container.read(shanhaiAccountProvider.notifier).logout();
      expect(storage.value, isNull);
      expect(container.read(shanhaiAccountProvider).account, isNull);
    },
  );

  test(
    'silent import refreshes an existing subscription without adding a duplicate',
    () async {
      SharedPreferences.setMockInitialValues({});
      const existing = Profile(
        id: 71,
        type: ProfileType.url,
        label: '山海订阅',
        url: 'https://panel.example/subscription?token=secret',
        autoUpdateDuration: Duration.zero,
      );
      final profilesAction = _RefreshRecordingProfilesAction();
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([existing])),
          profilesActionProvider.overrideWith(() => profilesAction),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;

      await container
          .read(profilesActionProvider.notifier)
          .importProfileFromLinkSilently(existing.url);

      expect(profilesAction.updated, [existing]);
      expect(container.read(profilesProvider), [existing]);
    },
  );

  testWidgets('website login UI shows real account details and import status', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final storage = _MemoryAuthDataStorage();
    final repository = _FakeRepository(storage);
    final profilesAction = _RecordingProfilesAction();
    await tester.pumpWidget(
      TestApp(
        wrapInProviderScope: true,
        overrides: [
          shanhaiAccountRepositoryProvider.overrideWithValue(repository),
          profilesActionProvider.overrideWith(() => profilesAction),
        ],
        child: const ShanhaiView(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('网站账号登录'), findsOneWidget);
    await tester.enterText(
      find.byType(material.TextField).first,
      'member@example.com',
    );
    await tester.enterText(
      find.byType(material.TextField).last,
      'temporary-password',
    );
    await tester.tap(find.widgetWithText(material.FilledButton, '登录并导入订阅'));
    await tester.pumpAndSettle();

    expect(repository.loginEmail, 'member@example.com');
    expect(repository.loginPassword, 'temporary-password');
    expect(storage.value, 'Bearer fake-session-token');
    expect(find.text('标准版'), findsOneWidget);
    expect(find.text('订阅已同步。'), findsOneWidget);
    expect(find.text('月付'), findsNothing);
  });
}
