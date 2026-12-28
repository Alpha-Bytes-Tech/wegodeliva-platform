import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wegodeliva_auth/wegodeliva_auth.dart';

import 'account/account_repository.dart';
import 'account/inbox_screen.dart';
import 'account/profile_screens.dart';
import 'account/referrals_screen.dart';
import 'account/support_screens.dart';
import 'addresses/address_form_screen.dart';
import 'bookings/book_service_screen.dart';
import 'chat/chat_screen.dart';
import 'addresses/addresses_screen.dart';
import 'cart/cart_screen.dart';
import 'checkout/checkout_screen.dart';
import 'checkout/payment_screen.dart';
import 'discover/favourites_screen.dart';
import 'location/delivery_location.dart';
import 'orders/order_screen.dart';
import 'orders/orders_screen.dart';
import 'orders/rate_order_screen.dart';
import 'discover/product_screen.dart';
import 'discover/search_screen.dart';
import 'discover/store_screen.dart';
import 'discover/vendor_type_screen.dart';
import 'home/home_screen.dart';
import 'profile/page_screen.dart';
import 'profile/profile_screen.dart';
import 'parcels/new_parcel_screen.dart';
import 'prescriptions/prescription_screen.dart';
import 'shell/app_shell.dart';
import 'wallet/topup_screen.dart';
import 'wallet/wallet_screen.dart';

/// Customer app routes (Phase 3 plan, 3.2). Tabs live in a shell with one stack each. Links
/// on wegodeliva.com open the same paths (Android App Links, iOS Universal Links):
/// `/r/{code}` referral, `/v/{slug}` store, `/p/{id}` product, `/o/{code}` order.
abstract final class CustomerRoutes {
  static const search = '/search';
  static const orders = '/orders';
  static const wallet = '/wallet';
  static const profile = '/profile';
  static String page(String slug) => '/pages/$slug';
}

