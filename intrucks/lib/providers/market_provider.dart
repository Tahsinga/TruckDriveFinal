import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/api_client.dart';
import '../core/config.dart';
import '../core/place_lookup.dart';
import '../models/models.dart';

/// Handles loads, bids, trips and the nearby-map data in one provider to keep
/// the marketplace flow cohesive.
class MarketProvider extends ChangeNotifier {
  final _api = ApiClient.instance;

  List<Load> loads = [];
  List<Bid> bids = [];
  List<Trip> trips = [];
  List<Vehicle> vehicles = [];
  List<NearbyMarker> nearby = [];
  bool loading = false;
  String? error;

  MarketProvider() {
    _loadPins();
    _loadAnswered();
    _ratingAskedLoaded = _loadRatingAsked();
    _loadSearchRange();
  }

  // ---- Search range (Settings) ---------------------------------------------
  /// Special "radius" values: only inside the city / country I'm in,
  /// worked out from my location.
  static const rangeMyCity = -1.0;
  static const rangeMyCountry = -2.0;
  static const rangeAnywhere = 20040.0; // half the earth's circumference

  /// The choices in Settings: (value, title). Distances are in km.
  static const searchRanges = <(double, String)>[
    (rangeMyCity, 'My city'),
    (100, 'Nearby towns'),
    (500, 'My region'),
    (rangeMyCountry, 'My country'),
    (rangeAnywhere, 'Anywhere'),
  ];
  static const _rangeKey = 'search_radius_km';
  static const _placesKey = 'my_places';

  /// The chosen range: a distance in km, or [rangeMyCity] / [rangeMyCountry].
  double searchRadiusKm = AppConfig.nearbyRadiusKm;

  /// The city and country I'm in (null until found).
  Place? myCity, myCountry;
  bool findingPlace = false;
  double? _placeLat, _placeLng; // where myCity/myCountry were looked up

  /// The area for "My city" / "My country", when that's chosen and known.
  Place? get _rangePlace => searchRadiusKm == rangeMyCity
      ? myCity
      : searchRadiusKm == rangeMyCountry
          ? myCountry
          : null;

  /// "Harare", "Zimbabwe", "Nearby towns", "Anywhere"...
  String get searchRangeLabel {
    if (searchRadiusKm == rangeMyCity) return myCity?.name ?? 'My city';
    if (searchRadiusKm == rangeMyCountry) return myCountry?.name ?? 'My country';
    for (final r in searchRanges) {
      if (r.$1 == searchRadiusKm) return r.$2;
    }
    return 'Within ${searchRadiusKm.round()} km';
  }

  /// Short line under each choice in Settings.
  String searchRangeDetail(double value) {
    if (value == rangeMyCity) {
      return myCity != null ? 'Only inside ${myCity!.name}' : (findingPlace ? 'Finding your city...' : 'The city you are in');
    }
    if (value == rangeMyCountry) {
      return myCountry != null
          ? 'Only inside ${myCountry!.name}'
          : (findingPlace ? 'Finding your country...' : 'The country you are in');
    }
    if (value >= rangeAnywhere) return 'The whole world';
    return 'Within ${value.round()} km of you';
  }

  /// For the map header: "within Harare", "within 100 km", "anywhere".
  String get searchRangeShort {
    final place = _rangePlace;
    if (place != null) return 'in ${place.name}';
    if (searchesEverywhere) return 'anywhere';
    return 'within ${_effectiveRadiusKm().round()} km';
  }

  bool get searchesEverywhere => searchRadiusKm >= rangeAnywhere;

  Future<void> setSearchRadius(double km) async {
    if (km == searchRadiusKm) return;
    searchRadiusKm = km;
    notifyListeners();
    if (km < 0) findMyPlace();
    try {
      await _storage.write(key: _rangeKey, value: '$km');
    } catch (_) {}
  }

