import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config/map_config.dart';
import '../util/app_log.dart';

/// One suggestion while an address is typed: "12 Gordon Road" /
/// "Mosgiel, New Zealand", or a business, "Countdown Mosgiel" / "Gordon Road,
/// Mosgiel".
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.placeId,
    required this.mainText,
    required this.secondaryText,
    required this.business,
  });

  final String placeId;
  final String mainText;
  final String secondaryText;

  /// A shop, office or other named place, rather than a street address: its
  /// name goes in the customer field.
  final bool business;

  /// From a places:autocomplete response; place predictions only.
  static List<PlaceSuggestion> fromResponse(Map<String, dynamic> json) {
    final suggestions = <PlaceSuggestion>[];
    for (final raw in (json['suggestions'] as List?) ?? const []) {
      final prediction = (raw as Map)['placePrediction'] as Map?;
      if (prediction == null) continue;
      final id = prediction['placeId'] as String?;
      final format = (prediction['structuredFormat'] as Map?) ?? const {};
      final whole = (prediction['text'] as Map?)?['text'] as String?;
      final main = ((format['mainText'] as Map?)?['text'] as String?) ?? whole;
      if (id == null || main == null || main.trim().isEmpty) continue;
      final secondary = ((format['secondaryText'] as Map?)?['text'] as String?) ?? '';
      final types = [for (final t in (prediction['types'] as List?) ?? const []) '$t'];
      suggestions.add(
        PlaceSuggestion(
          placeId: id,
          mainText: main.trim(),
          secondaryText: AddressText.withoutCountry(secondary),
          business: isBusiness(types),
        ),
      );
    }
    return suggestions;
  }

  static bool isBusiness(List<String> types) =>
      types.contains('establishment') &&
      !types.any((t) => t == 'street_address' || t == 'premise' || t == 'subpremise' || t == 'route');
}

/// The place picked from the suggestions: its full postal address, and its
/// name when it is a business.
class PlaceDetails {
  const PlaceDetails({required this.address, this.name});

  final String address;
  final String? name;

  static PlaceDetails? fromResponse(Map<String, dynamic> json, {required bool business}) {
    final address = json['formattedAddress'] as String?;
    if (address == null || address.trim().isEmpty) return null;
    final name = (json['displayName'] as Map?)?['text'] as String?;
    return PlaceDetails(
      address: AddressText.withoutCountry(address),
      name: business && name != null && name.trim().isNotEmpty ? name.trim() : null,
    );
  }
}

class AddressText {
  const AddressText._();

  /// Suggestions start after this many characters: fewer matches half the
  /// country, and every keystroke is a billed request.
  static const minLength = 3;

  static bool worthSearching(String text) => text.trim().length >= minLength;

  /// Every stop is in New Zealand; the country only makes the line longer.
  static String withoutCountry(String text) =>
      text.trim().replaceFirst(RegExp(r',?\s*New Zealand$', caseSensitive: false), '').trim();

  /// The middle of the route's pinned stops, for suggestions near it.
  static LatLng? centreOf(Iterable<LatLng> points) {
    final pinned = [for (final p in points) if (p.latitude != 0 || p.longitude != 0) p];
    if (pinned.isEmpty) return null;
    final lat = pinned.map((p) => p.latitude).reduce((a, b) => a + b) / pinned.length;
    final lng = pinned.map((p) => p.longitude).reduce((a, b) => a + b) / pinned.length;
    return LatLng(lat, lng);
  }
}

/// Google Places (New) for the add-stop address: suggestions as the owner
/// types (places:autocomplete, New Zealand only, biased to the route), then
/// the picked place's full address (Place Details, same session token, so the
/// typing and the pick are billed as one session).
///
/// The app's own key (`GOOGLE_MAP_TILES_KEY`, restricted to this package and
/// certificate; maps.tf allows it the Places API) with the same `X-Android-*`
/// headers as the tiles. Any failure means no suggestions: the address can
/// always be typed in full, as before.
class PlacesClient {
  const PlacesClient();

  static bool get available => MapConfig.googleMapTilesKey.isNotEmpty;

  /// Suggestions within this of the route are preferred, not required.
  static const biasMeters = 30000.0;

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'X-Goog-Api-Key': MapConfig.googleMapTilesKey,
    ...MapConfig.googleMapTilesHeaders,
  };

  Future<List<PlaceSuggestion>> suggest(String input, {required String session, LatLng? near}) async {
    if (!available || !AddressText.worthSearching(input)) return const [];
    try {
      final response = await http
          .post(
            Uri.parse('https://places.googleapis.com/v1/places:autocomplete'),
            headers: _headers,
            body: jsonEncode({
              'input': input.trim(),
              'sessionToken': session,
              'includedRegionCodes': ['nz'],
              'languageCode': 'en-GB',
              if (near != null)
                'locationBias': {
                  'circle': {
                    'center': {'latitude': near.latitude, 'longitude': near.longitude},
                    'radius': biasMeters,
                  },
                },
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        _refused('autocomplete', response);
        return const [];
      }
      return PlaceSuggestion.fromResponse(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error, stack) {
      AppLog.owner.error('address suggestions failed', error, stack);
      return const [];
    }
  }

  Future<PlaceDetails?> details(PlaceSuggestion suggestion, {required String session}) async {
    if (!available) return null;
    try {
      final uri = Uri.https('places.googleapis.com', '/v1/places/${suggestion.placeId}', {
        'sessionToken': session,
        'languageCode': 'en-GB',
      });
      final response = await http
          .get(uri, headers: {..._headers, 'X-Goog-FieldMask': 'formattedAddress,displayName'})
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        _refused('details', response);
        return null;
      }
      return PlaceDetails.fromResponse(
        jsonDecode(response.body) as Map<String, dynamic>,
        business: suggestion.business,
      );
    } catch (error, stack) {
      AppLog.owner.error('place details failed', error, stack);
      return null;
    }
  }

  void _refused(String what, http.Response response) {
    // The body names the problem (key, API not allowed); no secrets in it.
    AppLog.owner.error('places $what refused', 'HTTP ${response.statusCode}', null, {
      'body': response.body.length > 300 ? response.body.substring(0, 300) : response.body,
    });
  }
}
