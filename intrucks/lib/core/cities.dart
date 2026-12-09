import 'pick_option.dart';

/// A town or city with its approximate centre.
class City extends PickOption {
  final double lat;
  final double lng;

  const City(String country, String name, String keywords, this.lat, this.lng)
    : super(country, name, name, keywords);

  String get country => group;
}

const cities = [
  City('Zimbabwe', 'Harare', '', -17.83, 31.05),
  City('Zimbabwe', 'Bulawayo', 'byo', -20.15, 28.58),
  City('Zimbabwe', 'Banket', '', -17.38, 30.4),
  City('Zimbabwe', 'Beitbridge', '', -22.21, 30.0),
  City('Zimbabwe', 'Bindura', '', -17.3, 31.33),
  City('Zimbabwe', 'Binga', '', -17.62, 27.34),
  City('Zimbabwe', 'Chegutu', '', -18.13, 30.14),
  City('Zimbabwe', 'Chimanimani', '', -19.8, 32.87),
  City('Zimbabwe', 'Chinhoyi', '', -17.37, 30.2),
  City('Zimbabwe', 'Chipinge', '', -20.19, 32.62),
  City('Zimbabwe', 'Chiredzi', '', -21.05, 31.67),
  City('Zimbabwe', 'Chirundu', '', -16.04, 28.85),
  City('Zimbabwe', 'Chitungwiza', 'chi town', -18.01, 31.08),
  City('Zimbabwe', 'Chivhu', '', -19.02, 30.89),
  City('Zimbabwe', 'Epworth', '', -17.89, 31.15),
  City('Zimbabwe', 'Esigodini', '', -20.29, 28.93),
  City('Zimbabwe', 'Filabusi', '', -20.53, 29.28),
  City('Zimbabwe', 'Glendale', '', -17.35, 31.07),
  City('Zimbabwe', 'Gokwe', '', -18.22, 28.93),
  City('Zimbabwe', 'Guruve', '', -16.66, 30.7),
  City('Zimbabwe', 'Gutu', '', -19.65, 31.17),
  City('Zimbabwe', 'Gwanda', '', -20.94, 29.01),
  City('Zimbabwe', 'Gweru', '', -19.45, 29.82),
  City('Zimbabwe', 'Hauna', 'honde valley', -18.5, 32.85),
  City('Zimbabwe', 'Hwange', '', -18.36, 26.5),
  City('Zimbabwe', 'Kadoma', '', -18.33, 29.92),
  City('Zimbabwe', 'Kariba', '', -16.52, 28.8),
  City('Zimbabwe', 'Karoi', '', -16.81, 29.69),
  City('Zimbabwe', 'Kwekwe', '', -18.93, 29.81),
  City('Zimbabwe', 'Lupane', '', -18.93, 27.81),
  City('Zimbabwe', 'Marondera', '', -18.19, 31.55),
  City('Zimbabwe', 'Masvingo', '', -20.07, 30.83),
  City('Zimbabwe', 'Mazowe', '', -17.51, 30.97),
  City('Zimbabwe', 'Mberengwa', '', -20.48, 29.92),
  City('Zimbabwe', 'Mhangura', '', -16.9, 30.15),
  City('Zimbabwe', 'Mount Darwin', '', -16.77, 31.58),
  City('Zimbabwe', 'Murehwa', '', -17.64, 31.78),
  City('Zimbabwe', 'Mutare', '', -18.97, 32.67),
  City('Zimbabwe', 'Mutoko', '', -17.4, 32.23),
  City('Zimbabwe', 'Mvuma', '', -19.28, 30.53),
  City('Zimbabwe', 'Mvurwi', '', -17.03, 30.85),
  City('Zimbabwe', 'Ngezi', '', -18.7, 30.35),
  City('Zimbabwe', 'Norton', '', -17.88, 30.7),
  City('Zimbabwe', 'Nyamapanda', '', -16.96, 32.86),
  City('Zimbabwe', 'Nyanga', '', -18.22, 32.74),
  City('Zimbabwe', 'Plumtree', '', -20.49, 27.81),
  City('Zimbabwe', 'Redcliff', '', -19.03, 29.78),
  City('Zimbabwe', 'Rusape', '', -18.53, 32.13),
  City('Zimbabwe', 'Ruwa', '', -17.89, 31.24),
  City('Zimbabwe', 'Shamva', '', -17.31, 31.57),
  City('Zimbabwe', 'Shurugwi', '', -19.67, 30.0),
  City('Zimbabwe', 'Triangle', '', -21.03, 31.45),
  City('Zimbabwe', 'Victoria Falls', 'vic falls', -17.93, 25.84),
  City('Zimbabwe', 'Wedza', 'hwedza', -18.62, 31.57),
  City('Zimbabwe', 'Zvishavane', '', -20.33, 30.07),
  City('South Africa', 'Johannesburg', 'joburg jozi', -26.2, 28.05),
  City('South Africa', 'Pretoria', '', -25.75, 28.19),
  City('South Africa', 'Durban', '', -29.86, 31.02),
  City('South Africa', 'Cape Town', '', -33.92, 18.42),
  City('South Africa', 'Musina', '', -22.35, 30.04),
  City('South Africa', 'Polokwane', '', -23.9, 29.45),
  City('South Africa', 'Mokopane', 'potgietersrus', -24.19, 29.01),
  City('South Africa', 'Louis Trichardt', 'makhado', -23.04, 29.9),
  City('South Africa', 'Mbombela', 'nelspruit', -25.47, 30.97),
  City('South Africa', 'Rustenburg', '', -25.67, 27.24),
  City('South Africa', 'Bloemfontein', '', -29.12, 26.21),
  City('South Africa', 'Kimberley', '', -28.74, 24.76),
  City('South Africa', 'Gqeberha', 'port elizabeth pe', -33.96, 25.6),
  City('South Africa', 'East London', '', -33.02, 27.91),
  City('South Africa', 'Richards Bay', '', -28.78, 32.04),
  City('South Africa', 'Witbank', 'emalahleni', -25.87, 29.23),
  City('Zambia', 'Lusaka', '', -15.39, 28.32),
  City('Zambia', 'Ndola', '', -12.97, 28.64),
  City('Zambia', 'Kitwe', '', -12.81, 28.21),
  City('Zambia', 'Livingstone', '', -17.85, 25.86),
  City('Zambia', 'Chingola', '', -12.53, 27.85),
  City('Zambia', 'Solwezi', '', -12.17, 26.39),
  City('Zambia', 'Kabwe', '', -14.45, 28.45),
  City('Zambia', 'Chipata', '', -13.64, 32.65),
  City('Zambia', 'Kafue', '', -15.77, 28.18),
  City('Zambia', 'Kasumbalesa', '', -12.26, 27.8),
  City('Zambia', 'Nakonde', '', -9.34, 32.75),
  City('Mozambique', 'Maputo', '', -25.97, 32.58),
  City('Mozambique', 'Beira', '', -19.84, 34.84),
  City('Mozambique', 'Chimoio', '', -19.12, 33.48),
  City('Mozambique', 'Tete', '', -16.16, 33.59),
  City('Mozambique', 'Nampula', '', -15.12, 39.27),
  City('Mozambique', 'Nacala', '', -14.54, 40.67),
  City('Mozambique', 'Quelimane', '', -17.88, 36.89),
  City('Mozambique', 'Manica', '', -18.94, 32.88),
  City('Botswana', 'Gaborone', '', -24.65, 25.91),
  City('Botswana', 'Francistown', '', -21.17, 27.51),
  City('Botswana', 'Kasane', '', -17.8, 25.15),
  City('Botswana', 'Maun', '', -19.98, 23.42),
  City('Botswana', 'Palapye', '', -22.55, 27.13),
  City('Botswana', 'Selebi-Phikwe', '', -21.98, 27.84),
  City('Malawi', 'Lilongwe', '', -13.97, 33.79),
  City('Malawi', 'Blantyre', '', -15.79, 35.01),
  City('Malawi', 'Mzuzu', '', -11.46, 34.02),
  City('Namibia', 'Windhoek', '', -22.56, 17.08),
  City('Namibia', 'Walvis Bay', '', -22.96, 14.51),
  City('Namibia', 'Katima Mulilo', '', -17.5, 24.27),
  City('DR Congo', 'Lubumbashi', 'drc', -11.66, 27.48),
  City('DR Congo', 'Kolwezi', 'drc', -10.71, 25.47),
  City('DR Congo', 'Likasi', 'drc', -10.98, 26.73),
  City('DR Congo', 'Kinshasa', 'drc', -4.32, 15.31),
  City('Tanzania', 'Dar es Salaam', '', -6.79, 39.21),
  City('Tanzania', 'Mbeya', '', -8.9, 33.45),
  City('Tanzania', 'Tunduma', '', -9.3, 32.77),
  City('Tanzania', 'Dodoma', '', -6.17, 35.74),
  City('Eswatini', 'Mbabane', 'swaziland', -26.32, 31.14),
  City('Eswatini', 'Manzini', 'swaziland', -26.49, 31.37),
  City('Lesotho', 'Maseru', '', -29.31, 27.48),
  City('Angola', 'Luanda', '', -8.84, 13.23),
  City('Angola', 'Lobito', '', -12.36, 13.54),
  City('Angola', 'Lubango', '', -14.92, 13.49),
  City('Angola', 'Huambo', '', -12.78, 15.74),
  City('Kenya', 'Nairobi', '', -1.29, 36.82),
  City('Kenya', 'Mombasa', '', -4.04, 39.67),
  City('Kenya', 'Kisumu', '', -0.09, 34.77),
  City('Kenya', 'Nakuru', '', -0.30, 36.07),
  City('Uganda', 'Kampala', '', 0.35, 32.58),
  City('Uganda', 'Entebbe', '', 0.05, 32.46),
  City('Uganda', 'Jinja', '', 0.45, 33.20),
  City('Rwanda', 'Kigali', '', -1.94, 30.06),
];

