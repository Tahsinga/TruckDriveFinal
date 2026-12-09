import 'pick_option.dart';

/// Truck types a shipper can ask for and a driver can register.
/// The keys must match `TruckType` in the server's marketplace/models.py,
/// which rejects anything else.
const truckTypes = [
  PickOption('General cargo', 'flatbed', 'Flatbed', 'flat deck open steel bricks'),
  PickOption('General cargo', 'dropside', 'Drop-side', 'dropsides open sides bags'),
  PickOption('General cargo', 'box', 'Box / Closed body', 'closed van dry goods'),
  PickOption('General cargo', 'curtain', 'Curtain-sider', 'tautliner curtain pallets'),
  PickOption('General cargo', 'refrigerated', 'Refrigerated', 'fridge reefer cold frozen meat vegetables'),
  PickOption('General cargo', 'furniture_van', 'Furniture / Removals truck', 'moving house pantechnicon'),
  PickOption('Small vehicles', 'bakkie', 'Bakkie / Pickup', 'small one ton 1t'),
  PickOption('Small vehicles', 'panel_van', 'Panel van', 'small delivery parcels'),
  PickOption('Small vehicles', 'light_truck', 'Light truck (2 to 5 t)', 'small canter'),
  PickOption('Trailers and containers', 'triaxle', 'Tri-axle trailer', '30 ton triaxle semi'),
  PickOption('Trailers and containers', 'superlink', 'Superlink / Interlink', '34 ton super link double trailer'),
  PickOption('Trailers and containers', 'skeletal', 'Container carrier (skeletal)', '20ft 40ft shipping skelly'),
  PickOption('Trailers and containers', 'side_loader', 'Container side loader', '20ft 40ft lift swinglift'),
  PickOption('Trailers and containers', 'horse_only', 'Horse only (no trailer)', 'truck tractor head'),
  PickOption('Bulk loads', 'tipper', 'Tipper', 'dump sand stone gravel coal'),
  PickOption('Bulk loads', 'side_tipper', 'Side tipper', 'ore coal mining chrome'),
  PickOption('Bulk loads', 'bottom_dumper', 'Bottom dumper', 'belly dump road gravel'),
  PickOption('Bulk loads', 'grain_trailer', 'Grain trailer', 'maize wheat soya bulk'),
  PickOption('Bulk loads', 'walking_floor', 'Walking floor', 'sawdust chips bulk'),
  PickOption('Bulk loads', 'cement_bulker', 'Cement / Powder bulker', 'lime flour silo tanker'),
  PickOption('Tankers', 'tanker', 'Tanker', 'liquid general'),
  PickOption('Tankers', 'fuel_tanker', 'Fuel tanker', 'petrol diesel paraffin'),
  PickOption('Tankers', 'gas_tanker', 'Gas tanker', 'lpg'),
  PickOption('Tankers', 'water_tanker', 'Water bowser', 'tanker'),
  PickOption('Tankers', 'milk_tanker', 'Milk / Food tanker', 'cooking oil juice'),
  PickOption('Tankers', 'chemical_tanker', 'Chemical tanker', 'acid hazardous hazchem'),
  PickOption('Tankers', 'bitumen_tanker', 'Bitumen tanker', 'tar road'),
  PickOption('Heavy and abnormal', 'lowbed', 'Lowbed', 'low loader excavator machinery abnormal'),
  PickOption('Heavy and abnormal', 'step_deck', 'Step-deck', 'stepdeck drop deck machinery tall'),
  PickOption('Heavy and abnormal', 'extendable', 'Extendable trailer', 'long poles pipes beams abnormal'),
  PickOption('Heavy and abnormal', 'crane_truck', 'Crane truck', 'hiab lifting'),
  PickOption('Special trucks', 'livestock', 'Livestock / Cattle truck', 'cows goats sheep pigs animals'),
  PickOption('Special trucks', 'car_carrier', 'Car carrier', 'vehicles transporter'),
  PickOption('Special trucks', 'logging', 'Logging / Timber truck', 'wood poles logs'),
  PickOption('Special trucks', 'concrete_mixer', 'Concrete mixer', 'cement ready mix'),
  PickOption('Special trucks', 'tow_truck', 'Tow / Recovery truck', 'breakdown rollback'),
  PickOption('Special trucks', 'waste_truck', 'Waste / Skip truck', 'rubbish garbage refuse bin'),
];

/// Readable name for a stored type; unknown values are shown as they are.
String truckTypeLabel(String key) {
  final k = key.trim().toLowerCase();
  for (final t in truckTypes) {
    if (t.key == k) return t.label;
  }
  return key;
}
