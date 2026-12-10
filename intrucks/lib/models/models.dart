/// Plain data models mapping the Django REST API JSON.
library;

import '../core/cities.dart';

class AppUser {
  final int id;
  final String username;
  final String? firstName;
  final String? lastName;
  final String? email;
  final String role; // shipper | driver | fleet_owner | admin
  final String? companyName;
  final String ratingAvg;
  final int ratingCount;
  final bool isVerified;
  final bool isEmailVerified;
  final String? phone;
  final String? nationalIdNumber;
  final String? nationalIdImage;
  final String? licenseNumber;
  final String? licenseImage;
  final String? licenseExpiry;

  AppUser({
    required this.id,
    required this.username,
    this.firstName,
    this.lastName,
    this.email,
    required this.role,
    this.companyName,
    this.ratingAvg = '0.00',
    this.ratingCount = 0,
    this.isVerified = false,
    this.isEmailVerified = false,
    this.phone,
    this.nationalIdNumber,
    this.nationalIdImage,
    this.licenseNumber,
    this.licenseImage,
    this.licenseExpiry,
  });

  bool get isShipper => role.toLowerCase() == 'shipper';
  bool get isDriver => role.toLowerCase() == 'driver' || role.toLowerCase() == 'fleet_owner';

  factory AppUser.fromJson(Map<String, dynamic> j) => AppUser(
    id: j['id'],
    username: j['username'] ?? '',
    firstName: j['first_name'],
    lastName: j['last_name'],
    email: j['email'],
    role: j['role'] ?? 'shipper',
    companyName: j['company_name'],
    ratingAvg: '${j['rating_avg'] ?? '0.00'}',
    ratingCount: j['rating_count'] ?? 0,
    isVerified: j['is_verified'] ?? false,
    isEmailVerified: j['is_email_verified'] ?? false,
    phone: j['phone'],
    nationalIdNumber: j['national_id_number'],
    nationalIdImage: j['national_id_image'],
    licenseNumber: j['license_number'],
    licenseImage: j['license_image'],
    licenseExpiry: j['license_expiry'],
  );
}

class Vehicle {
  final int id;
  final String plateNumber;
  final String make;
  final String model;
  final String truckType;
  final double capacityTonnes;
  final String? image;
  final int ownerId;

  Vehicle({
    required this.id,
    required this.plateNumber,
    required this.make,
    required this.model,
    required this.truckType,
    required this.capacityTonnes,
    this.image,
    required this.ownerId,
  });

  factory Vehicle.fromJson(Map<String, dynamic> j) => Vehicle(
    id: j['id'],
    plateNumber: j['plate_number'] ?? '',
    make: j['make'] ?? '',
    model: j['model'] ?? '',
    truckType: j['truck_type'] ?? '',
    capacityTonnes: double.tryParse('${j['capacity_tonnes']}') ?? 0.0,
    image: j['image'],
    ownerId: j['owner'] ?? 0,
  );
}

class LoadStop {
  final int? id;
  final String stopType; // 'pickup' | 'dropoff'
  final String label;
  final double? lat;
  final double? lng;
  final String contactName;
  final String contactPhone;
  final String notes;
  final String status; // 'pending' | 'completed'
  final String? completedAt;

  const LoadStop({
    this.id,
    required this.stopType,
    required this.label,
    this.lat,
    this.lng,
    this.contactName = '',
    this.contactPhone = '',
    this.notes = '',
    this.status = 'pending',
    this.completedAt,
  });

  bool get isPickup => stopType == 'pickup';
  bool get isCompleted => status == 'completed';

  factory LoadStop.fromJson(Map<String, dynamic> j) => LoadStop(
    id: j['id'],
    stopType: j['stop_type'] ?? 'dropoff',
    label: j['label'] ?? '',
    lat: double.tryParse('${j['lat']}'),
    lng: double.tryParse('${j['lng']}'),
    contactName: j['contact_name'] ?? '',
    contactPhone: j['contact_phone'] ?? '',
    notes: j['notes'] ?? '',
    status: j['status'] ?? 'pending',
    completedAt: j['completed_at'],
  );

  Map<String, dynamic> toJson() => {
    'stop_type': stopType,
    'label': label,
    if (lat != null) 'lat': lat,
    if (lng != null) 'lng': lng,
    if (contactName.isNotEmpty) 'contact_name': contactName,
    if (contactPhone.isNotEmpty) 'contact_phone': contactPhone,
    if (notes.isNotEmpty) 'notes': notes,
  };
}