final routerProvider = Provider<GoRouter>(
  (ref) => createAuthRouter(
    ref,
    allowSignUp: true,
    publicPrefixes: const ['/pages/', '/r/'],
    onOpenTerms: (context) => context.push(CustomerRoutes.page('terms')),
    homeRoute: StatefulShellRoute.indexedStack(
      builder: (context, state, shell) => AppShell(shell: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: AuthRoutes.home,
              builder: (_, _) => const HomeScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: CustomerRoutes.search,
              builder: (_, _) => const SearchScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: CustomerRoutes.orders,
              builder: (_, _) => const OrdersScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: CustomerRoutes.wallet,
              builder: (_, _) => const WalletScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: CustomerRoutes.profile,
              builder: (_, _) => const ProfileScreen(),
            ),
          ],
        ),
      ],
    ),
    extraRoutes: [
      // Pages are public so sign-up can show the terms.
      GoRoute(
        path: '/pages/:slug',
        builder: (_, state) =>
            ContentPageScreen(slug: state.pathParameters['slug']!),
      ),
      // A referral link keeps the code for sign-up, then shows sign-in (or home if signed in).
      GoRoute(
        path: '/r/:code',
        redirect: (_, state) {
          ref
              .read(pendingReferralProvider.notifier)
              .set(state.pathParameters['code']);
          return AuthRoutes.home;
        },
      ),
      GoRoute(
        path: '/v/:slug',
        builder: (_, state) => StoreScreen(slug: state.pathParameters['slug']!),
      ),
      GoRoute(
        path: '/p/:id',
        builder: (_, state) => ProductScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/type/:slug',
        builder: (_, state) => VendorTypeScreen(
          slug: state.pathParameters['slug']!,
          title: state.extra as String?,
        ),
      ),
      GoRoute(path: '/favourites', builder: (_, _) => const FavouritesScreen()),
      GoRoute(path: CheckoutRoutes.cart, builder: (_, _) => const CartScreen()),
      GoRoute(
        path: CheckoutRoutes.checkout,
        builder: (_, _) => const CheckoutScreen(),
      ),
      GoRoute(
        path: '/pay/:code',
        builder: (_, state) => PaymentScreen(
          code: state.pathParameters['code']!,
          returned: state.uri.queryParameters['returned'] == '1',
        ),
      ),
      // The gateway sends the customer to wegodeliva.com/payment/return; as an App Link it
      // reopens the app on the order being paid, which then checks with the server.
      GoRoute(
        path: '/payment/return',
        redirect: (_, _) {
          ref.read(closePaymentBrowserProvider)().ignore();
          final topUp = ref.read(pendingTopUpProvider);
          if (topUp != null) return '/topup/$topUp?returned=1';
          final code = ref.read(pendingPaymentProvider);
          return code == null ? AuthRoutes.home : '/pay/$code?returned=1';
        },
      ),
      GoRoute(
        path: '/order-placed/:code',
        builder: (_, state) =>
            OrderPlacedScreen(code: state.pathParameters['code']!),
      ),
      GoRoute(
        path: AddressRoutes.list,
        builder: (_, _) => const AddressesScreen(),
      ),
      GoRoute(
        path: AddressRoutes.create,
        builder: (_, _) => const AddressFormScreen(),
      ),
      GoRoute(
        path: AddressRoutes.edit,
        builder: (_, state) =>
            AddressFormScreen(existing: state.extra as SavedAddress?),
      ),
      GoRoute(
        path: PrescriptionRoutes.path,
        builder: (_, state) => PrescriptionScreen(
          vendorSlug: state.pathParameters['slug']!,
          productId: state.uri.queryParameters['product'],
          productName: state.uri.queryParameters['name'],
        ),
      ),
      GoRoute(path: ChatRoutes.list, builder: (_, _) => const ChatsScreen()),
      GoRoute(
        path: '/chats/:id',
        builder: (_, state) => ChatScreen(id: state.pathParameters['id']!),
      ),
      GoRoute(
        path: ParcelRoutes.create,
        builder: (_, _) => const NewParcelScreen(),
      ),
      GoRoute(
        path: '/book/:id',
        builder: (_, state) => BookServiceScreen(
          serviceId: state.pathParameters['id']!,
          optionIds: state.extra is List<String>
              ? state.extra! as List<String>
              : const [],
        ),
      ),
      GoRoute(path: WalletRoutes.topUp, builder: (_, _) => const TopUpScreen()),
      GoRoute(
        path: '/topup/:reference',
        builder: (_, state) => TopUpStatusScreen(
          reference: state.pathParameters['reference']!,
          payment: state.extra is TopUpPayment
              ? state.extra! as TopUpPayment
              : null,
          returned: state.uri.queryParameters['returned'] == '1',
        ),
      ),
      GoRoute(
        path: AccountRoutes.edit,
        builder: (_, _) => const EditProfileScreen(),
      ),
      GoRoute(
        path: AccountRoutes.password,
        builder: (_, _) => const PasswordScreen(),
      ),
      GoRoute(
        path: AccountRoutes.delete,
        builder: (_, _) => const DeleteAccountScreen(),
      ),
      GoRoute(
        path: AccountRoutes.referrals,
        builder: (_, _) => const ReferralsScreen(),
      ),
      GoRoute(
        path: AccountRoutes.inbox,
        builder: (_, _) => const InboxScreen(),
      ),
      GoRoute(
        path: SupportRoutes.home,
        builder: (_, _) => const SupportScreen(),
        routes: [
          GoRoute(
            path: 'report',
            builder: (_, state) => ReportProblemScreen(
              orderCode: state.uri.queryParameters['order'],
              category: state.uri.queryParameters['category'],
            ),
          ),
          GoRoute(
            path: 'tickets',
            builder: (_, _) => const TicketsScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (_, state) =>
                    TicketScreen(id: state.pathParameters['id']!),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/o/:code',
        builder: (_, state) => OrderScreen(code: state.pathParameters['code']!),
        routes: [
          GoRoute(
            path: 'rate',
            builder: (_, state) =>
                RateOrderScreen(code: state.pathParameters['code']!),
          ),
        ],
      ),
    ],
  ),
);
