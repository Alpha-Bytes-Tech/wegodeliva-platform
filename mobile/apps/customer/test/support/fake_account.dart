import 'dart:typed_data';

import 'package:customer_app/account/account_repository.dart';
import 'package:customer_app/catalogue/models.dart';
import 'package:wegodeliva_core/wegodeliva_core.dart';

import 'fake_checkout.dart' show money;

Map<String, Object?> userJson({
  String name = 'Ada Obi',
  String email = 'ada@example.com',
  String phone = '+2348031234567',
  bool hasPassword = true,
  bool phoneConfirmationRequired = false,
  String? pendingEmail,
  String? avatarUrl,
}) => {
  'uuid': 'u-1',
  'name': name,
  'email': email,
  'pending_email': pendingEmail,
  'phone': phone,
  'status': 'active',
  'has_password': hasPassword,
  'phone_confirmation_required': phoneConfirmationRequired,
  'avatar_url': avatarUrl,
  'referral_code': 'ADA123',
  'kyc_tier': 1,
};

ApiException apiError(
  String code,
  String message, {
  int status = 422,
  Map<String, List<String>> fields = const {},
  Map<String, Object?> meta = const {},
}) => ApiException(
  ApiError(code: code, message: message, fields: fields, meta: meta),
  statusCode: status,
);

class FakeAccountRepository implements AccountRepository {
  Map<String, Object?> user = userJson();
  Map<String, Object?> walletJson = {
    'balance': money(750000),
    'kyc_tier': 1,
    'limits': {
      'min_topup': money(10000),
      'daily_topup': money(5000000),
      'max_balance': money(30000000),
      'topup_available': money(4000000),
    },
  };
  final history = <Map<String, Object?>>[
    {
      'id': 't-2',
      'direction': 'debit',
      'amount': money(250000),
      'label': 'Order payment',
      'note': 'WGD-ABC123',
      'created_at': '2026-12-27T09:00:00Z',
    },
    {
      'id': 't-1',
      'direction': 'credit',
      'amount': money(1000000),
      'label': 'Top-up',
      'created_at': '2026-12-26T09:00:00Z',
    },
  ];
  final historyCalls = <String?>[];
  final topUps = <({int kobo, String gateway, String key})>[];
  final verifications = <String>[];

  /// What verifying a top-up says, in turn; the last one repeats.
  List<String> topUpStatuses = ['succeeded'];
  final profileUpdates = <Map<String, Object?>>[];
  final passwords = <({String? current, String password})>[];
  final emailRequests = <String>[];
  final phoneConfirmations = <String>[];
  int deleteCodeRequests = 0;
  final deletions = <({String code, String? reason})>[];
  ApiException? deleteBlocked;
  ApiException? updateError;
  final openTickets = <SupportTicket>[];
  final markedRead = <List<String>?>[];
  final inboxItems = <Map<String, Object?>>[
    {
      'id': '11111111-1111-1111-1111-111111111111',
      'title': 'Your order is on the way',
      'body': 'Tunde is bringing WGD-ABC123.',
      'data': {'order': 'WGD-ABC123'},
      'read': false,
      'created_at': '2026-12-27T09:00:00Z',
    },
    {
      'id': '22222222-2222-2222-2222-222222222222',
      'title': 'Welcome to WeGoDeliva',
      'body': 'Thanks for joining.',
      'data': <String, Object?>{},
      'read': true,
      'created_at': '2026-12-20T09:00:00Z',
    },
  ];
  final slots = <({String kind, String contentType})>[];

  @override
  Future<Account> me() async => Account.fromJson(user);

  @override
  Future<Map<String, Object?>> updateProfile({
    String? name,
    String? phone,
    String? avatarPath,
    bool removeAvatar = false,
    String? currentPassword,
  }) async {
    profileUpdates.add({
      'name': name,
      'phone': phone,
      'avatar_path': avatarPath,
      'remove_avatar': removeAvatar,
      'current_password': currentPassword,
    });
    if (updateError != null) throw updateError!;
    user = {
      ...user,
      'name': ?name,
      'phone': ?phone,
      if (avatarPath != null) 'avatar_url': 'https://cdn.example/$avatarPath',
      if (removeAvatar) 'avatar_url': null,
    };
    return user;
  }

  @override
  Future<Map<String, Object?>> confirmPhone(String phone) async {
    phoneConfirmations.add(phone);
    user = {...user, 'phone': phone, 'phone_confirmation_required': false};
    return user;
  }

