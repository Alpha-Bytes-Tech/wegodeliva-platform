import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'support/fake_adapter.dart';

class FakePush implements PushService {
  FakePush({this.token = 'fcm-1'});

  String? token;
  final refreshes = StreamController<String>.broadcast();
  int deletes = 0;

  @override
  bool get enabled => true;

  @override
  Future<String?> deviceToken() async => token;

  @override
  Stream<String> get tokenRefreshes => refreshes.stream;

  @override
  Stream<Map<String, String>> get taps => const Stream.empty();

  @override
  Stream<PushMessage> get foreground => const Stream.empty();

  @override
  Future<void> deleteToken() async => deletes++;
}

void main() {
  final config = AppConfig.forFlavor(
    flavor: Flavor.staging,
    app: ClientApp.customer,
    appVersion: '1.0.0',
  );

  late FakeAdapter adapter;
  late InMemoryKeyValueStore store;
  late int status;

  PushRegistrar registrarWith(PushService push) {
    final client = ApiClient(
      config: config,
      tokenStorage: InMemoryTokenStorage('1|abc'),
      logger: AppLogger(enabled: false),
      dio: Dio()..httpClientAdapter = adapter,
    );
    return PushRegistrar(
      push,
      () => client,
      () => store,
      AppLogger(enabled: false),
    );
  }

  Map<String, Object?> bodyOf(RequestOptions r) =>
      Map<String, Object?>.from(r.data as Map);

  setUp(() {
    store = InMemoryKeyValueStore();
    status = 201;
    adapter = FakeAdapter(
      (r) => r.method == 'DELETE'
          ? FakeAdapter.json(204, <String, Object?>{})
          : status >= 400
          ? FakeAdapter.json(status, {
              'error': {
                'code': 'server_error',
                'message': 'x',
                'fields': <String, Object?>{},
              },
            })
          : FakeAdapter.json(status, {
              'data': {'uuid': 'dev-1'},
            }),
    );
  });

  test(
    'registering sends the token for this platform and remembers the device',
    () async {
      await registrarWith(FakePush()).register();

      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.method, 'POST');
      expect(adapter.requests.single.path, endsWith('/devices'));
      expect(bodyOf(adapter.requests.single), {
        'fcm_token': 'fcm-1',
        'platform': 'android',
      });
      expect(await store.read(PushRegistrar.deviceKey), 'dev-1');
    },
  );

  test('a rotated token is registered again', () async {
    final push = FakePush();
    await registrarWith(push).register();

    push.refreshes.add('fcm-rotated');
    await pumpEventQueue();

    expect(adapter.requests, hasLength(2));
    expect(bodyOf(adapter.requests.last)['fcm_token'], 'fcm-rotated');
  });

  test(
    'no token (permission refused or no Play services) sends nothing',
    () async {
      await registrarWith(FakePush(token: null)).register();

      expect(adapter.requests, isEmpty);
    },
  );

  test('a failed registration does not throw or store a device', () async {
    status = 500;
    await registrarWith(FakePush()).register();

    expect(await store.read(PushRegistrar.deviceKey), isNull);
  });

  test(
    'signing out removes the device on the server and deletes the token',
    () async {
      final push = FakePush();
      final registrar = registrarWith(push);
      await registrar.register();

      await registrar.unregister(sessionValid: true);

      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.path, endsWith('/devices/dev-1'));
      expect(await store.read(PushRegistrar.deviceKey), isNull);
      expect(push.deletes, 1);

      // Rotations after sign-out are ignored.
      push.refreshes.add('fcm-late');
      await pumpEventQueue();
      expect(adapter.requests, hasLength(2));
    },
  );

  test(
    'a rejected session only deletes the token (the server would refuse)',
    () async {
      final push = FakePush();
      final registrar = registrarWith(push);
      await registrar.register();

      await registrar.unregister(sessionValid: false);

      expect(adapter.requests.where((r) => r.method == 'DELETE'), isEmpty);
      expect(await store.read(PushRegistrar.deviceKey), isNull);
      expect(push.deletes, 1);
    },
  );

  test('with push off nothing is sent or stored', () async {
    final registrar = registrarWith(const NoopPushService());
    await registrar.register();
    await registrar.unregister(sessionValid: true);

    expect(adapter.requests, isEmpty);
  });

  test('sign-in and sign-out drive the registrar', () async {
    final push = FakePush();
    final container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(config),
        loggerProvider.overrideWithValue(AppLogger(enabled: false)),
        pushServiceProvider.overrideWithValue(push),
        keyValueStoreProvider.overrideWithValue(store),
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        pushRegistrarProvider.overrideWithValue(registrarWith(push)),
        authRepositoryProvider.overrideWithValue(
          AuthRepository(
            ApiClient(
              config: config,
              tokenStorage: InMemoryTokenStorage(),
              logger: AppLogger(enabled: false),
              dio: Dio()..httpClientAdapter = adapter,
            ),
            ClientApp.customer,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authControllerProvider.notifier);

    await auth.completeSignIn(
      AuthSession(
        token: '1|abc',
        expiresAt: DateTime.utc(2027),
        app: 'customer',
        user: const AuthUser(
          uuid: 'u-1',
          name: 'Ada Obi',
          email: 'ada@example.com',
          phone: '+2348031234567',
          status: 'active',
          emailVerified: true,
          roles: ['customer'],
        ),
      ),
    );
    await pumpEventQueue();
    expect(await store.read(PushRegistrar.deviceKey), 'dev-1');

    await auth.signOut();
    expect(
      adapter.requests.map((r) => '${r.method} ${r.uri.path}'),
      containsAllInOrder([
        endsWith('POST /api/v1/devices'),
        endsWith('DELETE /api/v1/devices/dev-1'),
        endsWith('POST /api/v1/auth/logout'),
      ]),
    );
    expect(push.deletes, 1);
  });
}
