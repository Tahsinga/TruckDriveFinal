// Every screen, on small phones with large text and long names: nothing may
// spill out of its box ("RenderFlex overflowed"). Add new screens here.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:truckrequest/core/api_client.dart';
import 'package:truckrequest/core/theme.dart';
import 'package:truckrequest/core/verification_api.dart';
import 'package:truckrequest/models/models.dart';
import 'package:truckrequest/providers/auth_provider.dart';
import 'package:truckrequest/providers/call_signal_provider.dart';
import 'package:truckrequest/providers/market_provider.dart';
import 'package:truckrequest/providers/messaging_provider.dart';
import 'package:truckrequest/providers/notification_provider.dart';
import 'package:truckrequest/screens/auth/forgot_password_screen.dart';
import 'package:truckrequest/screens/auth/login_screen.dart';
import 'package:truckrequest/screens/auth/register_screen.dart';
import 'package:truckrequest/screens/auth/verify_email_screen.dart';
import 'package:truckrequest/screens/auth/welcome_screen.dart';
import 'package:truckrequest/screens/calling_screen.dart';
import 'package:truckrequest/screens/driver/add_vehicle_screen.dart';
import 'package:truckrequest/screens/driver/browse_loads_screen.dart';
import 'package:truckrequest/screens/driver/job_confirm_screen.dart';
import 'package:truckrequest/screens/driver/vehicles_screen.dart';
import 'package:truckrequest/screens/home_screen.dart';
import 'package:truckrequest/screens/incoming_call_screen.dart';
import 'package:truckrequest/screens/map_screen.dart';
import 'package:truckrequest/screens/messaging_screen.dart';
import 'package:truckrequest/screens/my_ratings_screen.dart';
import 'package:truckrequest/screens/notifications_screen.dart';
import 'package:truckrequest/screens/profile_screen.dart';
import 'package:truckrequest/screens/settings_screen.dart';
import 'package:truckrequest/screens/shipper/load_bids_screen.dart';
import 'package:truckrequest/screens/shipper/load_detail_screen.dart';
import 'package:truckrequest/screens/shipper/my_loads_screen.dart';
import 'package:truckrequest/screens/shipper/post_load_screen.dart';
import 'package:truckrequest/screens/splash_screen.dart';
import 'package:truckrequest/screens/trips/complete_trip_screen.dart';
import 'package:truckrequest/screens/trips/pod_screen.dart';
import 'package:truckrequest/screens/trips/trip_track_screen.dart';
import 'package:truckrequest/screens/trips/trips_screen.dart';
import 'package:truckrequest/screens/verify/face_scan_screen.dart';
import 'package:truckrequest/screens/verify/verify_details_screen.dart';
import 'package:truckrequest/screens/verify/verify_hub_screen.dart';
import 'package:truckrequest/screens/verify/verify_photos_screen.dart';
import 'package:truckrequest/screens/verify/verify_widgets.dart';
import 'package:truckrequest/screens/live_voice_call_screen.dart';
import 'package:truckrequest/widgets/offer_sheet.dart';

/// Opens a sheet or dialog as soon as it's on screen.
class Opens extends StatefulWidget {
  const Opens(this.open, {super.key});
  final void Function(BuildContext) open;

  @override
  State<Opens> createState() => _OpensState();
}

class _OpensState extends State<Opens> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.open(context));
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}

const long = 'Bartholomew-Christopher Mukandavire-Nyamukapa Enterprises';

Map<String, dynamic> user(int id, String role) => {
      'id': id, 'username': 'bartholomew_mukandavire_$id', 'first_name': 'Bartholomew-Christopher',
      'last_name': 'Mukandavire-Nyamukapa', 'email': 'bartholomew.mukandavire.nyamukapa@example.com',
      'role': role, 'company_name': long, 'rating_avg': '4.75', 'rating_count': 12345,
      'is_verified': true, 'is_email_verified': true, 'phone': '+263771234567',
    };
