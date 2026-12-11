import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// One kind of photo the server asks for (a face angle, an ID side, a truck side).
class PhotoKind {
  final String kind;
  final String label;
  final bool required;
  const PhotoKind(this.kind, this.label, this.required);

  factory PhotoKind.fromJson(Map j) =>
      PhotoKind('${j['kind']}', '${j['label']}', j['required'] == true);
}

/// A photo already uploaded. [url] needs the login token to open.
class SentPhoto {
  final int id;
  final String url;
  final String uploadedAt;
  const SentPhoto(this.id, this.url, this.uploadedAt);

  static Map<String, SentPhoto> mapFrom(dynamic j) {
    final out = <String, SentPhoto>{};
    if (j is Map) {
      j.forEach((k, v) {
        if (v is Map) {
          out['$k'] = SentPhoto(v['id'] as int, '${v['url']}', '${v['uploaded_at']}');
        }
      });
    }
    return out;
  }
}

class VerifyTruck {
  final int id;
  final String plate;
  final String truckType;
  final String makeModel;
  final Map<String, SentPhoto> photos;
  const VerifyTruck(this.id, this.plate, this.truckType, this.makeModel, this.photos);
}

/// Everything about my account check: what's done and what's still missing.
class VerificationRecord {
  final String status; // not_submitted | pending | approved | rejected
  final String rejectionReason;
  final Map<String, dynamic> details;
  final List<PhotoKind> photoKinds;
  final Map<String, SentPhoto> photos;
  final bool needsVehicle;
  final List<PhotoKind> vehiclePhotoKinds;
  final List<VerifyTruck> trucks;
  final List<String> missing;
  final bool canSubmit;

  /// The automatic first check of a shipper's documents: checking | good |
  /// issues, or empty when there is none. [aiItems] says what to fix.
  final String aiState;
  final List<String> aiItems;

  const VerificationRecord({
    required this.status,
    required this.rejectionReason,
    required this.details,
    required this.photoKinds,
    required this.photos,
    required this.needsVehicle,
    required this.vehiclePhotoKinds,
    required this.trucks,
    required this.missing,
    required this.canSubmit,
    this.aiState = '',
    this.aiItems = const [],
  });

  bool get isPending => status == 'pending';
  bool get isApproved => status == 'approved';
  bool get isRejected => status == 'rejected';

  /// Details and photos can only change before sending or after a send-back.
  bool get editable => !isPending && !isApproved;

  String detail(String key) {
    final v = details[key];
    return v == null ? '' : '$v';
  }

  factory VerificationRecord.fromJson(Map j) {
    List<PhotoKind> kinds(dynamic v) =>
        v is List ? v.whereType<Map>().map(PhotoKind.fromJson).toList() : const [];
    final ai = j['ai_feedback'];
    return VerificationRecord(
      status: '${j['status'] ?? 'not_submitted'}',
      rejectionReason: '${j['rejection_reason'] ?? ''}',
      details: Map<String, dynamic>.from(j['details'] as Map? ?? {}),
      photoKinds: kinds(j['photo_kinds']),
      photos: SentPhoto.mapFrom(j['photos']),
      needsVehicle: j['needs_vehicle'] == true,
      vehiclePhotoKinds: kinds(j['vehicle_photo_kinds']),
      trucks: (j['vehicles'] is List ? j['vehicles'] as List : const [])
          .whereType<Map>()
          .map((v) => VerifyTruck(
                v['id'] as int,
                '${v['plate_number'] ?? ''}',
                '${v['truck_type'] ?? ''}',
                '${v['make_model'] ?? ''}',
                SentPhoto.mapFrom(v['photos']),
              ))
          .toList(),
      missing: (j['missing'] is List ? j['missing'] as List : const [])
          .map((e) => '$e')
          .toList(),
      canSubmit: j['can_submit'] == true,
      aiState: ai is Map ? '${ai['state'] ?? ''}' : '',
      aiItems: ai is Map && ai['items'] is List
          ? (ai['items'] as List).map((e) => '$e').toList()
          : const [],
    );
  }
}

/// Talks to /api/verification/. The latest record is kept in [record] so
/// every screen of the flow stays in step.
class VerificationApi {
  VerificationApi._();
  static final VerificationApi instance = VerificationApi._();

  final _api = ApiClient.instance;
  final ValueNotifier<VerificationRecord?> record = ValueNotifier(null);

  VerificationRecord _keep(dynamic data) {
    final r = VerificationRecord.fromJson(data as Map);
    record.value = r;
    return r;
  }

  String errorOf(Object e, String fallback) =>
      e is DioException ? _api.extractErrorMessage(e, fallback) : fallback;

  Future<VerificationRecord> load() async =>
      _keep((await _api.dio.get('/verification/')).data);

  Future<VerificationRecord> saveDetails(Map<String, dynamic> body) async =>
      _keep((await _api.dio.patch('/verification/', data: body)).data);

  Future<VerificationRecord> uploadPhoto(String kind, String path) async {
    final form = FormData.fromMap({
      'kind': kind,
      'image': await MultipartFile.fromFile(path, filename: 'photo.jpg'),
    });
    final res = await _api.dio.post('/verification/photos/', data: form,
        options: Options(sendTimeout: const Duration(seconds: 90),
            receiveTimeout: const Duration(seconds: 60)));
    _bytes.clear(); // a replaced photo keeps no stale preview
    return _keep(res.data);
  }

  Future<VerificationRecord> uploadTruckPhoto(int truckId, String kind, String path) async {
    final form = FormData.fromMap({
      'kind': kind,
      'image': await MultipartFile.fromFile(path, filename: 'photo.jpg'),
    });
    final res = await _api.dio.post('/verification/vehicles/$truckId/photos/', data: form,
        options: Options(sendTimeout: const Duration(seconds: 90),
            receiveTimeout: const Duration(seconds: 60)));
    _bytes.clear();
    return _keep(res.data);
  }

  Future<VerificationRecord> submit() async =>
      _keep((await _api.dio.post('/verification/submit/')).data);

  /// Take my details back to fix what the first check found.
  Future<VerificationRecord> fix() async =>
      _keep((await _api.dio.post('/verification/fix/')).data);

  final Map<String, Uint8List> _bytes = {};

  /// Bytes of one of my private photos (they have no public address).
  Future<Uint8List> photoBytes(String url) async {
    final hit = _bytes[url];
    if (hit != null) return hit;
    final path = url.startsWith('/api/') ? url.substring(4) : url;
    final res = await _api.dio.get<List<int>>(path,
        options: Options(responseType: ResponseType.bytes));
    final bytes = Uint8List.fromList(res.data ?? const []);
    _bytes[url] = bytes;
    return bytes;
  }

  void clear() {
    record.value = null;
    _bytes.clear();
  }
}