/// The countries that have cities above, in the same order.
final countries = [
  for (final name in {for (final c in cities) c.country})
    PickOption('', name, name, _countryKeywords[name] ?? ''),
];

const _countryKeywords = {
  'South Africa': 'rsa sa mzansi',
  'Zimbabwe': 'zim',
  'DR Congo': 'drc democratic republic',
  'Eswatini': 'swaziland',
};

City? cityByName(String name) {
  final n = name.trim().toLowerCase();
  for (final c in cities) {
    if (c.key.toLowerCase() == n) return c;
  }
  return null;
}

/// How a place is saved and shown to drivers.
String joinPlace(City city, String details) => '${city.label}, ${city.country}, ${details.trim()}';

/// Splits a place from [joinPlace] back into its city and description;
/// the city is null for older loads that were typed freely.
(City?, String) splitPlace(String place) {
  final comma = place.indexOf(',');
  final city = cityByName(comma < 0 ? place : place.substring(0, comma));
  if (city == null) return (null, place.trim());
  var details = comma < 0 ? '' : place.substring(comma + 1).trim();
  if (details == city.country) {
    details = '';
  } else if (details.startsWith('${city.country},')) {
    details = details.substring(city.country.length + 1).trim();
  }
  return (city, details);
}

/// Just the city, for short "From → To" lines.
String placeCity(String place) => splitPlace(place).$1?.label ?? place;