final vehicle = {
  'id': 1, 'plate_number': 'ABCD-12345-ZW', 'make': 'Mercedes-Benz', 'model': 'Actros 2645 LS',
  'truck_type': 'refrigerated', 'capacity_tonnes': '34.75', 'owner': 2,
};
Map<String, dynamic> load(int id, String status) => {
      'id': id, 'title': '$long maize and fertiliser bags', 'cargo_type': 'Agricultural produce and fertiliser',
      'weight_kg': '34750.00', 'required_truck_type': 'refrigerated',
      'origin': 'Victoria Falls, GMB depot beside the old railway station, gate 3',
      'destination': 'Chimanimani, Mukandavire hardware wholesale, 1234 Robert Street',
      'origin_lat': '-17.9', 'origin_lng': '25.8', 'dest_lat': '-19.8', 'dest_lng': '32.8',
      'pickup_date': '2026-12-25T08:30:00Z', 'budget': '1234567.89', 'description': '$long. ' * 6,
      'status': status, 'bid_count': 128, 'is_searching': true, 'estimated_distance_km': 1234.5,
      'estimated_duration_hours': 27.5, 'shipper_detail': user(1, 'shipper'), 'is_multi_stop': true,
      'stops': [
        for (final t in ['pickup', 'dropoff'])
          {'id': 1, 'stop_type': t, 'label': '$long, 1234 Robert Street', 'contact_name': long,
            'contact_phone': '+263771234567', 'notes': long, 'status': 'pending'},
      ],
    };
Map<String, dynamic> bid(int id, String status) => {
      'id': id, 'load': 1, 'price': '1234567.89', 'eta_hours': 120, 'note': '$long ' * 3, 'status': status,
      'driver_detail': user(2, 'driver'), 'vehicle_detail': vehicle,
      'driver_location': {'lat': '-17.8', 'lng': '31.0', 'distance_to_pickup_km': '1234.5'},
    };
Map<String, dynamic> trip(int id, String status) => {
      'id': id, 'status': status, 'current_lat': '-17.8', 'current_lng': '31.0',
      'load_detail': load(id, 'booked'), 'bid_detail': bid(id, 'accepted'), 'tracking_code': 'ABCD1234EFGH5678',
      'delivered_at': status == 'delivered' ? '2026-12-01T08:00:00Z' : null,
      'pod': {'id': 1, 'received_by': long, 'notes': '$long ' * 4, 'created_at': '2026-12-01T08:00:00Z'},
    };
Map<String, dynamic> photosOf(List<String> kinds) => {
      for (final (i, k) in kinds.indexed) k: {'id': i, 'url': '/api/verification/files/identity/$i/', 'uploaded_at': 'x'},
    };
const faces = ['face_front', 'face_left', 'face_right', 'face_up', 'face_down'];
const truckKinds = ['front', 'back', 'left', 'right', 'cab', 'plate', 'registration', 'tyres', 'insurance'];
Map<String, dynamic> verification(String status, {bool photos = true}) => {
      'status': status, 'rejection_reason': '$long ' * 4, 'needs_vehicle': true, 'can_submit': true,
      'details': {'first_name': 'Bartholomew', 'next_of_kin_name': long},
      'missing': ['National ID: front', 'Driver\'s licence: back', 'ABCD-12345-ZW: Registration book'],
      'photo_kinds': [
        for (final k in faces) {'kind': k, 'label': 'Face: $k', 'required': true},
        for (final k in ['National ID: front', 'National ID: back', 'Driver\'s licence: front', 'Company registration'])
          {'kind': k, 'label': k, 'required': k != 'Company registration'},
      ],
      'photos': photos ? photosOf([...faces, 'National ID: front']) : {},
      'vehicle_photo_kinds': [for (final k in truckKinds) {'kind': k, 'label': 'Registration book $k', 'required': true}],
      'vehicles': [
        {'id': 1, 'plate_number': 'ABCD-12345-ZW', 'truck_type': 'refrigerated', 'make_model': 'Mercedes-Benz Actros 2645 LS',
          'photos': photos ? photosOf(['front', 'plate']) : {}},
      ],
    };

class FakeServer implements HttpClientAdapter {
  String role = 'driver';
  String? aiState; // set = waiting, with this first-check result

  Map<String, dynamic> waiting() => {
        ...verification('pending'),
        'ai_feedback': {'state': aiState, 'items': aiState == 'issues' ? ['$long ' * 3, long] : []},
      };