  Future<void> _loadSearchRange() async {
    try {
      final v = double.tryParse(await _storage.read(key: _rangeKey) ?? '');
      if (v != null && (v > 0 || v == rangeMyCity || v == rangeMyCountry)) {
        searchRadiusKm = v;
      }
      final raw = await _storage.read(key: _placesKey);
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        myCity = Place.fromJson(j['city']);
        myCountry = Place.fromJson(j['country']);
        _placeLat = (j['lat'] as num?)?.toDouble();
        _placeLng = (j['lng'] as num?)?.toDouble();
      }
      notifyListeners();
    } catch (_) {}
  }

  /// Look up the city and country I'm in. Only asks again after moving
  /// more than 10 km (or if not known yet), so it's rarely called.
  Future<void> findMyPlace({bool force = false}) async {
    final lat = myLat, lng = myLng;
    if (lat == null || lng == null || findingPlace) return;
    final movedFar = _placeLat == null ||
        _placeLng == null ||
        distanceKm(lat, lng, _placeLat!, _placeLng!) > 10;
    if (!force && !movedFar && myCity != null && myCountry != null) return;

    findingPlace = true;
    notifyListeners();
    final (city, country) = await PlaceLookup.cityAndCountry(lat, lng);
    findingPlace = false;
    if (city != null) myCity = city;
    if (country != null) myCountry = country;
    if (city != null || country != null) {
      _placeLat = lat;
      _placeLng = lng;
      try {
        await _storage.write(
          key: _placesKey,
          value: jsonEncode({
            'city': myCity?.toJson(),
            'country': myCountry?.toJson(),
            'lat': lat,
            'lng': lng,
          }),
        );
      } catch (_) {}
    }
    notifyListeners();
  }

  /// The radius to ask the server for. For "My city" / "My country" that's
  /// enough to cover the whole area (results are then trimmed to its edges).
  double _effectiveRadiusKm() {
    final place = _rangePlace;
    if (place != null && myLat != null && myLng != null) {
      return math.min(rangeAnywhere, place.coverRadiusKm(myLat!, myLng!));
    }
    if (searchRadiusKm == rangeMyCity) return 30; // until the city is found
    if (searchRadiusKm == rangeMyCountry) return 1000;
    return searchRadiusKm;
  }

  /// My last known position (from the map), for filtering lists by range.
  double? myLat, myLng;

  bool _inRange(double? lat, double? lng) {
    if (searchesEverywhere) return true;
    // Things (or a position) we can't place are kept, so nothing vanishes
    // by mistake.
    if (lat == null || lng == null || myLat == null || myLng == null) return true;
    final place = _rangePlace;
    if (place != null) return place.contains(lat, lng);
    return distanceKm(myLat!, myLng!, lat, lng) <= _effectiveRadiusKm();
  }

  /// Whether [l]'s pickup is inside the range chosen in Settings.
  bool inSearchRange(Load l) => _inRange(l.originLat, l.originLng);

  // ---- Driver: hidden / pinned requests -----------------------------------
  static const _storage = FlutterSecureStorage();
  static const _pinsKey = 'pinned_load_ids';

  /// Live-request popups the driver closed on the home map. They stay in
  /// the Requests page; this only hides the popup (for this session).
  final Set<int> dismissedRequestIds = {};

  /// Loads this driver sent an offer on (this session). Their popups close
  /// on the map; Requests marks them "Offer sent".
  final Set<int> offeredLoadIds = {};

  bool hasOffered(int loadId) => offeredLoadIds.contains(loadId);

  /// Loads the driver pinned in the Requests page (kept across restarts).
  final Set<int> pinnedLoadIds = {};

  void dismissRequest(int loadId) {
    if (dismissedRequestIds.add(loadId)) notifyListeners();
  }

  bool isPinned(int loadId) => pinnedLoadIds.contains(loadId);

  Future<void> togglePin(int loadId) async {
    if (!pinnedLoadIds.remove(loadId)) pinnedLoadIds.add(loadId);
    notifyListeners();
    try {
      await _storage.write(key: _pinsKey, value: pinnedLoadIds.join(','));
    } catch (_) {}
  }

  // ---- Driver: "You got the job" answers -----------------------------------
  static const _answeredKey = 'answered_trip_ids';

  /// Trips this driver already said Yes to (kept across restarts), so the
  /// job screen doesn't ring again for them.
  final Set<int> answeredTripIds = {};
  bool answeredLoaded = false;

  /// A newly assigned trip the driver hasn't confirmed yet, if any.
  Trip? get tripAwaitingAnswer {
    if (!answeredLoaded) return null;
    for (final t in trips) {
      if (t.status == 'assigned' && !answeredTripIds.contains(t.id)) return t;
    }
    return null;
  }

  Future<void> _loadAnswered() async {
    try {
      final raw = await _storage.read(key: _answeredKey);
      if (raw != null && raw.isNotEmpty) {
        answeredTripIds.addAll(
          raw.split(',').map(int.tryParse).whereType<int>(),
        );
      }
    } catch (_) {}
    answeredLoaded = true;
    notifyListeners();
  }

  Future<void> _markAnswered(int tripId) async {
    answeredTripIds.add(tripId);
    notifyListeners();
    try {
      // Keep the list short: only the latest 50.
      final ids = answeredTripIds.toList();
      final keep = ids.length > 50 ? ids.sublist(ids.length - 50) : ids;
      await _storage.write(key: _answeredKey, value: keep.join(','));
    } catch (_) {}
  }

  /// "Yes, I'm coming": tells the shipper. Returns an error message or null.
  Future<String?> confirmTrip(int tripId) async {
    try {
      await _api.dio.post('/trips/$tripId/confirm/');
      await _markAnswered(tripId);
      return null;
    } catch (e) {
      return _serverMessage(e);
    }
  }

  /// "No, I can't come": the load goes back to the shipper.
  Future<String?> declineTrip(int tripId) async {
    try {
      await _api.dio.post('/trips/$tripId/decline/');
      await _markAnswered(tripId);
      await fetchTrips();
      return null;
    } catch (e) {
      return _serverMessage(e);
    }
  }

  Future<void> _loadPins() async {
    try {
      final raw = await _storage.read(key: _pinsKey);
      if (raw == null || raw.isEmpty) return;
      pinnedLoadIds.addAll(raw.split(',').map(int.tryParse).whereType<int>());
      notifyListeners();
    } catch (_) {}
  }

  // ---- Vehicles -----------------------------------------------------------
  Future<void> fetchVehicles() async {
    _begin();
    try {
      final res = await _api.dio.get('/vehicles/');
      final list = (res.data['results'] ?? res.data) as List;
      vehicles = list.map((e) => _normalizeVehicle(Vehicle.fromJson(e))).toList();
    } catch (e) {
      error = '$e';
    }
    _end();
  }

  Vehicle _normalizeVehicle(Vehicle v) {
    return Vehicle(
      id: v.id,
      plateNumber: v.plateNumber,
      make: v.make,
      model: v.model,
      truckType: v.truckType,
      capacityTonnes: v.capacityTonnes,
      ownerId: v.ownerId,
      image: _api.resolveImageUrl(v.image),
    );
  }

  AppUser _normalizeUser(AppUser u) {
    return AppUser(
      id: u.id,
      username: u.username,
      firstName: u.firstName,
      lastName: u.lastName,
      email: u.email,
      role: u.role,
      companyName: u.companyName,
      ratingAvg: u.ratingAvg,
      ratingCount: u.ratingCount,
      isVerified: u.isVerified,
      isEmailVerified: u.isEmailVerified,
      phone: u.phone,
      nationalIdNumber: u.nationalIdNumber,
      nationalIdImage: _api.resolveImageUrl(u.nationalIdImage),
      licenseNumber: u.licenseNumber,
      licenseImage: _api.resolveImageUrl(u.licenseImage),
      licenseExpiry: u.licenseExpiry,
    );
  }

  Future<bool> postVehicle(Map<String, dynamic> data) async {
    try {
      dynamic payload = data;
      if (data.containsKey('image') && data['image'] != null) {
        final imagePath = data['image'] as String;
        final map = Map<String, dynamic>.from(data);
        map['image'] = await MultipartFile.fromFile(imagePath);
        payload = FormData.fromMap(map);
      }
      await _api.dio.post('/vehicles/', data: payload);
      await fetchVehicles();
      return true;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  // ---- Loads --------------------------------------------------------------
  /// Status filter of the last fetchLoads (null = all), so a background
  /// refresh re-fetches the same list the screen is showing.
  String? _loadsStatus;

  Future<void> fetchLoads({String? status}) async {
    _loadsStatus = status;
    _begin();
    try {
      final queryParams = <String, dynamic>{};
      if (status != null) queryParams['status'] = status;

      final res = await _api.dio.get(
        '/loads/',
        queryParameters: queryParams,
      );
      final list = (res.data['results'] ?? res.data) as List;
      loads = list.map((e) {
        final load = Load.fromJson(e);
        return _normalizeLoad(load);
      }).toList();
    } catch (e) {
      error = '$e';
    }
    _end();
  }

  /// Background re-fetch of [loads]: no spinners, and only rebuilds when a
  /// load was added/removed or its status or bid count changed.
  Future<bool> refreshLoadsSilently() async {
    String signature(List<Load> ls) =>
        ls.map((l) => '${l.id}:${l.status}:${l.bidCount}:${l.isSearching}').join(',');
    try {
      final res = await _api.dio.get(
        '/loads/',
        queryParameters: {if (_loadsStatus != null) 'status': _loadsStatus},
      );
      final list = (res.data['results'] ?? res.data) as List;
      final next = list.map((e) => _normalizeLoad(Load.fromJson(e))).toList();
      final changed = signature(next) != signature(loads);
      loads = next;
      if (changed) notifyListeners();
      return changed;
    } catch (_) {
      return false;
    }
  }

  /// Bring trips and loads up to date after a live event, a reconnect or
  /// the app coming back to the foreground.
  Future<void> syncSilently() async {
    await Future.wait([refreshTripsSilently(), refreshLoadsSilently()]);
  }

  /// The shipper's open loads, for the home map's background refresh.
  /// Kept separate from [loads] (which My Loads shows) and deliberately does
  /// not touch [loading]/[error]: the map polls every few seconds, and
  /// flipping the shared flags each time rebuilt every screen and replaced
  /// My Loads' list with open-only loads.
  List<Load> openLoads = [];

  Future<void> refreshOpenLoads() async {
    try {
      final res = await _api.dio.get(
        '/loads/',
        queryParameters: {'status': 'open'},
      );
      final list = (res.data['results'] ?? res.data) as List;
      final next = list.map((e) => _normalizeLoad(Load.fromJson(e))).toList();
      final changed = next.length != openLoads.length ||
          next.any((l) {
            final i = openLoads.indexWhere((o) => o.id == l.id);
            return i < 0 ||
                openLoads[i].bidCount != l.bidCount ||
                openLoads[i].status != l.status ||
                openLoads[i].title != l.title ||
                openLoads[i].isSearching != l.isSearching;
          });
      openLoads = next;
      if (changed) notifyListeners();
    } catch (_) {
      // Background refresh: keep the last good list on a network blip.
    }
  }

  Load _normalizeLoad(Load load) {
    return Load(
      id: load.id,
      title: load.title,
      cargoType: load.cargoType,
      weightKg: load.weightKg,
      requiredTruckType: load.requiredTruckType,
      origin: load.origin,
      destination: load.destination,
      pickupDate: load.pickupDate,
      status: load.status,
      bidCount: load.bidCount,
      isSearching: load.isSearching,
      budget: load.budget,
      description: load.description,
      image: _api.resolveImageUrl(load.image),
      originLat: load.originLat,
      originLng: load.originLng,
      destLat: load.destLat,
      destLng: load.destLng,
      estimatedDistanceKm: load.estimatedDistanceKm,
      estimatedDurationHours: load.estimatedDurationHours,
      shipper: load.shipper != null ? _normalizeUser(load.shipper!) : null,
      stops: load.stops,
      isMultiStop: load.isMultiStop,
    );
  }

  Future<bool> postLoad(Map<String, dynamic> data) async {
    try {
      dynamic payload = data;
      if (data.containsKey('image') && data['image'] != null) {
        final imagePath = data['image'] as String;
        final map = Map<String, dynamic>.from(data);
        map['image'] = await MultipartFile.fromFile(imagePath);
        payload = FormData.fromMap(map);
      }
      await _api.dio.post('/loads/', data: payload);
      await fetchLoads();
      return true;
    } on DioException catch (e) {
      error = e.response?.data?.toString() ?? e.message;
      notifyListeners();
      return false;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> updateLoad(int loadId, Map<String, dynamic> data) async {
    try {
      dynamic payload = data;
      if (data.containsKey('image') && data['image'] != null) {
        final imagePath = data['image'] as String;
        final map = Map<String, dynamic>.from(data);
        map['image'] = await MultipartFile.fromFile(imagePath);
        payload = FormData.fromMap(map);
      } else {
        // Don't send a null/empty image field when the photo wasn't changed.
        final map = Map<String, dynamic>.from(data);
        map.remove('image');
        payload = map;
      }
      await _api.dio.patch('/loads/$loadId/', data: payload);
      await fetchLoads();
      return true;
    } on DioException catch (e) {
      error = e.response?.data?.toString() ?? '$e';
      notifyListeners();
      return false;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> deleteLoad(int loadId) async {
    try {
      await _api.dio.delete('/loads/$loadId/');
      await fetchLoads();
      return true;
    } on DioException catch (e) {
      error = e.response?.data?.toString() ?? '$e';
      notifyListeners();
      return false;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  Future<Load?> fetchLoad(int id) async {

    try {
      final res = await _api.dio.get('/loads/$id/');
      return _normalizeLoad(Load.fromJson(res.data));
    } catch (e) {
      error = '$e';
      return null;
    }
  }

  Future<bool> broadcastLoad(int loadId, bool active) async {
    try {
      await _api.dio.post(
        '/loads/$loadId/broadcast/',
        data: {'is_searching': active},
      );
      await fetchLoads();
      return true;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> cancelLoad(int loadId) async {
    try {
      await _api.dio.patch('/loads/$loadId/cancel/');
      await fetchLoads();
      return true;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  // ---- Bids ---------------------------------------------------------------
  Future<List<Bid>> fetchBidsForLoad(int loadId) async {
    final res = await _api.dio.get('/loads/$loadId/bids/');
    return (res.data as List).map((e) => _normalizeBid(Bid.fromJson(e))).toList();
  }

  Bid _normalizeBid(Bid b) {
    return Bid(
      id: b.id,
      load: b.load,
      price: b.price,
      etaHours: b.etaHours,
      status: b.status,
      note: b.note,
      driver: b.driver != null ? _normalizeUser(b.driver!) : null,
      vehicle: b.vehicle != null ? _normalizeVehicle(b.vehicle!) : null,
      driverLat: b.driverLat,
      driverLng: b.driverLng,
      distanceToPickupKm: b.distanceToPickupKm,
    );
  }

  Future<bool> placeBid({
    required int loadId,
    required String price,
    required int etaHours,
    String note = '',
    int? vehicleId,
  }) async {
    try {
      await _api.dio.post(
        '/bids/',
        data: {
          'load': loadId,
          'price': price,
          'eta_hours': etaHours,
          'note': note,
          'vehicle': vehicleId,
        },
      );
      offeredLoadIds.add(loadId);
      dismissedRequestIds.add(loadId);
      notifyListeners();
      return true;
    } catch (e) {
      error = _serverMessage(e);
      notifyListeners();
      return false;
    }
  }

  Future<Trip?> acceptBid(int bidId) async {
    try {
      final res = await _api.dio.post('/bids/$bidId/accept/');
      return Trip.fromJson(res.data);
    } catch (e) {
      error = _serverMessage(e);
      notifyListeners();
      return null;
    }
  }

  /// The backend's own message (e.g. "You're already on a trip…") when it
  /// sent one, instead of the raw exception text.
  String _serverMessage(Object e) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map) {
        final detail = data['detail'] ?? data['non_field_errors'];
        if (detail is List && detail.isNotEmpty) return '${detail.first}';
        if (detail != null) return '$detail';
      }
    }
    return '$e';
  }

  Future<bool> rejectBid(int bidId) async {
    try {
      await _api.dio.post('/bids/$bidId/reject/');
      return true;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  // ---- Trips --------------------------------------------------------------
  /// Trip states in which a driver is busy and can't take another load
  /// (the backend enforces the same rule).
  static const activeTripStatuses = {'assigned', 'picked_up', 'in_transit'};

  /// The current user's running trip, if any. For a driver this means they
  /// are busy: no bidding on other loads until it's delivered.
  Trip? get activeTrip {
    for (final t in trips) {
      if (activeTripStatuses.contains(t.status)) return t;
    }
    return null;
  }

  List<Trip> _parseTrips(dynamic data) {
    final list = (data['results'] ?? data) as List;
    return list.map((e) {
      final t = Trip.fromJson(e);
      return Trip(
        id: t.id,
        status: t.status,
        currentLat: t.currentLat,
        currentLng: t.currentLng,
        load: t.load != null ? _normalizeLoad(t.load!) : null,
        bid: t.bid != null ? _normalizeBid(t.bid!) : null,
        pod: t.pod,
        trackingCode: t.trackingCode,
        myRating: t.myRating,
        deliveredAt: t.deliveredAt,
      );
    }).toList();
  }

  /// Trips we've already popped the "rate your driver" sheet for. Saved on
  /// the phone, so each trip is asked about once only -- not again after
  /// "Not now", a rating, or an app restart. (The trip page keeps a
  /// "Rate your driver" button for later.)
  final Set<int> _ratingAsked = {};
  static const _ratingAskedKey = 'rating_asked_trip_ids';
  late final Future<void> _ratingAskedLoaded;

  Future<void> _loadRatingAsked() async {
    try {
      final raw = await _storage.read(key: _ratingAskedKey);
      if (raw == null || raw.isEmpty) return;
      _ratingAsked.addAll(raw.split(',').map(int.tryParse).whereType<int>());
    } catch (_) {}
  }

  /// True the first time it's called for [tripId] (show the popup now);
  /// false ever after.
  Future<bool> claimRatingPrompt(int tripId) async {
    await _ratingAskedLoaded;
    if (!_ratingAsked.add(tripId)) return false;
    try {
      await _storage.write(key: _ratingAskedKey, value: _ratingAsked.join(','));
    } catch (_) {}
    return true;
  }

  bool wasAskedToRate(int tripId) => _ratingAsked.contains(tripId);

  /// Rate the other person on a delivered trip (1-5 stars). Returns null on
  /// success, else the reason it failed.
  Future<String?> rateTrip(int tripId, int score, {String comment = ''}) async {
    try {
      await _api.dio.post('/trips/$tripId/rate/', data: {'score': score, 'comment': comment});
      await refreshTripsSilently();
      // refreshTripsSilently only notifies on status changes; the rating
      // itself is new, so make sure screens pick it up.
      notifyListeners();
      return null;
    } catch (e) {
      return _serverMessage(e);
    }
  }

  Future<void> fetchTrips() async {
    _begin();
    try {
      final res = await _api.dio.get('/trips/');
      trips = _parseTrips(res.data);
    } catch (e) {
      error = '$e';
    }
    _end();
  }

  /// Background refresh (home map polling, My Loads): no loading/error
  /// flags, and only notifies when a trip was added or changed status.
  Future<bool> refreshTripsSilently() async {
    String signature(List<Trip> ts) => ts.map((t) => '${t.id}:${t.status}').join(',');
    try {
      final res = await _api.dio.get('/trips/');
      final before = signature(trips);
      trips = _parseTrips(res.data);
      final changed = signature(trips) != before;
      if (changed) notifyListeners();
      return changed;
    } catch (_) {
      return false;
    }
  }

  /// The trip created for [loadId] when its bid was accepted, if any.
  Trip? tripForLoad(int loadId) {
    for (final t in trips) {
      if (t.load?.id == loadId) return t;
    }
    return null;
  }

  Future<void> updateTripStatus(int tripId, String status) async {
    await _api.dio.post(
      '/trips/$tripId/update_status/',
      data: {'status': status},
    );
    await fetchTrips();
  }

  Future<void> completeTrip(int tripId) async {
    await _api.dio.post('/trips/$tripId/complete/');
    await fetchTrips();
  }

  /// Marks one waypoint on a multi-stop load's route as done. Independent
  /// of the overall trip status -- driver still finishes via
  /// updateTripStatus/uploadPod/completeTrip as before.
  Future<bool> completeStop(int tripId, int stopId) async {
    try {
      await _api.dio.post(
        '/trips/$tripId/complete_stop/',
        data: {'stop_id': stopId},
      );
      await fetchTrips();
      return true;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  Future<void> cancelTrip(int tripId) async {
    await _api.dio.post('/trips/$tripId/cancel/');
    await fetchTrips();
  }

  Future<bool> uploadPod({
    required int tripId,
    String? photoPath,
    String? signaturePath,
    required String receivedBy,
    String? notes,
  }) async {
    try {
      final map = <String, dynamic>{
        'received_by': receivedBy,
        'notes': ?notes,
      };

      if (photoPath != null) {
        map['photo'] = await MultipartFile.fromFile(photoPath);
      }
      if (signaturePath != null) {
        map['signature'] = await MultipartFile.fromFile(signaturePath);
      }

      final formData = FormData.fromMap(map);
      await _api.dio.post('/trips/$tripId/pod/', data: formData);
      await fetchTrips();
      return true;
    } catch (e) {
      error = '$e';
      notifyListeners();
      return false;
    }
  }

  // ---- System settings ------------------------------------------------------
  /// Fuel price / consumption, used for cost estimates. `null` until fetched
  /// (or if the fetch fails -- non-critical, callers should tolerate that).
  double? fuelPriceUsd;
  double? avgFuelConsumptionLKm;

  Future<void> fetchSystemSettings() async {
    try {
      final res = await _api.dio.get('/settings/');
      fuelPriceUsd = double.tryParse('${res.data['fuel_price_usd']}');
      avgFuelConsumptionLKm =
          double.tryParse('${res.data['avg_fuel_consumption_l_km']}');
      notifyListeners();
    } catch (e) {
      // Non-critical -- the map screen works fine without fuel-cost data.
    }
  }

  // ---- Presence / map -----------------------------------------------------
  Future<bool> pushPresence(
    double lat,
    double lng,
    bool online, {
    double? heading,
  }) async {
    try {
      await _api.dio.post(
        '/presence/update/',
        data: {
          'lat': lat,
          'lng': lng,
          'is_online': online,
          'heading': ?heading,
        },
      );
      return true;
    } catch (e) {
      error = '$e';
      return false;
    }
  }

  Future<bool> fetchNearby(double lat, double lng) async {
    myLat = lat;
    myLng = lng;
    // "My city" / "My country": know which one I'm in (cached; only looked
    // up again after moving far).
    if (searchRadiusKm < 0) findMyPlace();
    try {
      final res = await _api.dio.get(
        '/presence/nearby/',
        queryParameters: {
          'lat': lat,
          'lng': lng,
          'radius_km': _effectiveRadiusKm(),
        },
      );
      final type = res.data['type'];
      final results = res.data['results'] as List;
      nearby = results.map((e) {
        final m = type == 'drivers'
            ? NearbyMarker.driver(e)
            : NearbyMarker.load(e);
        return NearbyMarker(
          id: m.id,
          type: m.type,
          lat: m.lat,
          lng: m.lng,
          title: m.title,
          subtitle: m.subtitle,
          distanceKm: m.distanceKm,
          isSearching: m.isSearching,
          image: _api.resolveImageUrl(m.image),
          load: m.load != null ? _normalizeLoad(m.load!) : null,
          ratingAvg: m.ratingAvg,
          ratingCount: m.ratingCount,
          heading: m.heading,
        );
      }).where((m) => _inRange(m.lat, m.lng)).toList();
      notifyListeners();
      return true;
    } catch (e) {
      error = '$e';
      return false;
    }
  }

  void _begin() {
    loading = true;
    error = null;
    notifyListeners();
  }

  void _end() {
    loading = false;
    notifyListeners();
  }
}