  @override
  Future<void> setPassword({
    String? currentPassword,
    required String password,
  }) async {
    if (currentPassword == 'wrong') {
      throw apiError(
        'password_incorrect',
        'That password is not correct.',
        fields: {
          'current_password': ['That password is not correct.'],
        },
      );
    }
    passwords.add((current: currentPassword, password: password));
    user = {...user, 'has_password': true};
  }

  @override
  Future<void> requestEmailChange(String email) async {
    emailRequests.add(email);
    user = {...user, 'pending_email': email};
  }

  @override
  Future<Map<String, Object?>> confirmEmailChange(String code) async {
    user = {...user, 'email': user['pending_email'], 'pending_email': null};
    return user;
  }

  @override
  Future<void> requestDeletion() async {
    if (deleteBlocked != null) throw deleteBlocked!;
    deleteCodeRequests++;
  }

  @override
  Future<void> deleteAccount({required String code, String? reason}) async =>
      deletions.add((code: code, reason: reason));

  @override
  Future<Wallet> wallet() async => Wallet.fromJson(walletJson);

  @override
  Future<Page<WalletEntry>> walletHistory({
    String? direction,
    String? cursor,
  }) async {
    historyCalls.add(direction);
    return Page([
      for (final h in history)
        if (direction == null || h['direction'] == direction)
          WalletEntry.fromJson(h),
    ]);
  }

  @override
  Future<TopUpPayment> topUp({
    required int amountKobo,
    required String gateway,
    required String idempotencyKey,
  }) async {
    topUps.add((kobo: amountKobo, gateway: gateway, key: idempotencyKey));
    return const TopUpPayment(
      reference: 'TOP-REF-1',
      status: 'initiated',
      checkoutUrl: 'https://checkout.example/pay/1',
    );
  }

  @override
  Future<TopUpPayment> verifyTopUp(String reference) async {
    verifications.add(reference);
    final status = topUpStatuses.length > 1
        ? topUpStatuses.removeAt(0)
        : topUpStatuses.first;
    return TopUpPayment(reference: reference, status: status);
  }

  @override
  Future<Referrals> referrals() async => Referrals.fromJson({
    'code': 'ADA123',
    'share_url': 'https://wegodeliva.com/r/ADA123',
    'reward_percent': 10,
    'max_reward': money(100000),
    'earned': money(50000),
    'referrals': [
      {
        'name': 'Bola',
        'status': 'rewarded',
        'reward': money(50000),
        'joined_at': '2026-12-01T09:00:00Z',
      },
      {
        'name': 'Chidi',
        'status': 'pending',
        'reward': money(0),
        'joined_at': '2026-12-20T09:00:00Z',
      },
    ],
  });

  @override
  Future<({List<InboxItem> items, String? next, int unread})> inbox({
    String? cursor,
  }) async => (
    items: inboxItems.map(InboxItem.fromJson).toList(),
    next: null,
    unread: inboxItems.where((i) => i['read'] != true).length,
  );

  @override
  Future<void> markRead([List<String>? ids]) async {
    markedRead.add(ids);
    for (final (i, item) in inboxItems.indexed) {
      if (ids == null || ids.contains(item['id'])) {
        inboxItems[i] = {...item, 'read': true};
      }
    }
  }

  @override
  Future<Page<SupportTicket>> tickets({String? cursor}) async =>
      Page(openTickets.reversed.toList());

  @override
  Future<SupportTicket> ticket(String id) async =>
      openTickets.firstWhere((t) => t.id == id);

  @override
  Future<SupportTicket> openTicket({
    required String category,
    required String message,
    String? orderCode,
    List<String> photoPaths = const [],
  }) async {
    final t = SupportTicket(
      id: 'ticket-${openTickets.length + 1}',
      category: category,
      message: message,
      status: 'open',
      orderCode: orderCode,
      photos: photoPaths,
      createdAt: DateTime(2026, 12, 27),
    );
    openTickets.add(t);
    return t;
  }

  @override
  Future<({String path, String url})> uploadSlot(
    String kind,
    String contentType,
  ) async {
    slots.add((kind: kind, contentType: contentType));
    return (path: '$kind/${slots.length}.jpg', url: 'https://up.example/x');
  }
}

/// A one-pixel "photo" for the picker stand-in.
final PickedPhoto testPhoto = (
  bytes: Uint8List.fromList([1, 2, 3]),
  contentType: 'image/jpeg',
  name: 'photo.jpg',
);
