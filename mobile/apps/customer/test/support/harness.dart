import 'package:customer_app/account/account_repository.dart';
import 'package:customer_app/account/referrals_screen.dart';
import 'package:customer_app/addresses/address_repository.dart';
import 'package:customer_app/bookings/booking_repository.dart';
import 'package:customer_app/addresses/pin_map.dart';
import 'package:customer_app/app.dart';
import 'package:customer_app/cart/cart_screen.dart';
import 'package:customer_app/checkout/checkout_repository.dart';
import 'package:customer_app/checkout/payment_screen.dart';
import 'package:customer_app/catalogue/catalogue_providers.dart';
import 'package:customer_app/catalogue/catalogue_repository.dart';
import 'package:customer_app/chat/chat_repository.dart';
import 'package:customer_app/discover/product_screen.dart';
import 'package:customer_app/location/delivery_location.dart';
import 'package:customer_app/parcels/parcel_repository.dart';
import 'package:customer_app/orders/order_controller.dart';
import 'package:customer_app/orders/orders_repository.dart';
import 'package:customer_app/orders/tracking_map.dart';
import 'package:customer_app/update/update_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'fake_catalogue.dart';
import 'fake_chat.dart';
import 'fake_account.dart';
import 'fake_checkout.dart';
import 'fake_orders.dart';
import 'fake_parcels.dart';

class FakeAuthRepository implements AuthRepository {
  int logouts = 0;

  @override
  ClientApp get app => ClientApp.customer;

  @override
  Future<AuthUser> me() async => const AuthUser(
    uuid: 'u-1',
    name: 'Ada Obi',
    email: 'ada@example.com',
    phone: '+2348031234567',
    status: 'active',
  );

  @override
  Future<void> logout() async => logouts++;

  @override
  Future<OtpTiming> sendOtp(String email) async =>
      const OtpTiming(expiresIn: 600, resendIn: 60);

  @override
  Future<SignUpResult> register({
    required String name,
    required String email,
    required String phone,
    String? referralCode,
  }) async => const SignUpResult(
    timing: OtpTiming(expiresIn: 600, resendIn: 60),
    referralApplied: false,
  );

  @override
  Future<AuthSession> verifyOtp(
    String email,
    String code, {
    String? deviceName,
  }) => throw UnimplementedError();
}

class FakeLocationService implements LocationService {
  FakeLocationService(this.position);

  ({double lat, double lng})? position;

  @override
  Future<({double lat, double lng})?> current() async => position;
}

const home = SavedAddress(
  id: 'a-1',
  label: 'Home',
  line1: '1 Test Street',
  landmark: 'By the mosque',
  city: 'Lagos',
  lat: 6.5,
  lng: 3.38,
  isDefault: true,
);
const office = SavedAddress(
  id: 'a-2',
  label: 'Office',
  line1: '2 Work Road',
  city: 'Lagos',
  lat: 6.45,
  lng: 3.4,
);

AppSettings settings({String minVersion = '1.0.0', String latest = '1.0.0'}) =>
    AppSettings.fromJson({
      'app': {
        'min_version': minVersion,
        'latest_version': latest,
        'store_urls': {'android': 'https://play.example/wgd'},
      },
      'features': {
        'referrals': true,
        'wallet_topups': true,
        'parcels': true,
        'multi_stop_parcels': true,
        'service_bookings': true,
        'prescriptions': true,
      },
      'limits': {'parcel_max_stops': 3},
      'booking_cancellation': {'free_until_hours': 12, 'late_fee_percent': 50},
      'payment_methods': {
        'paystack': true,
        'flutterwave': true,
        'wallet': true,
        'pay_on_delivery': true,
      },
      'support': {
        'whatsapp': '+234 801 234 5678',
        'email': 'help@wegodeliva.com',
      },
      'support_categories': [
        'order',
        'payment',
        'delivery',
        'account',
        'wallet',
        'other',
      ],
      'pages': [
        {'slug': 'faq', 'title': 'FAQ'},
        {'slug': 'terms', 'title': 'Terms of use'},
      ],
    });