class Load {
  final int id;
  final String title;
  final String cargoType;
  final String weightKg;
  final String requiredTruckType;
  final String origin;
  final String destination;
  final double? originLat, originLng, destLat, destLng;
  final String pickupDate;
  final String? budget;
  final String description;
  final String? image;
  final String status;
  final int bidCount;
  final bool isSearching;
  final double? estimatedDistanceKm;
  final double? estimatedDurationHours;
  final AppUser? shipper;
  final List<LoadStop> stops;
  final bool isMultiStop;

  /// City only, for short "From → To" lines.
  String get originCity => placeCity(origin);
  String get destinationCity => placeCity(destination);

  Load({
    required this.id,
    required this.title,
    required this.cargoType,
    required this.weightKg,
    required this.requiredTruckType,
    required this.origin,
    required this.destination,
    required this.pickupDate,
    required this.status,
    this.bidCount = 0,
    this.isSearching = false,
    this.budget,
    this.description = '',
    this.image,
    this.originLat,
    this.originLng,
    this.destLat,
    this.destLng,
    this.estimatedDistanceKm,
    this.estimatedDurationHours,
    this.shipper,
    this.stops = const [],
    this.isMultiStop = false,
  });

  factory Load.fromJson(Map<String, dynamic> j) => Load(
    id: j['id'],
    title: j['title'] ?? '',
    cargoType: j['cargo_type'] ?? '',
    weightKg: '${j['weight_kg'] ?? ''}',
    requiredTruckType: j['required_truck_type'] ?? '',
    origin: j['origin'] ?? '',
    destination: j['destination'] ?? '',
    originLat: double.tryParse('${j['origin_lat']}'),
    originLng: double.tryParse('${j['origin_lng']}'),
    destLat: double.tryParse('${j['dest_lat']}'),
    destLng: double.tryParse('${j['dest_lng']}'),
    pickupDate: j['pickup_date'] ?? '',
    budget: j['budget']?.toString(),
    description: j['description'] ?? '',
    image: j['image'],
    status: j['status'] ?? 'open',
    bidCount: j['bid_count'] ?? 0,
    isSearching: j['is_searching'] ?? false,
    estimatedDistanceKm: double.tryParse('${j['estimated_distance_km']}'),
    estimatedDurationHours: double.tryParse('${j['estimated_duration_hours']}'),
    shipper: j['shipper_detail'] != null
        ? AppUser.fromJson(j['shipper_detail'])
        : null,
    stops: (j['stops'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(LoadStop.fromJson)
        .toList(),
    isMultiStop: j['is_multi_stop'] ?? false,
  );
}

class Bid {
  final int id;
  final int load;
  final String price;
  final int etaHours;
  final String note;
  final String status;
  final AppUser? driver;
  final Vehicle? vehicle;

  /// The driver's live position while they're online (null otherwise), and
  /// the straight-line distance from there to the load's pickup.
  final double? driverLat;
  final double? driverLng;
  final double? distanceToPickupKm;

  bool get hasDriverLocation => driverLat != null && driverLng != null;

  Bid({
    required this.id,
    required this.load,
    required this.price,
    required this.etaHours,
    required this.status,
    this.note = '',
    this.driver,
    this.vehicle,
    this.driverLat,
    this.driverLng,
    this.distanceToPickupKm,
  });

  factory Bid.fromJson(Map<String, dynamic> j) {
    final loc = j['driver_location'];
    final hasLoc = loc is Map<String, dynamic>;
    return Bid(
    id: j['id'],
    load: j['load'],
    price: '${j['price'] ?? ''}',
    etaHours: j['eta_hours'] ?? 0,
    note: j['note'] ?? '',
    status: j['status'] ?? 'pending',
    driver: j['driver_detail'] != null
        ? AppUser.fromJson(j['driver_detail'])
        : null,
    vehicle: j['vehicle_detail'] != null
        ? Vehicle.fromJson(j['vehicle_detail'])
        : null,
    driverLat: hasLoc ? double.tryParse('${loc['lat']}') : null,
    driverLng: hasLoc ? double.tryParse('${loc['lng']}') : null,
    distanceToPickupKm: hasLoc ? double.tryParse('${loc['distance_to_pickup_km']}') : null,
  );
  }
}

class ProofOfDelivery {
  final int id;
  final String? photo;
  final String? signature;
  final String receivedBy;
  final String notes;
  final String createdAt;

  ProofOfDelivery({
    required this.id,
    this.photo,
    this.signature,
    required this.receivedBy,
    required this.notes,
    required this.createdAt,
  });

  factory ProofOfDelivery.fromJson(Map<String, dynamic> j) => ProofOfDelivery(
        id: j['id'],
        photo: j['photo'],
        signature: j['signature'],
        receivedBy: j['received_by'] ?? '',
        notes: j['notes'] ?? '',
        createdAt: j['created_at'] ?? '',
      );
}

class Trip {
  final int id;
  final String status;
  final double? currentLat, currentLng;
  final Load? load;
  final Bid? bid;
  final ProofOfDelivery? pod;
  final String? trackingCode;

  /// Stars I gave on this trip; null = not rated yet.
  final int? myRating;

  /// When the driver marked it delivered (null if not yet).
  final DateTime? deliveredAt;

  Trip({
    required this.id,
    required this.status,
    this.currentLat,
    this.currentLng,
    this.load,
    this.bid,
    this.pod,
    this.trackingCode,
    this.myRating,
    this.deliveredAt,
  });

  factory Trip.fromJson(Map<String, dynamic> j) => Trip(
        id: j['id'],
        status: j['status'] ?? 'assigned',
        currentLat: double.tryParse('${j['current_lat']}'),
        currentLng: double.tryParse('${j['current_lng']}'),
        load: j['load_detail'] != null ? Load.fromJson(j['load_detail']) : null,
        bid: j['bid_detail'] != null ? Bid.fromJson(j['bid_detail']) : null,
        pod: j['pod'] != null ? ProofOfDelivery.fromJson(j['pod']) : null,
        trackingCode: j['tracking_code'],
        myRating: j['my_rating'] is int ? j['my_rating'] as int : int.tryParse('${j['my_rating'] ?? ''}'),
        deliveredAt: DateTime.tryParse('${j['delivered_at'] ?? ''}'),
      );
}

/// A marker on the inDrive-style map — either a nearby truck (for shippers)
/// or a nearby open load (for drivers).
class NearbyMarker {
  final int id;
  final String type; // 'driver' or 'load'
  final double lat, lng;
  final String title;
  final String subtitle;
  final double distanceKm;
  final bool isSearching;
  final String? image;

  /// Full load details, for 'load' markers (null for drivers, or if the
  /// backend sent only the short form).
  final Load? load;

  /// Drivers: their rating from shippers.
  final double ratingAvg;
  final int ratingCount;

  /// Driver: which way their phone faces (degrees from north), if known.
  final double? heading;

  NearbyMarker({
    required this.id,
    required this.type,
    required this.lat,
    required this.lng,
    required this.title,
    required this.subtitle,
    required this.distanceKm,
    this.isSearching = false,
    this.image,
    this.load,
    this.ratingAvg = 0,
    this.ratingCount = 0,
    this.heading,
  });

  factory NearbyMarker.driver(Map<String, dynamic> j) => NearbyMarker(
    id: j['id'],
    type: 'driver',
    lat: double.tryParse('${j['lat']}') ?? 0.0,
    lng: double.tryParse('${j['lng']}') ?? 0.0,
    title: '${j['truck_type'] ?? 'Truck'} • ${j['capacity_tonnes'] ?? '?'}t',
    subtitle: '@${j['username']}',
    distanceKm: double.tryParse('${j['distance_km']}') ?? 0.0,
    isSearching: j['is_online'] ?? true,
    image: j['image'],
    ratingAvg: double.tryParse('${j['rating_avg']}') ?? 0,
    ratingCount: int.tryParse('${j['rating_count'] ?? 0}') ?? 0,
    heading: j['heading'] == null ? null : double.tryParse('${j['heading']}'),
  );

  factory NearbyMarker.load(Map<String, dynamic> j) => NearbyMarker(
    id: j['id'],
    type: 'load',
    lat: double.tryParse('${j['lat']}') ?? 0.0,
    lng: double.tryParse('${j['lng']}') ?? 0.0,
    title: j['title'] ?? 'Load',
    subtitle: '${j['origin']} → ${j['destination']} · ${j['weight_kg']}kg',
    distanceKm: double.tryParse('${j['distance_km']}') ?? 0.0,
    isSearching: j['is_searching'] ?? false,
    image: j['image'],
    load: j['status'] != null ? Load.fromJson(j) : null,
  );
}