  dynamic answer(String path) {
    if (path.contains('/auth/me/')) return user(1, role);
    if (path.contains('/vehicles/')) return [vehicle, {...vehicle, 'id': 2}];
    if (path.endsWith('/bids/')) return [bid(1, 'pending'), bid(2, 'accepted')];
    if (RegExp(r'/loads/\d+/$').hasMatch(path)) return load(1, 'open');
    if (path.contains('/nearby')) {
      return [
        for (var i = 1; i < 4; i++)
          {...load(i, 'open'), 'lat': '-17.8$i', 'lng': '31.0$i', 'distance_km': '1234.5', 'username': long,
            'truck_type': 'refrigerated', 'capacity_tonnes': '34.75', 'is_online': true,
            'rating_avg': '4.75', 'rating_count': 12345},
      ];
    }
    if (path.contains('/loads/')) {
      return [for (final (i, s) in ['open', 'booked', 'in_transit', 'delivered', 'cancelled'].indexed) load(i + 1, s)];
    }
    if (path.contains('/trips/')) {
      return [for (final (i, s) in ['assigned', 'in_transit', 'delivered', 'completed'].indexed) trip(i + 1, s)];
    }
    if (path.contains('/notifications/')) {
      return [
        for (var i = 0; i < 3; i++)
          {'id': i, 'title': long, 'message': '$long ' * 5, 'is_read': true, 'notification_type': 'system',
            'created_at': '2026-12-01T08:00:00Z', 'data': {}},
      ];
    }
    if (path.contains('/ratings/mine/')) {
      return {
        'average': 4.75, 'count': 12345, 'breakdown': {'1': 1, '2': 2, '3': 300, '4': 4000, '5': 50000},
        'stars': {'5': 50000, '4': 4000}, 'reviews': [
          for (var i = 0; i < 3; i++)
            {'id': i, 'score': 4, 'comment': '$long ' * 4, 'rater': long, 'rater_name': long, 'from': long,
              'load': long, 'created_at': '2026-12-01T08:00:00Z'},
        ],
      };
    }
    if (path.contains('/verification/') && !path.contains('files')) {
      return aiState != null ? waiting() : verification('rejected');
    }
    if (path.contains('/settings/')) return {'whatsapp_number': '+263771234567'};
    return [];
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async =>
      ResponseBody.fromString(jsonEncode(answer(o.path)), 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
      });

  @override
  void close({bool force = false}) {}
}

final server = FakeServer();
VerificationRecord rec(String s, {bool photos = true}) => VerificationRecord.fromJson(verification(s, photos: photos));