class Harness {
  Harness({
    String? token,
    AppSettings? appSettings,
    LocationService? location,
    FakeCatalogue? catalogue,
    List<SavedAddress> addresses = const [office, home],
    PushService? push,
  }) : catalogue = catalogue ?? FakeCatalogue(),
       addresses = FakeAddressRepository(addresses),
       checkout = FakeCheckoutRepository(),
       orders = FakeOrdersRepository(),
       account = FakeAccountRepository(),
       parcels = FakeParcelRepository(),
       chats = FakeChatRepository(),
       bookings = FakeBookingRepository(),
       live = FakeLiveSource(),
       storage = InMemoryTokenStorage(token),
       store = InMemoryKeyValueStore(),
       repository = FakeAuthRepository(),
       opened = [] {
    container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(
          AppConfig.forFlavor(
            flavor: Flavor.dev,
            app: ClientApp.customer,
            appVersion: '1.0.0',
          ),
        ),
        tokenStorageProvider.overrideWithValue(storage),
        authRepositoryProvider.overrideWithValue(repository),
        loggerProvider.overrideWithValue(AppLogger(enabled: false)),
        keyValueStoreProvider.overrideWithValue(store),
        pushServiceProvider.overrideWithValue(push ?? const NoopPushService()),
        appSettingsProvider.overrideWith(
          (ref) async => appSettings ?? settings(),
        ),
        addressRepositoryProvider.overrideWithValue(this.addresses),
        checkoutRepositoryProvider.overrideWithValue(checkout),
        pinMapBuilderProvider.overrideWithValue(fakePinMap),
        paymentBrowserProvider.overrideWithValue((url) async {
          browsed.add(url);
          return true;
        }),
        closePaymentBrowserProvider.overrideWithValue(() async {}),
        locationServiceProvider.overrideWithValue(
          location ?? FakeLocationService((lat: 6.6, lng: 3.35)),
        ),
        catalogueRepositoryProvider.overrideWithValue(this.catalogue),
        ordersRepositoryProvider.overrideWithValue(orders),
        accountRepositoryProvider.overrideWithValue(account),
        parcelRepositoryProvider.overrideWithValue(parcels),
        chatRepositoryProvider.overrideWithValue(chats),
        bookingRepositoryProvider.overrideWithValue(bookings),
        photoPickerProvider.overrideWithValue(({bool camera = false}) async {
          return pickedPhotos.isEmpty ? null : pickedPhotos.removeAt(0);
        }),
        photoUploaderProvider.overrideWithValue((kind, photo) async {
          final slot = await account.uploadSlot(kind, photo.contentType);
          uploaded.add(slot.path);
          return slot.path;
        }),
        shareTextProvider.overrideWithValue((text) async => shared.add(text)),
        orderLiveSourceProvider.overrideWithValue(live),
        orderPollIntervalProvider.overrideWithValue(
          const Duration(seconds: 30),
        ),
        trackingMapBuilderProvider.overrideWithValue(fakeTrackingMap),
        bannersProvider.overrideWith((ref, type) async => const []),
        addToCartProvider.overrideWithValue((context, ref, selection) {
          addedToCart.add(selection.totalKobo);
          return addToCart(context, ref, selection);
        }),
        linkOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
    );
  }

  final FakeCatalogue catalogue;
  final FakeAddressRepository addresses;
  final FakeCheckoutRepository checkout;
  final FakeOrdersRepository orders;
  final FakeAccountRepository account;
  final FakeParcelRepository parcels;
  final FakeChatRepository chats;
  final FakeBookingRepository bookings;
  final List<PickedPhoto> pickedPhotos = [];
  final List<String> uploaded = [];
  final List<String> shared = [];
  final FakeLiveSource live;
  final List<Uri> browsed = [];
  final List<int> addedToCart = [];
  final InMemoryTokenStorage storage;
  final InMemoryKeyValueStore store;
  final FakeAuthRepository repository;
  final List<Uri> opened;
  late final ProviderContainer container;

  Widget get app => UncontrolledProviderScope(
    container: container,
    child: const CustomerApp(),
  );
}