Future<void> loadFonts() async {
  // Without real letters the test font makes every word far too wide.
  for (final family in ['Figtree', 'Roboto']) {
    final loader = FontLoader(family);
    for (final f in Directory('assets/fonts').listSync().whereType<File>()) {
      if (f.path.contains('Figtree')) {
        loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
      }
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    ApiClient.instance.dio.httpClientAdapter = server;
    VerificationApi.instance.record.value = rec('rejected');
  });

  final t = Trip.fromJson(trip(1, 'assigned'));
  final l = Load.fromJson(load(1, 'open'));
  final screens = <String, (String, Widget Function())>{
    'welcome': ('driver', () => const WelcomeScreen()),
    'login': ('driver', () => const LoginScreen()),
    'sign up': ('driver', () => const RegisterScreen()),
    'verify email': ('driver', () => const VerifyEmailScreen()),
    'forgot password': ('driver', () => const ForgotPasswordScreen()),
    'splash': ('driver', () => const SplashScreen()),
    'calls': ('driver', () => const CallingScreen()),
    'add truck': ('driver', () => const AddVehicleScreen()),
    'browse loads': ('driver', () => const BrowseLoadsScreen()),
    'job confirm': ('driver', () => JobConfirmScreen(trip: t)),
    'my trucks': ('driver', () => const VehiclesScreen()),
    'home, driver': ('driver', () => const HomeScreen()),
    'home, shipper': ('shipper', () => const HomeScreen()),
    'map, driver': ('driver', () => const MapScreen()),
    'map, shipper': ('shipper', () => const MapScreen()),
    'messages': ('driver', () => const Basic()),
    'ratings': ('driver', () => const MyRatingsScreen()),
    'notifications': ('driver', () => const NotificationsScreen()),
    'profile': ('driver', () => ProfilePage(user: AppUser.fromJson(user(1, 'driver')))),
    'settings, driver': ('driver', () => const SettingsScreen()),
    'settings, shipper': ('shipper', () => const SettingsScreen()),
    'bids': ('shipper', () => LoadBidsScreen(load: l)),
    'load detail, driver': ('driver', () => LoadDetailScreen(load: l, onBid: () {})),
    'load detail, shipper': ('shipper', () => LoadDetailScreen(load: l)),
    'my loads': ('shipper', () => const MyLoadsScreen()),
    'post load': ('shipper', () => const PostLoadScreen()),
    'edit load': ('shipper', () => PostLoadScreen(existingLoad: l)),
    'complete trip': ('driver', () => CompleteTripScreen(trip: t)),
    'proof of delivery': ('shipper', () => ProofOfDeliveryScreen(trip: t)),
    'trips': ('driver', () => const TripsScreen()),
    'trip, driver': ('driver', () => TripTrackScreen(trip: t)),
    'trip, shipper': ('shipper', () => TripTrackScreen(trip: Trip.fromJson(trip(1, 'in_transit')))),
    'incoming call': ('driver', () => IncomingCallScreen(
        invite: IncomingCallInvite(fromUserId: 2, fromUserName: long, callId: 'a', roomId: 'b', callType: 'voice'))),
    'face scan, done': ('driver', () => const FaceScanScreen()),
    'face scan, start': ('driver', () {
      VerificationApi.instance.record.value = rec('not_submitted', photos: false);
      return const FaceScanScreen();
    }),
    'offer sheet': ('driver', () => Opens((c) => showOfferSheet(c, l))),
    'photo sheet': ('driver', () => Opens((c) => pickPhoto(c, title: long, tip: '$long ' * 2))),
    'voice call': ('driver', () => const LiveVoiceCallScreen(targetUserId: 2, targetLabel: long, isCaller: true)),
    'documents': ('driver', () => const VerifyPhotosScreen()),
    'truck photos': ('driver', () => const VerifyTrucksScreen()),
    'details': ('driver', () => const VerifyDetailsScreen(section: DetailsSection.personal)),
    'next of kin': ('driver', () => const VerifyDetailsScreen(section: DetailsSection.nextOfKin)),
    'verify steps': ('driver', () => const VerifyHubScreen()),
    for (final state in ['checking', 'good', 'issues'])
      'verify waiting, $state': ('shipper', () {
        server.aiState = state;
        VerificationApi.instance.record.value = VerificationRecord.fromJson(server.waiting());
        return const VerifyHubScreen();
      }),
    'verify waiting': ('driver', () {
      VerificationApi.instance.record.value = rec('pending');
      return const VerifyHubScreen();
    }),
  };

  // The tall one also builds what is normally below the fold.
  for (final size in const [Size(320, 568), Size(360, 640), Size(320, 4000)]) {
    for (final MapEntry(key: name, value: (role, build)) in screens.entries) {
      testWidgets('$name fits ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3; // the app's limit, see main.dart
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        server.role = role;
        server.aiState = null;

        final spills = <String>{};
        final old = FlutterError.onError;
        FlutterError.onError = (d) {
          final text = d.exceptionAsString();
          if (text.contains('overflowed') || text.contains('unbounded') || text.contains('ParentData')) {
            final where = RegExp(r'lib/[\w/]+\.dart:\d+').firstMatch(d.toString())?.group(0);
            spills.add('${text.split('\n').first} ($where)');
          }
          // Missing plugins and pictures don't matter here: cleared below.
          if (spills.isEmpty || !text.contains('overflowed')) old?.call(d);
        };
        final auth = AuthProvider()
          ..user = AppUser.fromJson(user(1, role))
          ..status = AuthStatus.authenticated;
        final market = MarketProvider()
          ..trips = [for (final s in ['assigned', 'in_transit', 'delivered']) Trip.fromJson(trip(1, s))]
          ..vehicles = [Vehicle.fromJson(vehicle)]
          ..bids = [Bid.fromJson(bid(1, 'pending'))];
        await tester.pumpWidget(MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider.value(value: market),
            ChangeNotifierProvider(create: (_) => MessagingProvider()),
            ChangeNotifierProvider(create: (_) => NotificationProvider()),
            ChangeNotifierProvider(create: (_) => CallSignalProvider()),
          ],
          child: MaterialApp(theme: AppTheme.dark(AppTheme.lime), home: build()),
        ));
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        while (tester.takeException() != null) {}
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 6)); // let timers run out
        while (tester.takeException() != null) {}
        FlutterError.onError = old;
        expect(spills, isEmpty, reason: spills.join('\n'));
      });
    }
  }
}
